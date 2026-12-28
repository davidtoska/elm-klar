module TimeGridMonthMoveTest exposing (suite)

{-| An all-day event moved or resized with the keyboard in a month gives the same
`Change` as the same move in the hours: Space picks it up, the arrows move it by a
day or a week, Shift+Left and Shift+Right move its last day, Enter drops it, Escape
puts it back; a move out of the shown weeks shows that month. Locked events, a
`readOnly` grid and timed events are not picked up. The pure steps are in
`Klar.TimeGrid.Month`.
-}

import Expect
import Html
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Month as Month
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S
import Time


type Msg
    = GridMsg TimeGrid.Msg


type Room
    = Oak
    | Elm


roomIds : Ids.Ids Room
roomIds =
    Ids.list
        (\r ->
            case r of
                Oak ->
                    "oak"

                Elm ->
                    "elm"
        )
        [ Oak, Elm ]


suite : Test
suite =
    describe "Klar.TimeGrid: all-day moves in a month"
        [ pureTests
        , test "Right then Enter gives the same Change as in the week view" <|
            \_ ->
                let
                    inMonth =
                        gesture month [ key False " ", key False "ArrowRight", key False "Enter" ]

                    inWeek =
                        gesture week [ key False " ", key False "ArrowRight", key False "Enter" ]
                in
                Expect.all
                    [ \_ -> inMonth |> Expect.equal inWeek
                    , \_ -> inMonth |> Maybe.map TimeGrid.changeWhen |> Expect.equal (Just (TimeGrid.AllDay { from = date 2026 12 16, to = date 2026 12 17 }))
                    , \_ -> inMonth |> Maybe.andThen TimeGrid.changeEvent |> Expect.equal (Just "a1")
                    , \_ -> inMonth |> Maybe.andThen (TimeGrid.changeResource roomIds) |> Expect.equal (Just Oak)
                    ]
                    ()
        , test "Down moves it by a week" <|
            \_ ->
                gesture month [ key False " ", key False "ArrowDown", key False "Enter" ]
                    |> Maybe.map TimeGrid.changeWhen
                    |> Expect.equal (Just (TimeGrid.AllDay { from = date 2026 12 22, to = date 2026 12 23 }))
        , test "Shift+Right makes it a day longer, Shift+Left a day shorter" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        gesture month [ key False " ", key True "ArrowRight", key False "Enter" ]
                            |> Maybe.map TimeGrid.changeWhen
                            |> Expect.equal (Just (TimeGrid.AllDay { from = tuesday, to = date 2026 12 17 }))
                    , \_ ->
                        gesture month [ key False " ", key True "ArrowLeft", key False "Enter" ]
                            |> Maybe.map TimeGrid.changeWhen
                            |> Expect.equal (Just (TimeGrid.AllDay { from = tuesday, to = tuesday }))
                    ]
                    ()
        , test "never shorter than a day" <|
            \_ ->
                gesture month [ key False " ", key True "ArrowLeft", key True "ArrowLeft", key False "Enter" ]
                    |> Maybe.map TimeGrid.changeWhen
                    |> Expect.equal (Just (TimeGrid.AllDay { from = tuesday, to = tuesday }))
        , test "Escape puts it back: no Change" <|
            \_ ->
                gesture month [ key False " ", key False "ArrowRight", key False "Escape" ]
                    |> Expect.equal Nothing
        , test "a drop where it was is no Change" <|
            \_ ->
                gesture month [ key False " ", key False "Enter" ]
                    |> Expect.equal Nothing
        , test "a move out of the shown weeks shows the next month" <|
            \_ ->
                let
                    after =
                        steps month [ key False " ", key False "ArrowDown", key False "ArrowDown", key False "ArrowDown" ]
                in
                (TimeGrid.visibleRange after).from
                    |> Expect.equal (date 2026 12 28)
        , test "and dropped there, it is one Change to that date" <|
            \_ ->
                gesture month [ key False " ", key False "ArrowDown", key False "ArrowDown", key False "ArrowDown", key False "Enter" ]
                    |> Maybe.map TimeGrid.changeWhen
                    |> Expect.equal (Just (TimeGrid.AllDay { from = date 2027 1 5, to = date 2027 1 6 }))
        , test "a locked event is not picked up (Space opens it)" <|
            \_ ->
                eventButton "a2" (render month)
                    |> Event.simulate (key False " ")
                    |> Event.toResult
                    |> Expect.err
        , test "a timed event is not picked up" <|
            \_ ->
                eventButton "t1" (render month)
                    |> Event.simulate (key False " ")
                    |> Event.toResult
                    |> Expect.err
        , test "nothing is picked up in a readOnly grid" <|
            \_ ->
                eventButton "a1" (renderWith [ TimeGrid.readOnly True ] month)
                    |> Event.simulate (key False " ")
                    |> Event.toResult
                    |> Expect.err
        , test "the held bar is marked and drawn over its new days" <|
            \_ ->
                render (steps month [ key False " ", key False "ArrowRight" ])
                    |> eventButton "a1"
                    |> Query.has [ S.class "klar-time-grid__event--grabbed", S.attribute (attr "style" "grid-column:3 / span 2;grid-row:1") ]
        , test "the pick-up is said with the month's keys" <|
            \_ ->
                render (steps month [ key False " " ])
                    |> Query.findAll [ S.attribute (attr "role" "status") ]
                    |> Query.first
                    |> Query.has [ S.containing [ S.text "Arrow keys move it by a day or a week" ] ]
        , test "the help line names the move, unless readOnly" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        render month
                            |> Query.find [ S.class "klar-time-grid__help" ]
                            |> Query.has [ S.containing [ S.text "Space picks up an all-day event" ] ]
                    , \_ ->
                        renderWith [ TimeGrid.readOnly True ] month
                            |> Query.find [ S.class "klar-time-grid__help" ]
                            |> Query.hasNot [ S.containing [ S.text "Space picks up" ] ]
                    ]
                    ()
        , test "and only when an event of the month can be moved" <|
            \_ ->
                TimeGrid.view GridMsg
                    [ TimeGrid.settings settings
                    , TimeGrid.remote Ids.string { from = date 2026 10 1, to = date 2027 3 1 } (Remote.Loaded (List.drop 1 events))
                    ]
                    month
                    |> Query.fromHtml
                    |> Query.find [ S.class "klar-time-grid__help" ]
                    |> Query.hasNot [ S.containing [ S.text "Space picks up" ] ]
        , test "Escape after a move to another week is no Change either" <|
            \_ ->
                gesture month [ key False " ", key False "ArrowDown", key False "Escape" ]
                    |> Expect.equal Nothing
        ]


pureTests : Test
pureTests =
    describe "Month moves"
        [ test "moveBy keeps the length" <|
            \_ ->
                Month.moveBy 7 { start = 0, end = 2880 }
                    |> Expect.equal { start = 10080, end = 12960 }
        , test "resizeBy keeps at least a day" <|
            \_ ->
                Month.resizeBy -1 { start = 0, end = 1440 }
                    |> Expect.equal Nothing
        , test "lastDay of a to before the from is the from" <|
            \_ ->
                Month.lastDay { from = tuesday, to = date 2026 12 1 }
                    |> Expect.equal tuesday
        , test "a held item takes the first lane of its week, before the others" <|
            \_ ->
                let
                    items =
                        List.map (\k -> { key = k, from = date 2026 12 14, to = date 2026 12 20, bar = True, minute = 0 }) [ "x", "y", "z" ]
                            ++ [ { key = "held", from = tuesday, to = tuesday, bar = True, minute = 0 } ]

                    laid =
                        Month.layoutHolding (Just "held") 3 { from = date 2026 12 14, to = date 2026 12 20 } items
                in
                laid.pieces
                    |> List.filter (\p -> p.key == "held")
                    |> List.map .lane
                    |> Expect.equal [ 0 ]
        ]



-- FIXTURES


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


tuesday : Date
tuesday =
    date 2026 12 15


settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc


week : TimeGrid.State
week =
    TimeGrid.init "g" |> TimeGrid.showDate tuesday |> TimeGrid.setSpan (TimeGrid.week Time.Mon)


month : TimeGrid.State
month =
    TimeGrid.init "g" |> TimeGrid.showDate tuesday |> TimeGrid.setSpan (TimeGrid.month Time.Mon)


events : List (TimeGrid.Event String)
events =
    [ TimeGrid.event "a1" { title = "Audit", when = TimeGrid.AllDay { from = tuesday, to = date 2026 12 16 } } [ TimeGrid.resource roomIds Oak ]
    , TimeGrid.event "a2" { title = "Holiday", when = TimeGrid.AllDay { from = date 2026 12 24, to = date 2026 12 24 } } [ TimeGrid.locked ]
    , TimeGrid.event "t1" { title = "Review", when = TimeGrid.Timed { start = utc (date 2026 12 9) 10 0, end = utc (date 2026 12 9) 11 0 } } []
    ]


render : TimeGrid.State -> Query.Single Msg
render =
    renderWith []


renderWith : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
renderWith extra current =
    TimeGrid.view GridMsg
        ([ TimeGrid.settings settings
         , TimeGrid.remote Ids.string { from = date 2026 10 1, to = date 2027 3 1 } (Remote.Loaded events)
         ]
            ++ extra
        )
        current
        |> Query.fromHtml


eventButton : String -> Query.Single Msg -> Query.Single Msg
eventButton k =
    Query.find [ S.id ("g-event-" ++ k) ]


{-| Presses the keys on the event a1, as drawn after each step.
-}
steps : TimeGrid.State -> List ( String, Encode.Value ) -> TimeGrid.State
steps start keys =
    List.foldl
        (\k current ->
            case Event.simulate k (eventButton "a1" (render current)) |> Event.toResult of
                Ok (GridMsg m) ->
                    TimeGrid.update m current |> Tuple.first

                _ ->
                    current
        )
        start
        keys


{-| The Change of the last step.
-}
gesture : TimeGrid.State -> List ( String, Encode.Value ) -> Maybe (TimeGrid.Change String)
gesture start keys =
    case List.reverse keys of
        last :: before ->
            let
                current =
                    steps start (List.reverse before)
            in
            case Event.simulate last (eventButton "a1" (render current)) |> Event.toResult of
                Ok (GridMsg m) ->
                    TimeGrid.change Ids.string current (TimeGrid.update m current |> Tuple.first)

                _ ->
                    Nothing

        [] ->
            Nothing


key : Bool -> String -> ( String, Encode.Value )
key shift name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool shift )
            , ( "altKey", Encode.bool False )
            ]
        )


attr : String -> String -> Html.Attribute Never
attr =
    Attr.attribute
