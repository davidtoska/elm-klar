module RankTest exposing (suite)

import Expect
import Rank exposing (Neighbour(..))
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Rank"
        [ test "an issue with one below it is placed before that one" <|
            \_ -> Rank.neighbour 2 [ 1, 2, 3 ] |> Expect.equal (Just (Before 3))
        , test "the first of the list is placed before the second" <|
            \_ -> Rank.neighbour 1 [ 1, 2, 3 ] |> Expect.equal (Just (Before 2))
        , test "the last of the list is placed after the one above it" <|
            \_ -> Rank.neighbour 3 [ 1, 2, 3 ] |> Expect.equal (Just (After 2))
        , test "an issue alone has no neighbour" <|
            \_ -> Rank.neighbour 1 [ 1 ] |> Expect.equal Nothing
        , test "an issue that is not in the list has none" <|
            \_ -> Rank.neighbour 9 [ 1, 2 ] |> Expect.equal Nothing
        , test "the moved issue is found when it went down" <|
            \_ -> Rank.moved [ 1, 2, 3, 4 ] [ 2, 3, 1, 4 ] |> Expect.equal (Just 1)
        , test "the moved issue is found when it went up" <|
            \_ -> Rank.moved [ 1, 2, 3, 4 ] [ 1, 4, 2, 3 ] |> Expect.equal (Just 4)
        , test "an unchanged order moved nothing" <|
            \_ -> Rank.moved [ 1, 2 ] [ 1, 2 ] |> Expect.equal Nothing
        , test "two issues swapped is not one move: the first difference is taken" <|
            \_ -> Rank.moved [ 1, 2 ] [ 2, 1 ] |> Expect.equal (Just 1)
        ]
