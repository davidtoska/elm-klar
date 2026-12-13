module TimeGridEdgeTest exposing (suite)

{-| A move held at the first or last day shown. The grid never shows a period of
its own, so a keyboard grab that goes Left or Right past the shown columns, or a
pointer move past them, stays on the edge and says so: spoken in the live region and
drawn beside the event (`klar-time-grid__edge-hint`), in English and Norwegian. The
drop there is an ordinary `Change`; the next period is the application's.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Core as Core
import Klar.TimeGrid.Drag as Drag
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type Msg
    = GridMsg TimeGrid.Msg


suite : Test
suite =
    describe "Klar.TimeGrid moves held at the edge of the shown days"
        [ keyboardTests
        , pointerTests
        ]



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


friday : Date
friday =
    date 2026 12 18


ids : Ids String
ids =
    Ids.string


settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc


{-| The work week of 14 December.
-}
state : TimeGrid.State
state =
    TimeGrid.init "bookings" |> TimeGrid.showDate (date 2026 12 15)


timed : String -> String -> Date -> List TimeGrid.EventAttribute -> TimeGrid.Event String
timed id title day =
    TimeGrid.event id { title = title, when = TimeGrid.Timed { start = utc day 10 0, end = utc day 11 0 } }


grid : List (TimeGrid.Event String) -> List (TimeGrid.Attribute String Msg)
grid list =
    [ TimeGrid.settings settings
    , TimeGrid.remote ids (TimeGrid.visibleRange state) (Remote.Loaded list)
    , TimeGrid.hours { from = 8, to = 12 }
    , TimeGrid.slotMinutes 30
    ]


onFriday : List (TimeGrid.Attribute String Msg)
onFriday =
    grid [ timed "f" "Delivery" friday [] ]


onMonday : List (TimeGrid.Attribute String Msg)
onMonday =
    grid [ timed "m" "Delivery" monday [] ]


render : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
render attributes current =
    TimeGrid.view GridMsg attributes current |> Query.fromHtml


attr : String -> String -> Selector
attr name value =
    S.attribute (Attr.attribute name value)


stopEvent : Selector
stopEvent =
    S.all [ S.class "klar-time-grid__event", S.attribute (Attr.tabindex 0) ]


keydown : String -> ( String, Encode.Value )
keydown name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


press : List (TimeGrid.Attribute String Msg) -> String -> TimeGrid.State -> Result String TimeGrid.State
press attributes name current =
    render attributes current
        |> Query.find [ stopEvent ]
        |> Event.simulate (keydown name)
        |> Event.toResult
        |> Result.map
            (\(GridMsg m) -> TimeGrid.update m current |> Tuple.first)


presses : List (TimeGrid.Attribute String Msg) -> List String -> TimeGrid.State -> Result String TimeGrid.State
presses attributes names current =
    List.foldl (\name result -> Result.andThen (press attributes name) result) (Ok current) names


model : TimeGrid.State -> Core.Model
model (Core.State m) =
    m


spoken : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
spoken attributes current =
    render attributes current
        |> Query.children [ attr "role" "status" ]
        |> Query.first


after : List (TimeGrid.Attribute String Msg) -> List String -> (TimeGrid.State -> Expect.Expectation) -> Expect.Expectation
after attributes names expect =
    case presses attributes names state of
        Ok next ->
            expect next

        Err problem ->
            Expect.fail problem


lastDay : String
lastDay =
    "Last day shown: drop it here, then show the next period to move it further."


firstDay : String
firstDay =
    "First day shown: drop it here, then show the previous period to move it further."



-- KEYBOARD


keyboardTests : Test
keyboardTests =
    describe "the keyboard"
        [ test "Right past the last day keeps the event on it" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next ->
                        model next
                            |> .grab
                            |> Maybe.map (\g -> g.to == g.from)
                            |> Expect.equal (Just True)
        , test "and says so" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next -> spoken onFriday next |> Query.has [ S.text lastDay ]
        , test "and draws it beside the event, hidden from assistive technology" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next ->
                        render onFriday next
                            |> Query.find [ S.class "klar-time-grid__edge-hint" ]
                            |> Query.has
                                [ S.class "klar-time-grid__edge-hint--end"
                                , attr "aria-hidden" "true"
                                , S.text lastDay
                                ]
        , test "the note is in the column of the event: Friday's" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next ->
                        render onFriday next
                            |> Query.find [ S.all [ S.class "klar-time-grid__column", attr "data-column" "4" ] ]
                            |> Query.findAll [ S.class "klar-time-grid__edge-hint" ]
                            |> Query.count (Expect.equal 1)
        , test "Left past the first day says the previous period" <|
            \_ ->
                after onMonday [ " ", "ArrowLeft" ] <|
                    \next ->
                        Expect.all
                            [ \n -> spoken onMonday n |> Query.has [ S.text firstDay ]
                            , \n ->
                                render onMonday n
                                    |> Query.find [ S.class "klar-time-grid__edge-hint" ]
                                    |> Query.hasNot [ S.class "klar-time-grid__edge-hint--end" ]
                            ]
                            next
        , test "a step back inside the days takes the note away" <|
            \_ ->
                after onFriday [ " ", "ArrowRight", "ArrowLeft" ] <|
                    \next ->
                        render onFriday next
                            |> Query.findAll [ S.class "klar-time-grid__edge-hint" ]
                            |> Query.count (Expect.equal 0)
        , test "a drop on the edge after a move is an ordinary change" <|
            \_ ->
                case presses onFriday [ " ", "ArrowUp", "ArrowRight" ] state of
                    Ok held ->
                        case press onFriday "Enter" held of
                            Ok dropped ->
                                TimeGrid.change ids held dropped
                                    |> Maybe.map TimeGrid.changeWhen
                                    |> Expect.equal (Just (TimeGrid.Timed { start = utc friday 9 30, end = utc friday 10 30 }))

                            Err problem ->
                                Expect.fail problem

                    Err problem ->
                        Expect.fail problem
        , test "an all-day bar says it too" <|
            \_ ->
                let
                    attributes =
                        grid [ TimeGrid.event "a" { title = "Fair", when = TimeGrid.AllDay { from = friday, to = friday } } [] ]
                in
                after attributes [ " ", "ArrowRight" ] <|
                    \next -> spoken attributes next |> Query.has [ S.text lastDay ]
        , test "an all-day bar that begins two days before the period says nothing on Right" <|
            \_ ->
                let
                    attributes =
                        grid [ TimeGrid.event "a" { title = "Fair", when = TimeGrid.AllDay { from = Date.addDays -2 monday, to = date 2026 12 16 } } [] ]
                in
                Expect.all
                    [ \_ ->
                        after attributes [ " ", "ArrowRight" ] <|
                            \next -> model next |> .note |> Expect.equal Core.NoteGrabbed
                    , \_ ->
                        after attributes [ " ", "ArrowRight" ] <|
                            \next -> spoken attributes next |> Query.hasNot [ S.text lastDay ]
                    , \_ ->
                        after attributes [ " ", "ArrowLeft" ] <|
                            \next -> spoken attributes next |> Query.hasNot [ S.text firstDay ]
                    ]
                    ()
        , test "an all-day bar on the first day says the first day on Left" <|
            \_ ->
                let
                    attributes =
                        grid [ TimeGrid.event "a" { title = "Fair", when = TimeGrid.AllDay { from = monday, to = monday } } [] ]
                in
                after attributes [ " ", "ArrowLeft" ] <|
                    \next -> spoken attributes next |> Query.has [ S.text firstDay ]
        , test "in Norwegian" <|
            \_ ->
                let
                    attributes =
                        onFriday ++ [ TimeGrid.settings (Settings.withLocale Locale.nb settings) ]
                in
                after attributes [ " ", "ArrowRight" ] <|
                    \next ->
                        spoken attributes next
                            |> Query.has [ S.text "Siste viste dag: slipp den her, og vis så neste periode for å flytte den videre." ]
        ]



-- POINTER


wall : Date -> Int -> Int -> Int
wall day hour minute =
    Date.toEpochDay day * 1440 + hour * 60 + minute


sample : Float -> Float -> Drag.Sample
sample x y =
    { client = { x = x, y = y }, scroll = { x = 0, y = 0 }, buttons = 1 }


{-| The Friday delivery pressed 40 px into the last column (100 px wide).
-}
moveFriday : Drag.Press
moveFriday =
    { gesture = Drag.Moving "f"
    , pointer = "mouse"
    , at = sample 0 0
    , column = 4
    , rtl = False
    , inColumn = { x = 40, y = 90 }
    , columnWidth = 100
    , slotHeight = 20
    , place = Just { resource = Nothing, start = wall friday 10 0, end = wall friday 11 0 }
    , length = 3600000
    , columns = List.map (\d -> { date = Date.addDays d monday, resource = Nothing }) (List.range 0 4)
    , slot = 30
    , hours = { from = 480, to = 720 }
    , zone = Time.utc
    }


step : Core.DragMsg -> TimeGrid.State -> TimeGrid.State
step m current =
    TimeGrid.update (Core.DragMsg m) current |> Tuple.first


pointerTests : Test
pointerTests =
    describe "the pointer"
        [ test "beyond: past the last column, before the first, inside" <|
            \_ ->
                Expect.all
                    [ \_ -> Drag.beyond moveFriday (sample 70 0) |> Expect.equal (Just True)
                    , \_ -> Drag.beyond moveFriday (sample 50 0) |> Expect.equal Nothing
                    , \_ -> Drag.beyond moveFriday (sample -450 0) |> Expect.equal (Just False)
                    , \_ -> Drag.beyond { moveFriday | gesture = Drag.Resizing "f" } (sample 70 0) |> Expect.equal Nothing
                    , \_ -> Drag.beyond { moveFriday | gesture = Drag.Creating } (sample 70 0) |> Expect.equal Nothing
                    ]
                    ()
        , test "a drag past the last column stays on it and says so" <|
            \_ ->
                let
                    dragged =
                        state |> step (Core.DragPress moveFriday) |> step (Core.DragMove (sample 200 0))
                in
                Expect.all
                    [ \s -> spoken onFriday s |> Query.has [ S.text lastDay ]
                    , \s ->
                        render onFriday s
                            |> Query.find [ S.all [ S.class "klar-time-grid__column", attr "data-column" "4" ] ]
                            |> Expect.all
                                [ Query.findAll [ S.class "klar-time-grid__edge-hint" ] >> Query.count (Expect.equal 1)
                                , Query.findAll [ S.class "klar-time-grid__preview" ] >> Query.count (Expect.equal 1)
                                ]
                    ]
                    dragged
        , test "back inside, the note goes" <|
            \_ ->
                state
                    |> step (Core.DragPress moveFriday)
                    |> step (Core.DragMove (sample 200 0))
                    |> step (Core.DragMove (sample -100 0))
                    |> render onFriday
                    |> Query.findAll [ S.class "klar-time-grid__edge-hint" ]
                    |> Query.count (Expect.equal 0)
        , test "the release past the edge drops on the last day" <|
            \_ ->
                let
                    held =
                        state |> step (Core.DragPress moveFriday) |> step (Core.DragMove (sample 200 40))
                in
                TimeGrid.change ids held (step (Core.DragRelease (sample 200 40)) held)
                    |> Maybe.map TimeGrid.changeWhen
                    |> Expect.equal (Just (TimeGrid.Timed { start = utc friday 11 0, end = utc friday 12 0 }))
        , test "a release past the edge that moves nothing does not leave the note in the live region" <|
            \_ ->
                state
                    |> step (Core.DragPress moveFriday)
                    |> step (Core.DragMove (sample 200 0))
                    |> step (Core.DragRelease (sample 200 0))
                    |> Expect.all
                        [ spoken onFriday >> Query.hasNot [ S.text lastDay ]
                        , spoken onFriday >> Query.has [ S.text "Move cancelled." ]
                        , \s -> TimeGrid.change ids state s |> Expect.equal Nothing
                        ]
        , test "a pointer that goes back over the edge into the last column keeps the note, unchanged" <|
            \_ ->
                state
                    |> step (Core.DragPress moveFriday)
                    |> step (Core.DragMove (sample 200 0))
                    |> step (Core.DragMove (sample 30 0))
                    |> model
                    |> .note
                    |> Expect.equal (Core.NoteEdge True)
        , test "right to left: a move to the left goes to later columns" <|
            \_ ->
                let
                    -- Wednesday (column 2), pressed 40 px from the left of a 100 px column,
                    -- so 60 px from its start edge on the right
                    rtlPress =
                        { moveFriday | column = 2, rtl = True }
                in
                Expect.all
                    [ \_ -> Drag.columnAt rtlPress -70 |> Expect.equal 3
                    , \_ -> Drag.columnAt rtlPress 70 |> Expect.equal 1
                    , \_ -> Drag.columnAt rtlPress -30 |> Expect.equal 2
                    , \_ -> Drag.beyond { rtlPress | column = 4 } (sample -70 0) |> Expect.equal (Just True)
                    , \_ -> Drag.beyond { rtlPress | column = 0 } (sample 70 0) |> Expect.equal (Just False)
                    ]
                    ()
        , test "after the release no note is drawn" <|
            \_ ->
                state
                    |> step (Core.DragPress moveFriday)
                    |> step (Core.DragMove (sample 200 40))
                    |> step (Core.DragRelease (sample 200 40))
                    |> render onFriday
                    |> Query.findAll [ S.class "klar-time-grid__edge-hint" ]
                    |> Query.count (Expect.equal 0)
        ]
