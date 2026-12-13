module ChartTrendTest exposing (suite)

{-| The trend note: a visually hidden paragraph that says in words what each series
does (first and last value, lowest and highest with their category), between the
plot and the data table of a line, bar, combo or heat map chart.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Chart.Config as Config
import Klar.Chart.Heatmap as Heatmap
import Klar.Chart.Texts as Texts
import Klar.Chart.Types as Types
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


note : String -> Query.Single msg -> Expect.Expectation
note text html =
    html
        |> Query.find [ Selector.tag "p", Selector.class "klar-sr-only" ]
        |> Query.has [ Selector.text text ]


unwrapGrid : { rows : List String, columns : List String, cells : List (List (Maybe Float)) } -> Types.Grid
unwrapGrid =
    Types.Grid


months : List String
months =
    [ "Jan", "Feb", "Mar", "Apr" ]


suite : Test
suite =
    describe "Klar.Chart trend note"
        [ describe "Texts.trendSentence"
            [ test "a sequence says where it starts and ends, then its extremes" <|
                \_ ->
                    Texts.trendSentence Locale.en
                        { name = "Revenue"
                        , ends = Just { first = "12 (Jan)", last = "25 (Apr)" }
                        , low = "9 (Mar)"
                        , high = "25 (Apr)"
                        , single = False
                        }
                        |> Expect.equal "Revenue: from 12 (Jan) to 25 (Apr), low 9 (Mar), high 25 (Apr)."
            , test "Norwegian words" <|
                \_ ->
                    Texts.trendSentence Locale.nb
                        { name = "Omsetning"
                        , ends = Just { first = "12 (jan)", last = "25 (apr)" }
                        , low = "9 (mar)"
                        , high = "25 (apr)"
                        , single = False
                        }
                        |> Expect.equal "Omsetning: fra 12 (jan) til 25 (apr), lavest 9 (mar), høyest 25 (apr)."
            , test "without a name the sentence starts with a capital" <|
                \_ ->
                    Texts.trendSentence Locale.en { name = "", ends = Nothing, low = "2", high = "12", single = False }
                        |> Expect.equal "Low 2, high 12."
            , test "a single value is only that value" <|
                \_ ->
                    Texts.trendSentence Locale.en { name = "Orders", ends = Nothing, low = "3 (Jan)", high = "3 (Jan)", single = True }
                        |> Expect.equal "Orders: 3 (Jan)."
            , test "a value without a category has no parentheses" <|
                \_ -> Texts.valueIn "3" "" |> Expect.equal "3"
            ]
        , describe "line"
            [ test "each series says its first, last, lowest and highest value" <|
                \_ ->
                    Chart.line [ Chart.categories months ]
                        [ Chart.series "Revenue" [ 12, 18, 9, 25 ] ]
                        |> Query.fromHtml
                        |> note "Revenue: from 12 (Jan) to 25 (Apr), low 9 (Mar), high 25 (Apr)."
            , test "gaps are skipped: the ends are the first and last measured values" <|
                \_ ->
                    Chart.line [ Chart.categories months ]
                        [ Chart.seriesMaybe "Stock" [ Nothing, Just 4, Just 6, Nothing ] ]
                        |> Query.fromHtml
                        |> note "Stock: from 4 (Feb) to 6 (Mar), low 4 (Feb), high 6 (Mar)."
            , test "the first of equal values wins" <|
                \_ ->
                    Chart.line [ Chart.categories months ]
                        [ Chart.series "Flat" [ 5, 5, 5, 5 ] ]
                        |> Query.fromHtml
                        |> note "Flat: from 5 (Jan) to 5 (Apr), low 5 (Jan), high 5 (Jan)."
            , test "negative values are written with the locale's sign" <|
                \_ ->
                    Chart.line [ Chart.categories months ]
                        [ Chart.series "Margin" [ -3, 2, -8, 1 ] ]
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "p", Selector.class "klar-sr-only" ]
                        |> Query.has [ Selector.text "high 2 (Feb)" ]
            , test "the values follow the unit and the language of the settings" <|
                \_ ->
                    Chart.line
                        [ Chart.categories months
                        , Chart.unit "kr"
                        , Chart.settings (Settings.withLocale Locale.nb Settings.default)
                        ]
                        [ Chart.series "Salg" [ 1.5, 2, 3, 4 ] ]
                        |> Query.fromHtml
                        |> note "Salg: fra 1,5\u{00A0}kr (Jan) til 4\u{00A0}kr (Apr), lavest 1,5\u{00A0}kr (Jan), høyest 4\u{00A0}kr (Apr)."
            , test "every series gets a sentence, a series without values none" <|
                \_ ->
                    Chart.line [ Chart.categories [ "A", "B" ] ]
                        [ Chart.series "One" [ 1, 2 ]
                        , Chart.seriesMaybe "Empty" [ Nothing, Nothing ]
                        , Chart.series "Two" [ 4, 3 ]
                        ]
                        |> Query.fromHtml
                        |> note "One: from 1 (A) to 2 (B), low 1 (A), high 2 (B). Two: from 4 (A) to 3 (B), low 3 (B), high 4 (A)."
            , test "at most eight series are described" <|
                \_ ->
                    Chart.line [ Chart.categories [ "A", "B" ] ]
                        (List.map (\i -> Chart.series ("S" ++ String.fromInt i) [ 1, 2 ]) (List.range 1 9))
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "p", Selector.class "klar-sr-only" ]
                        |> Expect.all
                            [ Query.has [ Selector.text "S8: from" ]
                            , Query.hasNot [ Selector.text "S9: from" ]
                            ]
            , test "an empty chart has no note" <|
                \_ ->
                    Chart.line [] []
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.tag "p", Selector.class "klar-sr-only" ]
                        |> Query.count (Expect.equal 0)
            ]
        , describe "bar"
            [ test "categories that are not a sequence get only the extremes" <|
                \_ ->
                    Chart.bar [ Chart.categories [ "A", "B", "C" ] ]
                        [ Chart.series "Late" [ 12, 4, 9 ] ]
                        |> Query.fromHtml
                        |> note "Late: low 4 (B), high 12 (A)."
            , test "the aria-label of the plot is unchanged" <|
                \_ ->
                    Chart.bar [ Chart.title "Late", Chart.categories [ "A", "B", "C" ] ]
                        [ Chart.series "Late" [ 12, 4, 9 ] ]
                        |> Query.fromHtml
                        |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Bar chart. Late. 1 series, 3 points") ]
            ]
        , describe "combo"
            [ test "a series on the second axis is written with the second unit" <|
                \_ ->
                    Chart.combo [ Chart.categories [ "Q1", "Q2" ], Chart.secondaryUnit "%" ]
                        [ Chart.series "Revenue" [ 120, 140 ] |> Chart.asBars
                        , Chart.series "Margin" [ 12, 15 ] |> Chart.secondaryAxis
                        ]
                        |> Query.fromHtml
                        |> note "Revenue: from 120 (Q1) to 140 (Q2), low 120 (Q1), high 140 (Q2). Margin: from 12\u{00A0}% (Q1) to 15\u{00A0}% (Q2), low 12\u{00A0}% (Q1), high 15\u{00A0}% (Q2)."
            ]
        , describe "heat map"
            [ test "the lowest and the highest cell with their row and column" <|
                \_ ->
                    Heatmap.gridTrend (Config.configure [])
                        (unwrapGrid
                            { rows = [ "Mon", "Tue" ]
                            , columns = [ "Morning", "Noon", "Evening" ]
                            , cells = [ [ Just 4, Just 9, Nothing ], [ Just 2, Just 7, Just 12 ] ]
                            }
                        )
                        |> Expect.equal (Just "Low 2 (Tue · Morning), high 12 (Tue · Evening).")
            , test "cells outside the named rows and columns are not counted" <|
                \_ ->
                    Heatmap.gridTrend (Config.configure [])
                        (unwrapGrid
                            { rows = [ "Mon" ]
                            , columns = [ "Morning" ]
                            , cells = [ [ Just 4, Just 99 ], [ Just -50 ] ]
                            }
                        )
                        |> Expect.equal (Just "4 (Mon · Morning).")
            , test "a grid without values has no note" <|
                \_ ->
                    Heatmap.gridTrend (Config.configure [])
                        (unwrapGrid { rows = [ "Mon" ], columns = [ "Morning" ], cells = [ [ Nothing ] ] })
                        |> Expect.equal Nothing
            , test "the drawn heat map carries the note" <|
                \_ ->
                    Chart.heatmap []
                        (Chart.grid
                            { rows = [ "Mon", "Tue" ]
                            , columns = [ "Morning", "Noon" ]
                            , cells = [ [ Just 4, Just 9 ], [ Just 2, Just 7 ] ]
                            }
                        )
                        |> Query.fromHtml
                        |> note "Low 2 (Tue · Morning), high 9 (Mon · Noon)."
            ]
        , describe "scatter"
            [ test "the range of x and of y" <|
                \_ ->
                    Chart.scatter []
                        [ Chart.pointSeries "A" [ Chart.point 1 8, Chart.point 9 2 ]
                        , Chart.pointSeries "B" [ Chart.point 4 5 ]
                        ]
                        |> Query.fromHtml
                        |> note "X: low 1, high 9. Y: low 2, high 8."
            , test "the axis labels name the ranges" <|
                \_ ->
                    Chart.scatter [ Chart.xAxisLabel "Price", Chart.yAxisLabel "Sales" ]
                        [ Chart.pointSeries "A" [ Chart.point 1 8, Chart.point 9 2 ] ]
                        |> Query.fromHtml
                        |> note "Price: low 1, high 9. Sales: low 2, high 8."
            , test "Norwegian words" <|
                \_ ->
                    Chart.scatter [ Chart.settings (Settings.withLocale Locale.nb Settings.default) ]
                        [ Chart.pointSeries "A" [ Chart.point 1 8, Chart.point 9 2 ] ]
                        |> Query.fromHtml
                        |> note "X: lavest 1, høyest 9. Y: lavest 2, høyest 8."
            , test "a falling relation is named after the ranges" <|
                \_ ->
                    Chart.scatter []
                        [ Chart.pointSeries "A" [ Chart.point 1 8, Chart.point 5 5, Chart.point 9 2 ] ]
                        |> Query.fromHtml
                        |> note "X: low 1, high 9. Y: low 2, high 8. Relation: falling."
            , test "a rising relation" <|
                \_ ->
                    Chart.scatter []
                        [ Chart.pointSeries "A" [ Chart.point 1 2, Chart.point 5 5 ]
                        , Chart.pointSeries "B" [ Chart.point 9 8 ]
                        ]
                        |> Query.fromHtml
                        |> note "Relation: rising."
            , test "no relation when the points scatter" <|
                \_ ->
                    Chart.scatter []
                        [ Chart.pointSeries "A" [ Chart.point 1 5, Chart.point 2 9, Chart.point 3 1, Chart.point 4 5, Chart.point 5 9, Chart.point 6 1, Chart.point 7 5 ] ]
                        |> Query.fromHtml
                        |> note "Relation: none."
            , test "Norwegian relation word" <|
                \_ ->
                    Chart.scatter [ Chart.settings (Settings.withLocale Locale.nb Settings.default) ]
                        [ Chart.pointSeries "A" [ Chart.point 1 2, Chart.point 5 5, Chart.point 9 8 ] ]
                        |> Query.fromHtml
                        |> note "Sammenheng: stigende."
            , test "no spread in y, no relation sentence" <|
                \_ ->
                    Texts.correlation [ ( 1, 3 ), ( 2, 3 ) ]
                        |> Expect.equal Nothing
            , test "one point is only its two values" <|
                \_ ->
                    Chart.scatter [] [ Chart.pointSeries "A" [ Chart.point 3 5 ] ]
                        |> Query.fromHtml
                        |> note "X: 3. Y: 5."
            , test "no points, no note" <|
                \_ ->
                    Chart.scatter [] []
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.tag "p", Selector.class "klar-sr-only" ]
                        |> Query.count (Expect.equal 0)
            ]
        , describe "aria-describedby"
            [ test "with an id, the plot is described by <id>-trend" <|
                \_ ->
                    let
                        html =
                            Chart.line [ Chart.id "rev", Chart.categories months ]
                                [ Chart.series "Revenue" [ 12, 18, 9, 25 ] ]
                                |> Query.fromHtml
                    in
                    Expect.all
                        [ \h -> h |> Query.find [ Selector.class "klar-chart__frame" ] |> Query.has [ Selector.attribute (Attr.attribute "aria-describedby" "rev-trend") ]
                        , \h -> h |> Query.find [ Selector.tag "p", Selector.class "klar-sr-only" ] |> Query.has [ Selector.id "rev-trend" ]
                        ]
                        html
            , test "scatter and heat map are described too" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            Chart.scatter [ Chart.id "sc" ] [ Chart.pointSeries "A" [ Chart.point 1 2, Chart.point 3 4 ] ]
                                |> Query.fromHtml
                                |> Query.find [ Selector.class "klar-chart__frame" ]
                                |> Query.has [ Selector.attribute (Attr.attribute "aria-describedby" "sc-trend") ]
                        , \_ ->
                            Chart.heatmap [ Chart.id "hm" ]
                                (Chart.grid { rows = [ "Mon" ], columns = [ "A", "B" ], cells = [ [ Just 1, Just 2 ] ] })
                                |> Query.fromHtml
                                |> Query.find [ Selector.class "klar-chart__frame" ]
                                |> Query.has [ Selector.attribute (Attr.attribute "aria-describedby" "hm-trend") ]
                        ]
                        ()
            , test "a chart with no note does not point at one" <|
                \_ ->
                    Chart.line [ Chart.id "none", Chart.categories [ "A", "B" ] ]
                        [ Chart.seriesMaybe "Empty" [ Nothing, Nothing ] ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.attribute (Attr.attribute "aria-describedby" "none-trend") ]
                        |> Query.count (Expect.equal 0)
            ]
        ]
