module PlanWriteTest exposing (suite)

import Api.PlanWrite as PlanWrite
import Expect
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "PlanWrite"
        [ test "an amount in minor units" <|
            \_ -> Expect.equal (Just 9950) (PlanWrite.parseDecimal 2 "99.50")
        , test "a comma works" <|
            \_ -> Expect.equal (Just 9905) (PlanWrite.parseDecimal 2 " 99,05 ")
        , test "a whole number" <|
            \_ -> Expect.equal (Just 4900) (PlanWrite.parseDecimal 2 "49")
        , test "too many decimals" <|
            \_ -> Expect.equal Nothing (PlanWrite.parseDecimal 2 "1.234")
        , test "a unit price in millionths" <|
            \_ -> Expect.equal (Just 400) (PlanWrite.parseDecimal 6 "0.0004")
        , test "words and negatives" <|
            \_ ->
                Expect.equal [ Nothing, Nothing, Nothing ]
                    [ PlanWrite.parseDecimal 2 "abc", PlanWrite.parseDecimal 2 "-5", PlanWrite.parseDecimal 0 "" ]
        , test "minor units as text" <|
            \_ -> Expect.equal "99.05" (PlanWrite.minorText 9905)
        ]
