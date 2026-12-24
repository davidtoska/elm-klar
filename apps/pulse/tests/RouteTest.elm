module RouteTest exposing (suite)

import Expect
import Klar.Locale as Locale
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


parse : String -> Route
parse address =
    case Url.fromString ("http://pulse.test" ++ address) of
        Just url ->
            Route.parse url

        Nothing ->
            NotFound


suite : Test
suite =
    describe "Route"
        [ describe "parse (href r) == r"
            (List.map (\route -> test (Route.href route) (\_ -> Expect.equal route (parse (Route.href route))))
                [ Home
                , SignIn
                , Services
                , Service "payments"
                , Settings
                , Simulator
                , Search
                , Audit
                , Users
                , UserNew
                , UserEdit 7
                , Teams
                , Roles
                , ServiceNew
                , ServiceEdit "payments"
                , AlertRules
                , AlertRule 12
                , AlertRuleNew
                , AlertRuleEdit 12
                , Silences
                , Slos
                , Slo 5
                , Incidents
                , Incident 1000
                , PrintIncident 1000
                , Postmortems
                , Postmortem 7
                , PrintPostmortem 7
                , PostmortemEdit 7
                , ActionItems
                , Errors
                , Error 3
                , Explore
                , Dashboards
                , Dashboard 3
                , DashboardEdit 3
                , ScheduleNew
                , ScheduleEdit 2
                , PolicyNew
                , PolicyEdit 2
                ]
            )
        , test "a query does not change the route" <|
            \_ -> Expect.equal Services (parse "/services?page=2&rule=%7B%7D")
        , test "an unknown address is not found" <|
            \_ -> Expect.equal NotFound (parse "/nothing/here")
        , test "a service needs service.read" <|
            \_ -> Expect.equal (Just "service.read") (Route.permission (Service "orders"))
        , test "the administration addresses name their permissions" <|
            \_ ->
                Expect.equal [ Just "user.admin", Just "user.admin", Just "user.admin", Just "team.admin", Just "user.admin" ]
                    (List.map (parse >> Route.permission) [ "/admin/users", "/admin/users/new", "/admin/users/3/edit", "/admin/teams", "/admin/roles" ])
        , test "the report addresses name their permissions" <|
            \_ ->
                Expect.equal [ Just "report.read", Just "alert.read" ]
                    (List.map (parse >> Route.permission) [ "/reports/reliability", "/reports/alerts" ])
        , test "the audit address names audit.read" <|
            \_ -> Expect.equal (Just "audit.read") (Route.permission (parse "/audit"))
        , test "the service form needs service.edit" <|
            \_ -> Expect.equal (Just "service.edit") (Route.permission (parse "/services/payments/edit"))
        , test "the overview needs service.read and the simulator simulator.inject" <|
            \_ -> Expect.equal [ Just "service.read", Just "simulator.inject" ] [ Route.permission Home, Route.permission Simulator ]
        , test "the incident pages need incident.read, and /incidents/new is the planned declare form" <|
            \_ ->
                Expect.equal [ Just "incident.read", Just "incident.read", Just "incident.declare" ] [ Route.permission Incidents, Route.permission (Incident 7), Route.permission (parse "/incidents/new") ]
        , test "the rule editor needs alert.edit, new and edited" <|
            \_ -> Expect.equal [ Just "alert.edit", Just "alert.edit" ] [ Route.permission (parse "/alert-rules/new?from=3"), Route.permission (parse "/alert-rules/3/edit") ]
        , test "settings need no permission" <|
            \_ -> Expect.equal Nothing (Route.permission Settings)
        , test "a service belongs to the Services entry" <|
            \_ -> Expect.equal "services" (Route.key (Service "orders"))
        , test "titles exist in both languages" <|
            \_ -> Expect.notEqual (Route.title Locale.en Services) (Route.title Locale.nb Services)
        ]
