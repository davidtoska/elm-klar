module Pages.Shown exposing (Shown(..), isStaff, shown)

{-| What is shown for a route (split from `Pages` in S21).
-}

import Context exposing (Context)
import Route exposing (Route)


{-| What is shown for a route: a page, or one of the two status pages.
-}
type Shown
    = Dashboard
    | HomeOf Int
    | Tenants
    | Overview Int
    | Members Int
    | Edit Int
    | Member Int Int
    | New
    | Invitations Int
    | ApiKeysOf Int
    | ApiRequestsOf Int
    | FeaturesOf Int
    | ApiKeyNewOf Int
    | WebhooksOf Int
    | InviteNew Int
    | RolesOf Int
    | RoleOf Int Int
    | SupportOf Int
    | SecurityOf Int
    | SsoOf Int
    | Sessions
    | AuditOf
    | ReportRevenueOf
    | ReportUsageOf
    | TenantAuditOf Int
    | Profile
    | Appearance
    | SearchOf
    | FlagsOf
    | DeliveriesOf
    | PlansOf
    | BillingOf
    | AdminOf
    | Missing
    | Denied String


isStaff : Context -> Bool
isStaff context =
    context.user.kind == "staff"


{-| A member reaches only the own tenant; every other tenant is not found, as on the server.
-}
tenantPage : Context -> Int -> String -> (Int -> Shown) -> Shown
tenantPage context id permission page =
    if isStaff context then
        if Context.can context "tenant.read" then
            page id

        else
            Denied "tenant.read"

    else if context.tenantId /= Just id then
        Missing

    else if Context.can context permission then
        page id

    else
        Denied permission


{-| The reports: a member sees No access, as for the delivery log.
-}
reportPage : Context -> Shown -> Shown
reportPage context page =
    if Context.can context "report.read" then
        page

    else
        Denied "report.read"


{-| The platform delivery log: a member sees No access, as the plan says, not Not found.
-}
platformLog : Context -> Shown
platformLog context =
    if Context.can context "delivery.read" then
        DeliveriesOf

    else
        Denied "delivery.read"


staffOnly : Context -> String -> Shown -> Shown
staffOnly context permission page =
    if not (isStaff context) then
        Missing

    else if Context.can context permission then
        page

    else
        Denied permission


{-| A member of a closed organisation reaches one page, shown whatever the address says.
-}
shown : Context -> Route -> Shown
shown context route =
    if context.secondFactor /= "none" then
        SecurityOf 0

    else if context.closed then
        BillingOf

    else
        shownOpen context route


shownOpen : Context -> Route -> Shown
shownOpen context route =
    case route of
        Route.Home ->
            if isStaff context then
                staffOnly context "report.read" Dashboard

            else
                case context.tenantId of
                    Just id ->
                        tenantPage context id "org.read" HomeOf

                    Nothing ->
                        Missing

        Route.Tenants ->
            if Context.can context "tenant.read" then
                Tenants

            else if isStaff context then
                Denied "tenant.read"

            else
                Missing

        Route.Tenant id ->
            tenantPage context id "org.read" Overview

        Route.TenantMembers id ->
            tenantPage context id "member.read" Members

        Route.TenantEdit id ->
            tenantPage context id "org.update" Edit

        Route.TenantMember id uid ->
            tenantPage context id "member.read" (\i -> Member i uid)

        Route.TenantInvitations id ->
            tenantPage context id "member.read" Invitations

        Route.TenantApiKeys id ->
            tenantPage context id "apikey.read" ApiKeysOf

        Route.TenantApiRequests id ->
            tenantPage context id "apikey.read" ApiRequestsOf

        Route.TenantFeatures id ->
            tenantPage context id "entitlement.read" FeaturesOf

        Route.TenantApiKeyNew id ->
            tenantPage context id "apikey.create" ApiKeyNewOf

        Route.TenantWebhooks id ->
            tenantPage context id "webhook.read" WebhooksOf

        Route.TenantInviteNew id ->
            tenantPage context
                id
                "member.invite"
                (\i ->
                    if Context.canInTenant context "member.invite" then
                        InviteNew i

                    else
                        Denied "member.invite"
                )

        Route.TenantRoles id ->
            tenantPage context id "role.read" RolesOf

        Route.TenantRole id rid ->
            tenantPage context id "role.read" (\i -> RoleOf i rid)

        Route.TenantSupport id ->
            tenantPage context id "security.read" SupportOf

        Route.TenantSecurity id ->
            tenantPage context id "security.read" SecurityOf

        Route.TenantSso id ->
            tenantPage context id "security.read" SsoOf

        Route.Audit ->
            staffOnly context "audit.read" AuditOf

        Route.ReportRevenue ->
            reportPage context ReportRevenueOf

        Route.ReportUsage ->
            reportPage context ReportUsageOf

        Route.TenantAudit id ->
            tenantPage context id "org.audit" TenantAuditOf

        Route.Impersonations ->
            staffOnly context "audit.read" Sessions

        Route.TenantNew ->
            staffOnly context "tenant.create" New

        Route.Profile ->
            -- the own-session routes are closed while viewing as a member (section 2)
            if context.viewing then
                Missing

            else
                Profile

        Route.Appearance ->
            Appearance

        Route.Search ->
            SearchOf

        Route.Deliveries ->
            platformLog context

        Route.Delivery _ ->
            platformLog context

        Route.Events ->
            platformLog context

        Route.TenantDelivery id _ ->
            tenantPage context id "webhook.read" (\_ -> DeliveriesOf)

        Route.TenantEndpoint id _ ->
            tenantPage context id "webhook.read" (\_ -> DeliveriesOf)

        Route.Plans ->
            PlansOf

        Route.PlanEdit _ ->
            staffOnly context "plan.manage" PlansOf

        Route.Invoices ->
            staffOnly context "invoice.read" BillingOf

        Route.Invoice _ ->
            staffOnly context "invoice.read" BillingOf

        Route.TenantInvoice id _ ->
            tenantPage context id "billing.invoices" (\_ -> BillingOf)

        Route.PrintInvoice id _ ->
            tenantPage context id "billing.invoices" (\_ -> BillingOf)

        Route.TenantBilling id ->
            tenantPage context id "billing.read" (\_ -> BillingOf)

        Route.TenantUsage id ->
            tenantPage context id "usage.read" (\_ -> PlansOf)

        Route.Outbox ->
            staffOnly context "delivery.read" AdminOf

        Route.TenantOutbox id ->
            tenantPage context id "org.audit" (\_ -> AdminOf)

        Route.Staff ->
            staffOnly context "staff.read" AdminOf

        Route.PlatformSettings ->
            staffOnly context "platform.settings" AdminOf

        Route.TenantNotes _ ->
            staffOnly context "tenant.read" AdminOf

        Route.Rollouts ->
            staffOnly context "flag.read" AdminOf

        Route.Flags ->
            staffOnly context "flag.read" FlagsOf

        Route.Flag _ ->
            staffOnly context "flag.read" FlagsOf

        _ ->
            Missing
