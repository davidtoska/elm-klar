module ShortcutsTest exposing (suite)

import Expect
import Klar.Locale as Locale
import Klar.Shortcut as Shortcut
import Navigation
import Route exposing (Route(..))
import Shortcuts
import Test exposing (Test, describe, test)


actions : Shortcuts.Actions ()
actions =
    { palette = (), help = (), create = (), search = (), go = \_ -> () }


suite : Test
suite =
    describe "the frame"
        [ test "no shortcut of the one list hides another" <|
            \_ ->
                Shortcut.conflicts (Shortcuts.all Locale.en actions)
                    |> List.map .label
                    |> Expect.equal []
        , test "a project route changes the current project" <|
            \_ ->
                Navigation.currentProject (Just "API") (IssueRoute "web-5")
                    |> Expect.equal (Just "WEB")
        , test "other routes leave it" <|
            \_ ->
                Navigation.currentProject (Just "API") BoardRoute
                    |> Expect.equal (Just "API")
        , test "an address that is not an issue key leaves it" <|
            \_ ->
                Navigation.currentProject Nothing (IssueRoute "nonsense")
                    |> Expect.equal Nothing
        ]
