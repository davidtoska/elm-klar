module Page.PayBands.Order exposing (Problem, maxColumn, midColumn, minColumn, problems, recheck)

{-| The order of a band: minimum, midpoint, maximum. The grid checks one cell at a time, so the
page compares the cells of a row when it saves, and again after every later change of the rows it
marked: correcting one cell can put another in order.
-}

import Api.Pay exposing (Band)
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money


minColumn : Grid.ColumnId
minColumn =
    Grid.columnId "min"


midColumn : Grid.ColumnId
midColumn =
    Grid.columnId "mid"


maxColumn : Grid.ColumnId
maxColumn =
    Grid.columnId "max"


type alias Problem =
    { row : Band, column : Grid.ColumnId, problem : String }


{-| Two amounts in the wrong order are one problem, on the cell that was typed. When both were,
it is on the lower column.
-}
problems : Locale -> List (Grid.Change Int Band) -> List Problem
problems locale changes =
    let
        t nb en =
            Locale.pick locale { nb = nb, en = en }

        over a b =
            Maybe.map2 (\x y -> Money.compare x y == GT) a b |> Maybe.withDefault False

        pair change low high =
            if not (over low.amount high.amount) then
                []

            else if List.member high.column change.columns && not (List.member low.column change.columns) then
                [ { row = change.after, column = high.column, problem = high.problem } ]

            else
                [ { row = change.after, column = low.column, problem = low.problem } ]

        ofRow change =
            pair change
                { amount = change.after.min, column = minColumn, problem = t "Minimum kan ikke være over midtpunktet." "The minimum cannot be above the midpoint." }
                { amount = change.after.mid, column = midColumn, problem = t "Midtpunktet kan ikke være under minimum." "The midpoint cannot be below the minimum." }
                ++ pair change
                    { amount = change.after.mid, column = midColumn, problem = t "Midtpunktet kan ikke være over maksimum." "The midpoint cannot be above the maximum." }
                    { amount = change.after.max, column = maxColumn, problem = t "Maksimum kan ikke være under midtpunktet." "The maximum cannot be below the midpoint." }
    in
    List.concatMap ofRow changes


{-| The marks of the rows a save found in the wrong order, as the rows are now. While a cell is
open its text is half a number, so marks go away and no new one comes. `rejected` answers for whole
rows and skips a column the grid does not have, so a row in order is named with none of its own.
-}
recheck : Locale -> List (Grid.Attribute Int Band msg) -> List Int -> Grid.State Int -> { grid : Grid.State Int, wrong : List Problem }
recheck locale attributes ids grid =
    let
        changes =
            Grid.changes attributes grid |> List.filter (\change -> List.member change.id ids)

        marked =
            Grid.problems attributes grid

        stands found =
            Grid.editing Ids.int grid
                == Nothing
                || List.any (\p -> p.id == found.row.id && p.column == found.column) marked

        wrong =
            problems locale changes |> List.filter stands

        inOrder =
            changes
                |> List.filter (\change -> not (List.any (\p -> p.row.id == change.id) wrong))
                |> List.map (\change -> { row = change.after, column = Grid.columnId "none", problem = "" })
    in
    { grid = Grid.rejected attributes (wrong ++ inOrder) grid, wrong = wrong }
