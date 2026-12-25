module RouteTest exposing (suite)

import Expect
import Route exposing (Route(..))
import Route.Sla
import Test exposing (Test, describe, test)
import Url


parse : String -> Route
parse address =
    Url.fromString ("http://localhost" ++ address)
        |> Maybe.map Route.fromUrl
        |> Maybe.withDefault NotFound


routes : List Route
routes =
    [ SignIn
    , Dashboard
    , Inbox "needsReply" Nothing
    , Inbox "mine" (Just 35990)
    , Inbox "snoozed" Nothing
    , Macros
    , Topics
    , MacroNew
    , MacroEdit 7
    , Views
    , Sla Route.Sla.Overview
    , Sla (Route.Sla.Plan 3)
    , Sla (Route.Sla.Calendar 2)
    , Audit
    , Tickets ""
    , Tickets "status=open&page=2"
    , Ticket 12
    , TicketAssist 12
    , NewTicket
    , Customers ""
    , Customers "q=ada"
    , Customer 3
    , CustomerImport
    , Shifts ""
    , Shifts "date=2026-12-09&queue=2"
    , Survey "Zk3-_x"
    , Help "a1B2-_x"
    , TicketMerge 12 (Just 15)
    , Search "late invoice"
    , Organisations ""
    , Organisations "page=2"
    , Organisation 4
    , Settings
    , Notifications
    , Kb Nothing
    , Kb (Just 3)
    , KbArticle 9
    , KbNew
    , KbEdit 9
    , KbHistory 9
    , ReportSla ""
    , ReportSla "from=2026-11-01&to=2026-11-30&queue=2"
    , OrganisationNew
    , OrganisationEdit 7
    , ReportCsat ""
    , ReportCsat "from=2026-11-01&to=2026-11-30"
    , ReportAgents "queue=2"
    , ReportVolume ""
    , ReportVolume "from=2025-01-01&to=2026-12-31"
    ]


suite : Test
suite =
    describe "Route"
        [ test "parse (href r) == r for every route" <|
            \_ ->
                List.map (\r -> parse (Route.href r)) routes
                    |> Expect.equal routes
        , test "the root is the dashboard" <|
            \_ -> parse "/" |> Expect.equal Dashboard
        , test "a ticket address is a path, not a fragment" <|
            \_ -> Route.href (Ticket 12) |> Expect.equal "/tickets/12"
        , test "the assistant's deep link is the ticket's address plus /assist" <|
            \_ -> Expect.equal ( parse "/tickets/12/assist", Route.href (TicketAssist 12), Route.key (TicketAssist 12) ) ( TicketAssist 12, "/tickets/12/assist", Tickets "" )
        , test "the query of the list is kept" <|
            \_ -> parse "/tickets?status=open&sort=due" |> Expect.equal (Tickets "status=open&sort=due")
        , test "tickets/new is the new-ticket form, not a ticket" <|
            \_ -> parse "/tickets/new" |> Expect.equal NewTicket
        , test "an unknown path is Not found" <|
            \_ -> parse "/nope" |> Expect.equal NotFound
        , test "a ticket id that is no number is Not found" <|
            \_ -> parse "/tickets/abc" |> Expect.equal NotFound
        , test "a report keeps its period and queue in the address, and shares one menu entry" <|
            \_ ->
                Expect.equal ( parse "/reports/sla?from=2026-11-01&to=2026-11-30", Route.key (ReportVolume "queue=3") )
                    ( ReportSla "from=2026-11-01&to=2026-11-30", ReportVolume "" )
        , test "a ticket and the list share one menu entry" <|
            \_ -> Route.key (Ticket 5) |> Expect.equal (Tickets "")
        , test "the administration pages and the new-ticket form name the permission they need" <|
            \_ ->
                List.map Route.permission [ Macros, Sla Route.Sla.Overview, Audit, NewTicket, Dashboard, Tickets "", Ticket 3, Settings ]
                    |> Expect.equal [ Just "macro.write", Just "sla.write", Just "audit.read", Just "ticket.create", Nothing, Nothing, Nothing, Nothing ]
        ]
