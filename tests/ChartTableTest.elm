module ChartTableTest exposing (suite)

{-| The visually hidden data table of Klar.Chart: its first 120 rows are a table of
their own; the rows after them, up to 1000 in all, are a second table inside a native
`<details>` ("Show 880 more rows") that a screen reader opens; past 1000 the second
table ends with how many rows are left out. The summary is out of the Tab order.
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


tables : Html Msg -> Query.Multiple Msg
tables html =
    html |> Query.fromHtml |> Query.find [ Selector.tag "div", Selector.class "klar-sr-only", Selector.containing [ Selector.tag "table" ] ] |> Query.findAll [ Selector.tag "table" ]


bodyRows : Query.Single Msg -> Query.Multiple Msg
bodyRows table =
    table |> Query.find [ Selector.tag "tbody" ] |> Query.findAll [ Selector.tag "tr" ]


details : Html Msg -> Query.Single Msg
details html =
    html |> Query.fromHtml |> Query.find [ Selector.tag "details" ]


suite : Test
suite =
    describe "Klar.Chart hidden data table"
        [ test "120 rows or fewer: one table and no disclosure" <|
            \_ ->
                lineOf Locale.en 120
                    |> Expect.all
                        [ tables >> Query.count (Expect.equal 1)
                        , Query.fromHtml >> Query.findAll [ Selector.tag "details" ] >> Query.count (Expect.equal 0)
                        , Query.fromHtml >> Query.findAll [ Selector.tag "tfoot" ] >> Query.count (Expect.equal 0)
                        ]
        , test "300 rows: 120 in the first table, the other 180 behind the disclosure" <|
            \_ ->
                lineOf Locale.en 300
                    |> Expect.all
                        [ tables >> Query.count (Expect.equal 2)
                        , tables >> Query.first >> bodyRows >> Query.count (Expect.equal 120)
                        , details >> Query.find [ Selector.tag "table" ] >> bodyRows >> Query.count (Expect.equal 180)
                        , details >> Query.find [ Selector.tag "summary" ] >> Query.has [ Selector.exactText "Show 180 more rows" ]
                        , details >> Query.find [ Selector.tag "caption" ] >> Query.has [ Selector.exactText "Orders. Rows 121 to 300" ]
                        , -- nothing is left out, so no "and N more rows"
                          Query.fromHtml >> Query.findAll [ Selector.tag "tfoot" ] >> Query.count (Expect.equal 0)
                        ]
        , test "the rows behind the disclosure are the rows after the first 120, in order" <|
            \_ ->
                lineOf Locale.en 300
                    |> details
                    |> Query.find [ Selector.tag "tbody" ]
                    |> Query.findAll [ Selector.tag "tr" ]
                    |> Query.first
                    |> Query.find [ Selector.tag "th" ]
                    |> Query.has [ Selector.exactText "121" ]
        , test "the summary is out of the Tab order: it is visually hidden" <|
            \_ ->
                lineOf Locale.en 300
                    |> details
                    |> Query.find [ Selector.tag "summary" ]
                    |> Query.has [ Selector.attribute (Attr.tabindex -1) ]
        , test "the browser owns the disclosure: Elm never writes open" <|
            \_ ->
                lineOf Locale.en 300
                    |> details
                    |> Query.hasNot [ Selector.attribute (Attr.attribute "open" "") ]
        , test "121 rows: one more row, in the singular" <|
            \_ ->
                lineOf Locale.en 121
                    |> details
                    |> Query.find [ Selector.tag "summary" ]
                    |> Query.has [ Selector.exactText "Show 1 more row" ]
        , test "3000 rows: the disclosure holds rows 121 to 1000 and says how many are left out" <|
            \_ ->
                lineOf Locale.en 3000
                    |> Expect.all
                        [ details >> Query.find [ Selector.tag "table" ] >> bodyRows >> Query.count (Expect.equal 880)
                        , details >> Query.find [ Selector.tag "summary" ] >> Query.has [ Selector.exactText "Show 880 more rows" ]
                        , details >> Query.find [ Selector.tag "caption" ] >> Query.has [ Selector.exactText ("Orders. Rows 121 to " ++ Format.int Locale.en 1000) ]
                        , details >> Query.find [ Selector.tag "tfoot" ] >> Query.has [ Selector.exactText ("... and " ++ Format.int Locale.en 2000 ++ " more rows") ]
                        ]
        , test "in Norwegian: the summary, the caption and the note" <|
            \_ ->
                lineOf Locale.nb 3000
                    |> Expect.all
                        [ details >> Query.find [ Selector.tag "summary" ] >> Query.has [ Selector.exactText "Vis 880 rader til" ]
                        , details >> Query.find [ Selector.tag "caption" ] >> Query.has [ Selector.exactText ("Orders. Rad 121 til " ++ Format.int Locale.nb 1000) ]
                        , details >> Query.find [ Selector.tag "tfoot" ] >> Query.has [ Selector.exactText ("... og " ++ Format.int Locale.nb 2000 ++ " rader til") ]
                        ]
        , test "in Norwegian, one row: the singular" <|
            \_ ->
                lineOf Locale.nb 121
                    |> details
                    |> Query.find [ Selector.tag "summary" ]
                    |> Query.has [ Selector.exactText "Vis 1 rad til" ]
        , test "a chart with no title or ariaLabel captions the rest with the rows alone" <|
            \_ ->
                Chart.bar [] [ Chart.series "Late" (List.map toFloat (List.range 1 130)) ]
                    |> details
                    |> Query.find [ Selector.tag "caption" ]
                    |> Query.has [ Selector.exactText "Rows 121 to 130" ]
        ]
