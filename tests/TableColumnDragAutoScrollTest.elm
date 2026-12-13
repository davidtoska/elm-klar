module TableColumnDragAutoScrollTest exposing (suite)

{-| A header dragged toward the edge of the scroll area scrolls the table sideways.
The measuring and the scrolling are `Browser.Dom` tasks that a test cannot run, so
these tests cover what decides them: how far the area moves for a pointer position,
where the offset stops, and when a step of the drag asks for a look at the edges at
all (a lifted mouse drag that moves, and never after the release).
-}

import Expect
import Klar.Sortable.Machine as Machine
import Klar.Sortable.Session as Session
import Klar.Table.Update as Update
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Klar.Table column drag auto-scroll"
        [ describe "the step for a pointer position"
            [ test "the middle of the area does not scroll" <|
                \_ -> Update.edgeDelta area 500 |> Expect.equal 0
            , test "just inside the left strip scrolls left by a little" <|
                \_ -> Update.edgeDelta area 139 |> Expect.within (Expect.Absolute 0.01) -1.675
            , test "the left edge scrolls left by the most" <|
                \_ -> Update.edgeDelta area 100 |> Expect.equal -28
            , test "the right edge scrolls right by the most" <|
                \_ -> Update.edgeDelta area 900 |> Expect.equal 28
            , test "a pointer outside the area keeps the maximum step" <|
                \_ -> Update.edgeDelta area 1200 |> Expect.equal 28
            , test "the strip ends at its width: one pixel further in does not scroll" <|
                \_ -> Update.edgeDelta area 140 |> Expect.equal 0
            , test "the step grows toward the edge" <|
                \_ -> Expect.greaterThan (Update.edgeDelta area 880) (Update.edgeDelta area 895)
            , test "a very narrow area has a narrow strip, and a pointer in its middle stays" <|
                \_ -> Update.edgeDelta { left = 0, width = 60 } 30 |> Expect.equal 0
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
        , describe "when a step of the drag looks at the edges"
            [ test "a pointer move of a lifted drag does" <|
                \_ -> Update.autoScrollWanted (moved 900) (lifted 900) |> Expect.equal True
            , test "a pointer move before the press is a drag does not" <|
                \_ -> Update.autoScrollWanted (moved 52) (pressed 50) |> Expect.equal False
            , test "a drop does not: the scrolling stops with the release" <|
                \_ -> Update.autoScrollWanted (Machine.Drop group) (lifted 900) |> Expect.equal False
            , test "a move after the release (no session) does not" <|
                \_ ->
                    Update.autoScrollWanted (moved 900) (released (lifted 900))
                        |> Expect.equal False
            , test "Escape (cancel) does not" <|
                \_ -> Update.autoScrollWanted Machine.Cancel (lifted 900) |> Expect.equal False
            , test "a key step of a keyboard move does not" <|
                \_ -> Update.autoScrollWanted (Machine.Step 1) (lifted 900) |> Expect.equal False
            ]
        ]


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
