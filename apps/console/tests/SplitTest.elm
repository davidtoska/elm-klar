module SplitTest exposing (suite)

import Expect
import Split exposing (Problem(..))
import Test exposing (Test, describe, test)


w : String -> Int -> Split.Weight
w variation weight =
    { variation = variation, weight = weight }


suite : Test
suite =
    describe "Split"
        [ test "two weights become cumulative ranges in the listed order" <|
            \_ ->
                Split.ranges [ w "on" 25, w "off" 75 ]
                    |> Expect.equal [ { variation = "on", from = 0, to = 25 }, { variation = "off", from = 25, to = 100 } ]
        , test "three weights keep their order and end at 100" <|
            \_ ->
                Split.ranges [ w "a" 10, w "b" 30, w "c" 60 ]
                    |> List.map (\r -> ( r.from, r.to ))
                    |> Expect.equal [ ( 0, 10 ), ( 10, 40 ), ( 40, 100 ) ]
        , test "a zero weight is an empty range" <|
            \_ ->
                Split.ranges [ w "on" 0, w "off" 100 ]
                    |> Expect.equal [ { variation = "on", from = 0, to = 0 }, { variation = "off", from = 0, to = 100 } ]
        , test "a split that sums to 100 has no problem" <|
            \_ -> Split.problem [ w "on" 40, w "off" 60 ] |> Expect.equal Nothing
        , test "a split that sums to 90 says so" <|
            \_ -> Split.problem [ w "on" 40, w "off" 50 ] |> Expect.equal (Just (SumIsNot100 90))
        , test "a negative weight is named before the sum" <|
            \_ -> Split.problem [ w "on" -10, w "off" 110 ] |> Expect.equal (Just Negative)
        , test "a weight over 100 is too large" <|
            \_ -> Split.problem [ w "on" 120, w "off" 0 ] |> Expect.equal (Just TooLarge)
        , test "twoWay gives the rest to the second variation and clamps" <|
            \_ ->
                ( Split.twoWay "on" "off" 25, Split.twoWay "on" "off" 140 )
                    |> Expect.equal ( [ w "on" 25, w "off" 75 ], [ w "on" 100, w "off" 0 ] )
        , test "firstPercent reads the share of the first variation" <|
            \_ -> Split.firstPercent [ w "on" 33, w "off" 67 ] |> Expect.equal 33
        , test "setWeight changes one variation only" <|
            \_ -> Split.setWeight "b" 50 [ w "a" 50, w "b" 25, w "c" 25 ] |> Expect.equal [ w "a" 50, w "b" 50, w "c" 25 ]
        , test "an even split of three sums to 100 with the remainder first" <|
            \_ ->
                Split.even [ "a", "b", "c" ]
                    |> Expect.all [ \s -> Split.total s |> Expect.equal 100, \s -> List.map .weight s |> Expect.equal [ 34, 33, 33 ] ]
        ]
