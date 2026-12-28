module ChartComboTest exposing (suite)

{-| The combo chart: bars and lines in one plot, the second axis, the legend, the
hidden table, the text alternative, the category buttons and the failed state.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Remote as Remote
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Picked Int
    | Retry


months : List String
months =
    [ "Jan", "Feb", "Mar", "Apr" ]


revenue : Chart.Series
revenue =
    Chart.series "Revenue" [ 120, 140, 90, 160 ] |> Chart.asBars


margin : Chart.Series
margin =
    Chart.series "Margin" [ 12, 15, 11, 18 ]


ariaLabel : String -> Selector.Selector
ariaLabel text =
    Selector.attribute (Attr.attribute "aria-label" text)


suite : Test
suite =
    describe "Chart.combo"
        [ test "a bar series and a line series are drawn in one plot" <|
            \_ ->
                Chart.combo [ Chart.categories months ] [ revenue, margin ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-chart__plot" ] >> Query.count (Expect.equal 1)
                        , Query.has [ Selector.class "klar-chart__bar" ]
                        , Query.has [ Selector.class "klar-chart__line" ]
                        ]
        , test "a secondary axis has its own labels, with the unit" <|
            \_ ->
                Chart.combo [ Chart.categories months, Chart.secondaryUnit "%" ] [ revenue, margin |> Chart.secondaryAxis ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__y2" ]
                    |> Query.has [ Selector.text "%" ]
        , test "without a secondary series there is no right axis" <|
            \_ ->
                Chart.combo [ Chart.categories months, Chart.secondaryUnit "%" ] [ revenue, margin ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__y2" ]
                    |> Query.count (Expect.equal 0)
        , test "when every series is secondary there is no right axis" <|
            \_ ->
                Chart.combo [ Chart.categories months ] [ margin |> Chart.secondaryAxis ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__y2" ]
                    |> Query.count (Expect.equal 0)
        , test "the table header of a secondary series carries its unit" <|
            \_ ->
                Chart.combo [ Chart.categories months, Chart.secondaryUnit "%" ] [ revenue, margin |> Chart.secondaryAxis ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.tag "th", Selector.text "Margin (%)" ]
                        , Query.has [ Selector.tag "th", Selector.text "Revenue" ]
                        ]
        , test "the legend shows a bar swatch and a line swatch" <|
            \_ ->
                Chart.combo [ Chart.categories months ] [ revenue, margin ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-chart__swatch--bar" ]
                        , Query.has [ Selector.class "klar-chart__swatch--line" ]
                        ]
        , test "stacked is ignored: bars sit side by side" <|
            \_ ->
                Chart.combo [ Chart.categories months, Chart.stacked ] [ revenue, Chart.series "Cost" [ 80, 90, 70, 100 ] |> Chart.asBars ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-chart__bar--stacked" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ Selector.class "klar-chart__lane" ] >> Query.count (Expect.equal 8)
                        ]
        , test "the text alternative names the chart, the series and the points" <|
            \_ ->
                Chart.combo [ Chart.title "T", Chart.categories months ] [ revenue, margin ]
                    |> Query.fromHtml
                    |> Query.has [ ariaLabel "Combo chart. T. 2 series, 4 points" ]
        , test "every category is a button that sends its index" <|
            \_ ->
                let
                    chart =
                        Chart.combo [ Chart.categories months, Chart.onSelect Picked ] [ revenue, margin ]
                            |> Query.fromHtml
                in
                Expect.all
                    [ Query.findAll [ Selector.tag "button", Selector.class "klar-chart__slot--button" ] >> Query.count (Expect.equal 4)
                    , Query.find [ Selector.tag "button", ariaLabel "Mar. Revenue: 90. Margin: 11" ]
                        >> Event.simulate Event.click
                        >> Event.expect (Picked 2)
                    ]
                    chart
        , test "a failed combo chart shows Try again, which sends onRetry" <|
            \_ ->
                Chart.comboRemote [ Chart.onRetry Retry ] (Remote.Failed (Remote.problem Remote.server))
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button", Selector.containing [ Selector.text "Try again" ] ]
                    |> Event.simulate Event.click
                    |> Event.expect Retry
        ]
