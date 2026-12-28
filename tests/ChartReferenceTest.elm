module ChartReferenceTest exposing (suite)

{-| `Chart.referenceLine`: a dashed line at a value on the value axis, with its
label beside it, in the axis domain, in the legend and in the trend note.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Chart.Config as Config
import Klar.Chart.Texts as Texts
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


days : List String
days =
    [ "Mon", "Tue", "Wed" ]


reference : Query.Single msg -> Query.Single msg
reference =
    Query.find [ Selector.class "klar-chart__reference" ]


at : String -> Selector.Selector
at style =
    Selector.attribute (Attr.attribute "style" style)


note : Query.Single msg -> Query.Single msg
note =
    Query.find [ Selector.tag "p", Selector.class "klar-sr-only" ]


suite : Test
suite =
    describe "Klar.Chart.referenceLine"
        [ describe "drawn"
            [ test "a line chart draws it at its value on the vertical axis" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Orders" [ 0, 40, 100 ] ]
                        |> Query.fromHtml
                        |> reference
                        |> Query.has [ at "top:50%", Selector.attribute (Attr.attribute "aria-hidden" "true") ]
            , test "its label is shown beside the line" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.referenceLine 50 "SLA 95 %" ]
                        [ Chart.series "Uptime" [ 0, 40, 100 ] ]
                        |> Query.fromHtml
                        |> reference
                        |> Query.find [ Selector.class "klar-chart__reference-label" ]
                        |> Query.has [ Selector.text "SLA 95 %" ]
            , test "without a label the value is shown, written as the axis writes it" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.unit "kg", Chart.referenceLine 50 "" ]
                        [ Chart.series "Weight" [ 0, 40, 100 ] ]
                        |> Query.fromHtml
                        |> reference
                        |> Query.has [ Selector.text "50\u{00A0}kg" ]
            , test "the axis reaches the value: the line sits on the top of the plot, its label below it" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Orders" [ 10, 20, 30 ] ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ reference >> Query.has [ at "top:0%", Selector.class "klar-chart__reference--flip" ]
                            , Query.find [ Selector.class "klar-chart__y" ] >> Query.has [ Selector.text "50" ]
                            ]
            , test "the axis reaches a value below the data" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.referenceLine -20 "Floor" ]
                        [ Chart.series "Orders" [ 10, 20, 30 ] ]
                        |> Query.fromHtml
                        |> reference
                        |> Query.has [ at "top:100%" ]
            , test "a fixed yMax wins: a value above it has no line" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.yMax 40, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Orders" [ 10, 20, 30 ] ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__reference" ]
                        |> Query.count (Expect.equal 0)
            , test "a bar chart draws it" <|
                \_ ->
                    Chart.bar [ Chart.categories days, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Orders" [ 20, 60, 100 ] ]
                        |> Query.fromHtml
                        |> reference
                        |> Query.has [ at "top:50%" ]
            , test "a horizontal bar chart draws it upright on its horizontal value axis" <|
                \_ ->
                    Chart.bar [ Chart.categories days, Chart.horizontal, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Orders" [ 20, 60, 100 ] ]
                        |> Query.fromHtml
                        |> reference
                        |> Expect.all
                            [ Query.has [ at "--_at:50%", Selector.class "klar-chart__reference--v" ]
                            , Query.hasNot [ Selector.class "klar-chart__reference--flip" ]
                            ]
            , test "an upright line past the middle puts its label on its left" <|
                \_ ->
                    Chart.bar [ Chart.categories days, Chart.horizontal, Chart.referenceLine 80 "Target" ]
                        [ Chart.series "Orders" [ 20, 60, 100 ] ]
                        |> Query.fromHtml
                        |> reference
                        |> Query.has [ at "--_at:80%", Selector.class "klar-chart__reference--flip" ]
            , test "a level line in the middle keeps its label above it" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Orders" [ 0, 40, 100 ] ]
                        |> Query.fromHtml
                        |> reference
                        |> Query.hasNot [ Selector.class "klar-chart__reference--flip" ]
            , test "the label goes below the line within 24 pixels of the top: it depends on the height" <|
                \_ ->
                    let
                        draw h =
                            Chart.line [ Chart.categories days, Chart.height h, Chart.referenceLine 80 "Target" ]
                                [ Chart.series "Orders" [ 0, 40, 100 ] ]
                                |> Query.fromHtml
                                |> reference
                    in
                    Expect.all
                        [ \_ -> draw 220 |> Query.has [ at "top:20%" ]
                        , \_ -> draw 220 |> Query.hasNot [ Selector.class "klar-chart__reference--flip" ]
                        , \_ -> draw 100 |> Query.has [ at "top:20%", Selector.class "klar-chart__reference--flip" ]
                        ]
                        ()
            , test "a stacked bar chart reaches a line above its tallest stack" <|
                \_ ->
                    Chart.bar [ Chart.categories days, Chart.stacked, Chart.referenceLine 100 "Budget" ]
                        [ Chart.series "A" [ 10, 20, 30 ], Chart.series "B" [ 10, 20, 30 ] ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ reference >> Query.has [ at "top:0%" ]
                            , Query.find [ Selector.class "klar-chart__y" ] >> Query.has [ Selector.text "100" ]
                            ]
            , test "a combo chart whose series are all secondary reaches the line and writes it in the secondary format" <|
                \_ ->
                    Chart.combo [ Chart.categories days, Chart.secondaryUnit "kg", Chart.referenceLine 150 "" ]
                        [ Chart.series "Weight" [ 0, 40, 100 ] |> Chart.asBars |> Chart.secondaryAxis ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ reference >> Query.has [ at "top:0%", Selector.text "150\u{00A0}kg" ]
                            , note >> Query.has [ Selector.text "Reference line at 150\u{00A0}kg." ]
                            ]
            , test "without a label the value is written with valueFormat" <|
                \_ ->
                    Chart.line
                        [ Chart.categories days
                        , Chart.valueFormat (\v -> String.fromFloat v ++ " pct")
                        , Chart.referenceLine 50 ""
                        ]
                        [ Chart.series "Share" [ 0, 40, 100 ] ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ reference >> Query.has [ Selector.text "50 pct" ]
                            , note >> Query.has [ Selector.text "Reference line at 50 pct." ]
                            ]
            , test "a combo chart draws it against the left-hand axis" <|
                \_ ->
                    Chart.combo [ Chart.categories days, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Orders" [ 0, 40, 100 ] |> Chart.asBars ]
                        |> Query.fromHtml
                        |> reference
                        |> Query.has [ at "top:50%" ]
            , test "a scatter chart draws it on the vertical axis" <|
                \_ ->
                    Chart.scatter [ Chart.referenceLine 50 "Target" ]
                        [ Chart.pointSeries "Orders" [ Chart.point 1 0, Chart.point 2 100 ] ]
                        |> Query.fromHtml
                        |> reference
                        |> Query.has [ at "top:50%" ]
            , test "without the attribute there is no line" <|
                \_ ->
                    Chart.line [ Chart.categories days ]
                        [ Chart.series "Orders" [ 0, 40, 100 ] ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__reference" ]
                        |> Query.count (Expect.equal 0)
            , test "a value that is not a number is no line" <|
                \_ ->
                    (Config.configure [ Config.referenceLine (0 / 0) "Target" ]).reference
                        |> Expect.equal Nothing
            , test "the last one given wins" <|
                \_ ->
                    (Config.configure [ Config.referenceLine 10 "A", Config.referenceLine 20 " B " ]).reference
                        |> Expect.equal (Just { value = 20, label = "B" })
            ]
        , describe "legend"
            [ test "a chart with a legend lists the line with a reference swatch" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "2025" [ 0, 40, 100 ], Chart.series "2026" [ 10, 50, 90 ] ]
                        |> Query.fromHtml
                        |> Query.find [ Selector.class "klar-chart__legend" ]
                        |> Expect.all
                            [ Query.has [ Selector.text "Target" ]
                            , Query.find [ Selector.class "klar-chart__swatch--reference" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-hidden" "true") ]
                            ]
            , test "an unlabelled line is named Reference line in the legend" <|
                \_ ->
                    Chart.bar [ Chart.categories days, Chart.legend, Chart.referenceLine 50 "" ]
                        [ Chart.series "Orders" [ 20, 60, 100 ] ]
                        |> Query.fromHtml
                        |> Query.find [ Selector.class "klar-chart__legend" ]
                        |> Query.has [ Selector.text "Reference line (50)" ]
            , test "a combo chart lists it" <|
                \_ ->
                    Chart.combo [ Chart.categories days, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Revenue" [ 0, 40, 100 ] |> Chart.asBars, Chart.series "Margin" [ 10, 20, 30 ] ]
                        |> Query.fromHtml
                        |> Query.find [ Selector.class "klar-chart__legend" ]
                        |> Expect.all
                            [ Query.has [ Selector.text "Target" ]
                            , Query.findAll [ Selector.class "klar-chart__swatch--reference" ] >> Query.count (Expect.equal 1)
                            ]
            , test "a scatter chart lists it" <|
                \_ ->
                    Chart.scatter [ Chart.referenceLine 50 "Target" ]
                        [ Chart.pointSeries "A" [ Chart.point 1 0 ], Chart.pointSeries "B" [ Chart.point 2 100 ] ]
                        |> Query.fromHtml
                        |> Query.find [ Selector.class "klar-chart__legend" ]
                        |> Expect.all
                            [ Query.has [ Selector.text "Target" ]
                            , Query.findAll [ Selector.class "klar-chart__swatch--reference" ] >> Query.count (Expect.equal 1)
                            ]
            , test "a chart without a legend has no legend for the line alone" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Orders" [ 0, 40, 100 ] ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__legend" ]
                        |> Query.count (Expect.equal 0)
            ]
        , describe "screen readers"
            [ test "the sentence in English" <|
                \_ ->
                    Texts.referenceSentence Locale.en "SLA" "95\u{00A0}%"
                        |> Expect.equal "Reference line: SLA, at 95\u{00A0}%."
            , test "the sentence in Norwegian" <|
                \_ ->
                    Texts.referenceSentence Locale.nb "SLA" "95\u{00A0}%"
                        |> Expect.equal "Referanselinje: SLA, ved 95\u{00A0}%."
            , test "without a label" <|
                \_ ->
                    ( Texts.referenceSentence Locale.en "" "50", Texts.referenceSentence Locale.nb "" "50" )
                        |> Expect.equal ( "Reference line at 50.", "Referanselinje ved 50." )
            , test "the name in both languages" <|
                \_ ->
                    ( Texts.referenceName Locale.en, Texts.referenceName Locale.nb )
                        |> Expect.equal ( "Reference line", "Referanselinje" )
            , test "a line chart says it in its trend note" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Orders" [ 0, 40, 100 ] ]
                        |> Query.fromHtml
                        |> note
                        |> Query.has [ Selector.text "Reference line: Target, at 50." ]
            , test "in Norwegian with the settings" <|
                \_ ->
                    Chart.bar
                        [ Chart.categories days
                        , Chart.settings (Settings.withLocale Locale.nb Settings.default)
                        , Chart.referenceLine 50 "Mål"
                        ]
                        [ Chart.series "Ordrer" [ 20, 60, 100 ] ]
                        |> Query.fromHtml
                        |> note
                        |> Query.has [ Selector.text "Referanselinje: Mål, ved 50." ]
            , test "a line outside a fixed axis is still said" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.yMax 40, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Orders" [ 10, 20, 30 ] ]
                        |> Query.fromHtml
                        |> note
                        |> Query.has [ Selector.text "Reference line: Target, at 50." ]
            , test "a combo chart says it" <|
                \_ ->
                    Chart.combo [ Chart.categories days, Chart.referenceLine 50 "Target" ]
                        [ Chart.series "Orders" [ 0, 40, 100 ] |> Chart.asBars ]
                        |> Query.fromHtml
                        |> note
                        |> Query.has [ Selector.text "Reference line: Target, at 50." ]
            , test "a scatter chart says it" <|
                \_ ->
                    Chart.scatter [ Chart.referenceLine 50 "Target" ]
                        [ Chart.pointSeries "Orders" [ Chart.point 1 0, Chart.point 2 100 ] ]
                        |> Query.fromHtml
                        |> note
                        |> Query.has [ Selector.text "Reference line: Target, at 50." ]
            ]
        ]
