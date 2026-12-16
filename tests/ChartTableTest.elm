module ChartTableTest exposing (suite)

{-| The visually hidden data table of Klar.Chart: one table with a row per category,
up to 1000 rows, so a screen reader's table keys reach every row (a week of hourly
points is 168 rows); past 1000 it holds the first 1000 and ends with how many rows
it leaves out. There is no disclosure and no second table.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Picked Int


{-| A line of `n` points, titled "Orders", in a language.
-}
lineOf : Locale -> Int -> Html Msg
lineOf locale n =
    Chart.line
        [ Chart.title "Orders"
        , Chart.onSelect Picked
        , Chart.settings (Settings.withLocale locale Settings.default)
        ]
        [ Chart.series "Orders" (List.map (\i -> toFloat (modBy 9 i)) (List.range 0 (n - 1))) ]


hidden : Html Msg -> Query.Single Msg
hidden html =
    html |> Query.fromHtml |> Query.find [ Selector.tag "div", Selector.class "klar-sr-only", Selector.containing [ Selector.tag "table" ] ]


tables : Html Msg -> Query.Multiple Msg
tables html =
    html |> hidden |> Query.findAll [ Selector.tag "table" ]


bodyRows : Html Msg -> Query.Multiple Msg
bodyRows html =
    html |> hidden |> Query.find [ Selector.tag "tbody" ] |> Query.findAll [ Selector.tag "tr" ]


noDisclosure : Html Msg -> Expect.Expectation
noDisclosure html =
    html |> Query.fromHtml |> Query.findAll [ Selector.tag "details" ] |> Query.count (Expect.equal 0)


noFoot : Html Msg -> Expect.Expectation
noFoot html =
    html |> Query.fromHtml |> Query.findAll [ Selector.tag "tfoot" ] |> Query.count (Expect.equal 0)


suite : Test
suite =
    describe "Klar.Chart hidden data table"
        [ test "a week of hourly points (168): one table of 168 rows, no disclosure, nothing left out" <|
            \_ ->
                lineOf Locale.en 168
                    |> Expect.all
                        [ tables >> Query.count (Expect.equal 1)
                        , bodyRows >> Query.count (Expect.equal 168)
                        , noDisclosure
                        , noFoot
                        ]
        , test "the 168th point is the last row, in order" <|
            \_ ->
                lineOf Locale.en 168
                    |> bodyRows
                    |> Query.index -1
                    |> Query.find [ Selector.tag "th" ]
                    |> Query.has [ Selector.exactText "168" ]
        , test "the row after the old cap of 120 is in the same table" <|
            \_ ->
                lineOf Locale.en 168
                    |> bodyRows
                    |> Query.index 120
                    |> Query.find [ Selector.tag "th" ]
                    |> Query.has [ Selector.exactText "121" ]
        , test "the table keeps the chart's name as its caption" <|
            \_ ->
                lineOf Locale.en 168
                    |> hidden
                    |> Query.find [ Selector.tag "caption" ]
                    |> Query.has [ Selector.exactText "Orders" ]
        , test "1000 rows, the bound: all of them in one table, nothing left out" <|
            \_ ->
                lineOf Locale.en 1000
                    |> Expect.all
                        [ tables >> Query.count (Expect.equal 1)
                        , bodyRows >> Query.count (Expect.equal 1000)
                        , noDisclosure
                        , noFoot
                        ]
        , test "3000 rows: the first 1000 and a note of how many are left out" <|
            \_ ->
                lineOf Locale.en 3000
                    |> Expect.all
                        [ tables >> Query.count (Expect.equal 1)
                        , bodyRows >> Query.count (Expect.equal 1000)
                        , noDisclosure
                        , hidden >> Query.find [ Selector.tag "tfoot" ] >> Query.has [ Selector.exactText ("... and " ++ Format.int Locale.en 2000 ++ " more rows") ]
                        ]
        , test "in Norwegian: the note of the rows left out" <|
            \_ ->
                lineOf Locale.nb 3000
                    |> hidden
                    |> Query.find [ Selector.tag "tfoot" ]
                    |> Query.has [ Selector.exactText ("... og " ++ Format.int Locale.nb 2000 ++ " rader til") ]
        , test "a bar chart of 130 categories with no title: one table of 130 rows" <|
            \_ ->
                Chart.bar [] [ Chart.series "Late" (List.map toFloat (List.range 1 130)) ]
                    |> Expect.all
                        [ tables >> Query.count (Expect.equal 1)
                        , bodyRows >> Query.count (Expect.equal 130)
                        , noDisclosure
                        ]
        , test "showTable: the table is visible (klar-chart__table), the hidden class is gone, still one table" <|
            \_ ->
                let
                    shown =
                        Chart.bar [ Chart.title "Orders", Chart.showTable ] [ Chart.series "Orders" [ 1, 2, 3 ] ]
                            |> Query.fromHtml
                in
                Expect.all
                    [ Query.findAll [ Selector.class "klar-chart__table" ] >> Query.count (Expect.equal 1)
                    , Query.findAll [ Selector.class "klar-sr-only", Selector.containing [ Selector.tag "table" ] ] >> Query.count (Expect.equal 0)
                    , Query.findAll [ Selector.tag "table" ] >> Query.count (Expect.equal 1)
                    , Query.find [ Selector.tag "caption" ] >> Query.has [ Selector.exactText "Orders", Selector.class "klar-sr-only" ]
                    , Query.find [ Selector.class "klar-chart__table" ]
                        >> Query.has
                            [ Selector.attribute (Attr.attribute "role" "region")
                            , Selector.attribute (Attr.attribute "aria-label" "Orders")
                            , Selector.attribute (Attr.tabindex 0)
                            ]
                    , Query.findAll [ Selector.tag "tbody" ] >> Query.first >> Query.findAll [ Selector.tag "tr" ] >> Query.count (Expect.equal 3)
                    ]
                    shown
        , test "showTable on a line chart (whose hidden table is drawn lazily) is visible too" <|
            \_ ->
                Chart.line [ Chart.title "Orders", Chart.showTable ] [ Chart.series "Orders" [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-chart__table" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ Selector.tag "table" ] >> Query.count (Expect.equal 1)
                        ]
        , test "without showTable the table is hidden and there is no visible table class" <|
            \_ ->
                Chart.bar [ Chart.title "Orders" ] [ Chart.series "Orders" [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__table" ]
                    |> Query.count (Expect.equal 0)
        ]
