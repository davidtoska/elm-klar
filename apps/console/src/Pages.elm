module Pages exposing (Model, Msg, discard, enter, init, isDirty, keepDraft, overlays, refresh, undoInvitation, undoRole, update, view)

{-| The pages behind one union, so that Main stays small: each page has its model, message,
`enter`, `update` and `view`. A page model survives moving between pages and is dropped when
the session ends or the person is switched (Main starts again from `init`).
-}

import Context exposing (Context, Out)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Page.ApiKeyNew
import Page.ApiKeys
import Page.ApiRequests
import Page.Appearance
import Page.Audit
import Page.BillingArea
import Page.Dashboard
import Page.DeliveriesArea
import Page.Features
import Page.FlagsArea
import Page.Impersonations
import Page.Invitations
import Page.InviteMembers
import Page.Member
import Page.Members
import Page.NoAccess
import Page.NotFound
import Page.PlansArea
import Page.Profile
import Page.Role
import Page.Roles
import Page.Search
import Page.SupportAccess
import Page.TenantAudit
import Page.TenantEdit
import Page.TenantNew
import Page.TenantOverview
import Page.Tenants
import Page.Webhooks
import Route exposing (Route)


type alias Model =
    { dashboard : Page.Dashboard.Model
    , tenants : Page.Tenants.Model
    , overview : Page.TenantOverview.Model
    , members : Page.Members.Model
    , profile : Page.Profile.Model
    , edit : Page.TenantEdit.Model
    , member : Page.Member.Model
    , new : Page.TenantNew.Model
    , invitations : Page.Invitations.Model
    , invite : Page.InviteMembers.Model
    , apiKeys : Page.ApiKeys.Model
    , apiRequests : Page.ApiRequests.Model
    , features : Page.Features.Model
    , apiKeyNew : Page.ApiKeyNew.Model
    , webhooks : Page.Webhooks.Model
    , roles : Page.Roles.Model
    , role : Page.Role.Model
    , support : Page.SupportAccess.Model
    , sessions : Page.Impersonations.Model
    , audit : Page.Audit.Model
    , tenantAudit : Page.TenantAudit.Model
    , search : Page.Search.Model
    , flags : Page.FlagsArea.Model
    , deliveries : Page.DeliveriesArea.Model
    , plans : Page.PlansArea.Model
    , billing : Page.BillingArea.Model
    }


type Msg
    = DashboardMsg Page.Dashboard.Msg
    | TenantsMsg Page.Tenants.Msg
    | OverviewMsg Page.TenantOverview.Msg
    | MembersMsg Page.Members.Msg
    | ProfileMsg Page.Profile.Msg
    | AppearanceMsg Page.Appearance.Msg
    | EditMsg Page.TenantEdit.Msg
    | MemberMsg Page.Member.Msg
    | NewMsg Page.TenantNew.Msg
    | InvitationsMsg Page.Invitations.Msg
    | InviteMsg Page.InviteMembers.Msg
    | ApiKeysMsg Page.ApiKeys.Msg
    | ApiRequestsMsg Page.ApiRequests.Msg
    | FeaturesMsg Page.Features.Msg
    | ApiKeyNewMsg Page.ApiKeyNew.Msg
    | WebhooksMsg Page.Webhooks.Msg
    | RolesMsg Page.Roles.Msg
    | RoleMsg Page.Role.Msg
    | SupportMsg Page.SupportAccess.Msg
    | SessionsMsg Page.Impersonations.Msg
    | AuditMsg Page.Audit.Msg
    | TenantAuditMsg Page.TenantAudit.Msg
    | SearchMsg Page.Search.Msg
    | FlagsMsg Page.FlagsArea.Msg
    | DeliveriesMsg Page.DeliveriesArea.Msg
    | PlansMsg Page.PlansArea.Msg
    | BillingMsg Page.BillingArea.Msg


init : Model
init =
    { dashboard = Page.Dashboard.init
    , tenants = Page.Tenants.init
    , overview = Page.TenantOverview.init
    , members = Page.Members.init
    , profile = Page.Profile.init
    , edit = Page.TenantEdit.init
    , member = Page.Member.init
    , new = Page.TenantNew.init
    , invitations = Page.Invitations.init
    , invite = Page.InviteMembers.init
    , apiKeys = Page.ApiKeys.init
    , apiRequests = Page.ApiRequests.init
    , features = Page.Features.init
    , apiKeyNew = Page.ApiKeyNew.init
    , webhooks = Page.Webhooks.init
    , roles = Page.Roles.init
    , role = Page.Role.init
    , support = Page.SupportAccess.init
    , sessions = Page.Impersonations.init
    , audit = Page.Audit.init
    , tenantAudit = Page.TenantAudit.init
    , search = Page.Search.init
    , flags = Page.FlagsArea.init
    , deliveries = Page.DeliveriesArea.init
    , plans = Page.PlansArea.init
    , billing = Page.BillingArea.init
    }


{-| The message of an Undo toast for a member's role (Main wraps it in `PagesMsg`).
-}
undoRole : Context.RoleUndo -> Msg
undoRole undo =
    MemberMsg (Page.Member.undoRole undo)


{-| The message of an Undo toast for a revoked invitation.
-}
undoInvitation : Context.InvitationUndo -> Msg
undoInvitation undo =
    InvitationsMsg (Page.Invitations.undoInvitation undo)


{-| Unsaved work on any page (the edit form): Main's `LeaveGuard` asks before leaving.
-}
isDirty : Model -> Bool
isDirty model =
    Page.TenantEdit.isDirty model.edit || Page.TenantNew.isDirty model.new || Page.Roles.isDirty model.roles || Page.Role.isDirty model.role || Page.ApiKeyNew.isDirty model.apiKeyNew || Page.Webhooks.isDirty model.webhooks || Page.FlagsArea.isDirty model.flags || Page.DeliveriesArea.isDirty model.deliveries


{-| "Leave" gave the unsaved work up: the edit page starts from the server next time.
-}
discard : Model -> Model
discard model =
    { model | edit = Page.TenantEdit.init, new = Page.TenantNew.init, roles = Page.Roles.init, role = Page.Role.init, flags = Page.FlagsArea.discard model.flags }


{-| The session ended (a 401): nothing is kept but an open draft, which is there again after
the person signs in (C13).
-}
keepDraft : Model -> Model
keepDraft model =
    { init | edit = model.edit, new = model.new }


{-| What is shown for a route: a page, or one of the two status pages.
-}
type Shown
    = Dashboard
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
    | Sessions
    | AuditOf
    | TenantAuditOf Int
    | Profile
    | Appearance
    | SearchOf
    | FlagsOf
    | DeliveriesOf
    | PlansOf
    | BillingOf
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
    if context.closed then
        BillingOf

    else
        shownOpen context route


shownOpen : Context -> Route -> Shown
shownOpen context route =
    case route of
        Route.Home ->
            staffOnly context "report.read" Dashboard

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

        Route.Audit ->
            staffOnly context "audit.read" AuditOf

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

        Route.TenantDelivery id _ ->
            tenantPage context id "webhook.read" (\_ -> DeliveriesOf)

        Route.TenantEndpoint id _ ->
            tenantPage context id "webhook.read" (\_ -> DeliveriesOf)

        Route.Plans ->
            PlansOf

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

        Route.Flags ->
            staffOnly context "flag.read" FlagsOf

        Route.Flag _ ->
            staffOnly context "flag.read" FlagsOf

        _ ->
            Missing


{-| The route was entered, or its address changed (the query is what follows the `?`).
-}
enter : Context -> Route -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context route query model =
    case shown context route of
        Dashboard ->
            Page.Dashboard.enter context model.dashboard
                |> (\( next, cmd, out ) -> ( { model | dashboard = next }, Cmd.map DashboardMsg cmd, out ))

        Tenants ->
            Page.Tenants.enter context query model.tenants
                |> (\( next, cmd, out ) -> ( { model | tenants = next }, Cmd.map TenantsMsg cmd, out ))

        Overview id ->
            Page.TenantOverview.enter context id model.overview
                |> (\( next, cmd, out ) -> ( { model | overview = next }, Cmd.map OverviewMsg cmd, out ))

        Members id ->
            Page.Members.enter context id query model.members
                |> (\( next, cmd, out ) -> ( { model | members = next }, Cmd.map MembersMsg cmd, out ))

        Edit id ->
            Page.TenantEdit.enter context id model.edit
                |> (\( next, cmd, out ) -> ( { model | edit = next }, Cmd.map EditMsg cmd, out ))

        Member id uid ->
            Page.Member.enter context id uid model.member
                |> (\( next, cmd, out ) -> ( { model | member = next }, Cmd.map MemberMsg cmd, out ))

        New ->
            Page.TenantNew.enter context model.new
                |> (\( next, cmd, out ) -> ( { model | new = next }, Cmd.map NewMsg cmd, out ))

        Invitations id ->
            Page.Invitations.enter context id query model.invitations
                |> (\( next, cmd, out ) -> ( { model | invitations = next }, Cmd.map InvitationsMsg cmd, out ))

        InviteNew id ->
            Page.InviteMembers.enter context id model.invite
                |> (\( next, cmd, out ) -> ( { model | invite = next }, Cmd.map InviteMsg cmd, out ))

        ApiKeysOf id ->
            Page.ApiKeys.enter context id model.apiKeys
                |> (\( next, cmd, out ) -> ( { model | apiKeys = next }, Cmd.map ApiKeysMsg cmd, out ))

        FeaturesOf id ->
            Page.Features.enter context (isStaff context) id model.features
                |> (\( next, cmd, out ) -> ( { model | features = next }, Cmd.map FeaturesMsg cmd, out ))

        ApiRequestsOf id ->
            Page.ApiRequests.enter context id query model.apiRequests
                |> (\( next, cmd, out ) -> ( { model | apiRequests = next }, Cmd.map ApiRequestsMsg cmd, out ))

        ApiKeyNewOf id ->
            Page.ApiKeyNew.enter context id model.apiKeyNew
                |> (\( next, cmd, out ) -> ( { model | apiKeyNew = next }, Cmd.map ApiKeyNewMsg cmd, out ))

        WebhooksOf id ->
            Page.Webhooks.enter context id model.webhooks
                |> (\( next, cmd, out ) -> ( { model | webhooks = next }, Cmd.map WebhooksMsg cmd, out ))

        RolesOf id ->
            Page.Roles.enter context id model.roles
                |> (\( next, cmd, out ) -> ( { model | roles = next }, Cmd.map RolesMsg cmd, out ))

        RoleOf id rid ->
            Page.Role.enter context id rid model.role
                |> (\( next, cmd, out ) -> ( { model | role = next }, Cmd.map RoleMsg cmd, out ))

        SupportOf id ->
            Page.SupportAccess.enter context id model.support
                |> (\( next, cmd, out ) -> ( { model | support = next }, Cmd.map SupportMsg cmd, out ))

        Sessions ->
            Page.Impersonations.enter context query model.sessions
                |> (\( next, cmd, out ) -> ( { model | sessions = next }, Cmd.map SessionsMsg cmd, out ))

        AuditOf ->
            Page.Audit.enter context query model.audit
                |> (\( next, cmd, out ) -> ( { model | audit = next }, Cmd.map AuditMsg cmd, out ))

        TenantAuditOf id ->
            Page.TenantAudit.enter context id model.tenantAudit
                |> (\( next, cmd, out ) -> ( { model | tenantAudit = next }, Cmd.map TenantAuditMsg cmd, out ))

        Profile ->
            Page.Profile.enter context model.profile
                |> (\( next, cmd, out ) -> ( { model | profile = next }, Cmd.map ProfileMsg cmd, out ))

        SearchOf ->
            Page.Search.enter context query model.search
                |> (\( next, cmd, out ) -> ( { model | search = next }, Cmd.map SearchMsg cmd, out ))

        FlagsOf ->
            Page.FlagsArea.enter context route query model.flags
                |> (\( next, cmd, out ) -> ( { model | flags = next }, Cmd.map FlagsMsg cmd, out ))

        DeliveriesOf ->
            Page.DeliveriesArea.enter context route query model.deliveries
                |> (\( next, cmd, out ) -> ( { model | deliveries = next }, Cmd.map DeliveriesMsg cmd, out ))

        PlansOf ->
            Page.PlansArea.enter context route model.plans
                |> (\( next, cmd, out ) -> ( { model | plans = next }, Cmd.map PlansMsg cmd, out ))

        BillingOf ->
            Page.BillingArea.enter context route query model.billing
                |> (\( next, cmd, out ) -> ( { model | billing = next }, Cmd.map BillingMsg cmd, out ))

        _ ->
            ( model, Cmd.none, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        DashboardMsg inner ->
            Page.Dashboard.update context inner model.dashboard
                |> (\( next, cmd, out ) -> ( { model | dashboard = next }, Cmd.map DashboardMsg cmd, out ))

        TenantsMsg inner ->
            Page.Tenants.update context inner model.tenants
                |> (\( next, cmd, out ) -> ( { model | tenants = next }, Cmd.map TenantsMsg cmd, out ))

        OverviewMsg inner ->
            Page.TenantOverview.update context inner model.overview
                |> (\( next, cmd, out ) -> ( { model | overview = next }, Cmd.map OverviewMsg cmd, out ))

        MembersMsg inner ->
            Page.Members.update context inner model.members
                |> (\( next, cmd, out ) -> ( { model | members = next }, Cmd.map MembersMsg cmd, out ))

        ProfileMsg inner ->
            Page.Profile.update context inner model.profile
                |> (\( next, cmd, out ) -> ( { model | profile = next }, Cmd.map ProfileMsg cmd, out ))

        MemberMsg inner ->
            Page.Member.update context inner model.member
                |> (\( next, cmd, out ) -> ( { model | member = next }, Cmd.map MemberMsg cmd, out ))

        NewMsg inner ->
            Page.TenantNew.update context inner model.new
                |> (\( next, cmd, out ) -> ( { model | new = next }, Cmd.map NewMsg cmd, out ))

        InvitationsMsg inner ->
            Page.Invitations.update context inner model.invitations
                |> (\( next, cmd, out ) -> ( { model | invitations = next }, Cmd.map InvitationsMsg cmd, out ))

        InviteMsg inner ->
            Page.InviteMembers.update context inner model.invite
                |> (\( next, cmd, out ) -> ( { model | invite = next }, Cmd.map InviteMsg cmd, out ))

        ApiKeysMsg inner ->
            Page.ApiKeys.update context inner model.apiKeys
                |> (\( next, cmd, out ) -> ( { model | apiKeys = next }, Cmd.map ApiKeysMsg cmd, out ))

        FeaturesMsg inner ->
            Page.Features.update context inner model.features
                |> (\( next, cmd, out ) -> ( { model | features = next }, Cmd.map FeaturesMsg cmd, out ))

        ApiRequestsMsg inner ->
            Page.ApiRequests.update context inner model.apiRequests
                |> (\( next, cmd, out ) -> ( { model | apiRequests = next }, Cmd.map ApiRequestsMsg cmd, out ))

        ApiKeyNewMsg inner ->
            Page.ApiKeyNew.update context inner model.apiKeyNew
                |> (\( next, cmd, out ) -> ( { model | apiKeyNew = next }, Cmd.map ApiKeyNewMsg cmd, out ))

        WebhooksMsg inner ->
            Page.Webhooks.update context inner model.webhooks
                |> (\( next, cmd, out ) -> ( { model | webhooks = next }, Cmd.map WebhooksMsg cmd, out ))

        RolesMsg inner ->
            Page.Roles.update context inner model.roles
                |> (\( next, cmd, out ) -> ( { model | roles = next }, Cmd.map RolesMsg cmd, out ))

        RoleMsg inner ->
            Page.Role.update context inner model.role
                |> (\( next, cmd, out ) -> ( { model | role = next }, Cmd.map RoleMsg cmd, out ))

        SupportMsg inner ->
            Page.SupportAccess.update context inner model.support
                |> (\( next, cmd, out ) -> ( { model | support = next }, Cmd.map SupportMsg cmd, out ))

        SessionsMsg inner ->
            Page.Impersonations.update context inner model.sessions
                |> (\( next, cmd, out ) -> ( { model | sessions = next }, Cmd.map SessionsMsg cmd, out ))

        AuditMsg inner ->
            Page.Audit.update context inner model.audit
                |> (\( next, cmd, out ) -> ( { model | audit = next }, Cmd.map AuditMsg cmd, out ))

        TenantAuditMsg inner ->
            Page.TenantAudit.update context inner model.tenantAudit
                |> (\( next, cmd, out ) -> ( { model | tenantAudit = next }, Cmd.map TenantAuditMsg cmd, out ))

        SearchMsg inner ->
            Page.Search.update context inner model.search
                |> (\( next, cmd, out ) -> ( { model | search = next }, Cmd.map SearchMsg cmd, out ))

        FlagsMsg inner ->
            Page.FlagsArea.update context inner model.flags
                |> (\( next, cmd, out ) -> ( { model | flags = next }, Cmd.map FlagsMsg cmd, out ))

        DeliveriesMsg inner ->
            Page.DeliveriesArea.update context inner model.deliveries
                |> (\( next, cmd, out ) -> ( { model | deliveries = next }, Cmd.map DeliveriesMsg cmd, out ))

        BillingMsg inner ->
            Page.BillingArea.update context inner model.billing
                |> (\( next, cmd, out ) -> ( { model | billing = next }, Cmd.map BillingMsg cmd, out ))

        PlansMsg inner ->
            Page.PlansArea.update context inner model.plans
                |> (\( next, cmd, out ) -> ( { model | plans = next }, Cmd.map PlansMsg cmd, out ))

        AppearanceMsg inner ->
            ( model, Cmd.none, Page.Appearance.update inner )

        EditMsg inner ->
            Page.TenantEdit.update context inner model.edit
                |> (\( next, cmd, out ) -> ( { model | edit = next }, Cmd.map EditMsg cmd, out ))


view : Context -> Route -> Model -> { header : Html Msg, body : Html Msg }
view context route model =
    case shown context route of
        Dashboard ->
            wrap DashboardMsg (Page.Dashboard.view context model.dashboard)

        Tenants ->
            wrap TenantsMsg (Page.Tenants.view context model.tenants)

        Overview _ ->
            wrap OverviewMsg (Page.TenantOverview.view context model.overview)

        Members _ ->
            wrap MembersMsg (Page.Members.view context model.members)

        Edit _ ->
            wrap EditMsg (Page.TenantEdit.view context model.edit)

        Member _ _ ->
            wrap MemberMsg (Page.Member.view context model.member)

        New ->
            wrap NewMsg (Page.TenantNew.view context model.new)

        Invitations _ ->
            wrap InvitationsMsg (Page.Invitations.view context model.invitations)

        InviteNew _ ->
            wrap InviteMsg (Page.InviteMembers.view context model.invite)

        ApiKeysOf _ ->
            wrap ApiKeysMsg (Page.ApiKeys.view context model.apiKeys)

        FeaturesOf _ ->
            wrap FeaturesMsg (Page.Features.view context model.features)

        ApiRequestsOf _ ->
            wrap ApiRequestsMsg (Page.ApiRequests.view context model.apiRequests)

        ApiKeyNewOf _ ->
            wrap ApiKeyNewMsg (Page.ApiKeyNew.view context model.apiKeyNew)

        WebhooksOf _ ->
            wrap WebhooksMsg (Page.Webhooks.view context model.webhooks)

        RolesOf _ ->
            wrap RolesMsg (Page.Roles.view context model.roles)

        RoleOf _ _ ->
            wrap RoleMsg (Page.Role.view context model.role)

        SupportOf _ ->
            wrap SupportMsg (Page.SupportAccess.view context model.support)

        Sessions ->
            wrap SessionsMsg (Page.Impersonations.view context model.sessions)

        AuditOf ->
            wrap AuditMsg (Page.Audit.view context model.audit)

        TenantAuditOf _ ->
            wrap TenantAuditMsg (Page.TenantAudit.view context model.tenantAudit)

        Profile ->
            wrap ProfileMsg (Page.Profile.view context model.profile)

        Appearance ->
            wrap AppearanceMsg (Page.Appearance.view context)

        SearchOf ->
            wrap SearchMsg (Page.Search.view context model.search)

        FlagsOf ->
            wrap FlagsMsg (Page.FlagsArea.view context route model.flags)

        DeliveriesOf ->
            wrap DeliveriesMsg (Page.DeliveriesArea.view context route model.deliveries)

        PlansOf ->
            wrap PlansMsg (Page.PlansArea.view context route model.plans)

        BillingOf ->
            wrap BillingMsg (Page.BillingArea.view context route model.billing)

        Denied permission ->
            { header = Html.text "", body = Page.NoAccess.view context permission }

        Missing ->
            { header = Html.text "", body = Page.NotFound.view context }


{-| The dialogs of the page that is shown, for `AppShell.overlays`.
-}
overlays : Context -> Route -> Model -> List (Overlay Msg)
overlays context route model =
    case shown context route of
        Overview _ ->
            List.map (Overlay.map OverviewMsg) (Page.TenantOverview.overlays context model.overview)

        Member _ _ ->
            List.map (Overlay.map MemberMsg) (Page.Member.overlays context model.member)

        Invitations _ ->
            List.map (Overlay.map InvitationsMsg) (Page.Invitations.overlays context model.invitations)

        ApiKeysOf _ ->
            List.map (Overlay.map ApiKeysMsg) (Page.ApiKeys.overlays context model.apiKeys)

        WebhooksOf _ ->
            List.map (Overlay.map WebhooksMsg) (Page.Webhooks.overlays context model.webhooks)

        FeaturesOf _ ->
            List.map (Overlay.map FeaturesMsg) (Page.Features.overlays context model.features)

        ApiRequestsOf _ ->
            List.map (Overlay.map ApiRequestsMsg) (Page.ApiRequests.overlays context model.apiRequests)

        RolesOf _ ->
            List.map (Overlay.map RolesMsg) (Page.Roles.overlays context model.roles)

        RoleOf _ _ ->
            List.map (Overlay.map RoleMsg) (Page.Role.overlays context model.role)

        SupportOf _ ->
            List.map (Overlay.map SupportMsg) (Page.SupportAccess.overlays context model.support)

        Sessions ->
            List.map (Overlay.map SessionsMsg) (Page.Impersonations.overlays context model.sessions)

        AuditOf ->
            List.map (Overlay.map AuditMsg) (Page.Audit.overlays context model.audit)

        FlagsOf ->
            List.map (Overlay.map FlagsMsg) (Page.FlagsArea.overlays context route model.flags)

        DeliveriesOf ->
            List.map (Overlay.map DeliveriesMsg) (Page.DeliveriesArea.overlays context route model.deliveries)

        Tenants ->
            List.map (Overlay.map TenantsMsg) (Page.Tenants.overlays context model.tenants)

        BillingOf ->
            List.map (Overlay.map BillingMsg) (Page.BillingArea.overlays context route model.billing)

        _ ->
            []


wrap : (a -> Msg) -> { header : Html a, body : Html a } -> { header : Html Msg, body : Html Msg }
wrap toMsg page =
    { header = Html.map toMsg page.header, body = Html.map toMsg page.body }


{-| The changes poll named entities that were written: the page that shows them asks again, and
keeps what is on screen (its rows, its open drawer, its draft) until the answer arrives. The
dashboard's tiles count members, organisations and invitations; the audit lists show every entity.
-}
refresh : Context -> Route -> List String -> Model -> ( Model, Cmd Msg, List Out )
refresh context route entities model =
    case shown context route of
        Dashboard ->
            Page.Dashboard.enter context model.dashboard
                |> (\( next, cmd, out ) -> ( { model | dashboard = next }, Cmd.map DashboardMsg cmd, out ))

        AuditOf ->
            Page.Audit.refresh context model.audit
                |> (\( next, cmd, out ) -> ( { model | audit = next }, Cmd.map AuditMsg cmd, out ))

        TenantAuditOf _ ->
            Page.TenantAudit.refresh context model.tenantAudit
                |> (\( next, cmd, out ) -> ( { model | tenantAudit = next }, Cmd.map TenantAuditMsg cmd, out ))

        _ ->
            ( model, Cmd.none, [] )
