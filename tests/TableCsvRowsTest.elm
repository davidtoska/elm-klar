module TableCsvRowsTest exposing (suite)

import Expect
import Klar.Locale as Locale
import Klar.Table.Columns as Columns
import Klar.Table.CsvRows as CsvRows
import Klar.Table.Types exposing (Column(..), ColumnId(..))
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Pure table CSV rows"
        [ test "export values replace displayed values and retain formula protection" <|
            \_ ->
                let
                    (Column column) =
                        Columns.text (ColumnId "value") "Value" identity [ Columns.exportAs (always "=1+1") ]
                in
                Expect.equal (String.join "\u{000D}\n" [ "Value", "'=1+1" ]) (CsvRows.csvText ';' [ column ] Locale.en [ "Displayed" ])
        , test "a hidden groupBy column is exported first; a visible one keeps its place" <|
            \_ ->
                let
                    (Column status) =
                        Columns.text (ColumnId "status") "Status" identity [ Columns.hiddenByDefault ]

                    (Column order) =
                        Columns.text (ColumnId "id") "Order" identity []

                    (Column total) =
                        Columns.text (ColumnId "total") "Total" identity []

                    ids =
                        List.map .id
                in
                Expect.equal
                    [ [ "status", "id", "total" ]
                    , [ "id", "status", "total" ]
                    , [ "id", "total" ]
                    , [ "id", "total" ]
                    ]
                    [ ids (CsvRows.exportedColumns (Just "status") [ status, order, total ] [ order, total ])
                    , ids (CsvRows.exportedColumns (Just "status") [ status, order, total ] [ order, status, total ])
                    , ids (CsvRows.exportedColumns Nothing [ status, order, total ] [ order, total ])
                    , ids (CsvRows.exportedColumns (Just "missing") [ status, order, total ] [ order, total ])
                    ]
        , test "selection suffixes preserve multi-part extensions and extensionless names" <|
            \_ ->
                Expect.equal [ "orders.archive-selected.csv", "orders-selected" ] (List.map (CsvRows.withSuffix "-selected") [ "orders.archive.csv", "orders" ])
        ]
