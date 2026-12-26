module BandOrderTest exposing (suite)

import Api.Pay exposing (Band)
import Expect
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.Remote as Remote
import Page.PayBands.Order as Order exposing (maxColumn, midColumn, minColumn)
import Test exposing (Test, describe, test)


kroner : Int -> Maybe Money.Money
kroner n =
    Money.fromMinor Money.nok (n * 100)


bands : List Band
bands =
    [ Band 1 "design" 2 (kroner 522240) (kroner 614400) (kroner 737280) 1
    , Band 2 "design" 3 (kroner 600000) (kroner 700000) (kroner 800000) 1
    ]


attributes : List (Grid.Attribute Int Band ())
attributes =
    [ Grid.rowId Ids.int .id
    , Grid.remote (Remote.Loaded bands)
    , Grid.columns
        [ Grid.money Money.nok minColumn { header = "Minimum", get = .min, set = \v r -> { r | min = v } }
        , Grid.money Money.nok midColumn { header = "Midpoint", get = .mid, set = \v r -> { r | mid = v } }
        , Grid.money Money.nok maxColumn { header = "Maximum", get = .max, set = \v r -> { r | max = v } }
        ]
    ]


write : Int -> Grid.ColumnId -> String -> Grid.State Int -> Grid.State Int
write id column text =
    Grid.setCells attributes [ { id = id, column = column, text = text } ]


{-| A save that finds rows in the wrong order.
-}
save : Grid.State Int -> { grid : Grid.State Int, ids : List Int }
save grid =
    let
        wrong =
            Order.problems Locale.en (Grid.changes attributes grid)
    in
    { grid = Grid.rejected attributes wrong grid, ids = List.map (.row >> .id) wrong }


marks : Grid.State Int -> List ( Int, String, String )
marks grid =
    Grid.problems attributes grid |> List.map (\p -> ( p.id, Grid.columnName p.column, p.problem ))


after : (Grid.State Int -> Grid.State Int) -> { grid : Grid.State Int, ids : List Int } -> Grid.State Int
after change saved =
    Order.recheck Locale.en attributes saved.ids (change saved.grid) |> .grid


start : Grid.State Int
start =
    Grid.init "bands"


suite : Test
suite =
    describe "the order of a band"
        [ test "the mark stands on the cell that was typed, not on its neighbour" <|
            \_ ->
                start
                    |> write 1 midColumn "500000"
                    |> write 2 maxColumn "650000"
                    |> save
                    |> .grid
                    |> marks
                    |> Expect.equal
                        [ ( 1, "mid", "The midpoint cannot be below the minimum." )
                        , ( 2, "max", "The maximum cannot be below the midpoint." )
                        ]
        , test "a typed minimum is marked itself" <|
            \_ ->
                start |> write 1 minColumn "700000" |> save |> .grid |> marks |> Expect.equal [ ( 1, "min", "The minimum cannot be above the midpoint." ) ]
        , test "when both cells were typed, correcting the one without the mark frees the save" <|
            \_ ->
                let
                    saved =
                        start |> write 1 minColumn "550000" |> write 1 midColumn "500000" |> save

                    corrected =
                        after (write 1 midColumn "620000") saved
                in
                ( marks saved.grid, marks corrected, Grid.canSave attributes corrected )
                    |> Expect.equal ( [ ( 1, "min", "The minimum cannot be above the midpoint." ) ], [], True )
        , test "a corrected row leaves the mark of another row" <|
            \_ ->
                start
                    |> write 1 minColumn "550000"
                    |> write 1 midColumn "500000"
                    |> write 2 midColumn "900000"
                    |> save
                    |> after (write 1 midColumn "620000")
                    |> marks
                    |> Expect.equal [ ( 2, "mid", "The midpoint cannot be above the maximum." ) ]
        , test "a correction that breaks the other half of the band marks that half" <|
            \_ ->
                start
                    |> write 1 minColumn "550000"
                    |> write 1 midColumn "500000"
                    |> save
                    |> after (write 1 midColumn "800000")
                    |> marks
                    |> Expect.equal [ ( 1, "mid", "The midpoint cannot be above the maximum." ) ]
        , test "an undone correction is marked again" <|
            \_ ->
                let
                    saved =
                        start |> write 1 minColumn "550000" |> write 1 midColumn "500000" |> save

                    corrected =
                        after (write 1 midColumn "620000") saved
                in
                after Grid.undo { saved | grid = corrected }
                    |> marks
                    |> Expect.equal [ ( 1, "min", "The minimum cannot be above the midpoint." ) ]
        ]
