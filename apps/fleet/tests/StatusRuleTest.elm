module StatusRuleTest exposing (suite)

import Expect
import Klar.Rule as Rule
import StatusRule
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "StatusRule: the status of the orders list lives in the rule"
        [ test "an empty rule limits nothing" <|
            \_ ->
                Expect.equal ( Nothing, [] ) ( StatusRule.status Rule.emptyGroup, StatusRule.params Rule.emptyGroup )
        , test "a status goes into the rule and out as the server's parameter" <|
            \_ ->
                let
                    rule =
                        StatusRule.withStatus (Just "failed") Rule.emptyGroup
                in
                Expect.equal ( Just "failed", [ ( "status", "failed" ) ] ) ( StatusRule.status rule, StatusRule.params rule )
        , test "setting another status replaces the first" <|
            \_ ->
                StatusRule.withStatus (Just "new") (StatusRule.withStatus (Just "failed") Rule.emptyGroup)
                    |> StatusRule.params
                    |> Expect.equal [ ( "status", "new" ) ]
        , test "taking the status away leaves the rule empty of it" <|
            \_ ->
                StatusRule.withStatus Nothing (StatusRule.withStatus (Just "failed") Rule.emptyGroup)
                    |> StatusRule.params
                    |> Expect.equal []
        , test "several statuses of a saved view go out comma-separated" <|
            \_ ->
                Rule.allOf [ Rule.isAnyOf "status" [ "new", "planned" ] ]
                    |> StatusRule.params
                    |> Expect.equal [ ( "status", "new,planned" ) ]
        ]
