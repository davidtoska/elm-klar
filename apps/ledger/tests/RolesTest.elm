module RolesTest exposing (suite)

import Expect
import Page.Roles as Roles
import Set
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "ledger-r-1: a draft of the roles on top of what someone else saved"
        [ test "what they gave and took stands, and so does what this person gave and took" <|
            \_ ->
                Roles.rebase
                    { from = Set.fromList [ ( "sales", "a" ), ( "sales", "b" ), ( "auditor", "a" ) ]
                    , onto = Set.fromList [ ( "sales", "a" ), ( "sales", "b" ), ( "sales", "bank.read" ) ]
                    }
                    (Set.fromList [ ( "sales", "a" ), ( "auditor", "a" ), ( "auditor", "b" ) ])
                    |> Expect.equal (Set.fromList [ ( "sales", "a" ), ( "sales", "bank.read" ), ( "auditor", "b" ) ])
        , test "the same change made by both leaves nothing to save" <|
            \_ ->
                let
                    same =
                        Set.fromList [ ( "sales", "bank.read" ) ]
                in
                Roles.rebase { from = Set.empty, onto = same } same |> Expect.equal same
        ]
