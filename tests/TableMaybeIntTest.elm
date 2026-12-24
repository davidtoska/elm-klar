module TableMaybeIntTest exposing (suite)

{-| `Table.maybeInt`: a whole number that may be missing. It is an `int` column where it has
a number, and as `maybeDate` where it has none.
-}

import Expect
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Table as Table exposing (Direction(..))
import Klar.Table.Columns as Columns
import Klar.Table.CsvRows as CsvRows
import Klar.Table.Types exposing (Column(..), ColumnId(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Applicant =
    { name : String, score : Maybe Int }


applicants : List Applicant
applicants =
    [ { name = "Ada", score = Nothing }
    , { name = "Bo", score = Just 1200 }
    , { name = "Cai", score = Just 0 }
    , { name = "Dag", score = Just 300 }
    ]


score : Table.ColumnId
score =
    Table.columnId "score"


view : List (Table.ColumnAttribute Applicant Table.Msg) -> Table.State String -> Query.Single Table.Msg
view attributes state =
    Table.view identity
        [ Table.columns [ Table.text (Table.columnId "name") "Name" .name [], Table.maybeInt score "Score" .score attributes ]
        , Table.remote (Remote.Loaded applicants)
        , Table.rowId Ids.string .name
        , Table.ariaLabel "Applicants"
        ]
        state
        |> Query.fromHtml


start : Table.State String
start =
    Table.init "applicants"


names : List String -> Query.Single msg -> Expect.Expectation
names expected html =
    let
        rows =
            Query.findAll [ Selector.class "klar-table__row" ] html
    in
    Expect.all
        ((\_ -> Query.count (Expect.equal (List.length expected)) rows)
            :: List.indexedMap (\index name -> \_ -> Query.index index rows |> Query.has [ Selector.text name ]) expected
        )
        ()


cellOf : Int -> Query.Single msg -> Query.Single msg
cellOf row html =
    html |> Query.findAll [ Selector.class "klar-table__row" ] |> Query.index row |> Query.findAll [ Selector.tag "td" ] |> Query.index 1


suite : Test
suite =
    describe "Klar.Table.maybeInt"
        [ test "a number is drawn as in int, a missing one as a dash" <|
            \_ ->
                Expect.all
                    [ cellOf 1 >> Query.has [ Selector.text "1,200" ]
                    , cellOf 2 >> Query.has [ Selector.text "0" ]
                    , cellOf 0 >> Query.has [ Selector.text "–" ]
                    , cellOf 0 >> Query.hasNot [ Selector.text "0" ]
                    ]
                    (view [] start)
        , test "it is right-aligned, as int" <|
            \_ -> view [] start |> cellOf 1 |> Query.has [ Selector.class "klar-table__td--right" ]
        , test "a missing number is last when the smallest comes first" <|
            \_ -> view [] (Table.setSort [ ( score, Ascending ) ] start) |> names [ "Cai", "Dag", "Bo", "Ada" ]
        , test "and when the largest comes first" <|
            \_ -> view [] (Table.setSort [ ( score, Descending ) ] start) |> names [ "Bo", "Dag", "Cai", "Ada" ]
        , test "no range finds a missing number" <|
            \_ -> view [ Table.filterRange ] (Table.setFilter score (Just (Table.Between (Just 0) (Just 500))) start) |> names [ "Cai", "Dag" ]
        , test "the average divides by the rows that have a number" <|
            \_ -> view [ Table.footerAverage ] start |> Query.find [ Selector.tag "tfoot" ] |> Query.has [ Selector.text "500" ]
        , test "the count and the smallest leave it out" <|
            \_ ->
                Expect.all
                    [ \_ -> view [ Table.footerCount ] start |> Query.find [ Selector.class "klar-table__aggregate" ] |> Query.has [ Selector.text "3" ]
                    , \_ -> view [ Table.footerMin ] start |> Query.find [ Selector.class "klar-table__aggregate" ] |> Query.has [ Selector.text "0" ]
                    ]
                    ()
        , test "the CSV export has a plain number or an empty field" <|
            \_ ->
                let
                    (Column column) =
                        Columns.maybeInt (ColumnId "score") "Score" .score []
                in
                CsvRows.csvText ';' [ column ] Locale.nb applicants |> Expect.equal (String.join "\u{000D}\n" [ "Score", "", "1200", "0", "300" ])
        ]
