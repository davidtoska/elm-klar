module ShellTest exposing (suite)

import Api.Admin as Admin
import Dict
import Expect
import Klar.Remote as Remote
import Navigation exposing (NavPage(..))
import Page.Roles
import Route
import Test exposing (Test, describe, test)


{-| Two roles of one permission, as the server answers them.
-}
roles : Admin.Roles
roles =
    { roles = List.map (\id -> { id = id, label = id, labelNb = id, locked = False }) [ "manager", "hr" ]
    , permissions = [ { key = "pay.view", label = "Pay", labelNb = "Lønn", group = "Pay" } ]
    , grants = Dict.fromList [ ( "hr", [ "pay.view" ] ) ]
    }


dirty : Admin.Roles -> Bool
dirty shown =
    Page.Roles.isDirty { saved = Just roles, roles = Remote.Loaded shown }


suite : Test
suite =
    describe "What the shell asks of a page"
        [ describe "the entry of a leave request"
            [ test "one's own is under My time off" <|
                \_ -> Navigation.pageFor (Just 20) (Just 20) (Route.LeaveRequest 7) |> Expect.equal TimeOff
            , test "another person's is under Leave requests" <|
                \_ -> Navigation.pageFor (Just 21) (Just 20) (Route.LeaveRequest 7) |> Expect.equal LeaveRequests
            , test "nothing is marked until it is loaded" <|
                \_ -> Navigation.pageFor (Just 21) Nothing (Route.LeaveRequest 7) |> Expect.equal Elsewhere
            , test "every other address keeps its own entry" <|
                \_ -> Navigation.pageFor (Just 21) Nothing Route.Inbox |> Expect.equal Inbox
            ]
        , describe "unsaved cells of the permission matrix"
            [ test "nothing is unsaved when it is loaded" <|
                \_ -> dirty roles |> Expect.equal False
            , test "a ticked cell is" <|
                \_ -> dirty (Admin.setGrant "manager" "pay.view" True roles) |> Expect.equal True
            , test "a cleared cell is" <|
                \_ -> dirty (Admin.setGrant "hr" "pay.view" False roles) |> Expect.equal True
            , test "ticked and cleared again is not" <|
                \_ -> roles |> Admin.setGrant "manager" "pay.view" True |> Admin.setGrant "manager" "pay.view" False |> dirty |> Expect.equal False
            ]
        ]
