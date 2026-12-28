module TableRenderersTest exposing (suite)

{-| The dashboard cell renderers of `Klar.Table`: `progress` (a percentage from 0
to 100 as a bar and its text) and `trend` (a sparkline of each row's numbers).
Markup, clamping, NaN and infinities, rounding, sorting, the range filter, the
footers, search, CSV values, the virtual table and the built-in language.
-}

import Expect
import Html exposing (Html)
import Html.Attributes
import Klar.Locale as Locale
import Klar.Remote exposing (Remote(..))
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Table.ColumnLogic as Logic
import Klar.Table.Columns as Columns
import Klar.Table.Types as Types exposing (ColumnConfig, ColumnId(..))
import Support.Ids as Ids
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Warehouse =
    { code : String, fill : Float, orders : List Float }


warehouses : List Warehouse
warehouses =
    [ { code = "OSL", fill = 62.5, orders = [ 3, 5, 4, 8 ] }
    , { code = "BGO", fill = 140, orders = [ 1.5, 2 ] }
    , { code = "TRD", fill = 0 / 0, orders = [] }
    , { code = "SVG", fill = -20, orders = [ 7 ] }
    , { code = "TOS", fill = 99.6, orders = [ 10, 12 ] }
    ]


fill : Table.ColumnId
fill =
    Table.columnId "fill"


orders : Table.ColumnId
orders =
    Table.columnId "orders"


{-| The table with extra attributes of the progress column, of the trend column
and of the table.
-}
tableWith :
    { progress : List (Table.ColumnAttribute Warehouse Table.Msg)
    , trend : List (Table.ColumnAttribute Warehouse Table.Msg)
    , table : List (Table.Attribute String Warehouse Table.Msg)
    }
    -> Table.State String
    -> Html Table.Msg
tableWith extra state =
    Table.view identity
        ([ Table.columns
            [ Table.text (Table.columnId "code") "Code" .code []
            , Table.progress fill "Fill rate" .fill (Table.filterRange :: extra.progress)
            , Table.trend orders "Orders" .orders extra.trend
            ]
         , Table.remote (Loaded warehouses)
         , Table.rowId Ids.strings .code
         , Table.ariaLabel "Warehouses"
         ]
            ++ extra.table
        )
        state


plain : { progress : List a, trend : List b, table : List c }
plain =
    { progress = [], trend = [], table = [] }


table : List (Table.Attribute String Warehouse Table.Msg) -> Table.State String -> Html Table.Msg
table attributes =
    tableWith { plain | table = attributes }


start : Table.State String
start =
    Table.init "stock"


rowIn : Html Table.Msg -> Int -> Query.Single Table.Msg
rowIn html index =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.id ("stock-row-" ++ String.fromInt index) ]


row : Int -> Table.State String -> Query.Single Table.Msg
row index state =
    rowIn (table [] state) index


{-| The rows hold exactly these codes, from the top.
-}
codesAre : List String -> Html Table.Msg -> Expect.Expectation
codesAre codes html =
    Expect.all
        ((\h -> Query.fromHtml h |> Query.findAll [ Selector.class "klar-table__row" ] |> Query.count (Expect.equal (List.length codes)))
            :: List.indexedMap (\i code -> \h -> rowIn h i |> Query.has [ Selector.text code ]) codes
        )
        html


footer : Html Table.Msg -> Query.Single Table.Msg
footer html =
    Query.fromHtml html |> Query.find [ Selector.tag "tfoot" ]


ariaLabel : String -> Selector.Selector
ariaLabel text =
    Selector.attribute (Html.Attributes.attribute "aria-label" text)


nb : Table.Attribute String Warehouse Table.Msg
nb =
    Table.settings (Settings.withLocale Locale.nb Settings.default)


configOf : Types.Column row msg -> ColumnConfig row msg
configOf (Types.Column config) =
    config


progressConfig : ColumnConfig Warehouse msg
progressConfig =
    configOf (Columns.progress (ColumnId "fill") "Fill rate" .fill [])


trendConfig : ColumnConfig Warehouse msg
trendConfig =
    configOf (Columns.trend (ColumnId "orders") "Orders" .orders [])


exported : ColumnConfig Warehouse msg -> Locale.Locale -> Int -> String
exported config loc index =
    warehouses
        |> List.drop index
        |> List.head
        |> Maybe.map (Logic.exportValue loc config)
        |> Maybe.withDefault "?"


one : Float -> List Float -> Warehouse
one value series =
    { code = "X", fill = value, orders = series }


suite : Test
suite =
    describe "Table cell renderers"
        [ describe "Table.progress"
            [ test "draws a hidden Progress bar and the visible percentage, rounded down" <|
                \_ ->
                    row 0 start
                        |> Query.find [ Selector.class "klar-table__meter" ]
                        |> Expect.all
                            [ Query.find [ Selector.class "klar-table__meter-value" ] >> Query.has [ Selector.text "62%" ]
                            , Query.find [ Selector.class "klar-table__meter-bar" ] >> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-hidden" "true") ]
                            , Query.find [ Selector.class "klar-progress" ] >> Query.has [ Selector.class "klar-progress--sm" ]
                            ]
            , test "a percentage above 100 is clamped to 100%" <|
                \_ ->
                    row 1 start |> Query.find [ Selector.class "klar-table__meter-value" ] |> Query.has [ Selector.text "100%" ]
            , test "a percentage below 0 is clamped to 0%" <|
                \_ ->
                    row 3 start |> Query.find [ Selector.class "klar-table__meter-value" ] |> Query.has [ Selector.text "0%" ]
            , test "99.6 reads 99%: only a full bar reads 100%" <|
                \_ ->
                    row 4 start |> Query.find [ Selector.class "klar-table__meter-value" ] |> Query.has [ Selector.text "99%" ]
            , test "NaN is a dash, with no bar" <|
                \_ ->
                    row 2 start
                        |> Expect.all
                            [ Query.hasNot [ Selector.class "klar-table__meter" ]
                            , Query.has [ Selector.class "klar-table__empty" ]
                            ]
            , test "the text follows the table's language" <|
                \_ ->
                    rowIn (table [ nb ] start) 0
                        |> Query.find [ Selector.class "klar-table__meter-value" ]
                        |> Query.has [ Selector.text "62\u{00A0}%" ]
            , test "the float margin: 0.29 * 100 reads 29%, not 28%" <|
                \_ -> Columns.progressText Locale.en (0.29 * 100) |> Expect.equal "29%"
            , test "infinities are clamped, NaN has no number" <|
                \_ ->
                    progressConfig.number
                        |> Maybe.map (\toNumber -> List.map (\v -> toNumber (one v [])) [ 1 / 0, -1 / 0, 0 / 0 ])
                        |> Expect.equal (Just [ Just 100, Just 0, Nothing ])
            , test "the number for sorting, filters and footers is the clamped percentage" <|
                \_ ->
                    progressConfig.number
                        |> Maybe.map (\toNumber -> List.map toNumber warehouses)
                        |> Expect.equal (Just [ Just 62.5, Just 100, Nothing, Just 0, Just 99.6 ])
            , test "sorts ascending by the clamped percentage, NaN last" <|
                \_ ->
                    table [] (Table.setSort [ ( fill, Table.Ascending ) ] start)
                        |> codesAre [ "SVG", "OSL", "TOS", "BGO", "TRD" ]
            , test "and descending, NaN still last" <|
                \_ ->
                    table [] (Table.setSort [ ( fill, Table.Descending ) ] start)
                        |> codesAre [ "BGO", "TOS", "OSL", "SVG", "TRD" ]
            , test "the range filter takes percentages: 50 to 70 keeps OSL only" <|
                \_ ->
                    table [] (Table.setFilter fill (Just (Table.Between (Just 50) (Just 70))) start)
                        |> codesAre [ "OSL" ]
            , test "footerAverage is a percentage with one decimal" <|
                \_ ->
                    -- (62.5 + 100 + 0 + 99.6) / 4 = 65.525
                    tableWith { plain | progress = [ Table.footerAverage ] } start
                        |> footer
                        |> Query.has [ Selector.text "65.5%" ]
            , test "footerMax is rounded down like the cells" <|
                \_ ->
                    tableWith { plain | progress = [ Table.footerMax ], table = [ Table.rowFilter (\w -> w.code /= "BGO") ] } start
                        |> footer
                        |> Query.has [ Selector.text "99%" ]
            , test "footerMin is a percentage" <|
                \_ ->
                    tableWith { plain | progress = [ Table.footerMin ] } start
                        |> footer
                        |> Query.has [ Selector.text "0%" ]
            , test "footerSum is ignored" <|
                \_ ->
                    tableWith { plain | progress = [ Table.footerSum ] } start
                        |> footer
                        |> Query.hasNot [ Selector.class "klar-table__aggregate" ]
            , test "the search box skips the column" <|
                \_ ->
                    table [ Table.searchable ] (Table.setSearch "62" start)
                        |> codesAre []
            , test "unless it has includeInSearch" <|
                \_ ->
                    tableWith { plain | progress = [ Table.includeInSearch ], table = [ Table.searchable ] } (Table.setSearch "62" start)
                        |> codesAre [ "OSL" ]
            , test "CSV writes the percentage as a plain number" <|
                \_ ->
                    List.map (exported progressConfig Locale.en) [ 0, 1, 2, 3, 4 ]
                        |> Expect.equal [ "62.5", "100", "", "0", "99.6" ]
            , test "CSV uses the locale's decimal separator" <|
                \_ -> exported progressConfig Locale.nb 0 |> Expect.equal "62,5"
            , test "a negative zero is exported as 0" <|
                \_ -> Logic.exportValue Locale.en progressConfig (one -0.0 []) |> Expect.equal "0"
            , test "works in a virtual table" <|
                \_ ->
                    table [ Table.virtual ] start
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-table__meter" ]
                        |> Query.count (Expect.equal 4)
            ]
        , describe "Table.trend"
            [ test "draws a sparkline named Trend with a summary of its numbers" <|
                \_ ->
                    row 0 start
                        |> Query.find [ Selector.class "klar-chart-spark" ]
                        |> Query.has
                            [ Selector.attribute (Html.Attributes.attribute "role" "img")
                            , ariaLabel "Trend: 4 points, low 3, high 8, from 3 to 8"
                            ]
            , test "the summary follows the table's language" <|
                \_ ->
                    rowIn (table [ nb ] start) 1
                        |> Query.find [ Selector.class "klar-chart-spark" ]
                        |> Query.has [ ariaLabel "Trend: 2 punkter, lavest 1,5, høyest 2, fra 1,5 til 2" ]
            , test "a row without numbers shows a dash" <|
                \_ ->
                    row 2 start
                        |> Expect.all
                            [ Query.hasNot [ Selector.class "klar-chart-spark" ]
                            , Query.has [ Selector.class "klar-table__empty" ]
                            ]
            , test "a single number draws no line, as Stat.trend" <|
                \_ ->
                    row 3 start
                        |> Expect.all
                            [ Query.hasNot [ Selector.class "klar-chart-spark" ]
                            , Query.has [ Selector.class "klar-table__empty" ]
                            ]
            , test "is not sortable" <|
                \_ ->
                    case trendConfig.sortBy of
                        Types.NotSortable ->
                            Expect.pass

                        _ ->
                            Expect.fail "a trend column should not sort by default"
            , test "sortNumber sorts it by a number of your own" <|
                \_ ->
                    tableWith { plain | trend = [ Table.sortNumber (.orders >> List.sum) ] } (Table.setSort [ ( orders, Table.Ascending ) ] start)
                        |> codesAre [ "TRD", "BGO", "SVG", "OSL", "TOS" ]
            , test "the search box skips it" <|
                \_ ->
                    table [ Table.searchable ] (Table.setSearch "Trend" start)
                        |> codesAre []
            , test "CSV writes the numbers separated by spaces" <|
                \_ ->
                    List.map (exported trendConfig Locale.en) [ 0, 1, 2 ]
                        |> Expect.equal [ "3 5 4 8", "1.5 2", "" ]
            , test "CSV uses the locale's decimal separator" <|
                \_ -> exported trendConfig Locale.nb 1 |> Expect.equal "1,5 2"
            , test "NaN and infinities are left out of the export, and -0 is 0" <|
                \_ ->
                    Logic.exportValue Locale.en trendConfig (one 0 [ 1, 0 / 0, 1 / 0, -0.0, 2 ])
                        |> Expect.equal "1 0 2"
            ]
        ]
