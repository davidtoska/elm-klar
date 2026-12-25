module ShortcutsTest exposing (suite)

import Expect
import Klar.Locale as Locale
import Klar.Shortcut as Shortcut
import Navigation
import Route exposing (Route(..), SprintsTarget(..))
import Shortcuts
import Test exposing (Test, describe, test)


actions : Shortcuts.Actions ()
actions =
    { palette = (), help = (), create = (), search = (), undo = (), go = \_ -> () }


{-| What the `g` sequences of a person with these permissions say.
-}
goesTo : List String -> List String
goesTo permissions =
    Shortcuts.all (\permission -> List.member permission permissions) Locale.en actions
        |> List.map Shortcut.labelOf
        |> List.filter (String.startsWith "Go to")


suite : Test
suite =
    describe "the frame"
        [ test "no shortcut of the one list hides another" <|
            \_ ->
                Shortcut.conflicts (Shortcuts.all (\_ -> True) Locale.en actions)
                    |> List.map .label
                    |> Expect.equal []
        , test "a viewer is told of no key that writes or opens a page they may not see" <|
            \_ ->
                goesTo [ "report.read" ]
                    |> Expect.equal [ "Go to the dashboard", "Go to all issues", "Go to the backlog", "Go to the board", "Go to sprints", "Go to the roadmap", "Go to projects", "Go to activity", "Go to flow and cycle time", "Go to the calendar" ]
        , test "a customer goes to the issues only" <|
            \_ ->
                goesTo [ "issue.create", "issue.editOwn" ]
                    |> Expect.equal [ "Go to all issues" ]
        , test "a project route changes the current project" <|
            \_ ->
                Navigation.currentProject (Just "API") (IssueRoute "web-5")
                    |> Expect.equal (Just "WEB")
        , test "other routes leave it" <|
            \_ ->
                Navigation.currentProject (Just "API") BoardRoute
                    |> Expect.equal (Just "API")
        , test "a list that has no search box has no id for the / key" <|
            \_ ->
                [ Shortcuts.searchBoxOf (SprintsRoute SprintsListing), Shortcuts.searchBoxOf ActivityRoute, Shortcuts.searchBoxOf BoardRoute ]
                    |> Expect.equal [ "", "", "" ]
        , test "the address of All issues with conditions carries them in the rule" <|
            \_ ->
                Route.issuesWhere [ ( "assignee", "5" ), ( "category", "open" ) ]
                    |> Expect.equal "/issues?rule=%7B%22type%22%3A%22group%22%2C%22combinator%22%3A%22all%22%2C%22not%22%3Afalse%2C%22children%22%3A%5B%7B%22type%22%3A%22condition%22%2C%22field%22%3A%22assignee%22%2C%22operator%22%3A%22is%22%2C%22values%22%3A%5B%225%22%5D%7D%2C%7B%22type%22%3A%22condition%22%2C%22field%22%3A%22category%22%2C%22operator%22%3A%22is%22%2C%22values%22%3A%5B%22open%22%5D%7D%5D%7D"
        , test "an address that is not an issue key leaves it" <|
            \_ ->
                Navigation.currentProject Nothing (IssueRoute "nonsense")
                    |> Expect.equal Nothing
        ]
