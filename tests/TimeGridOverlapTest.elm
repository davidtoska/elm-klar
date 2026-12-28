module TimeGridOverlapTest exposing (suite)

{-| Events that overlap exactly (the same start and the same end) are each drawn:
their own button, their own id and their own `aria-label` (HANDOFF-B, Northstar N7b:
a colleague's 09:00 stand-up seen through free/busy hid the labels of one's own
09:00 stand-up). Also: without `resources`, an event's `resource` is ignored.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Core as Core
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S
import Time


type Msg
    = GridMsg TimeGrid.Msg
    | Open String


suite : Test
suite =
    describe "Klar.TimeGrid events that overlap exactly"
        [ test "two events with the same start and end are both drawn, labelled, with distinct ids" <|
            \_ ->
                let
                    html =
                        render (TimeGrid.init "agenda" |> TimeGrid.showDate monday)
                            [ standUp "ada-0" monday []
                            , standUp "bob-0" monday []
                            ]
                in
                Expect.all
                    [ hasLabelled "agenda" "ada-0" (label monday)
                    , hasLabelled "agenda" "bob-0" (label monday)
                    , \q -> Expect.notEqual (Core.eventDomId "agenda" "ada-0") (Core.eventDomId "agenda" "bob-0")
                    , Query.findAll [ S.class "klar-time-grid__event" ] >> Query.count (Expect.equal 2)
                    , Query.findAll [ S.class "klar-time-grid__warning" ] >> Query.count (Expect.equal 0)
                    ]
                    html
        , test "a week: one's own stand-up every day and a colleague's on three of them, all labelled" <|
            \_ ->
                let
                    days =
                        List.map (\i -> Date.addDays i monday) (List.range 0 4)

                    own =
                        List.indexedMap (\i d -> standUp ("ada-" ++ String.fromInt i) d []) days

                    -- the colleague's, seen through free/busy: read-only, and (as an
                    -- application may well do) with a resource the grid does not use
                    theirs =
                        List.indexedMap (\i d -> standUp ("bob-" ++ String.fromInt i) d [ TimeGrid.locked, TimeGrid.resource Ids.string "bob" ])
                            (List.take 3 days)

                    html =
                        render (TimeGrid.init "agenda" |> TimeGrid.setSpan TimeGrid.workWeek |> TimeGrid.showDate monday)
                            (theirs ++ own)
                in
                Expect.all
                    (List.indexedMap (\i d -> hasLabelled "agenda" ("ada-" ++ String.fromInt i) (label d)) days
                        ++ List.indexedMap (\i d -> hasLabelled "agenda" ("bob-" ++ String.fromInt i) (label d ++ ", read only")) (List.take 3 days)
                        ++ [ Query.findAll [ S.class "klar-time-grid__event" ] >> Query.count (Expect.equal 8)
                           , Query.findAll [ S.class "klar-time-grid__more" ] >> Query.count (Expect.equal 0)
                           ]
                    )
                    html
        , test "three events at one time in a day are all drawn and labelled" <|
            \_ ->
                render (TimeGrid.init "agenda" |> TimeGrid.showDate monday)
                    [ standUp "a" monday [], standUp "b" monday [], standUp "c" monday [] ]
                    |> Expect.all
                        [ hasLabelled "agenda" "a" (label monday)
                        , hasLabelled "agenda" "b" (label monday)
                        , hasLabelled "agenda" "c" (label monday)
                        ]
        , resourceTests
        ]


{-| `TimeGrid.resource` without `TimeGrid.resources`: as its docs say.
-}
resourceTests : Test
resourceTests =
    let
        current =
            TimeGrid.init "agenda" |> TimeGrid.showDate monday

        events =
            [ standUp "a" monday [ TimeGrid.resource Ids.string "room-1" ] ]
    in
    describe "an event's resource without resources"
        [ test "is drawn in its day, named without the resource, with no warning" <|
            \_ ->
                render current events
                    |> Expect.all
                        [ hasLabelled "agenda" "a" (label monday)
                        , Query.findAll [ S.class "klar-time-grid__warning" ] >> Query.count (Expect.equal 0)
                        ]
        , test "a keyboard move keeps it, and changeResource gives it back" <|
            \_ ->
                let
                    pressOn k state =
                        render state events
                            |> Query.find [ S.id (Core.eventDomId "agenda" "a") ]
                            |> Event.simulate (keydown k)
                            |> Event.toResult
                            |> Result.map
                                (\msg ->
                                    case msg of
                                        GridMsg m ->
                                            TimeGrid.update m state |> Tuple.first

                                        Open _ ->
                                            state
                                )
                in
                pressOn " " current
                    |> Result.andThen (pressOn "ArrowDown")
                    |> Result.andThen
                        (\held ->
                            pressOn "Enter" held
                                |> Result.map (\after -> TimeGrid.change Ids.string held after)
                        )
                    |> Result.map (Maybe.map (\c -> ( TimeGrid.changeEvent c, TimeGrid.changeResource Ids.string c )))
                    |> Expect.equal (Ok (Just ( Just "a", Just "room-1" )))
        ]


keydown : String -> ( String, Encode.Value )
keydown key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )



-- FIXTURES


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


monday : Date
monday =
    date 2026 12 14


settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc |> Settings.withNow (utc monday 7 0)


standUp : String -> Date -> List TimeGrid.EventAttribute -> TimeGrid.Event String
standUp id day attributes =
    TimeGrid.event id
        { title = "Stand-up", when = TimeGrid.Timed { start = utc day 9 0, end = utc day 9 15 } }
        attributes


label : Date -> String
label day =
    "Stand-up, " ++ Core.dayLabel (Settings.locale settings) day ++ ", 09:00 to 09:15"


render : TimeGrid.State -> List (TimeGrid.Event String) -> Query.Single Msg
render current list =
    TimeGrid.view GridMsg
        [ TimeGrid.settings settings
        , TimeGrid.ariaLabel "Agenda"
        , TimeGrid.hours { from = 8, to = 12 }
        , TimeGrid.onOpen Open
        , TimeGrid.remote Ids.string (TimeGrid.visibleRange current) (Remote.Loaded list)
        ]
        current
        |> Query.fromHtml


{-| Exactly one element with the event's id, and it carries the label.
-}
hasLabelled : String -> String -> String -> Query.Single Msg -> Expect.Expectation
hasLabelled gridId key expected html =
    html
        |> Query.findAll [ S.id (Core.eventDomId gridId key) ]
        |> Expect.all
            [ Query.count (Expect.equal 1)
            , Query.first >> Query.has [ S.attribute (Attr.attribute "aria-label" expected) ]
            ]
