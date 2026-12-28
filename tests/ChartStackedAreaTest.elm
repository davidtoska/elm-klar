module ChartStackedAreaTest exposing (suite)

{-| `Chart.stacked` with `Chart.area` on a line chart, whole ticks for whole numbers, and the
value labels of bars that have no room.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Chart.Axis as Axis
import Klar.Chart.Labels as Labels
import Klar.Internal as Internal
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


flow : List (Chart.Attribute msg) -> Query.Single msg
flow attributes =
    Chart.line (Chart.categories [ "W1", "W2" ] :: attributes)
        [ Chart.series "Done" [ 10, 20 ]
        , Chart.seriesMaybe "Doing" [ Nothing, Just 5 ]
        , Chart.series "To do" [ 30, 15 ]
        ]
        |> Query.fromHtml


tip : String -> Selector.Selector
tip text =
    Selector.attribute (Attr.attribute "data-keytip" text)


areas : Query.Single msg -> Query.Multiple msg
areas =
    Query.findAll [ Selector.class "klar-chart__area--stacked" ]


ticks : List Float -> List Float -> List Float
ticks reference values =
    (Axis.axisWithReference 5 True Nothing Nothing reference values).ticks


longAmount : String
longAmount =
    "20 000 000,00 NOK"


horizontal : List (Chart.Attribute msg) -> List Float -> Query.Single msg
horizontal attributes values =
    Chart.bar
        ([ Chart.horizontal
         , Chart.valueLabels
         , Chart.height 120
         , Chart.categories [ "Drammen", "Oslo", "Bergen" ]
         , Chart.valueFormat (\_ -> longAmount)
         ]
            ++ attributes
        )
        [ Chart.series "S" values ]
        |> Query.fromHtml


endRoom : Int -> Selector.Selector
endRoom px =
    Selector.all
        [ Selector.class "klar-chart__frame"
        , Selector.attribute (Internal.styleVars [ ( "--klar-chart-h", "120px" ), ( "--klar-chart-gutter", "59px" ), ( "--klar-chart-end", Internal.px px ) ])
        ]


at : String -> Selector.Selector
at left =
    Selector.attribute (Internal.styleVars [ ( "left", left ) ])


suite : Test
suite =
    describe "stacked areas, whole ticks and value labels"
        [ describe "stacked areas"
            [ test "an area per series, and the axis reaches the totals" <|
                \_ ->
                    flow [ Chart.area, Chart.stacked ]
                        |> Expect.all
                            [ areas >> Query.count (Expect.equal 3)
                            , Query.has [ Selector.class "klar-chart__tick", Selector.text "40" ]
                            ]
            , test "the tooltip has each series' own value and the total, without the missing one" <|
                \_ ->
                    flow [ Chart.area, Chart.stacked ]
                        |> Expect.all
                            [ Query.has [ tip "W1\nDone: 10\nTo do: 30\nTotal: 40" ]
                            , Query.has [ tip "W2\nDone: 20\nDoing: 5\nTo do: 15\nTotal: 40" ]
                            ]
            , test "the table has a total column, hidden and shown" <|
                \_ ->
                    Expect.all
                        [ \_ -> flow [ Chart.area, Chart.stacked ] |> Query.has [ Selector.tag "th", Selector.text "Total" ]
                        , \_ -> flow [ Chart.area, Chart.stacked, Chart.showTable ] |> Query.has [ Selector.tag "th", Selector.text "Total" ]
                        , \_ -> flow [ Chart.area ] |> Query.hasNot [ Selector.tag "th", Selector.text "Total" ]
                        ]
                        ()
            , test "without area the lines stay as they are" <|
                \_ ->
                    flow [ Chart.stacked ]
                        |> Expect.all
                            [ areas >> Query.count (Expect.equal 0)
                            , Query.has [ tip "W1\nDone: 10\nTo do: 30" ]
                            ]
            ]
        , describe "ticks"
            [ test "whole numbers get whole ticks" <|
                \_ ->
                    Expect.equal [ [ 0, 1 ], [ 0, 1, 2 ], [ 0, 1, 2, 3 ] ] [ ticks [] [ 0, 1 ], ticks [] [ 2 ], ticks [ 2.5 ] [ 1, 2 ] ]
            , test "a fraction keeps the finer steps" <|
                \_ ->
                    Expect.equal True (List.member 0.2 (ticks [] [ 0, 0.5, 1 ]) && List.length (ticks [] [ 0.5, 1 ]) > 2)
            , test "fixed limits closer than one keep the finer steps" <|
                \_ ->
                    (Axis.axisFor 5 True (Just 0) (Just 0.5) [ 0, 0 ]).ticks
                        |> List.length
                        |> Expect.atLeast 2
            ]
        , describe "value labels"
            [ test "upright bars carry the room their longest label needs" <|
                \_ ->
                    Chart.bar [ Chart.valueLabels, Chart.categories [ "A", "B" ] ] [ Chart.series "S" [ 1234, 5 ] ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.findAll [ Selector.class "klar-chart__lanes--measured" ] >> Query.count (Expect.equal 2)
                            , Query.findAll [ Selector.class "klar-chart__value" ] >> Query.count (Expect.equal 2)
                            ]
            , test "long amounts on bars side by side have no labels" <|
                \_ ->
                    Chart.bar [ Chart.valueLabels, Chart.categories [ "A" ], Chart.valueFormat (\_ -> "NOK 1,000,000.00") ]
                        [ Chart.series "S" [ 1 ], Chart.series "T" [ 2 ] ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__value" ]
                        |> Query.count (Expect.equal 0)
            , test "a horizontal chart keeps room for all of a long amount" <|
                \_ ->
                    horizontal [] [ 20000000, 5793993, 0 ]
                        |> Query.has [ endRoom (ceiling (Labels.textWidth longAmount) + 8) ]
            , test "a horizontal chart cuts a label at 200 pixels" <|
                \_ ->
                    horizontal [ Chart.valueFormat (\_ -> String.repeat 60 "0") ] [ 1, 2, 3 ]
                        |> Query.has [ endRoom 208 ]
            , test "the label of a negative horizontal bar stands right of the zero line" <|
                \_ ->
                    horizontal [ Chart.yMin -100, Chart.yMax 100 ] [ -100, 50, 0 ]
                        |> Query.findAll [ Selector.class "klar-chart__value" ]
                        |> Expect.all
                            [ Query.index 0 >> Query.has [ at "50%" ]
                            , Query.index 1 >> Query.has [ at "75%" ]
                            , Query.each (Query.hasNot [ Selector.class "klar-chart__value--neg" ])
                            ]
            , test "so does the total of stacked negative bars" <|
                \_ ->
                    horizontal [ Chart.stacked, Chart.yMin -100, Chart.yMax 100 ] [ -100, -50, -20 ]
                        |> Query.findAll [ Selector.class "klar-chart__value" ]
                        |> Query.each (Query.has [ at "50%" ])
            ]
        ]
