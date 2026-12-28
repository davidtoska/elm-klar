module TableColumnDragAutoScrollTest exposing (suite)

{-| A header dragged toward the edge of the scroll area scrolls the table sideways,
a step a frame for as long as the pointer stays near the edge. The measuring, the
scrolling and the timer are `Browser.Dom` and `Process` tasks that a test cannot
run, so these tests cover what decides them: how far the area moves for a pointer
position, which part of the area scrolls (inside the pinned columns), where the
offset stops, when a step of the drag starts the loop, and when the loop stops.
-}

import Dict
import Expect
import Klar.Sortable.Machine as Machine
import Klar.Sortable.Session as Session
import Klar.Table.State as State
import Klar.Table.Types as Types exposing (Model, Msg(..))
import Klar.Table.Update as Update
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Klar.Table column drag auto-scroll"
        [ describe "the step for a pointer position"
            [ test "the middle of the area does not scroll" <|
                \_ -> Update.edgeDelta area 500 |> Expect.equal 0
            , test "just inside the left strip scrolls left by a little" <|
                \_ -> Update.edgeDelta area 139 |> Expect.within (Expect.Absolute 0.01) -1.475
            , test "the left edge scrolls left by the most" <|
                \_ -> Update.edgeDelta area 100 |> Expect.equal -20
            , test "the right edge scrolls right by the most" <|
                \_ -> Update.edgeDelta area 900 |> Expect.equal 20
            , test "a pointer outside the area keeps the maximum step" <|
                \_ -> Update.edgeDelta area 1200 |> Expect.equal 20
            , test "the strip ends at its width: one pixel further in does not scroll" <|
                \_ -> Update.edgeDelta area 140 |> Expect.equal 0
            , test "the step grows toward the edge" <|
                \_ -> Expect.greaterThan (Update.edgeDelta area 880) (Update.edgeDelta area 895)
            , test "a very narrow area has a narrow strip, and a pointer in its middle stays" <|
                \_ -> Update.edgeDelta { left = 0, width = 60 } 30 |> Expect.equal 0
            , test "an area of no width never scrolls" <|
                \_ -> Update.edgeDelta { left = 100, width = 0 } 100 |> Expect.equal 0
            ]
        , describe "the part of the area that scrolls"
            [ test "without pinned columns or a row menu it is the whole area" <|
                \_ ->
                    Update.scrollingPart area { start = Nothing, end = Nothing, endInset = 0 }
                        |> Expect.equal area
            , test "it begins where the innermost start-pinned column ends" <|
                \_ ->
                    Update.scrollingPart area { start = Just 300, end = Nothing, endInset = 0 }
                        |> Expect.equal { left = 300, width = 600 }
            , test "it ends where the innermost end-pinned column begins" <|
                \_ ->
                    Update.scrollingPart area { start = Nothing, end = Just 700, endInset = 48 }
                        |> Expect.equal { left = 100, width = 600 }
            , test "without an end-pinned column the sticky row menu column bounds the end" <|
                \_ ->
                    Update.scrollingPart area { start = Nothing, end = Nothing, endInset = 48 }
                        |> Expect.equal { left = 100, width = 752 }
            , test "pinned cells that cover the whole area leave nothing to scroll" <|
                \_ ->
                    Update.scrollingPart area { start = Just 950, end = Just 50, endInset = 0 }
                        |> Expect.equal { left = 900, width = 0 }
            , test "the strip lies inside the pinned column: a pointer over the pinned column scrolls at the full step" <|
                \_ ->
                    Update.edgeDelta (Update.scrollingPart area { start = Just 300, end = Nothing, endInset = 0 }) 200
                        |> Expect.equal -20
            ]
        , describe "the offset"
            [ test "does not go below 0" <|
                \_ -> Update.scrolledTo { scrollLeft = 5, maxLeft = 300 } -20 |> Expect.equal 0
            , test "does not pass the end of the content" <|
                \_ -> Update.scrolledTo { scrollLeft = 295, maxLeft = 300 } 20 |> Expect.equal 300
            , test "moves by the step in between" <|
                \_ -> Update.scrolledTo { scrollLeft = 100, maxLeft = 300 } 12 |> Expect.equal 112
            , test "an area that does not scroll stays at 0" <|
                \_ -> Update.scrolledTo { scrollLeft = 0, maxLeft = -4 } 20 |> Expect.equal 0
            ]
        , describe "what a frame sets"
            [ test "a pointer in the right strip moves the content on" <|
                \_ ->
                    Update.autoScrollTarget area { scrollLeft = 100, maxLeft = 300 } 900
                        |> Expect.equal (Just 120)
            , test "a pointer in the left strip moves it back" <|
                \_ ->
                    Update.autoScrollTarget area { scrollLeft = 100, maxLeft = 300 } 100
                        |> Expect.equal (Just 80)
            , test "a pointer out of the strips stops the loop" <|
                \_ ->
                    Update.autoScrollTarget area { scrollLeft = 100, maxLeft = 300 } 500
                        |> Expect.equal Nothing
            , test "content at its end stops the loop" <|
                \_ ->
                    Update.autoScrollTarget area { scrollLeft = 300, maxLeft = 300 } 900
                        |> Expect.equal Nothing
            , test "content at its start stops the loop toward the start" <|
                \_ ->
                    Update.autoScrollTarget area { scrollLeft = 0, maxLeft = 300 } 100
                        |> Expect.equal Nothing
            ]
        , describe "when a step of the drag starts the loop"
            [ test "a pointer move of a lifted drag of a scrolling column does" <|
                \_ -> Update.autoScrollStarts (moved 900) (lifted 900) (Just (dragStart True)) Nothing |> Expect.equal True
            , test "a pointer move of a pinned column does not (pinned columns do not scroll)" <|
                \_ -> Update.autoScrollStarts (moved 900) (lifted 900) (Just (dragStart False)) Nothing |> Expect.equal False
            , test "a pointer move while the loop of this drag runs does not start a second one" <|
                \_ ->
                    Update.autoScrollStarts (moved 900) (lifted 900) (Just (dragStart True)) (Just (serialOf (lifted 900)))
                        |> Expect.equal False
            , test "a loop left from an older drag does not hold a new one back" <|
                \_ ->
                    Update.autoScrollStarts (moved 900) (lifted 900) (Just (dragStart True)) (Just (serialOf (lifted 900) - 1))
                        |> Expect.equal True
            , test "a pointer move before the press is a drag does not" <|
                \_ -> Update.autoScrollStarts (moved 52) (pressed 50) (Just (dragStart True)) Nothing |> Expect.equal False
            , test "a drop does not: the scrolling stops with the release" <|
                \_ -> Update.autoScrollStarts (Machine.Drop group) (lifted 900) (Just (dragStart True)) Nothing |> Expect.equal False
            , test "a move after the release (no session) does not" <|
                \_ ->
                    Update.autoScrollStarts (moved 900) (released (lifted 900)) (Just (dragStart True)) Nothing
                        |> Expect.equal False
            , test "Escape (cancel) does not" <|
                \_ -> Update.autoScrollStarts Machine.Cancel (lifted 900) (Just (dragStart True)) Nothing |> Expect.equal False
            , test "a key step of a keyboard move does not" <|
                \_ -> Update.autoScrollStarts (Machine.Step 1) (lifted 900) (Just (dragStart True)) Nothing |> Expect.equal False
            ]
        , describe "the loop in the table's state"
            [ test "a pointer move of a lifted drag starts it" <|
                \_ ->
                    Update.step (ColumnDrag (moved 950)) (dragging True)
                        |> Tuple.first
                        |> .edgeLoop
                        |> Expect.equal (Just (serialOf (lifted 900)))
            , test "a drag of a pinned column never starts it" <|
                \_ ->
                    Update.step (ColumnDrag (moved 950)) (dragging False)
                        |> Tuple.first
                        |> .edgeLoop
                        |> Expect.equal Nothing
            , test "a frame that scrolled keeps it going" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled serial (Just 20)) running
                        |> Tuple.first
                        |> .edgeLoop
                        |> Expect.equal (Just serial)
            , test "a frame that did not scroll (out of the strips, at the end) stops it" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled serial Nothing) running
                        |> Tuple.first
                        |> .edgeLoop
                        |> Expect.equal Nothing
            , test "Escape stops it" <|
                \_ ->
                    Update.step (ColumnDrag Machine.Cancel) running
                        |> Tuple.first
                        |> .edgeLoop
                        |> Expect.equal Nothing
            , test "letting go stops it" <|
                \_ ->
                    Update.step (ColumnDrag (Machine.Drop group)) running
                        |> Tuple.first
                        |> .edgeLoop
                        |> Expect.equal Nothing
            , test "a frame that comes after the drag ended stops it" <|
                \_ ->
                    let
                        ended =
                            { running | columnDrag = released running.columnDrag }
                    in
                    Update.step (ColumnEdgeTick serial) ended
                        |> Tuple.first
                        |> .edgeLoop
                        |> Expect.equal Nothing
            , test "a frame that is due while the drag goes on keeps it" <|
                \_ ->
                    Update.step (ColumnEdgeTick serial) running
                        |> Tuple.first
                        |> .edgeLoop
                        |> Expect.equal (Just serial)
            , test "a frame of an older loop leaves the running one alone" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled (serial - 1) Nothing) running
                        |> Tuple.first
                        |> .edgeLoop
                        |> Expect.equal (Just serial)
            , test "a frame keeps the order: only a drop moves the column" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled serial (Just 20)) running
                        |> Tuple.first
                        |> .order
                        |> Expect.equal []
            ]
        , describe "the loop with no pointer samples"
            [ test "a frame that scrolled counts a frame without a pointer sample" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled serial (Just 20)) running
                        |> Tuple.first
                        |> .edgeIdle
                        |> Expect.equal 1
            , test "the frame before the cap keeps it going" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled serial (Just 20)) { running | edgeIdle = Update.edgeIdleFrames - 2 }
                        |> Tuple.first
                        |> .edgeLoop
                        |> Expect.equal (Just serial)
            , test "it stops after about 2 seconds of frames with no pointer sample" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled serial (Just 20)) { running | edgeIdle = Update.edgeIdleFrames - 1 }
                        |> Tuple.first
                        |> .edgeLoop
                        |> Expect.equal Nothing
            , test "the cap is about 2 seconds of frames" <|
                \_ ->
                    toFloat Update.edgeIdleFrames
                        * Update.edgeFrameMs
                        |> Expect.within (Expect.Absolute 50) 2000
            , test "the frame that reaches the cap still moves the boxes by its scroll" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled serial (Just 20)) { running | edgeIdle = Update.edgeIdleFrames - 1 }
                        |> Tuple.first
                        |> rectXs
                        |> Expect.equal [ -20, 80, 180 ]
            , test "a pointer move counts again from 0" <|
                \_ ->
                    Update.step (ColumnDrag (moved 950)) { running | edgeIdle = 100 }
                        |> Tuple.first
                        |> .edgeIdle
                        |> Expect.equal 0
            , test "a pointer move in a strip after the cap starts the loop again" <|
                \_ ->
                    let
                        capped =
                            Update.step (ColumnEdgeScrolled serial (Just 20)) { running | edgeIdle = Update.edgeIdleFrames - 1 }
                                |> Tuple.first
                    in
                    Update.step (ColumnDrag (moved 950)) capped
                        |> Tuple.first
                        |> (\model -> ( model.edgeLoop, model.edgeIdle ))
                        |> Expect.equal ( Just serial, 0 )
            , test "a step that is no pointer sample (a frame due) does not count again from 0" <|
                \_ ->
                    Update.step (ColumnEdgeTick serial) { running | edgeIdle = 7 }
                        |> Tuple.first
                        |> .edgeIdle
                        |> Expect.equal 7
            ]
        , describe "the boxes of the header cells follow the scroll"
            [ test "a frame that scrolled the content on moves the boxes back by as much" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled serial (Just 20)) running
                        |> Tuple.first
                        |> rectXs
                        |> Expect.equal [ -20, 80, 180 ]
            , test "a frame that scrolled the content back moves them on" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled serial (Just -12.5)) running
                        |> Tuple.first
                        |> rectXs
                        |> Expect.equal [ 12.5, 112.5, 212.5 ]
            , test "frames add up" <|
                \_ ->
                    running
                        |> Update.step (ColumnEdgeScrolled serial (Just 20))
                        |> Tuple.first
                        |> Update.step (ColumnEdgeScrolled serial (Just 20))
                        |> Tuple.first
                        |> rectXs
                        |> Expect.equal [ -40, 60, 160 ]
            , test "the widths stay" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled serial (Just 20)) running
                        |> Tuple.first
                        |> rectsOf
                        |> List.map .width
                        |> Expect.equal [ 100, 100, 100 ]
            , test "the drop target follows the moved boxes" <|
                \_ ->
                    -- the pointer at 60 is over a (0 to 100), its own place; 200 pixels on,
                    -- c is at 0 to 100 and the pointer is over it
                    let
                        at60 =
                            { running | columnDrag = Machine.update (moved 60) running.columnDrag |> Tuple.first }

                        targetOf model =
                            Maybe.map .to model.columnDrag.session
                    in
                    ( targetOf at60
                    , Update.step (ColumnEdgeScrolled serial (Just 200)) at60 |> Tuple.first |> targetOf
                    )
                        |> Expect.all
                            [ Tuple.first >> Expect.equal (Just 0)
                            , \( before, after ) -> Expect.notEqual before after
                            ]
            , test "a frame of an older loop moves nothing" <|
                \_ ->
                    Update.step (ColumnEdgeScrolled (serial - 1) (Just 20)) running
                        |> Tuple.first
                        |> rectXs
                        |> Expect.equal [ 0, 100, 200 ]
            , test "what a frame read back: no change is no scroll" <|
                \_ -> Update.scrolledBy 120 120 |> Expect.equal Nothing
            , test "what a frame read back: the change is the browser's offset, rounded or not" <|
                \_ -> Update.scrolledBy 100 119.5 |> Expect.equal (Just 19.5)
            ]
        ]


{-| The boxes the drag knows for the cells, in the order of the group.
-}
rectsOf : Model -> List { x : Float, y : Float, width : Float, height : Float }
rectsOf model =
    case Maybe.map .input model.columnDrag.session of
        Just (Session.Pointing pointing) ->
            List.filterMap (\key -> Dict.get key pointing.rects) group

        _ ->
            []


rectXs : Model -> List Float
rectXs model =
    List.map .x (rectsOf model)


area : { left : Float, width : Float }
area =
    { left = 100, width = 800 }


group : List String
group =
    [ "a", "b", "c" ]


layout : Session.Layout
layout =
    { source = "a", order = group, fixed = [ False, False, False ], horizontal = True }


moved : Float -> Machine.Msg
moved x =
    Machine.PointerMoved { page = { x = x, y = 15 }, client = { x = x, y = 15 }, buttons = 1 }


pressed : Float -> Machine.State
pressed x =
    Machine.update
        (Machine.Press layout Session.Mouse { x = x, y = 15 } { x = x, y = 15 })
        (Machine.init "t-head")
        |> Tuple.first


{-| A press that has moved far enough to be a drag; the boxes of the cells have
arrived.
-}
lifted : Float -> Machine.State
lifted x =
    let
        state =
            pressed 50

        measured =
            case state.session of
                Just session ->
                    List.foldl
                        (\( i, id ) current ->
                            Machine.update
                                (Machine.Measured session.serial id (Ok { x = toFloat (100 * i), y = 0, width = 100, height = 30 }))
                                current
                                |> Tuple.first
                        )
                        state
                        (List.indexedMap Tuple.pair group)

                Nothing ->
                    state
    in
    Machine.update (moved x) measured |> Tuple.first


released : Machine.State -> Machine.State
released state =
    Machine.update Machine.Cancel state |> Tuple.first


serialOf : Machine.State -> Int
serialOf state =
    Maybe.map .serial state.session |> Maybe.withDefault -1


serial : Int
serial =
    serialOf (lifted 900)


{-| What the press of a scrolling (True) or pinned (False) column knew.
-}
dragStart : Bool -> Types.ColumnDragStart
dragStart scrolls =
    { control = "t-sort-a"
    , columns = group
    , scrolls = scrolls
    , edges = { start = Nothing, end = Nothing, endInset = 0 }
    }


{-| A table with a header drag going on, its loop not running.
-}
dragging : Bool -> Model
dragging scrolls =
    case State.init "t" of
        Types.State model ->
            { model | columnDrag = lifted 900, dragStart = Just (dragStart scrolls) }


{-| A table whose loop runs for the drag going on.
-}
running : Model
running =
    let
        model =
            dragging True
    in
    { model | edgeLoop = Just serial }
