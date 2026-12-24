module RouteTest exposing (suite)

import Expect
import Route exposing (AdminTab(..), MyTab(..), ProjectTab(..), ProjectsTarget(..), Route(..), SettingsTab(..), SprintsTarget(..), WorkspaceTarget(..))
import Test exposing (Test, describe, test)
import Url


{-| The addresses of the client. `scripts/browser.test.mjs` reads the paths between the two
marker lines for its route sweep (C3), so the test and the sweep use one list.
-}
routes : List ( String, Route )
routes =
    -- ROUTES-BEGIN
    [ ( "/", DashboardRoute )
    , ( "/reports/velocity", VelocityRoute )
    , ( "/issues", BacklogRoute )
    , ( "/backlog", ProjectBacklogRoute )
    , ( "/my", MyRoute MyAssigned )
    , ( "/my/reported", MyRoute MyReported )
    , ( "/my/watching", MyRoute MyWatching )
    , ( "/views", ViewsRoute )
    , ( "/dashboard", DashboardRoute )
    , ( "/board", BoardRoute )
    , ( "/admin/users", AdminRoute AdminUsers )
    , ( "/admin/roles", AdminRoute AdminRoles )
    , ( "/admin/audit", AdminRoute AdminAudit )
    , ( "/activity", ActivityRoute )
    , ( "/issues/new", NewIssueRoute )
    , ( "/issues/KEY", IssueRoute "KEY" )
    , ( "/issues/KEY/edit", EditIssueRoute "KEY" )
    , ( "/projects", ProjectsRoute ProjectsListing )
    , ( "/projects/new", ProjectsRoute ProjectsCreate )
    , ( "/projects/PKEY", ProjectsRoute (ProjectsOverview "PKEY") )
    , ( "/projects/PKEY/settings", ProjectsRoute (ProjectsSettings "PKEY" TabGeneral) )
    , ( "/projects/PKEY/settings/members", ProjectsRoute (ProjectsSettings "PKEY" TabMembers) )
    , ( "/projects/PKEY/settings/labels", ProjectsRoute (ProjectsSettings "PKEY" TabLabels) )
    , ( "/projects/PKEY/workflow", ProjectsRoute (ProjectsWorkflow "PKEY") )
    , ( "/reports/flow", WorkspaceRoute WorkspaceFlow )
    , ( "/calendar", WorkspaceRoute WorkspaceCalendar )
    , ( "/triage", WorkspaceRoute WorkspaceTriage )
    , ( "/import", WorkspaceRoute WorkspaceImport )
    , ( "/trash", WorkspaceRoute WorkspaceTrash )
    , ( "/projects/PKEY/releases", ProjectsRoute (ProjectsReleases "PKEY") )
    , ( "/releases/1", ProjectsRoute (ProjectsRelease 1) )
    , ( "/print/release/1", ProjectsRoute (ProjectsReleasePrint 1) )
    , ( "/projects/PKEY/roadmap", ProjectsRoute (ProjectsRoadmap "PKEY") )
    , ( "/projects/PKEY/roadmap/schedule", ProjectsRoute (ProjectsSchedule "PKEY") )
    , ( "/sprints", SprintsRoute SprintsListing )
    , ( "/sprints/ID", SprintsRoute (SprintsDetail 3) )
    , ( "/sprints/ID/plan", SprintsRoute (SprintsPlan 3) )
    , ( "/print/sprint/ID", SprintsRoute (SprintsPrint 3) )
    , ( "/settings", SettingsRoute SettingsAppearance )
    , ( "/settings/profile", SettingsRoute SettingsProfile )
    , ( "/settings/notifications", SettingsRoute SettingsNotifications )
    , ( "/settings/shortcuts", SettingsRoute SettingsShortcuts )
    , ( "/inbox", InboxRoute )
    , ( "/search", SearchRoute )
    ]



-- ROUTES-END


parse : String -> Route
parse path =
    case Url.fromString ("http://localhost" ++ path) of
        Just url ->
            Route.parse url

        Nothing ->
            NotFoundRoute


{-| The example paths carry the placeholders `KEY` and `ID`; the sweep fills them from the API.
-}
concrete : String -> String
concrete path =
    path
        |> String.replace "/sprints/ID" "/sprints/3"
        |> String.replace "/print/sprint/ID" "/print/sprint/3"


suite : Test
suite =
    describe "Route"
        [ describe "parse"
            (List.map
                (\( path, route ) ->
                    test path <| \_ -> Expect.equal route (parse (concrete path))
                )
                routes
            )
        , describe "round trip"
            (List.map
                (\( path, route ) ->
                    test ("href of " ++ path) <| \_ -> Expect.equal route (parse (Route.href route))
                )
                routes
            )
        , test "the root is Home, and /dashboard is its old address" <| \_ -> Expect.equal [ DashboardRoute, DashboardRoute ] [ parse "/", parse "/dashboard" ]
        , test "an unknown address is not found" <| \_ -> Expect.equal NotFoundRoute (parse "/nowhere")
        , test "the sprint form is a modal, not a route" <| \_ -> Expect.equal [ NotFoundRoute, NotFoundRoute ] [ parse "/sprints/new", parse "/sprints/3/edit" ]
        , test "a project address is its key, never a number or lower case" <| \_ -> Expect.equal [ NotFoundRoute, NotFoundRoute, NotFoundRoute ] [ parse "/projects/web", parse "/projects/1", parse "/projects/1/edit" ]
        , test "a real key opens the overview" <| \_ -> Expect.equal (ProjectsRoute (ProjectsOverview "WEB")) (parse "/projects/WEB")
        , test "not found has an address that parses to not found" <| \_ -> Expect.equal NotFoundRoute (parse (Route.href NotFoundRoute))
        ]
