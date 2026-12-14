module PermissionMatrixWindowTest exposing (suite)

{-| The window of role columns of a wide Klar.PermissionMatrix (`Klar.PermissionMatrix.Columns`):
the columns in view are always drawn, the window changes once per chunk of columns scrolled
(so most scroll events send nothing), and both of its ends change at the same offset.
-}

import Expect
import Klar.PermissionMatrix.Columns as Columns
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Klar.PermissionMatrix.Columns"
        [ spanTests
        , chunkTests
        , coverTests
        ]


{-| 500 columns of 132 pixels, seen in 1200 pixels: 11 columns in view (one cut at each edge).
-}
wide : { rowHeight : Int, viewport : Int, count : Int }
wide =
    { rowHeight = 132, viewport = 1200, count = 500 }


inView : Int
inView =
    11


{-| Every offset of a sweep from 0 to 66 000 pixels, 7 pixels at a time.
-}
sweep : List Float
sweep =
    List.range 0 (66000 // 7) |> List.map (\k -> toFloat (k * 7))


spanTests : Test
spanTests =
    describe "the columns drawn"
        [ test "at the start: the first chunk, the columns in view and 4 more" <|
            \_ ->
                Columns.span wide 0
                    |> Expect.equal { first = 0, end = 16 + inView + 4 }
        , test "within the first chunk the window does not change" <|
            \_ ->
                Columns.span wide (15 * 132 + 131)
                    |> Expect.equal (Columns.span wide 0)
        , test "at the second chunk both ends move by a chunk" <|
            \_ ->
                Columns.span wide (16 * 132)
                    |> Expect.equal { first = 12, end = 16 + 16 + inView + 4 }
        , test "at the far right the window ends at the last column" <|
            \_ ->
                Columns.span wide 1.0e9
                    |> Expect.equal { first = 480 - 4, end = 500 }
        , test "a negative offset (overscroll) is the start" <|
            \_ ->
                Columns.span wide -300
                    |> Expect.equal (Columns.span wide 0)
        , test "fewer columns than the view: all of them" <|
            \_ ->
                Columns.span { wide | count = 5 } 400
                    |> Expect.equal { first = 0, end = 5 }
        , test "no columns" <|
            \_ ->
                Columns.span { wide | count = 0 } 0
                    |> Expect.equal { first = 0, end = 0 }
        ]


chunkTests : Test
chunkTests =
    describe "the window moves in chunks"
        [ test "a sweep across every column changes the window once per chunk of 16 columns" <|
            \_ ->
                let
                    changes =
                        List.map (Columns.span wide) sweep
                            |> List.foldl
                                (\w ( previous, count ) ->
                                    if Just w == previous then
                                        ( previous, count )

                                    else
                                        ( Just w, count + 1 )
                                )
                                ( Nothing, 0 )
                            |> Tuple.second

                    -- the first column in view goes from 0 to 500 - 10 (the last screen)
                    chunks =
                        (500 - 10) // Columns.chunk + 1
                in
                changes |> Expect.equal chunks
        , test "the start and the end of the window change at the same offset" <|
            \_ ->
                let
                    windows =
                        List.map (Columns.span wide) sweep

                    oneEndOnly =
                        List.map2
                            (\a b -> (a.first /= b.first) /= (a.end /= b.end) && b.end < 500)
                            windows
                            (List.drop 1 windows)
                in
                List.filter identity oneEndOnly |> Expect.equal []
        , test "the window always starts at a chunk less the overscan, or at 0" <|
            \_ ->
                List.map (Columns.span wide) sweep
                    |> List.filter (\w -> w.first /= 0 && modBy Columns.chunk (w.first + Columns.overscan) /= 0)
                    |> Expect.equal []
        ]


coverTests : Test
coverTests =
    describe "the columns in view are always drawn"
        [ test "for every offset of a sweep, every column in view (and the overscan) is in the window" <|
            \_ ->
                sweep
                    |> List.filter
                        (\left ->
                            let
                                w =
                                    Columns.span wide left

                                firstInView =
                                    floor (left / 132)

                                lastInView =
                                    min 499 (floor ((left + 1200) / 132))
                            in
                            not
                                (w.first
                                    <= max 0 (firstInView - Columns.overscan)
                                    && w.end
                                    > min 499 (lastInView + Columns.overscan)
                                )
                        )
                    |> Expect.equal []
        , test "never more than a chunk, the columns in view and twice the overscan are drawn" <|
            \_ ->
                List.map (Columns.span wide) sweep
                    |> List.filter (\w -> w.end - w.first > Columns.chunk + inView + 2 * Columns.overscan)
                    |> Expect.equal []
        , test "the same with narrow columns in a wide box (before the box is measured)" <|
            \_ ->
                let
                    geometry =
                        { rowHeight = 108, viewport = 2560, count = 200 }
                in
                List.range 0 400
                    |> List.map (\k -> toFloat (k * 53))
                    |> List.filter
                        (\left ->
                            let
                                w =
                                    Columns.span geometry left

                                farthest =
                                    toFloat (200 * 108 - 2560)

                                offset =
                                    min farthest left

                                firstInView =
                                    floor (offset / 108)

                                lastInView =
                                    min 199 (floor ((offset + 2560) / 108))
                            in
                            not (w.first <= firstInView && w.end > lastInView)
                        )
                    |> Expect.equal []
        ]
