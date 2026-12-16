module RouteTest exposing (suite)

import Expect
import Route exposing (MyTab(..), ProjectsTarget(..), Route(..), SprintsTarget(..))
import Test exposing (Test, describe, test)
import Url


{-| The addresses of the client. `scripts/browser.test.mjs` reads the paths between the two
marker lines for its route sweep (C3), so the test and the sweep use one list.
-}
routes : List ( String, Route )
routes =
    -- ROUTES-BEGIN
    [ ( "/issues", BacklogRoute )
    , ( "/backlog", ProjectBacklogRoute )
    , ( "/my", MyRoute MyAssigned )
    , ( "/my/reported", MyRoute MyReported )
    , ( "/my/watching", MyRoute MyWatching )
    , ( "/views", ViewsRoute )
    , ( "/dashboard", DashboardRoute )
    , ( "/board", BoardRoute )
    , ( "/audit", AuditRoute )
    , ( "/activity", ActivityRoute )
    , ( "/issues/new", NewIssueRoute )
    , ( "/issues/KEY", IssueRoute "KEY" )
    , ( "/issues/KEY/edit", EditIssueRoute "KEY" )
    , ( "/projects", ProjectsRoute ProjectsListing )
    , ( "/projects/new", ProjectsRoute ProjectsCreate )
    , ( "/projects/ID", ProjectsRoute (ProjectsDetail 7) )
    , ( "/projects/ID/edit", ProjectsRoute (ProjectsEdit 7) )
    , ( "/sprints", SprintsRoute SprintsListing )
    , ( "/sprints/ID", SprintsRoute (SprintsDetail 3) )
    , ( "/sprints/ID/plan", SprintsRoute (SprintsPlan 3) )
    , ( "/print/sprint/ID", SprintsRoute (SprintsPrint 3) )
    , ( "/settings", SettingsRoute )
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
        |> String.replace "/projects/ID" "/projects/7"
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
        , test "the root is the backlog" <| \_ -> Expect.equal BacklogRoute (parse "/")
        , test "an unknown address is not found" <| \_ -> Expect.equal NotFoundRoute (parse "/nowhere")
        , test "the sprint form is a modal, not a route" <| \_ -> Expect.equal [ NotFoundRoute, NotFoundRoute ] [ parse "/sprints/new", parse "/sprints/3/edit" ]
        , test "a project address needs a number" <| \_ -> Expect.equal NotFoundRoute (parse "/projects/web")
        , test "not found has an address that parses to not found" <| \_ -> Expect.equal NotFoundRoute (parse (Route.href NotFoundRoute))
        ]
