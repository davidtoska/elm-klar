module RouteTest exposing (suite)

import Expect
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


every : List Route
every =
    [ Home, SignIn, Tenants, TenantNew, Tenant 7, TenantMembers 7, TenantEdit 7, TenantMember 7 42, TenantInvitations 7, TenantInviteNew 7, TenantApiKeys 7, TenantApiKeyNew 7, TenantWebhooks 7, TenantEndpoint 7 3, TenantDelivery 7 "dlv_00ff", Deliveries, Delivery "dlv_00ff", TenantFeatures 7, TenantRoles 7, TenantRole 7 12, TenantSupport 7, TenantSecurity 7, TenantSso 7, SsoLogin "nordlys", Events, Plans, PlanEdit 3, TenantUsage 7, TenantApiRequests 7, Rollouts, Impersonations, Audit, ReportRevenue, ReportUsage, Flags, Flag "new-export-pipeline", TenantAudit 7, Invite "ab12cd", Profile, Appearance, Search, Invoices, Invoice 9, TenantInvoice 7 9, TenantBilling 7, PrintInvoice 7 9, Outbox, TenantOutbox 7, Staff, PlatformSettings, TenantNotes 7 ]


parseText : String -> Route
parseText path =
    Url.fromString ("http://console" ++ path)
        |> Maybe.map Route.parse
        |> Maybe.withDefault NotFound


suite : Test
suite =
    describe "Route"
        [ describe "parse (href route) is the route"
            (List.map
                (\route -> test (Route.href route) (\_ -> parseText (Route.href route) |> Expect.equal route))
                every
            )
        , test "an address no screen owns is NotFound" <|
            \_ -> parseText "/tenants/7/nope" |> Expect.equal NotFound
        , test "a non-numeric tenant id is NotFound" <|
            \_ -> parseText "/tenants/abc/edit" |> Expect.equal NotFound
        , test "the query is not part of the route" <|
            \_ -> parseText "/tenants?status=trial&page=2" |> Expect.equal Tenants
        ]
