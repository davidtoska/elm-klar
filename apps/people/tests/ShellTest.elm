module ShellTest exposing (suite)

import Api.Admin as Admin
import Dict
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Theme as Theme
import Navigation exposing (NavPage(..))
import Page.Roles
import Route
import Shell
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


start : { seed : String, browser : Settings.Settings, settings : Settings.Settings }
start =
    """{"seed":"s","language":"nb-NO","preferences":{"locale":"en","mode":"dark","density":"compact"}}"""
        |> D.decodeString D.value
        |> Result.withDefault E.null
        |> Shell.startSettings


look : Settings.Settings -> ( String, Theme.Mode, Theme.Density )
look settings =
    ( Locale.toCode (Settings.locale settings), Settings.mode settings, Settings.density settings )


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
        , describe "the language and the look of the person who signs in, on a Norwegian browser where somebody chose English and dark"
            [ test "the sign-in page is as it was chosen last" <|
                \_ -> look start.settings |> Expect.equal ( "en", Theme.Dark, Theme.Compact )
            , test "somebody who never chose gets the browser's, as from the server" <|
                \_ -> start.settings |> Shell.settingsOf start.browser E.null |> look |> Expect.equal ( "nb", Theme.Light, Theme.Normal )
            , test "somebody who chose gets that" <|
                \_ ->
                    start.settings
                        |> Shell.settingsOf start.browser (E.object [ ( "locale", E.string "en" ), ( "mode", E.string "light" ) ])
                        |> look
                        |> Expect.equal ( "en", Theme.Light, Theme.Normal )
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
