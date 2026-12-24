module RouteTest exposing (suite)

import Expect
import Klar.Locale as Locale
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


parse : String -> Route
parse path =
    Url.fromString ("http://localhost:8804" ++ path) |> Maybe.map Route.parse |> Maybe.withDefault NotFound


routes : List Route
routes =
    [ Dashboard, Directory, NewHire, PrintConfirmation 7, Employee 7, EmployeeJob 7, EmployeeActivity 7, EmployeeEdit 7, EmployeeChange 7, EmployeeHistory 7, Org, Department 3, Inbox, LeaveRequests, LeaveRequest 5, LeaveEdit 5, Reviews, ReviewCycleNew, ReviewCycle 4, ReviewCycleEdit 4, ReviewForm 9, Audit, ReportWorkforce, ReportAbsence, Pay, PayBands, AdminUsers, AdminRoles Nothing, AdminRoles (Just 20), Settings, Search, NotFound ]


suite : Test
suite =
    describe "Route"
        [ describe "round trip"
            (List.map (\route -> test (Route.href route) (\_ -> Expect.equal route (parse (Route.href route)))) routes)
        , test "a query and a fragment do not change the route" <|
            \_ -> Expect.equal (Employee 12) (parse "/people/12?tab=job#top")
        , test "an unknown address is Not found" <|
            \_ -> Expect.equal NotFound (parse "/no/such/page")
        , test "a person id that is not a number is Not found" <|
            \_ -> Expect.equal NotFound (parse "/people/abc")
        , test "/inbox is built and is not declared" <|
            \_ -> Expect.equal ( Inbox, False ) ( parse "/inbox", List.member "/inbox" Route.declared )
        , test "/leave/requests is the list and /leave/requests/9 is one request" <|
            \_ -> Expect.equal [ LeaveRequests, LeaveRequest 9 ] [ parse "/leave/requests", parse "/leave/requests/9" ]
        , test "documents: every person's and the tab of one record" <|
            \_ -> Expect.equal [ Documents, EmployeeDocuments 20, Documents ] [ parse "/documents", parse "/people/20/documents", parse (Route.href Documents) ]
        , test "the equality statement and its printed year" <|
            \_ -> Expect.equal ( [ ReportEquality, PrintEquality 2025 ], True ) ( [ parse "/reports/equality", parse "/print/equality/2025" ], Route.isPrint (PrintEquality 2025) )
        , test "/pay and /pay/bands are built, and no tier 1 path is still declared" <|
            \_ -> Expect.equal ( [ Pay, PayBands ], [] ) ( [ parse "/pay", parse "/pay/bands" ], Route.declared )
        , test "the document title is <page> - People in both languages" <|
            \_ ->
                Expect.equal [ "Directory - People", "Ansatte - People" ]
                    [ Route.title Locale.en Directory, Route.title Locale.nb Directory ]
        ]
