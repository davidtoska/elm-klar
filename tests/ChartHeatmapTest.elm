module ChartHeatmapTest exposing (suite)

{-| The heat map: the color step of a value, gaps, padded rows, the scale, the
legend and the row-major click.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Chart.Heatmap as Heatmap
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Picked Int


scale : { lo : Float, hi : Float }
scale =
    { lo = 0, hi = 70 }


sample : Chart.Grid
sample =
    Chart.grid
        { rows = [ "Mon", "Tue" ]
        , columns = [ "Morning", "Noon", "Evening" ]
        , cells = [ [ Just 0, Just 35, Nothing ], [ Just 70, Just 10, Just 20 ] ]
        }


ariaLabel : String -> Selector.Selector
ariaLabel text =
    Selector.attribute (Attr.attribute "aria-label" text)


view : List (Chart.Attribute Msg) -> Chart.Grid -> Query.Single Msg
view attributes grid_ =
    Chart.heatmap attributes grid_ |> Query.fromHtml


suite : Test
suite =
    describe "heat map"
        [ describe "stepOf"
            [ test "the lowest value is step 0 and the highest step 6" <|
                \_ ->
                    Expect.equal ( 0, 6 ) ( Heatmap.stepOf scale 0, Heatmap.stepOf scale 70 )
            , test "the middle is step 3" <|
                \_ ->
                    Expect.equal 3 (Heatmap.stepOf scale 35)
            , test "constant data uses the middle step and does not divide by zero" <|
                \_ ->
                    Expect.equal [ 3, 3, 3 ]
                        (List.map (Heatmap.stepOf { lo = 5, hi = 5 }) [ 5, 0, 9 ])
            , test "values outside the scale take the nearest end step" <|
                \_ ->
                    Expect.equal ( 0, 6 ) ( Heatmap.stepOf scale -50, Heatmap.stepOf scale 500 )
            , test "the seven steps increase with the value" <|
                \_ ->
                    let
                        steps =
                            List.map (\i -> Heatmap.stepOf scale (toFloat i)) (List.range 0 70)
                    in
                    Expect.all
                        [ \s -> Expect.equal s (List.sort s)
                        , \s -> Expect.equal [ 0, 1, 2, 3, 4, 5, 6 ] (unique s)
                        ]
                        steps
            ]
        , describe "drawing"
            [ test "there is a cell for every row and column" <|
                \_ ->
                    view [] sample
                        |> Query.findAll [ Selector.class "klar-chart__slot" ]
                        |> Query.count (Expect.equal 6)
            , test "the highest cell has step 6 and the lowest step 0" <|
                \_ ->
                    view [] sample
                        |> Expect.all
                            [ Query.findAll [ Selector.class "klar-chart-h6" ] >> Query.count (Expect.equal 1)
                            , Query.findAll [ Selector.class "klar-chart-h0" ] >> Query.count (Expect.equal 1)
                            ]
            , test "a gap has the hatched class and reads No value" <|
                \_ ->
                    view [ Chart.onSelect Picked ] sample
                        |> Expect.all
                            [ Query.findAll [ Selector.class "klar-chart__cell--gap" ] >> Query.count (Expect.equal 1)
                            , Query.has [ Selector.tag "button", ariaLabel "Mon · Evening: No value" ]
                            ]
            , test "a cell has a tip with its row, column and value" <|
                \_ ->
                    view [ Chart.onSelect Picked ] sample
                        |> Query.has
                            [ Selector.tag "button"
                            , Selector.attribute (Attr.attribute "data-tip" "Tue · Noon: 10")
                            ]
            , test "a short row is padded with gaps" <|
                \_ ->
                    Chart.grid
                        { rows = [ "A", "B" ]
                        , columns = [ "x", "y", "z" ]
                        , cells = [ [ Just 1, Just 2, Just 3 ], [ Just 4 ] ]
                        }
                        |> view []
                        |> Expect.all
                            [ Query.findAll [ Selector.class "klar-chart__slot" ] >> Query.count (Expect.equal 6)
                            , Query.findAll [ Selector.class "klar-chart__cell--gap" ] >> Query.count (Expect.equal 2)
                            ]
            , test "the number of cells is rows times columns" <|
                \_ ->
                    Chart.grid
                        { rows = [ "A", "B", "C", "D" ]
                        , columns = [ "x", "y", "z" ]
                        , cells = List.repeat 4 [ Just 1, Just 2, Just 3 ]
                        }
                        |> view []
                        |> Query.findAll [ Selector.class "klar-chart__cell" ]
                        |> Query.count (Expect.equal 12)
            , test "the grid carries its size as variables" <|
                \_ ->
                    view [] sample
                        |> Query.find [ Selector.class "klar-chart__cells" ]
                        |> Query.has [ Selector.attribute (Attr.attribute "style" "--klar-cols:3;--klar-rows:2") ]
            , test "range overrides the data range and changes the step" <|
                \_ ->
                    -- 35 is the middle of 0..70 (step 3) but low in 0..350 (step 0)
                    Chart.grid { rows = [ "A" ], columns = [ "x" ], cells = [ [ Just 35 ] ] }
                        |> view [ Chart.range 0 350 ]
                        |> Query.has [ Selector.class "klar-chart-h0" ]
            , test "valueLabels writes the value in the cell" <|
                \_ ->
                    view [ Chart.valueLabels ] sample
                        |> Query.findAll [ Selector.class "klar-chart__cell-value" ]
                        |> Query.count (Expect.equal 5)
            ]
        , describe "legend"
            [ test "there is a legend with both ends" <|
                \_ ->
                    view [] sample
                        |> Query.find [ Selector.class "klar-chart__scale" ]
                        |> Expect.all
                            [ Query.has [ Selector.class "klar-chart__scale-bar" ]
                            , Query.has [ Selector.text "70" ]
                            , Query.has [ Selector.text "0" ]
                            ]
            , test "hideLegend removes it" <|
                \_ ->
                    view [ Chart.hideLegend ] sample
                        |> Query.hasNot [ Selector.class "klar-chart__scale" ]
            ]
        , describe "selection"
            [ test "a cell sends its row-major index" <|
                \_ ->
                    view [ Chart.onSelect Picked ] sample
                        |> Query.find [ Selector.tag "button", ariaLabel "Tue · Noon: 10" ]
                        |> Event.simulate Event.click
                        |> Event.expect (Picked 4)
            , test "without onSelect there is no button" <|
                \_ ->
                    view [] sample
                        |> Query.hasNot [ Selector.tag "button" ]
            ]
        ]


unique : List Int -> List Int
unique list =
    List.foldr
        (\x acc ->
            if List.member x acc then
                acc

            else
                x :: acc
        )
        []
        list
