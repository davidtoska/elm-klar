module Route exposing (Route(..), href, ids, parse, queryOf, tenantOf, title, toString)

{-| The addresses of the application: real paths (`/tenants`), parsed with `Url.Parser`
(recipe 10). `parse (href route)` is the route, for every route; an address no screen owns is
`NotFound`. Only screens that are built have a route: the others arrive with their slices.
-}

import Copy
import Copy.Admin as AdminTexts
import Copy.Billing as BillingTexts
import Copy.Deliveries as DeliveryTexts
import Copy.Events as EventTexts
import Copy.FlagExtras as FlagExtra
import Copy.Flags as FlagTexts
import Copy.Invoices as InvoiceTexts
import Copy.PlanEdit as PlanTexts
import Copy.Reports as ReportTexts
import Copy.Requests as RequestTexts
import Copy.Rollouts as RolloutTexts
import Copy.Security as SecurityTexts
import Copy.Shell as Shell
import Copy.Sso as SsoTexts
import Copy.Webhooks as WebhookTexts
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


type Route
    = Home
    | SignIn
    | Tenants
    | TenantNew
    | Tenant Int
    | TenantMembers Int
    | TenantEdit Int
    | TenantMember Int Int
    | TenantInvitations Int
    | TenantInviteNew Int
    | TenantApiKeys Int
    | TenantApiKeyNew Int
    | TenantApiRequests Int
    | TenantWebhooks Int
    | TenantEndpoint Int Int
    | TenantDelivery Int String
    | Deliveries
    | Events
    | Plans
    | PlanEdit Int
    | Invoices
    | Invoice Int
    | TenantInvoice Int Int
    | TenantBilling Int
    | PrintInvoice Int Int
    | TenantUsage Int
    | Delivery String
    | TenantFeatures Int
    | TenantRoles Int
    | TenantRole Int Int
    | TenantSupport Int
    | TenantSecurity Int
    | TenantSso Int
    | Impersonations
    | Audit
    | ReportRevenue
    | ReportUsage
    | Flags
    | Flag String
    | TenantAudit Int
    | Outbox
    | TenantOutbox Int
    | Staff
    | PlatformSettings
    | TenantNotes Int
    | Rollouts
    | Search
    | Invite String
    | SsoLogin String
    | Profile
    | Appearance
    | NotFound


{-| The organisation whose page this is.
-}
tenantOf : Route -> Maybe Int
tenantOf route =
    case route of
        Tenant id ->
            Just id

        TenantMembers id ->
            Just id

        TenantEdit id ->
            Just id

        TenantMember id _ ->
            Just id

        TenantInvitations id ->
            Just id

        TenantInviteNew id ->
            Just id

        TenantApiKeys id ->
            Just id

        TenantApiKeyNew id ->
            Just id

        TenantApiRequests id ->
            Just id

        TenantWebhooks id ->
            Just id

        TenantEndpoint id _ ->
            Just id

        TenantDelivery id _ ->
            Just id

        TenantInvoice id _ ->
            Just id

        TenantBilling id ->
            Just id

        PrintInvoice id _ ->
            Just id

        TenantUsage id ->
            Just id

        TenantFeatures id ->
            Just id

        TenantRoles id ->
            Just id

        TenantRole id _ ->
            Just id

        TenantSupport id ->
            Just id

        TenantSecurity id ->
            Just id

        TenantSso id ->
            Just id

        TenantAudit id ->
            Just id

        TenantOutbox id ->
            Just id

        TenantNotes id ->
            Just id

        _ ->
            Nothing


{-| The path without its first slash; also the id of a navigation entry.
-}
toString : Route -> String
toString route =
    case route of
        Home ->
            ""

        SignIn ->
            "sign-in"

        Tenants ->
            "tenants"

        TenantNew ->
            "tenants/new"

        Tenant id ->
            "tenants/" ++ String.fromInt id

        TenantMembers id ->
            "tenants/" ++ String.fromInt id ++ "/members"

        TenantEdit id ->
            "tenants/" ++ String.fromInt id ++ "/edit"

        TenantMember id uid ->
            "tenants/" ++ String.fromInt id ++ "/members/" ++ String.fromInt uid

        TenantInvitations id ->
            "tenants/" ++ String.fromInt id ++ "/invitations"

        TenantInviteNew id ->
            "tenants/" ++ String.fromInt id ++ "/invitations/new"

        TenantApiKeys id ->
            "tenants/" ++ String.fromInt id ++ "/api-keys"

        TenantApiKeyNew id ->
            "tenants/" ++ String.fromInt id ++ "/api-keys/new"

        TenantWebhooks id ->
            "tenants/" ++ String.fromInt id ++ "/webhooks"

        TenantEndpoint id eid ->
            "tenants/" ++ String.fromInt id ++ "/webhooks/" ++ String.fromInt eid

        TenantDelivery id did ->
            "tenants/" ++ String.fromInt id ++ "/deliveries/" ++ did

        Deliveries ->
            "deliveries"

        Events ->
            "events"

        Plans ->
            "plans"

        PlanEdit id ->
            "plans/" ++ String.fromInt id ++ "/edit"

        Invoices ->
            "invoices"

        Invoice id ->
            "invoices/" ++ String.fromInt id

        TenantInvoice id iid ->
            "tenants/" ++ String.fromInt id ++ "/invoices/" ++ String.fromInt iid

        TenantBilling id ->
            "tenants/" ++ String.fromInt id ++ "/billing"

        PrintInvoice id iid ->
            "print/tenants/" ++ String.fromInt id ++ "/invoices/" ++ String.fromInt iid

        TenantUsage id ->
            "tenants/" ++ String.fromInt id ++ "/usage"

        Delivery did ->
            "deliveries/" ++ did

        TenantFeatures id ->
            "tenants/" ++ String.fromInt id ++ "/features"

        TenantApiRequests id ->
            "tenants/" ++ String.fromInt id ++ "/api-requests"

        TenantRoles id ->
            "tenants/" ++ String.fromInt id ++ "/roles"

        TenantRole id rid ->
            "tenants/" ++ String.fromInt id ++ "/roles/" ++ String.fromInt rid

        TenantSupport id ->
            "tenants/" ++ String.fromInt id ++ "/support-access"

        TenantSecurity id ->
            "tenants/" ++ String.fromInt id ++ "/security"

        TenantSso id ->
            "tenants/" ++ String.fromInt id ++ "/sso"

        Impersonations ->
            "impersonations"

        Audit ->
            "audit"

        ReportRevenue ->
            "reports/revenue"

        ReportUsage ->
            "reports/usage"

        Flags ->
            "flags"

        Flag key ->
            "flags/" ++ key

        TenantAudit id ->
            "tenants/" ++ String.fromInt id ++ "/audit"

        Outbox ->
            "outbox"

        TenantOutbox id ->
            "tenants/" ++ String.fromInt id ++ "/outbox"

        Staff ->
            "staff"

        PlatformSettings ->
            "settings/platform"

        TenantNotes id ->
            "tenants/" ++ String.fromInt id ++ "/notes"

        Rollouts ->
            "rollouts"

        Search ->
            "search"

        Invite token ->
            "invite/" ++ token

        SsoLogin slug ->
            "sso/" ++ slug

        Profile ->
            "settings/profile"

        Appearance ->
            "settings/appearance"

        NotFound ->
            "not-found"


href : Route -> String
href route =
    "/" ++ toString route


{-| The side navigation keeps its entries by route.
-}
ids : Ids Route
ids =
    Ids.make
        { toKey = toString
        , fromKey = \key -> Url.fromString ("http://console/" ++ key) |> Maybe.map parse
        }


{-| The page's own query: what follows the `?`, without the `?`.
-}
queryOf : Url -> String
queryOf url =
    Maybe.withDefault "" url.query


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Home Parser.top
        , Parser.map SignIn (Parser.s "sign-in")
        , Parser.map Tenants (Parser.s "tenants")
        , Parser.map TenantNew (Parser.s "tenants" </> Parser.s "new")
        , Parser.map Tenant (Parser.s "tenants" </> Parser.int)
        , Parser.map TenantMembers (Parser.s "tenants" </> Parser.int </> Parser.s "members")
        , Parser.map TenantEdit (Parser.s "tenants" </> Parser.int </> Parser.s "edit")
        , Parser.map TenantMember (Parser.s "tenants" </> Parser.int </> Parser.s "members" </> Parser.int)
        , Parser.map TenantInvitations (Parser.s "tenants" </> Parser.int </> Parser.s "invitations")
        , Parser.map TenantApiKeys (Parser.s "tenants" </> Parser.int </> Parser.s "api-keys")
        , Parser.map TenantApiKeyNew (Parser.s "tenants" </> Parser.int </> Parser.s "api-keys" </> Parser.s "new")
        , Parser.map TenantApiRequests (Parser.s "tenants" </> Parser.int </> Parser.s "api-requests")
        , Parser.map TenantWebhooks (Parser.s "tenants" </> Parser.int </> Parser.s "webhooks")
        , Parser.map TenantEndpoint (Parser.s "tenants" </> Parser.int </> Parser.s "webhooks" </> Parser.int)
        , Parser.map TenantDelivery (Parser.s "tenants" </> Parser.int </> Parser.s "deliveries" </> Parser.string)
        , Parser.map Deliveries (Parser.s "deliveries")
        , Parser.map Events (Parser.s "events")
        , Parser.map Plans (Parser.s "plans")
        , Parser.map PlanEdit (Parser.s "plans" </> Parser.int </> Parser.s "edit")
        , Parser.map Invoices (Parser.s "invoices")
        , Parser.map Invoice (Parser.s "invoices" </> Parser.int)
        , Parser.map TenantInvoice (Parser.s "tenants" </> Parser.int </> Parser.s "invoices" </> Parser.int)
        , Parser.map TenantBilling (Parser.s "tenants" </> Parser.int </> Parser.s "billing")
        , Parser.map PrintInvoice (Parser.s "print" </> Parser.s "tenants" </> Parser.int </> Parser.s "invoices" </> Parser.int)
        , Parser.map TenantUsage (Parser.s "tenants" </> Parser.int </> Parser.s "usage")
        , Parser.map Delivery (Parser.s "deliveries" </> Parser.string)
        , Parser.map TenantFeatures (Parser.s "tenants" </> Parser.int </> Parser.s "features")
        , Parser.map TenantInviteNew (Parser.s "tenants" </> Parser.int </> Parser.s "invitations" </> Parser.s "new")
        , Parser.map TenantRoles (Parser.s "tenants" </> Parser.int </> Parser.s "roles")
        , Parser.map TenantRole (Parser.s "tenants" </> Parser.int </> Parser.s "roles" </> Parser.int)
        , Parser.map TenantSupport (Parser.s "tenants" </> Parser.int </> Parser.s "support-access")
        , Parser.map TenantSecurity (Parser.s "tenants" </> Parser.int </> Parser.s "security")
        , Parser.map TenantSso (Parser.s "tenants" </> Parser.int </> Parser.s "sso")
        , Parser.map TenantAudit (Parser.s "tenants" </> Parser.int </> Parser.s "audit")
        , Parser.map Impersonations (Parser.s "impersonations")
        , Parser.map Audit (Parser.s "audit")
        , Parser.map ReportRevenue (Parser.s "reports" </> Parser.s "revenue")
        , Parser.map ReportUsage (Parser.s "reports" </> Parser.s "usage")
        , Parser.map Flags (Parser.s "flags")
        , Parser.map Flag (Parser.s "flags" </> Parser.string)
        , Parser.map Outbox (Parser.s "outbox")
        , Parser.map TenantOutbox (Parser.s "tenants" </> Parser.int </> Parser.s "outbox")
        , Parser.map Staff (Parser.s "staff")
        , Parser.map PlatformSettings (Parser.s "settings" </> Parser.s "platform")
        , Parser.map TenantNotes (Parser.s "tenants" </> Parser.int </> Parser.s "notes")
        , Parser.map Rollouts (Parser.s "rollouts")
        , Parser.map Search (Parser.s "search")
        , Parser.map Invite (Parser.s "invite" </> Parser.string)
        , Parser.map SsoLogin (Parser.s "sso" </> Parser.string)
        , Parser.map Profile (Parser.s "settings" </> Parser.s "profile")
        , Parser.map Appearance (Parser.s "settings" </> Parser.s "appearance")
        ]


parse : Url -> Route
parse url =
    Parser.parse parser url |> Maybe.withDefault NotFound


{-| The name of the screen: the heading, the navigation entry and the document title.
-}
title : Locale -> Route -> String
title locale route =
    case route of
        Home ->
            Copy.dashboard locale

        SignIn ->
            Copy.signIn locale

        Tenants ->
            Copy.tenants locale

        TenantNew ->
            Copy.newTenant locale

        Tenant _ ->
            Copy.overview locale

        TenantMembers _ ->
            Copy.members locale

        TenantEdit _ ->
            Copy.editTenant locale

        TenantMember _ _ ->
            Copy.member locale

        TenantInvitations _ ->
            Copy.invitations locale

        TenantInviteNew _ ->
            Copy.inviteMembers locale

        TenantApiKeys _ ->
            Copy.apiKeys locale

        TenantApiKeyNew _ ->
            Copy.apiKeyNew locale

        TenantWebhooks _ ->
            WebhookTexts.title locale

        TenantEndpoint _ _ ->
            DeliveryTexts.endpointTitle locale

        TenantDelivery _ _ ->
            DeliveryTexts.deliveryTitle locale

        Deliveries ->
            DeliveryTexts.logTitle locale

        Events ->
            EventTexts.title locale

        Plans ->
            BillingTexts.plansTitle locale

        PlanEdit _ ->
            PlanTexts.editTitle locale

        Invoices ->
            InvoiceTexts.title locale

        Invoice _ ->
            InvoiceTexts.invoiceTitle locale

        TenantInvoice _ _ ->
            InvoiceTexts.invoiceTitle locale

        TenantBilling _ ->
            InvoiceTexts.billingTitle locale

        PrintInvoice _ _ ->
            InvoiceTexts.invoiceTitle locale

        TenantUsage _ ->
            BillingTexts.usageTitle locale

        Delivery _ ->
            DeliveryTexts.deliveryTitle locale

        TenantFeatures _ ->
            FlagExtra.featuresTitle locale

        TenantApiRequests _ ->
            RequestTexts.title locale

        TenantRoles _ ->
            Copy.roles locale

        TenantRole _ _ ->
            Copy.roleTitle locale

        TenantSupport _ ->
            Copy.supportAccess locale

        TenantSecurity _ ->
            SecurityTexts.navSecurity locale

        TenantSso _ ->
            SsoTexts.title locale

        Impersonations ->
            Copy.supportSessions locale

        Audit ->
            Copy.auditLog locale

        ReportRevenue ->
            ReportTexts.revenueTitle locale

        ReportUsage ->
            ReportTexts.usageTitle locale

        Flags ->
            FlagTexts.title locale

        Flag _ ->
            FlagTexts.title locale

        TenantAudit _ ->
            Copy.auditLog locale

        Outbox ->
            AdminTexts.outboxTitle locale

        TenantOutbox _ ->
            AdminTexts.outboxTitle locale

        Staff ->
            AdminTexts.staffTitle locale

        PlatformSettings ->
            AdminTexts.settingsTitle locale

        TenantNotes _ ->
            AdminTexts.notesTitle locale

        Rollouts ->
            RolloutTexts.rolloutsTitle locale

        Search ->
            Shell.searchTitle locale

        Invite _ ->
            Copy.invitations locale

        SsoLogin _ ->
            SsoTexts.providerTitle locale

        Profile ->
            Copy.profile locale

        Appearance ->
            Copy.appearance locale

        NotFound ->
            Copy.notFound locale
