module UiTest exposing (suite)

import Expect
import Test exposing (Test, describe, test)
import Ui


suite : Test
suite =
    describe "Ui.beside, where the keyboard goes when a row goes away"
        [ test "the row after it" <|
            \_ -> beside 2 [ 1, 2, 3 ] |> Expect.equal (Just 3)
        , test "the row before it, at the end" <|
            \_ -> beside 3 [ 1, 2, 3 ] |> Expect.equal (Just 2)
        , test "none, when it was alone" <|
            \_ -> beside 1 [ 1 ] |> Expect.equal Nothing
        , test "none, for a row that is not there" <|
            \_ -> beside 9 [ 1, 2, 3 ] |> Expect.equal Nothing
        ]


beside : Int -> List Int -> Maybe Int
beside =
    Ui.beside identity
