module Klar.Table.CsvRows exposing (..)

{-| Pure column-to-CSV assembly and export filename suffixes, without table rendering.
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Table.ColumnLogic exposing (exportValue, findColumn)
import Klar.Table.Csv as Csv
import Klar.Table.Types exposing (ColumnConfig)


{-| The columns of the CSV file: the visible exported columns, in their order. When
the rows are grouped (`groupColumn`, the id of `groupBy` in client mode) by a column
that is hidden, that column comes first: on screen its value is on the group row,
and a flat file has no group rows, so it would otherwise be lost.
-}
exportedColumns : Maybe String -> List (ColumnConfig row msg) -> List (ColumnConfig row msg) -> List (ColumnConfig row msg)
exportedColumns groupColumn allColumns visible =
    let
        shown =
            List.filter .exported visible
    in
    case groupColumn |> Maybe.andThen (\colId -> findColumn colId allColumns) of
        Just col ->
            if col.exported && not (List.any (\c -> c.id == col.id) visible) then
                col :: shown

            else
                shown

        Nothing ->
            shown


{-| The CSV text of some rows: a line of titles, then a line per row with the
exported values of these columns.
-}
csvText : Char -> List (ColumnConfig row msg) -> Locale -> List row -> String
csvText separator exported loc someRows =
    Csv.encode separator
        (List.map .title exported
            :: List.map (\row -> List.map (\col -> exportValue loc col row) exported) someRows
        )


{-| "orders.csv" + "-selected" = "orders-selected.csv" (the suffix is "-valgte" in
Norwegian)
-}
withSuffix : String -> String -> String
withSuffix suffix filename =
    if String.isEmpty suffix then
        filename

    else
        case List.reverse (String.split "." filename) of
            extension :: ((_ :: _) as restReversed) ->
                String.join "." (List.reverse restReversed) ++ suffix ++ "." ++ extension

            _ ->
                filename ++ suffix
