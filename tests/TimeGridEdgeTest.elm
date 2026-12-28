module TimeGridEdgeTest exposing (suite)

{-| A move held past the first or last day shown.

A keyboard grab that goes Left or Right past the shown columns carries the event into
the period after or before: the grid shows it (as PageDown and PageUp do), keeps the
grab, draws the held event from the grab while that period's events load, and says the
period and where the event would go. Escape takes it home again. A mouse held past the
edge shows the next period after `Drag.edgeHoldMs`; a finger or a pen stays on the
edge and says so (spoken, and drawn beside the event, `klar-time-grid__edge-hint`).
In a right-to-left page, Left and Right follow the screen.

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
import Klar.TimeGrid.Grab as Grab
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type Msg
    = GridMsg TimeGrid.Msg


suite : Test
suite =
    describe "Klar.TimeGrid moves past the edge of the shown days"
        [ keyboardTests
        , settleTests
        , busyTests
        , carryTests
        , directionTests
        , pointerTests
        , holdTests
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


tuesday : Date
tuesday =
    date 2026 12 15


friday : Date
friday =
    date 2026 12 18


nextMonday : Date
nextMonday =
    date 2026 12 21


nextFriday : Date
nextFriday =
    date 2026 12 25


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


{-| The events fetched for the work week of 14 December: in another period they are
for a range that does not cover it, so they are loading there.
-}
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


stopCell : Selector
stopCell =
    S.all [ attr "role" "gridcell", S.attribute (Attr.tabindex 0) ]


{-| A keydown on an element whose nearest `dir` is the given one (`""`: none given).
-}
keydownIn : String -> String -> ( String, Encode.Value )
keydownIn dir name =
    Event.custom "keydown"
        (Encode.object
            ([ ( "key", Encode.string name )
             , ( "ctrlKey", Encode.bool False )
             , ( "metaKey", Encode.bool False )
             , ( "shiftKey", Encode.bool False )
             , ( "altKey", Encode.bool False )
             ]
                ++ (if dir == "" then
                        []

                    else
                        [ ( "currentTarget", Encode.object [ ( "dir", Encode.string dir ) ] ) ]
                   )
            )
        )


pressOn : Selector -> String -> List (TimeGrid.Attribute String Msg) -> String -> TimeGrid.State -> Result String TimeGrid.State
pressOn selector dir attributes name current =
    render attributes current
        |> Query.find [ selector ]
        |> Event.simulate (keydownIn dir name)
        |> Event.toResult
        |> Result.map
            (\(GridMsg m) -> TimeGrid.update m current |> Tuple.first)


press : List (TimeGrid.Attribute String Msg) -> String -> TimeGrid.State -> Result String TimeGrid.State
press =
    pressOn stopEvent ""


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


{-| The change the last of the keys finishes, after the others.
-}
changeAfter : List (TimeGrid.Attribute String Msg) -> List String -> String -> Result String (Maybe TimeGrid.When)
changeAfter attributes names last =
    presses attributes names state
        |> Result.andThen
            (\held ->
                press attributes last held
                    |> Result.map (\dropped -> TimeGrid.change ids held dropped |> Maybe.map TimeGrid.changeWhen)
            )


heldAt : TimeGrid.State -> Maybe { key : String, start : Int, end : Int }
heldAt current =
    model current |> .grab |> Maybe.map (\g -> { key = g.key, start = g.to.start, end = g.to.end })


wall : Date -> Int -> Int -> Int
wall day hour minute =
    Date.toEpochDay day * 1440 + hour * 60 + minute


lastDayHold : String
lastDayHold =
    "Last day shown: hold here to show the next period, or drop it here."


lastDay : String
lastDay =
    "Last day shown: drop it here, then show the next period to move it further."



-- KEYBOARD


keyboardTests : Test
keyboardTests =
    describe "the keyboard goes on into the next period"
        [ test "Right past the last day shows the next period" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next -> TimeGrid.visibleRange next |> Expect.equal { from = nextMonday, to = nextFriday }
        , test "and holds the event on its first day, at the same time" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next -> heldAt next |> Expect.equal (Just { key = "f", start = wall nextMonday 10 0, end = wall nextMonday 11 0 })
        , test "the grid draws the held event there while that period's events load, as the Tab stop" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next ->
                        render onFriday next
                            |> Query.find [ S.all [ S.class "klar-time-grid__column", attr "data-column" "0" ] ]
                            |> Query.findAll [ S.all [ S.class "klar-time-grid__event--grabbed", attr "data-key" "f", S.attribute (Attr.tabindex 0) ] ]
                            |> Query.count (Expect.equal 1)
        , test "and says the period and where the event would go" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next ->
                        spoken onFriday next
                            |> Expect.all
                                [ Query.has [ S.text "Showing Monday 21 December to Friday 25 December." ]
                                , Query.has [ S.text "moved from Friday 18 December, 10:00. Enter to drop, Escape to put it back." ]
                                ]
        , test "no note of an edge is drawn" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next ->
                        render onFriday next
                            |> Query.findAll [ S.class "klar-time-grid__edge-hint" ]
                            |> Query.count (Expect.equal 0)
        , test "a drop there is one change, at that time" <|
            \_ ->
                changeAfter onFriday [ " ", "ArrowUp", "ArrowRight" ] "Enter"
                    |> Expect.equal (Ok (Just (TimeGrid.Timed { start = utc nextMonday 9 30, end = utc nextMonday 10 30 })))
        , test "Right again goes on in the new period" <|
            \_ ->
                after onFriday [ " ", "ArrowRight", "ArrowRight" ] <|
                    \next -> heldAt next |> Maybe.map .start |> Expect.equal (Just (wall (date 2026 12 22) 10 0))
        , test "Left goes back to the last day of the period it came from, where it was" <|
            \_ ->
                after onFriday [ " ", "ArrowRight", "ArrowLeft" ] <|
                    \next ->
                        Expect.all
                            [ \n -> TimeGrid.visibleRange n |> Expect.equal (TimeGrid.visibleRange state)
                            , \n -> heldAt n |> Expect.equal (Just { key = "f", start = wall friday 10 0, end = wall friday 11 0 })
                            ]
                            next
        , test "dropped where it was, it changes nothing" <|
            \_ ->
                changeAfter onFriday [ " ", "ArrowRight", "ArrowLeft" ] "Enter"
                    |> Expect.equal (Ok Nothing)
        , test "Escape puts it back and shows the period it was picked up in" <|
            \_ ->
                after onFriday [ " ", "ArrowRight", "ArrowRight", "Escape" ] <|
                    \next ->
                        Expect.all
                            [ \n -> TimeGrid.visibleRange n |> Expect.equal (TimeGrid.visibleRange state)
                            , \n -> model n |> .grab |> Expect.equal Nothing
                            , \n -> TimeGrid.change ids state n |> Expect.equal Nothing
                            ]
                            next
        , test "Left past the first day shows the period before, on its last day" <|
            \_ ->
                after onMonday [ " ", "ArrowLeft" ] <|
                    \next ->
                        Expect.all
                            [ \n -> TimeGrid.visibleRange n |> Expect.equal { from = date 2026 12 7, to = date 2026 12 11 }
                            , \n -> heldAt n |> Maybe.map .start |> Expect.equal (Just (wall (date 2026 12 11) 10 0))
                            ]
                            next
        , test "an all-day bar goes on to the first day of the next period" <|
            \_ ->
                changeAfter (grid [ TimeGrid.event "a" { title = "Fair", when = TimeGrid.AllDay { from = friday, to = friday } } [] ])
                    [ " ", "ArrowRight" ]
                    "Enter"
                    |> Expect.equal (Ok (Just (TimeGrid.AllDay { from = nextMonday, to = nextMonday })))
        , test "an all-day bar that begins before the period stays on Right and Left" <|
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
                        after attributes [ " ", "ArrowLeft" ] <|
                            \next -> TimeGrid.visibleRange next |> Expect.equal (TimeGrid.visibleRange state)
                    ]
                    ()
        , test "in Norwegian" <|
            \_ ->
                let
                    attributes =
                        onFriday ++ [ TimeGrid.settings (Settings.withLocale Locale.nb settings) ]
                in
                after attributes [ " ", "ArrowRight" ] <|
                    \next ->
                        spoken attributes next
                            |> Query.has [ S.text "Enter for å slippe, Escape for å legge den tilbake." ]
        ]


{-| A carry may draw the held event as a new element, whose old one loses the focus:
that blur is not the person leaving, until the grid has focused the event again.
-}
settleTests : Test
settleTests =
    let
        update m current =
            TimeGrid.update (Core.GrabMsg m) current |> Tuple.first
    in
    describe "the focus after a carry"
        [ test "the blur of the element a carry takes away does not put the event back" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next -> update Core.GrabLeave next |> heldAt |> Maybe.map .key |> Expect.equal (Just "f")
        , test "once the grid has focused it again, leaving puts it back and keeps the period" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next ->
                        next
                            |> update (Core.GrabSettled True)
                            |> update Core.GrabLeave
                            |> Expect.all
                                [ model >> .grab >> Expect.equal Nothing
                                , TimeGrid.visibleRange >> Expect.equal { from = nextMonday, to = nextFriday }
                                ]
        , test "the event's own focus settles it too" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next ->
                        next
                            |> update (Core.EventFocus "f")
                            |> update Core.GrabLeave
                            |> model
                            |> .grab
                            |> Expect.equal Nothing
        , test "a focus that failed puts the event back and shows the period it came from" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next ->
                        next
                            |> update (Core.GrabSettled False)
                            |> Expect.all
                                [ model >> .grab >> Expect.equal Nothing
                                , TimeGrid.visibleRange >> Expect.equal (TimeGrid.visibleRange state)
                                ]
        , test "two carries in a row, then Escape: back to the first period, the focus sent to the event" <|
            \_ ->
                case presses onFriday [ " ", "ArrowRight", "ArrowRight", "ArrowRight", "ArrowRight", "ArrowRight", "ArrowRight" ] state of
                    Ok far ->
                        Expect.all
                            [ \s -> TimeGrid.visibleRange s |> Expect.equal { from = date 2026 12 28, to = date 2027 1 1 }
                            , \s ->
                                case press onFriday "Escape" s of
                                    Ok back ->
                                        Expect.all
                                            [ \b -> TimeGrid.visibleRange b |> Expect.equal (TimeGrid.visibleRange state)
                                            , \b -> model b |> .event |> Expect.equal (Just "f")
                                            ]
                                            back

                                    Err problem ->
                                        Expect.fail problem
                            ]
                            far

                    Err problem ->
                        Expect.fail problem
        ]


{-| The held event is always drawn: never behind "+n" or in the collapsed all-day lanes.
-}
busyTests : Test
busyTests =
    let
        -- the events of both weeks, with four at 10:00 on the next Monday and four
        -- all-day bars on it: more than the columns and lanes the grid shows
        busy extra =
            [ TimeGrid.settings settings
            , TimeGrid.remote ids
                { from = monday, to = nextFriday }
                (Remote.Loaded
                    (extra
                        ++ List.map (\n -> TimeGrid.event ("b" ++ String.fromInt n) { title = "Busy", when = TimeGrid.Timed { start = utc nextMonday 10 0, end = utc nextMonday 11 0 } } []) (List.range 1 4)
                        ++ List.map (\n -> TimeGrid.event ("d" ++ String.fromInt n) { title = "Fair", when = TimeGrid.AllDay { from = nextMonday, to = nextMonday } } []) (List.range 1 4)
                    )
                )
            , TimeGrid.hours { from = 8, to = 12 }
            , TimeGrid.slotMinutes 30
            ]

        heldDrawn key current attributes =
            render attributes current
                |> Query.findAll [ S.all [ S.class "klar-time-grid__event--grabbed", attr "data-key" key, S.attribute (Attr.tabindex 0) ] ]
                |> Query.count (Expect.equal 1)

        delivery =
            timed "f" "Delivery" friday []

        fair =
            -- a key after the bars of that day, so it would take the last lane
            TimeGrid.event "z" { title = "Fair", when = TimeGrid.AllDay { from = friday, to = friday } } []
    in
    describe "a carry into a busy day"
        [ test "a timed event carried into a full cluster is drawn and keeps the stop" <|
            \_ ->
                case presses (busy [ delivery ]) [ " ", "ArrowRight" ] state of
                    Ok next ->
                        heldDrawn "f" next (busy [ delivery ])

                    Err problem ->
                        Expect.fail problem
        , test "and when that period's events come after the carry" <|
            \_ ->
                after onFriday [ " ", "ArrowRight" ] <|
                    \next -> heldDrawn "f" next (busy [ delivery ])
        , test "an all-day bar carried below the lanes shown is drawn and keeps the stop" <|
            \_ ->
                case presses (busy [ fair ]) [ " ", "ArrowRight" ] state of
                    Ok next ->
                        heldDrawn "z" next (busy [ fair ])

                    Err problem ->
                        Expect.fail problem
        , test "dropped there, the change has the time and the resource of the next period" <|
            \_ ->
                let
                    rooms =
                        [ TimeGrid.settings settings
                        , TimeGrid.remote ids (TimeGrid.visibleRange state) (Remote.Loaded [ timed "f" "Delivery" friday [ TimeGrid.resource ids "r2" ] ])
                        , TimeGrid.resources ids [ { id = "r1", label = "Room 1" }, { id = "r2", label = "Room 2" } ]
                        , TimeGrid.hours { from = 8, to = 12 }
                        , TimeGrid.slotMinutes 30
                        ]
                in
                case presses rooms [ " ", "ArrowRight" ] state of
                    Ok held ->
                        case press rooms "Enter" held of
                            Ok dropped ->
                                TimeGrid.change ids held dropped
                                    |> Maybe.map (\c -> ( TimeGrid.changeWhen c, TimeGrid.changeResource ids c ))
                                    |> Expect.equal (Just ( TimeGrid.Timed { start = utc nextMonday 10 0, end = utc nextMonday 11 0 }, Just "r1" ))

                            Err problem ->
                                Expect.fail problem

                    Err problem ->
                        Expect.fail problem
        ]


{-| `Grab.carry` with resources: the first or last column of the new period.
-}
carryTests : Test
carryTests =
    let
        geometry =
            { columns =
                [ { date = monday, resource = Just "a" }
                , { date = monday, resource = Just "b" }
                , { date = tuesday, resource = Just "a" }
                , { date = tuesday, resource = Just "b" }
                ]
            , slot = 30
            , hours = { from = 480, to = 720 }
            , zone = Time.utc
            }

        place =
            { resource = Just "b", start = wall tuesday 10 0, end = wall tuesday 11 30 }

        dates =
            [ date 2026 12 16, date 2026 12 17 ]
    in
    describe "the place in the next period"
        [ test "later: the first resource of its first day, at the same time" <|
            \_ ->
                Grab.carry geometry dates False True place
                    |> Expect.equal (Just { resource = Just "a", start = wall (date 2026 12 16) 10 0, end = wall (date 2026 12 16) 11 30 })
        , test "earlier: the last resource of its last day" <|
            \_ ->
                Grab.carry geometry dates False False { place | resource = Just "a", start = wall monday 10 0, end = wall monday 11 30 }
                    |> Expect.equal (Just { resource = Just "b", start = wall (date 2026 12 17) 10 0, end = wall (date 2026 12 17) 11 30 })
        , test "an all-day bar keeps its resource and its days" <|
            \_ ->
                Grab.carry geometry dates True True { resource = Just "b", start = wall tuesday 0 0, end = wall (date 2026 12 17) 0 0 }
                    |> Expect.equal (Just { resource = Just "b", start = wall (date 2026 12 16) 0 0, end = wall (date 2026 12 18) 0 0 })
        , test "no dates, no place" <|
            \_ -> Grab.carry geometry [] False True place |> Expect.equal Nothing
        ]



-- DIRECTION


directionTests : Test
directionTests =
    let
        grabbed attributes =
            presses attributes [ " " ] state

        sideways dir key attributes =
            grabbed attributes |> Result.andThen (pressOn stopEvent dir attributes key)
    in
    describe "Left and Right follow the screen in a right-to-left page"
        [ test "right to left: Left moves a held event to the next day, which is on its left" <|
            \_ ->
                sideways "rtl" "ArrowLeft" onMonday
                    |> Result.map heldAt
                    |> Expect.equal (Ok (Just { key = "m", start = wall tuesday 10 0, end = wall tuesday 11 0 }))
        , test "right to left: Right on the first day goes on into the period before" <|
            \_ ->
                sideways "rtl" "ArrowRight" onMonday
                    |> Result.map TimeGrid.visibleRange
                    |> Expect.equal (Ok { from = date 2026 12 7, to = date 2026 12 11 })
        , test "left to right, and with no direction given, Right is the next day" <|
            \_ ->
                Expect.all
                    [ \_ -> sideways "ltr" "ArrowRight" onMonday |> Result.map (heldAt >> Maybe.map .start) |> Expect.equal (Ok (Just (wall tuesday 10 0)))
                    , \_ -> sideways "" "ArrowRight" onMonday |> Result.map (heldAt >> Maybe.map .start) |> Expect.equal (Ok (Just (wall tuesday 10 0)))
                    ]
                    ()
        , test "right to left: the slots' Left is the left to right Right" <|
            \_ ->
                Expect.equal
                    (pressOn stopCell "rtl" onMonday "ArrowLeft" state |> Result.map (model >> .cell))
                    (pressOn stopCell "ltr" onMonday "ArrowRight" state |> Result.map (model >> .cell))
        , test "right to left: the events' Right is the left to right Left" <|
            \_ ->
                let
                    two =
                        grid [ timed "m" "Delivery" monday [], timed "t" "Pick-up" tuesday [] ]

                    from current =
                        press two "ArrowRight" current
                in
                Expect.equal
                    (from state |> Result.andThen (pressOn stopEvent "rtl" two "ArrowRight") |> Result.map (model >> .event))
                    (from state |> Result.andThen (pressOn stopEvent "ltr" two "ArrowLeft") |> Result.map (model >> .event))
        ]



-- POINTER


sample : Float -> Float -> Drag.Sample
sample x y =
    { client = { x = x, y = y }, scroll = { x = 0, y = 0 }, buttons = 1 }


{-| The Friday delivery pressed 40 px into the last column (100 px wide), with a mouse.
-}
moveFriday : Drag.Press
moveFriday =
    { gesture = Drag.Moving "f"
    , pointer = "mouse"
    , at = sample 0 0
    , column = 4
    , rtl = False
    , period = 0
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


{-| A pen's press, lifted by its long press.
-}
penDrag : TimeGrid.State
penDrag =
    let
        pressed =
            state |> step (Core.DragPress { moveFriday | pointer = "pen" })
    in
    pressed |> step (Core.DragLongPress (model pressed).dragTimer)


pointerTests : Test
pointerTests =
    describe "the pointer at the edge"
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
        , test "a mouse drag past the last column stays on it and says to hold there" <|
            \_ ->
                let
                    dragged =
                        state |> step (Core.DragPress moveFriday) |> step (Core.DragMove (sample 200 0))
                in
                Expect.all
                    [ \s -> spoken onFriday s |> Query.has [ S.text lastDayHold ]
                    , \s ->
                        render onFriday s
                            |> Query.find [ S.all [ S.class "klar-time-grid__column", attr "data-column" "4" ] ]
                            |> Expect.all
                                [ Query.findAll [ S.class "klar-time-grid__edge-hint" ] >> Query.count (Expect.equal 1)
                                , Query.findAll [ S.class "klar-time-grid__preview" ] >> Query.count (Expect.equal 1)
                                , Query.find [ S.class "klar-time-grid__edge-hint" ] >> Query.has [ S.text lastDayHold, attr "aria-hidden" "true" ]
                                ]
                    ]
                    dragged
        , test "a pen past the last column stays on it and says to drop it there" <|
            \_ ->
                penDrag
                    |> step (Core.DragMove (sample 200 0))
                    |> Expect.all
                        [ spoken onFriday >> Query.has [ S.text lastDay ]
                        , model >> .edgeHold >> Expect.equal False
                        ]
        , test "in Norwegian" <|
            \_ ->
                let
                    attributes =
                        onFriday ++ [ TimeGrid.settings (Settings.withLocale Locale.nb settings) ]
                in
                state
                    |> step (Core.DragPress moveFriday)
                    |> step (Core.DragMove (sample 200 0))
                    |> spoken attributes
                    |> Query.has [ S.text "Siste viste dag: hold her for å vise neste periode, eller slipp den her." ]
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
                        [ spoken onFriday >> Query.hasNot [ S.text lastDayHold ]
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


{-| The mouse held past the edge: the timer (`DragEdgeHold` with the counter it was
started with) shows the next period, with the event under the pointer in it.
-}
holdTests : Test
holdTests =
    let
        heldPast =
            state |> step (Core.DragPress moveFriday) |> step (Core.DragMove (sample 200 0))

        flipped =
            heldPast |> step (Core.DragEdgeHold (model heldPast).dragTimer)
    in
    describe "a mouse held past the edge"
        [ test "starts the timer" <|
            \_ -> model heldPast |> .edgeHold |> Expect.equal True
        , test "a finger or a pen does not" <|
            \_ -> penDrag |> step (Core.DragMove (sample 200 0)) |> model |> .edgeHold |> Expect.equal False
        , test "a resize does not" <|
            \_ ->
                state
                    |> step (Core.DragPress { moveFriday | gesture = Drag.Resizing "f" })
                    |> step (Core.DragMove (sample 200 0))
                    |> model
                    |> .edgeHold
                    |> Expect.equal False
        , test "the timer shows the next period" <|
            \_ -> TimeGrid.visibleRange flipped |> Expect.equal { from = nextMonday, to = nextFriday }
        , test "and says the period it shows" <|
            \_ ->
                spoken onFriday flipped
                    |> Query.has [ S.text ("Showing Monday 21 December to Friday 25 December. " ++ lastDayHold) ]
        , test "the next step waits for the mouse to move again past the edge" <|
            \_ ->
                let
                    moved =
                        flipped |> step (Core.DragMove (sample 210 0))
                in
                Expect.all
                    [ \_ -> model flipped |> .edgeHold |> Expect.equal False
                    , \_ ->
                        flipped
                            |> step (Core.DragEdgeHold (model flipped).dragTimer)
                            |> TimeGrid.visibleRange
                            |> Expect.equal { from = nextMonday, to = nextFriday }
                    , \_ -> model moved |> .edgeHold |> Expect.equal True
                    , \_ ->
                        moved
                            |> step (Core.DragEdgeHold (model moved).dragTimer)
                            |> TimeGrid.visibleRange
                            |> Expect.equal { from = date 2026 12 28, to = date 2027 1 1 }
                    ]
                    ()
        , test "a scroll alone does not start it again" <|
            \_ -> flipped |> step (Core.DragScroll { x = 0, y = 5 }) |> model |> .edgeHold |> Expect.equal False
        , test "a mouse let go out of sight after two steps shows the period the drag began in" <|
            \_ ->
                let
                    moved =
                        flipped |> step (Core.DragMove (sample 210 0))
                in
                moved
                    |> step (Core.DragEdgeHold (model moved).dragTimer)
                    |> step (Core.DragMove { client = { x = 210, y = 0 }, scroll = { x = 0, y = 0 }, buttons = 0 })
                    |> TimeGrid.visibleRange
                    |> Expect.equal (TimeGrid.visibleRange state)
        , test "a timer after the release changes nothing" <|
            \_ ->
                let
                    released =
                        heldPast |> step (Core.DragRelease (sample 200 0))
                in
                released
                    |> step (Core.DragEdgeHold (model heldPast).dragTimer)
                    |> Expect.all
                        [ TimeGrid.visibleRange >> Expect.equal (TimeGrid.visibleRange state)
                        , \s -> TimeGrid.change ids released s |> Expect.equal Nothing
                        ]
        , test "the release drops under the pointer in the period shown" <|
            \_ ->
                TimeGrid.change ids flipped (step (Core.DragRelease (sample 200 0)) flipped)
                    |> Maybe.map TimeGrid.changeWhen
                    |> Expect.equal (Just (TimeGrid.Timed { start = utc nextFriday 10 0, end = utc nextFriday 11 0 }))
        , test "back inside, it lands on the column under the pointer" <|
            \_ ->
                let
                    inside =
                        flipped |> step (Core.DragMove (sample -100 0))
                in
                TimeGrid.change ids inside (step (Core.DragRelease (sample -100 0)) inside)
                    |> Maybe.map TimeGrid.changeWhen
                    |> Expect.equal (Just (TimeGrid.Timed { start = utc (date 2026 12 24) 10 0, end = utc (date 2026 12 24) 11 0 }))
        , test "back inside before the timer, the timer does nothing" <|
            \_ ->
                heldPast
                    |> step (Core.DragMove (sample -100 0))
                    |> step (Core.DragEdgeHold (model heldPast).dragTimer)
                    |> TimeGrid.visibleRange
                    |> Expect.equal (TimeGrid.visibleRange state)
        , test "an old timer does nothing" <|
            \_ ->
                heldPast
                    |> step (Core.DragEdgeHold ((model heldPast).dragTimer - 1))
                    |> TimeGrid.visibleRange
                    |> Expect.equal (TimeGrid.visibleRange state)
        , test "a cancel shows the period the drag began in again" <|
            \_ ->
                flipped
                    |> step Core.DragCancel
                    |> Expect.all
                        [ TimeGrid.visibleRange >> Expect.equal (TimeGrid.visibleRange state)
                        , \s -> TimeGrid.change ids flipped s |> Expect.equal Nothing
                        ]
        , test "the period before, held before the first column" <|
            \_ ->
                let
                    left =
                        state
                            |> step (Core.DragPress { moveFriday | column = 0, place = Just { resource = Nothing, start = wall monday 10 0, end = wall monday 11 0 } })
                            |> step (Core.DragMove (sample -200 0))
                in
                left
                    |> step (Core.DragEdgeHold (model left).dragTimer)
                    |> TimeGrid.visibleRange
                    |> Expect.equal { from = date 2026 12 7, to = date 2026 12 11 }
        ]
