module TimeGridDragTest exposing (suite)

{-| The time grid's pointer: when a press becomes a drag (4 px for a mouse, a long
press for a finger), where a create, move or resize lands (snapped to slots, kept in
the shown hours and columns, past the skipped hour of a spring morning), the release,
Escape and the other ways a drag is cancelled, the delegated press handler (what it
takes and what it leaves: read only, locked events), and the markup while a drag goes
on (the window layer, the preview, the dimmed event).
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Core as Core
import Klar.TimeGrid.Drag as Drag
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
    describe "Klar.TimeGrid pointer"
        [ machineTests
        , landingTests
        , clockTests
        , handlerTests
        , markupTests
        ]



-- FIXTURES


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


{-| Central European time in 2026 (see TimeGridCoreTest).
-}
oslo : Time.Zone
oslo =
    let
        minutesAt day hourUtc =
            Date.toEpochDay day * 1440 + hourUtc * 60 - 1
    in
    Time.customZone 60
        [ { start = minutesAt (date 2026 10 25) 1, offset = 60 }
        , { start = minutesAt (date 2026 3 29) 1, offset = 120 }
        ]


monday : Date
monday =
    date 2026 12 14


tuesday : Date
tuesday =
    date 2026 12 15


wednesday : Date
wednesday =
    date 2026 12 16


ids : Ids String
ids =
    Ids.string


settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc


state : TimeGrid.State
state =
    TimeGrid.init "bookings" |> TimeGrid.showDate tuesday


timed : String -> { title : String, start : Time.Posix, end : Time.Posix } -> List TimeGrid.EventAttribute -> TimeGrid.Event String
timed id data =
    TimeGrid.event id { title = data.title, when = TimeGrid.Timed { start = data.start, end = data.end } }


planning : TimeGrid.Event String
planning =
    timed "a" { title = "Planning", start = utc tuesday 10 0, end = utc tuesday 11 30 } []


fixed : TimeGrid.Event String
fixed =
    timed "b" { title = "Audit", start = utc monday 9 0, end = utc monday 10 0 } [ TimeGrid.locked ]


grid : List (TimeGrid.Attribute String Msg)
grid =
    [ TimeGrid.settings settings
    , TimeGrid.remote ids (TimeGrid.visibleRange state) (Remote.Loaded [ planning, fixed ])
    , TimeGrid.hours { from = 8, to = 12 }
    , TimeGrid.slotMinutes 30
    , TimeGrid.onOpen Open
    ]


{-| The work week of 14 December as the view gives it to a press.
-}
weekColumns : List { date : Date, resource : Maybe String }
weekColumns =
    List.map (\d -> { date = Date.addDays d monday, resource = Nothing }) (List.range 0 4)


{-| Columns 100 px wide, slots 20 px tall, 08:00 to 12:00 in slots of 30 minutes, UTC.
-}
press : Drag.Gesture -> String -> { column : Int, x : Float, y : Float } -> Maybe Core.Place -> Drag.Press
press gesture pointer at place =
    { gesture = gesture
    , pointer = pointer
    , at = sample 0 0
    , column = at.column
    , rtl = False
    , period = 0
    , inColumn = { x = at.x, y = at.y }
    , columnWidth = 100
    , slotHeight = 20
    , place = place
    , length =
        case place of
            Just p ->
                (p.end - p.start) * 60000

            Nothing ->
                0
    , columns = weekColumns
    , slot = 30
    , hours = { from = 480, to = 720 }
    , zone = Time.utc
    }


sample : Float -> Float -> Drag.Sample
sample x y =
    { client = { x = x, y = y }, scroll = { x = 0, y = 0 }, buttons = 1 }


wall : Date -> Int -> Int -> Int
wall day hour minute =
    Date.toEpochDay day * 1440 + hour * 60 + minute


{-| Planning, Tuesday 10:00 to 11:30, pressed in its middle: 40 px into the second
column, 10 px under 10:00 (four slots below 08:00).
-}
movePlanning : Drag.Press
movePlanning =
    press (Drag.Moving "a") "mouse" { column = 1, x = 40, y = 90 } (Just { resource = Nothing, start = wall tuesday 10 0, end = wall tuesday 11 30 })


resizePlanning : Drag.Press
resizePlanning =
    press (Drag.Resizing "a") "mouse" { column = 1, x = 40, y = 175 } (Just { resource = Nothing, start = wall tuesday 10 0, end = wall tuesday 11 30 })


{-| A press on the cell of Tuesday 09:00, 5 px under its top.
-}
createAt9 : Drag.Press
createAt9 =
    press Drag.Creating "mouse" { column = 1, x = 30, y = 45 } Nothing


step : Core.DragMsg -> TimeGrid.State -> TimeGrid.State
step m current =
    TimeGrid.update (Core.DragMsg m) current |> Tuple.first


steps : List Core.DragMsg -> TimeGrid.State -> TimeGrid.State
steps list current =
    List.foldl step current list


model : TimeGrid.State -> Core.Model
model (Core.State m) =
    m


{-| The change the last message finishes, after the others.
-}
changeAfter : List Core.DragMsg -> TimeGrid.State -> Maybe (TimeGrid.Change String)
changeAfter list current =
    case List.reverse list of
        last :: rest ->
            let
                before =
                    steps (List.reverse rest) current
            in
            TimeGrid.change ids before (step last before)

        [] ->
            Nothing


timedChange : Maybe String -> Time.Posix -> Time.Posix -> Maybe (TimeGrid.Change String) -> Expect.Expectation
timedChange event start end found =
    case found of
        Just c ->
            Expect.equal ( TimeGrid.changeEvent c, TimeGrid.changeWhen c ) ( event, TimeGrid.Timed { start = start, end = end } )

        Nothing ->
            Expect.fail "no change"


isIdle : TimeGrid.State -> Bool
isIdle current =
    model current |> .drag |> (==) Core.Idle


isDragging : TimeGrid.State -> Bool
isDragging current =
    case (model current).drag of
        Core.Dragging _ ->
            True

        _ ->
            False


landing : TimeGrid.State -> Maybe Drag.Target
landing current =
    case (model current).drag of
        Core.Dragging d ->
            d.target

        _ ->
            Nothing



-- THE MACHINE


machineTests : Test
machineTests =
    describe "press, threshold, move, release, cancel"
        [ test "a mouse press is not a drag until it has moved 4 px" <|
            \_ ->
                state
                    |> steps [ Core.DragPress movePlanning, Core.DragMove (sample 2 2) ]
                    |> Expect.all
                        [ isDragging >> Expect.equal False
                        , step (Core.DragMove (sample 0 4)) >> isDragging >> Expect.equal True
                        ]
        , test "a release before the threshold finishes nothing (the click opens or focuses)" <|
            \_ ->
                changeAfter [ Core.DragPress movePlanning, Core.DragMove (sample 1 1), Core.DragRelease (sample 1 1) ] state
                    |> Expect.equal Nothing
        , test "a mouse click on an empty slot creates an event of one slot there" <|
            \_ ->
                changeAfter [ Core.DragPress createAt9, Core.DragMove (sample 1 1), Core.DragRelease (sample 1 1) ] state
                    |> timedChange Nothing (utc tuesday 9 0) (utc tuesday 9 30)
        , test "after a mouse click on a slot the grid is idle with no selection" <|
            \_ ->
                steps [ Core.DragPress createAt9, Core.DragRelease (sample 0 0) ] state
                    |> Expect.all
                        [ isIdle >> Expect.equal True
                        , model >> .selection >> Expect.equal Nothing
                        ]
        , test "a tap of a finger on a slot creates nothing" <|
            \_ ->
                changeAfter [ Core.DragPress { createAt9 | pointer = "touch" }, Core.DragRelease (sample 0 0) ] state
                    |> Expect.equal Nothing
        , test "a release after the press is idle again" <|
            \_ ->
                steps [ Core.DragPress movePlanning, Core.DragRelease (sample 0 0) ] state
                    |> isIdle
                    |> Expect.equal True
        , test "a move drops as a change: two slots down, a column right" <|
            \_ ->
                changeAfter [ Core.DragPress movePlanning, Core.DragMove (sample 100 40), Core.DragRelease (sample 100 40) ] state
                    |> timedChange (Just "a") (utc wednesday 11 0) (utc wednesday 12 30)
        , test "the release's position is the one that counts" <|
            \_ ->
                changeAfter [ Core.DragPress movePlanning, Core.DragMove (sample 100 40), Core.DragRelease (sample 0 -20) ] state
                    |> timedChange (Just "a") (utc tuesday 9 30) (utc tuesday 11 0)
        , test "a drop where the event already is finishes nothing" <|
            \_ ->
                changeAfter [ Core.DragPress movePlanning, Core.DragMove (sample 30 6), Core.DragRelease (sample 30 6) ] state
                    |> Expect.equal Nothing
        , test "a drop focuses the moved event again and says where it went" <|
            \_ ->
                let
                    after =
                        steps [ Core.DragPress movePlanning, Core.DragMove (sample 0 20), Core.DragRelease (sample 0 20) ] state
                in
                Expect.equal ( (model after).note, (model after).event, isIdle after ) ( Core.NoteDropped, Just "a", True )
        , test "Escape (DragCancel) puts the event back: no change, a note" <|
            \_ ->
                let
                    after =
                        steps [ Core.DragPress movePlanning, Core.DragMove (sample 0 40), Core.DragCancel ] state
                in
                Expect.equal ( isIdle after, (model after).note, (model after).serial ) ( True, Core.NoteGrabCancelled, 0 )
        , test "a release after a cancel finishes nothing" <|
            \_ ->
                changeAfter [ Core.DragPress movePlanning, Core.DragMove (sample 0 40), Core.DragCancel, Core.DragRelease (sample 0 40) ] state
                    |> Expect.equal Nothing
        , test "a mouse let go outside the window cancels when it comes back" <|
            \_ ->
                let
                    released =
                        { client = { x = 0, y = 60 }, scroll = { x = 0, y = 0 }, buttons = 0 }
                in
                steps [ Core.DragPress movePlanning, Core.DragMove (sample 0 40), Core.DragMove released ] state
                    |> Expect.all
                        [ isIdle >> Expect.equal True
                        , model >> .serial >> Expect.equal 0
                        ]
        , test "a finger that moves before the long press scrolls: the press is dropped" <|
            \_ ->
                steps [ Core.DragPress { movePlanning | pointer = "touch" }, Core.DragMove (sample 0 12) ] state
                    |> isIdle
                    |> Expect.equal True
        , test "a finger held still for the long press drags" <|
            \_ ->
                let
                    pressed =
                        step (Core.DragPress { movePlanning | pointer = "touch" }) state
                in
                pressed
                    |> step (Core.DragLongPress (model pressed).dragTimer)
                    |> step (Core.DragMove (sample 0 40))
                    |> Expect.all
                        [ isDragging >> Expect.equal True
                        , landing >> Expect.equal (Just (Drag.Placing { resource = Nothing, start = wall tuesday 11 0, end = wall tuesday 12 30 }))
                        ]
        , test "the timer of an earlier press does nothing" <|
            \_ ->
                let
                    pressed =
                        steps [ Core.DragPress { movePlanning | pointer = "pen" }, Core.DragRelease (sample 0 0), Core.DragPress { movePlanning | pointer = "pen" } ] state
                in
                pressed
                    |> step (Core.DragLongPress ((model pressed).dragTimer - 1))
                    |> isDragging
                    |> Expect.equal False
        , test "a mouse press waits for no timer" <|
            \_ ->
                let
                    pressed =
                        step (Core.DragPress movePlanning) state
                in
                pressed
                    |> step (Core.DragLongPress (model pressed).dragTimer)
                    |> isDragging
                    |> Expect.equal False
        , test "the body scrolled under a still pointer moves the drag with it" <|
            \_ ->
                steps [ Core.DragPress movePlanning, Core.DragMove (sample 0 20), Core.DragScroll { x = 0, y = 40 } ] state
                    |> landing
                    |> Expect.equal (Just (Drag.Placing { resource = Nothing, start = wall tuesday 11 30, end = wall tuesday 13 0 }))
        , test "a create drags a selection the cells draw, and drops a new event" <|
            \_ ->
                let
                    moved =
                        steps [ Core.DragPress createAt9, Core.DragMove (sample 0 65) ] state
                in
                Expect.all
                    [ \_ ->
                        (model moved).selection
                            |> Maybe.map (\s -> ( s.anchor.minute, s.end.minute ))
                            |> Expect.equal (Just ( 540, 630 ))
                    , \_ ->
                        TimeGrid.change ids moved (step (Core.DragRelease (sample 0 65)) moved)
                            |> timedChange Nothing (utc tuesday 9 0) (utc tuesday 11 0)
                    , \_ ->
                        step (Core.DragRelease (sample 0 65)) moved |> model |> .selection |> Expect.equal Nothing
                    ]
                    ()
        , test "a create dragged upward selects from the pointer down to the press" <|
            \_ ->
                changeAfter [ Core.DragPress createAt9, Core.DragMove (sample 0 -30), Core.DragRelease (sample 0 -30) ] state
                    |> timedChange Nothing (utc tuesday 8 0) (utc tuesday 9 30)
        , test "a cancelled create leaves no selection" <|
            \_ ->
                steps [ Core.DragPress createAt9, Core.DragMove (sample 0 65), Core.DragCancel ] state
                    |> model
                    |> Expect.all
                        [ .selection >> Expect.equal Nothing
                        , .note >> Expect.equal Core.NoteSelectionCancelled
                        ]
        , test "Escape on the selected cell (SlotCancel) ends the create drag too" <|
            \_ ->
                state
                    |> steps [ Core.DragPress createAt9, Core.DragMove (sample 0 65) ]
                    |> TimeGrid.update (Core.SlotMsg Core.SlotCancel)
                    |> Tuple.first
                    |> isIdle
                    |> Expect.equal True
        , test "a press takes the place of a keyboard grab" <|
            \_ ->
                state
                    |> TimeGrid.update
                        (Core.GrabMsg
                            (Core.GrabStart
                                { key = "a"
                                , title = "Planning"
                                , place = { resource = Nothing, start = wall tuesday 10 0, end = wall tuesday 11 30 }
                                , length = 5400000
                                , allDay = False
                                }
                            )
                        )
                    |> Tuple.first
                    |> step (Core.DragPress movePlanning)
                    |> model
                    |> .grab
                    |> Expect.equal Nothing
        , test "showing another date ends a drag" <|
            \_ ->
                steps [ Core.DragPress movePlanning, Core.DragMove (sample 0 40) ] state
                    |> TimeGrid.showDate wednesday
                    |> isIdle
                    |> Expect.equal True
        ]



-- WHERE IT LANDS


landingTests : Test
landingTests =
    describe "snapped to slots, in the shown hours and columns"
        [ test "under half a slot does not move; half a slot moves one" <|
            \_ ->
                [ Drag.target movePlanning (sample 0 9), Drag.target movePlanning (sample 0 10) ]
                    |> Expect.equal
                        [ Just (Drag.Placing { resource = Nothing, start = wall tuesday 10 0, end = wall tuesday 11 30 })
                        , Just (Drag.Placing { resource = Nothing, start = wall tuesday 10 30, end = wall tuesday 12 0 })
                        ]
        , test "the column is the one under the pointer" <|
            \_ ->
                -- pressed 40 px into the column: 59 px right is still in it, 60 px is the next
                [ Drag.columnAt movePlanning 59, Drag.columnAt movePlanning 60, Drag.columnAt movePlanning -41, Drag.columnAt movePlanning 1000 ]
                    |> Expect.equal [ 1, 2, 0, 4 ]
        , test "a move keeps the start in the shown hours" <|
            \_ ->
                [ Drag.target movePlanning (sample 0 400), Drag.target movePlanning (sample 0 -400) ]
                    |> Expect.equal
                        [ Just (Drag.Placing { resource = Nothing, start = wall tuesday 11 30, end = wall tuesday 13 0 })
                        , Just (Drag.Placing { resource = Nothing, start = wall tuesday 8 0, end = wall tuesday 9 30 })
                        ]
        , test "an event off the slots snaps to them once it moves" <|
            \_ ->
                Drag.target (press (Drag.Moving "a") "mouse" { column = 1, x = 40, y = 90 } (Just { resource = Nothing, start = wall tuesday 10 7, end = wall tuesday 10 52 })) (sample 0 20)
                    |> Expect.equal (Just (Drag.Placing { resource = Nothing, start = wall tuesday 10 30, end = wall tuesday 11 15 }))
        , test "across columns with resources the resource follows the column" <|
            \_ ->
                let
                    columns =
                        [ { date = tuesday, resource = Just "r1" }, { date = tuesday, resource = Just "r2" }, { date = wednesday, resource = Just "r1" } ]

                    held =
                        press (Drag.Moving "a") "mouse" { column = 0, x = 40, y = 90 } (Just { resource = Just "r1", start = wall tuesday 10 0, end = wall tuesday 11 0 })
                in
                [ Drag.target { held | columns = columns } (sample 100 0), Drag.target { held | columns = columns } (sample 200 0) ]
                    |> Expect.equal
                        [ Just (Drag.Placing { resource = Just "r2", start = wall tuesday 10 0, end = wall tuesday 11 0 })
                        , Just (Drag.Placing { resource = Just "r1", start = wall wednesday 10 0, end = wall wednesday 11 0 })
                        ]
        , test "a resize moves the end by slots, never under one slot, never past the shown hours" <|
            \_ ->
                [ Drag.target resizePlanning (sample 0 20), Drag.target resizePlanning (sample 0 -200), Drag.target resizePlanning (sample 0 400) ]
                    |> Expect.equal
                        [ Just (Drag.Placing { resource = Nothing, start = wall tuesday 10 0, end = wall tuesday 12 0 })
                        , Just (Drag.Placing { resource = Nothing, start = wall tuesday 10 0, end = wall tuesday 10 30 })
                        , Just (Drag.Placing { resource = Nothing, start = wall tuesday 10 0, end = wall tuesday 12 0 })
                        ]
        , test "a resize keeps its column whatever the pointer does sideways" <|
            \_ ->
                changeAfter [ Core.DragPress resizePlanning, Core.DragMove (sample 300 -20), Core.DragRelease (sample 300 -20) ] state
                    |> timedChange (Just "a") (utc tuesday 10 0) (utc tuesday 11 0)
        , test "a create stays in its column and in the shown rows" <|
            \_ ->
                Drag.target createAt9 (sample 300 1000)
                    |> Expect.equal
                        (Just
                            (Drag.Selecting
                                { anchor = { date = tuesday, resource = Nothing, minute = 540 }
                                , end = { date = tuesday, resource = Nothing, minute = 690 }
                                , slot = 30
                                }
                            )
                        )
        , test "the 4 px threshold is measured in the body's content, scroll included" <|
            \_ ->
                [ Drag.passed movePlanning { client = { x = 0, y = 0 }, scroll = { x = 0, y = 4 }, buttons = 1 }
                , Drag.passed movePlanning { client = { x = 0, y = 3 }, scroll = { x = 0, y = 0 }, buttons = 1 }
                , Drag.passed movePlanning (sample 3 3)
                ]
                    |> Expect.equal [ True, False, True ]
        ]



-- THE CLOCK


{-| Sunday 29 March 2026 in Oslo, the whole day in slots of 30 minutes: 02:00 to
03:00 does not exist.
-}
springPress : Drag.Gesture -> Float -> Maybe Core.Place -> Drag.Press
springPress gesture y place =
    let
        base =
            press gesture "mouse" { column = 0, x = 10, y = y } place
    in
    { base | columns = [ { date = date 2026 3 29, resource = Nothing } ], hours = { from = 0, to = 1440 }, zone = oslo }


clockTests : Test
clockTests =
    let
        spring =
            date 2026 3 29

        early =
            Just { resource = Nothing, start = wall spring 1 0, end = wall spring 1 30 }
    in
    describe "a change of the clock"
        [ test "a move into the skipped hour drops at its end and keeps the true length" <|
            \_ ->
                let
                    held =
                        springPress (Drag.Moving "a") 45 early
                in
                Drag.target held (sample 0 40)
                    |> Maybe.map (Drag.when held)
                    -- 03:00 UTC+2 is 01:00 UTC; half an hour later
                    |> Expect.equal (Just { start = utc spring 1 0, end = utc spring 1 30 })
        , test "a create never ends in the skipped hour" <|
            \_ ->
                let
                    held =
                        -- the cell of 01:00 (row 2)
                        springPress Drag.Creating 45 Nothing
                in
                [ Drag.target held (sample 0 40), Drag.target held (sample 0 80) ]
                    |> List.map
                        (Maybe.andThen
                            (\t ->
                                case t of
                                    Drag.Selecting s ->
                                        Just s.end.minute

                                    _ ->
                                        Nothing
                            )
                        )
                    |> Expect.equal [ Just 90, Just 180 ]
        , test "a create over the skipped hour holds its true length" <|
            \_ ->
                let
                    held =
                        springPress Drag.Creating 45 Nothing
                in
                -- 01:00 to the end of 03:00 is 01:00 UTC+1 to 03:30 UTC+2: an hour and a half
                Drag.target held (sample 0 80)
                    |> Maybe.map (Drag.when held)
                    |> Expect.equal (Just { start = utc spring 0 0, end = utc spring 1 30 })
        ]



-- THE PRESS HANDLER


render : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
render attributes current =
    TimeGrid.view GridMsg attributes current |> Query.fromHtml


body : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
body attributes current =
    render attributes current |> Query.find [ S.id "bookings-body" ]


pointerEvent : String -> String -> Encode.Value -> List ( String, Encode.Value ) -> ( String, Encode.Value )
pointerEvent name kind target more =
    Event.custom name
        (Encode.object
            ([ ( "pointerType", Encode.string kind )
             , ( "button", Encode.int 0 )
             , ( "buttons", Encode.int 1 )
             , ( "isPrimary", Encode.bool True )
             , ( "clientX", Encode.float 300 )
             , ( "clientY", Encode.float 200 )
             , ( "offsetX", Encode.float 30 )
             , ( "offsetY", Encode.float 5 )
             , ( "currentTarget", Encode.object [ ( "scrollLeft", Encode.float 0 ), ( "scrollTop", Encode.float 0 ) ] )
             , ( "target", target )
             ]
                ++ more
            )
        )


move : String -> Float -> Float -> ( String, Encode.Value )
move name x y =
    Event.custom name
        (Encode.object
            [ ( "clientX", Encode.float x )
            , ( "clientY", Encode.float y )
            , ( "buttons", Encode.int 1 )
            , ( "currentTarget", Encode.object [ ( "scrollLeft", Encode.float 0 ), ( "scrollTop", Encode.float 0 ) ] )
            ]
        )


{-| The cell of a column at a minute of the day, 100 by 20 px.
-}
cellTarget : Int -> Int -> Encode.Value
cellTarget column minute =
    Encode.object
        [ ( "className", Encode.string "klar-time-grid__cell klar-time-grid__cell--today" )
        , ( "offsetLeft", Encode.float 64 )
        , ( "offsetTop", Encode.float 0 )
        , ( "offsetWidth", Encode.float 100 )
        , ( "offsetHeight", Encode.float 20 )
        , ( "dataset", Encode.object [ ( "column", Encode.string (String.fromInt column) ), ( "minute", Encode.string (String.fromInt minute) ) ] )
        ]


{-| The title of an event in a column 100 px wide and 160 px tall (8 slots of 20 px),
the event 80 px from its top (10:00); `handle` presses the resize handle instead.
-}
eventTarget : String -> Int -> Bool -> Encode.Value
eventTarget key column handle =
    let
        button =
            Encode.object
                [ ( "className", Encode.string "klar-time-grid__event klar-time-grid__event--timed" )
                , ( "offsetLeft", Encode.float 0 )
                , ( "offsetTop", Encode.float 80 )
                , ( "dataset", Encode.object [ ( "key", Encode.string key ) ] )
                , ( "parentElement"
                  , Encode.object
                        [ ( "className", Encode.string "klar-time-grid__column" )
                        , ( "offsetWidth", Encode.float 100 )
                        , ( "offsetHeight", Encode.float 160 )
                        , ( "dataset", Encode.object [ ( "column", Encode.string (String.fromInt column) ) ] )
                        ]
                  )
                ]
    in
    Encode.object
        [ ( "className"
          , Encode.string
                (if handle then
                    "klar-time-grid__handle"

                 else
                    "klar-time-grid__event-title"
                )
          )
        , ( "offsetLeft", Encode.float 4 )
        , ( "offsetTop"
          , Encode.float
                (if handle then
                    52

                 else
                    2
                )
          )
        , ( "parentElement", button )
        ]


pressOn : List (TimeGrid.Attribute String Msg) -> Encode.Value -> Result String Msg
pressOn attributes target =
    body attributes state
        |> Event.simulate (pointerEvent "pointerdown" "mouse" target [])
        |> Event.toResult


gestureOf : Result String Msg -> Result String ( Drag.Gesture, Int, Drag.Point )
gestureOf result =
    Result.andThen
        (\msg ->
            case msg of
                GridMsg (Core.DragMsg (Core.DragPress p)) ->
                    Ok ( p.gesture, p.column, p.inColumn )

                _ ->
                    Err "not a press"
        )
        result


run : Msg -> TimeGrid.State -> TimeGrid.State
run msg current =
    case msg of
        GridMsg m ->
            TimeGrid.update m current |> Tuple.first

        Open _ ->
            current


handlerTests : Test
handlerTests =
    describe "the one delegated press handler"
        [ test "a press on a slot cell starts a create, placed in its column" <|
            \_ ->
                pressOn grid (cellTarget 1 540)
                    |> gestureOf
                    |> Expect.equal (Ok ( Drag.Creating, 1, { x = 30, y = 45 } ))
        , test "a press on an event's title starts a move from where it was pressed" <|
            \_ ->
                pressOn grid (eventTarget "a" 1 False)
                    |> gestureOf
                    |> Expect.equal (Ok ( Drag.Moving "a", 1, { x = 34, y = 87 } ))
        , test "a press on the handle starts a resize" <|
            \_ ->
                pressOn grid (eventTarget "a" 1 True)
                    |> gestureOf
                    |> Expect.equal (Ok ( Drag.Resizing "a", 1, { x = 34, y = 137 } ))
        , test "a locked event is not taken (its click opens it)" <|
            \_ ->
                pressOn grid (eventTarget "b" 0 False)
                    |> gestureOf
                    |> Expect.err
        , test "read only takes neither slots nor events" <|
            \_ ->
                Expect.all
                    [ \_ -> pressOn (grid ++ [ TimeGrid.readOnly True ]) (cellTarget 1 540) |> Expect.err
                    , \_ -> pressOn (grid ++ [ TimeGrid.readOnly True ]) (eventTarget "a" 1 False) |> Expect.err
                    ]
                    ()
        , test "a press of another button is not taken" <|
            \_ ->
                body grid state
                    |> Event.simulate (pointerEvent "pointerdown" "mouse" (cellTarget 1 540) [ ( "button", Encode.int 2 ) ])
                    |> Event.toResult
                    |> Expect.err
        , test "a press beside the grid's parts is not taken" <|
            \_ ->
                pressOn grid (Encode.object [ ( "className", Encode.string "klar-time-grid__head" ) ])
                    |> Expect.err
        , test "press, move and release through the body give the change" <|
            \_ ->
                let
                    afterPress =
                        pressOn grid (eventTarget "a" 1 False)
                            |> Result.map (\msg -> run msg state)

                    then_ event current =
                        body grid current
                            |> Event.simulate event
                            |> Event.toResult
                            |> Result.map (\msg -> ( current, run msg current ))
                in
                afterPress
                    |> Result.andThen (then_ (move "pointermove" 400 240) >> Result.map Tuple.second)
                    |> Result.andThen (then_ (move "pointerup" 400 240))
                    |> Result.map (\( before, after ) -> TimeGrid.change ids before after)
                    |> Result.withDefault Nothing
                    |> timedChange (Just "a") (utc wednesday 11 0) (utc wednesday 12 30)
        , test "Escape on the body cancels a drag" <|
            \_ ->
                let
                    dragging =
                        steps [ Core.DragPress movePlanning, Core.DragMove (sample 0 40) ] state
                in
                body grid dragging
                    |> Event.simulate
                        (Event.custom "keydown"
                            (Encode.object
                                [ ( "key", Encode.string "Escape" )
                                , ( "ctrlKey", Encode.bool False )
                                , ( "metaKey", Encode.bool False )
                                , ( "shiftKey", Encode.bool False )
                                , ( "altKey", Encode.bool False )
                                ]
                            )
                        )
                    |> Event.expect (GridMsg (Core.DragMsg Core.DragCancel))
        , test "with no press there is nothing to follow" <|
            \_ ->
                body grid state
                    |> Event.simulate (move "pointermove" 0 0)
                    |> Event.toResult
                    |> Expect.err
        , test "a finger's drag keeps the page from scrolling, its press does not" <|
            \_ ->
                let
                    touchPress =
                        step (Core.DragPress { movePlanning | pointer = "touch" }) state
                in
                Expect.all
                    [ \_ ->
                        body grid touchPress
                            |> Event.simulate (Event.custom "touchmove" Encode.null)
                            |> Event.toResult
                            |> Expect.err
                    , \_ ->
                        body grid (step (Core.DragLongPress (model touchPress).dragTimer) touchPress)
                            |> Event.simulate (Event.custom "touchmove" Encode.null)
                            |> Event.toResult
                            |> Expect.ok
                    ]
                    ()
        ]



-- MARKUP


markupTests : Test
markupTests =
    let
        moving =
            steps [ Core.DragPress movePlanning, Core.DragMove (sample 100 40) ] state
    in
    describe "the drag as drawn"
        [ test "a mouse drag covers the window with the layer and marks the root" <|
            \_ ->
                render grid moving
                    |> Expect.all
                        [ Query.findAll [ S.class "klar-time-grid__layer" ] >> Query.count (Expect.equal 1)
                        , Query.has [ S.class "klar-time-grid--dragging" ]
                        ]
        , test "no layer before the threshold, nor for a finger" <|
            \_ ->
                Expect.all
                    [ \_ -> render grid (step (Core.DragPress movePlanning) state) |> Query.findAll [ S.class "klar-time-grid__layer" ] |> Query.count (Expect.equal 0)
                    , \_ ->
                        let
                            touchPress =
                                step (Core.DragPress { movePlanning | pointer = "touch" }) state
                        in
                        render grid (step (Core.DragLongPress (model touchPress).dragTimer) touchPress)
                            |> Query.findAll [ S.class "klar-time-grid__layer" ]
                            |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "the preview is in the column it would land in, with its time" <|
            \_ ->
                render grid moving
                    |> Query.find [ S.class "klar-time-grid__column", S.attribute (Attr.attribute "data-column" "2") ]
                    |> Query.find [ S.class "klar-time-grid__preview" ]
                    |> Query.has [ S.text "11:00–12:30", S.attribute (Attr.attribute "aria-hidden" "true") ]
        , test "the event stays dimmed where it is" <|
            \_ ->
                render grid moving
                    |> Query.find [ S.id "bookings-event-a" ]
                    |> Query.has [ S.class "klar-time-grid__event--dragged" ]
        , test "a create shows its selection on the cells" <|
            \_ ->
                render grid (steps [ Core.DragPress createAt9, Core.DragMove (sample 0 65) ] state)
                    |> Query.findAll [ S.class "klar-time-grid__cell--selected" ]
                    |> Query.count (Expect.equal 4)
        , test "an event that may move has a resize handle; a locked one has none" <|
            \_ ->
                Expect.all
                    [ \_ -> render grid state |> Query.find [ S.id "bookings-event-a" ] |> Query.findAll [ S.class "klar-time-grid__handle" ] |> Query.count (Expect.equal 1)
                    , \_ -> render grid state |> Query.find [ S.id "bookings-event-b" ] |> Query.findAll [ S.class "klar-time-grid__handle" ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        ]
