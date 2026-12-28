module ChartShapesTest exposing (suite)

{-| The marker shapes: every series has a shape by its palette slot (its second cue
beside the color), drawn on the points of a line, combo and scatter chart and in
their legend swatches; the last point of every line always shows its marker.
-}

import Expect
import Klar.Chart as Chart
import Klar.Chart.Colors as Colors
import Klar.Theme exposing (Tone(..))
import Support.Css as Css
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


months : List String
months =
    [ "Jan", "Feb", "Mar", "Apr" ]


shape : String -> String
shape name =
    "klar-chart__shape--" ++ name


countOf : List String -> Int -> Query.Single msg -> Expect.Expectation
countOf classes expected =
    Query.findAll [ Selector.classes classes ] >> Query.count (Expect.equal expected)


legend : Query.Single msg -> Query.Single msg
legend =
    Query.find [ Selector.class "klar-chart__legend" ]


twoLines : List Chart.Series
twoLines =
    [ Chart.series "Orders" [ 12, 18, 9, 22 ]
    , Chart.series "Returns" [ 2, 3, 1, 4 ]
    ]


suite : Test
suite =
    describe "chart marker shapes"
        [ describe "Colors.shapeClass"
            [ test "eight shapes in a fixed order by position" <|
                \_ ->
                    List.map (\i -> Colors.shapeClass i Nothing) (List.range 0 7)
                        |> Expect.equal
                            (List.map shape [ "circle", "square", "triangle", "diamond", "triangle-down", "plus", "cross", "star" ])
            , test "the shapes start over after eight, like the palette" <|
                \_ ->
                    Colors.shapeClass 9 Nothing |> Expect.equal (shape "square")
            , test "a palette slot (1 to 8) decides over the position" <|
                \_ ->
                    Colors.shapeClass 0 (Just 4) |> Expect.equal (shape "diamond")
            ]
        , describe "line"
            [ test "each series has its own shape on every point" <|
                \_ ->
                    Chart.line [ Chart.categories months ] twoLines
                        |> Query.fromHtml
                        |> Expect.all
                            [ countOf [ "klar-chart__point", "klar-chart-s0", shape "circle" ] 4
                            , countOf [ "klar-chart__point", "klar-chart-s1", shape "square" ] 4
                            ]
            , test "the legend swatch carries the shape of its series" <|
                \_ ->
                    Chart.line [ Chart.categories months ] twoLines
                        |> Query.fromHtml
                        |> legend
                        |> Expect.all
                            [ countOf [ "klar-chart__swatch", "klar-chart__swatch--line", "klar-chart-s0", shape "circle" ] 1
                            , countOf [ "klar-chart__swatch", "klar-chart__swatch--line", "klar-chart-s1", shape "square" ] 1
                            ]
            , test "a series pinned to slot 4 is a diamond, on the points and in the legend" <|
                \_ ->
                    Chart.line [ Chart.categories months ]
                        [ Chart.series "Orders" [ 12, 18, 9, 22 ]
                        , Chart.series "Returns" [ 2, 3, 1, 4 ] |> Chart.withSlot 4
                        ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ countOf [ "klar-chart__point", "klar-chart-s3", shape "diamond" ] 4
                            , legend >> countOf [ "klar-chart__swatch", "klar-chart-s3", shape "diamond" ] 1
                            ]
            , test "a series with a tone takes the shape of its place in the list" <|
                \_ ->
                    Chart.line [ Chart.categories months ]
                        [ Chart.series "On time" [ 12, 18, 9, 22 ] |> Chart.withTone Success
                        , Chart.series "Late" [ 2, 3, 1, 4 ] |> Chart.withTone Danger
                        ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ countOf [ "klar-chart__point", "klar-chart-t-success", shape "circle" ] 4
                            , countOf [ "klar-chart__point", "klar-chart-t-danger", shape "square" ] 4
                            ]
            , test "with pointsOnHover only the last point of each series shows its marker" <|
                \_ ->
                    Chart.line [ Chart.categories months, Chart.pointsOnHover ] twoLines
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.findAll [ Selector.class "klar-chart__point" ] >> Query.count (Expect.equal 8)
                            , Query.findAll [ Selector.class "klar-chart__point--quiet" ] >> Query.count (Expect.equal 6)
                            ]
            , test "the last measured point keeps its marker when the series ends in a gap" <|
                \_ ->
                    Chart.line [ Chart.categories months, Chart.pointsOnHover ]
                        [ Chart.seriesMaybe "Orders" [ Just 1, Just 2, Just 3, Nothing ]
                        , Chart.series "Returns" [ 2, 3, 1, 4 ]
                        ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.classes [ "klar-chart-s0", "klar-chart__point--quiet" ] ]
                        |> Query.count (Expect.equal 2)
            , test "a dashed series shows the marker of its last point" <|
                \_ ->
                    Chart.line [ Chart.categories months ]
                        [ Chart.series "Orders" [ 12, 18, 9, 22 ]
                        , Chart.series "Target" [ 15, 15, 15, 15 ] |> Chart.dashed
                        ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.classes [ "klar-chart-s1", "klar-chart__point--quiet" ] ]
                        |> Query.count (Expect.equal 3)
            , test "beyond 40 categories only the last point shows its marker" <|
                \_ ->
                    Chart.line [ Chart.categories (List.map String.fromInt (List.range 1 50)) ]
                        [ Chart.series "Orders" (List.map toFloat (List.range 1 50)) ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__point--quiet" ]
                        |> Query.count (Expect.equal 49)
            ]
        , describe "scatter"
            [ test "each point series has its own shape on its dots and in the legend" <|
                \_ ->
                    Chart.scatter []
                        [ Chart.pointSeries "North" [ Chart.point 1 2, Chart.point 3 4 ]
                        , Chart.pointSeries "South" [ Chart.point 5 6 ]
                        ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ countOf [ "klar-chart__dot", "klar-chart-s0", shape "circle" ] 2
                            , countOf [ "klar-chart__dot", "klar-chart-s1", shape "square" ] 1
                            , legend >> countOf [ "klar-chart__swatch--dot", "klar-chart-s0", shape "circle" ] 1
                            , legend >> countOf [ "klar-chart__swatch--dot", "klar-chart-s1", shape "square" ] 1
                            ]
            , test "pointSlot 5 gives the triangle pointing down, on the dots and in the legend" <|
                \_ ->
                    Chart.scatter []
                        [ Chart.pointSeries "North" [ Chart.point 1 2 ]
                        , Chart.pointSeries "South" [ Chart.point 5 6 ] |> Chart.pointSlot 5
                        ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ countOf [ "klar-chart__dot", "klar-chart-s4", shape "triangle-down" ] 1
                            , legend >> countOf [ "klar-chart__swatch--dot", "klar-chart-s4", shape "triangle-down" ] 1
                            ]
            , test "a selectable dot (a button) keeps its shape" <|
                \_ ->
                    Chart.scatter [ Chart.onSelect identity ]
                        [ Chart.pointSeries "North" [ Chart.point 1 2 ]
                        , Chart.pointSeries "South" [ Chart.point 5 6 ]
                        ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.tag "button", Selector.classes [ "klar-chart__dot--button", shape "square" ] ]
                        |> Query.count (Expect.equal 1)
            ]
        , describe "every slot"
            [ test "the eight palette slots give eight different shapes on the points of a line" <|
                \_ ->
                    Chart.line [ Chart.categories months ]
                        (List.map (\s -> Chart.series ("Series " ++ String.fromInt s) [ 1, 2, 3, 4 ] |> Chart.withSlot s) (List.range 1 8))
                        |> Query.fromHtml
                        |> Expect.all
                            (List.map2
                                (\i name -> countOf [ "klar-chart__point", "klar-chart-s" ++ String.fromInt i, shape name ] 4)
                                (List.range 0 7)
                                [ "circle", "square", "triangle", "diamond", "triangle-down", "plus", "cross", "star" ]
                            )
            , test "nine series without slots: the ninth is a circle again, and every legend swatch has a shape" <|
                \_ ->
                    Chart.line [ Chart.categories months ]
                        (List.map (\s -> Chart.series ("Series " ++ String.fromInt s) [ 1, 2, 3, 4 ]) (List.range 1 9))
                        |> Query.fromHtml
                        |> legend
                        |> Expect.all
                            [ countOf [ "klar-chart__swatch--line", shape "circle" ] 2
                            , Query.findAll [ Selector.class "klar-chart__swatch--line" ] >> Query.count (Expect.equal 9)
                            ]
            , test "a combo line pinned to slot 7 is a cross on its points and in the legend" <|
                \_ ->
                    Chart.combo [ Chart.categories months ]
                        [ Chart.series "Revenue" [ 120, 140, 90, 160 ] |> Chart.asBars
                        , Chart.series "Margin" [ 12, 15, 11, 18 ] |> Chart.withSlot 7
                        ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ countOf [ "klar-chart__point", "klar-chart-s6", shape "cross" ] 4
                            , legend >> countOf [ "klar-chart__swatch--line", "klar-chart-s6", shape "cross" ] 1
                            ]
            ]
        , describe "slot 4 color"
            [ test "the amber series is drawn darkened with the text color, not with the bare token (3:1 on the surface)" <|
                \_ ->
                    Css.rules
                        |> String.contains ".klar-chart-s3{--_c: color-mix(in oklab,var(--klar-chart-4) 86%,var(--klar-text))"
                        |> Expect.equal True
            , test "no other rule sets the color of slot 4 back to the bare token" <|
                \_ ->
                    Css.rules
                        |> String.contains "--_c: var(--klar-chart-4)"
                        |> Expect.equal False
            ]
        , describe "other charts"
            [ test "a combo line has shaped points and a shaped swatch; its bars do not" <|
                \_ ->
                    Chart.combo [ Chart.categories months ]
                        [ Chart.series "Revenue" [ 120, 140, 90, 160 ] |> Chart.asBars
                        , Chart.series "Margin" [ 12, 15, 11, 18 ]
                        ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ countOf [ "klar-chart__point", shape "square" ] 4
                            , legend >> countOf [ "klar-chart__swatch--line", shape "square" ] 1
                            , legend >> countOf [ "klar-chart__swatch--bar", shape "circle" ] 0
                            ]
            , test "a bar legend has no shapes" <|
                \_ ->
                    Chart.bar [ Chart.categories months ] twoLines
                        |> Query.fromHtml
                        |> legend
                        |> Query.hasNot [ Selector.class (shape "circle") ]
            ]
        ]
