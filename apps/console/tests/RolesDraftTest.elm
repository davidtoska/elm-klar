module RolesDraftTest exposing (suite)

import Api.Roles exposing (Matrix, Role)
import Dict
import Expect
import Page.Roles.Draft as Draft exposing (Dropped(..))
import Test exposing (Test, describe, test)


role : Int -> List String -> List String -> Role
role id granted denied =
    { id = id, name = "Role", description = "", system = False, baseId = Just 1, baseName = "Member", version = 2, members = 0, granted = granted, denied = denied, inherited = [], effective = [] }


matrix : List Role -> Matrix
matrix roles =
    { roles = roles, groups = [] }


suite : Test
suite =
    describe "Page.Roles.Draft.rebase"
        [ test "a change that is not saved stays" <|
            \_ ->
                let
                    draft =
                        Dict.fromList [ ( ( 6, "apikey.revoke" ), "denied" ) ]
                in
                Draft.rebase (matrix [ role 6 [ "apikey.revoke" ] [] ]) draft |> Expect.equal ( draft, NothingDropped )
        , test "the same changes, saved by someone else, empty the draft (console-g2-1)" <|
            \_ ->
                Dict.fromList [ ( ( 6, "apikey.revoke" ), "denied" ), ( ( 6, "apikey.create" ), "granted" ), ( ( 7, "usage.read" ), "inherit" ) ]
                    |> Draft.rebase (matrix [ role 6 [ "apikey.create" ] [ "apikey.revoke" ], role 7 [] [] ])
                    |> Expect.equal ( Dict.empty, AllSaved )
        , test "only what is saved leaves the draft" <|
            \_ ->
                Dict.fromList [ ( ( 6, "apikey.revoke" ), "denied" ), ( ( 6, "apikey.create" ), "granted" ) ]
                    |> Draft.rebase (matrix [ role 6 [] [ "apikey.revoke" ] ])
                    |> Expect.equal ( Dict.singleton ( 6, "apikey.create" ) "granted", NothingDropped )
        , test "the changes of a deleted role are gone, and the others stay" <|
            \_ ->
                Dict.fromList [ ( ( 9, "apikey.revoke" ), "denied" ), ( ( 6, "apikey.create" ), "granted" ) ]
                    |> Draft.rebase (matrix [ role 6 [] [] ])
                    |> Expect.equal ( Dict.singleton ( 6, "apikey.create" ) "granted", RoleGone )
        , test "nothing changed, nothing to say" <|
            \_ ->
                Draft.rebase (matrix [ role 6 [] [] ]) Dict.empty |> Expect.equal ( Dict.empty, NothingDropped )
        ]
