module Pages exposing (Model, Msg, discard, enter, init, isDirty, keepDraft, overlays, refresh, reworded, undoInvitation, undoRole, update, view)

{-| The pages behind one union, so that Main stays small: each page has its model, message,
`enter`, `update` and `view`. A page model survives moving between pages and is dropped when
the session ends or the person is switched (Main starts again from `init`).
-}

import Context exposing (Context, Out)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings exposing (Settings)
import Page.AdminArea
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
import Page.MfaEnrol
import Page.NoAccess
import Page.NotFound
import Page.OrgHome
import Page.PlansArea
import Page.Profile
import Page.ReportRevenue
import Page.ReportUsage
import Page.Role
import Page.Roles
import Page.Search
import Page.Security
import Page.Sso
import Page.SupportAccess
import Page.TenantAudit
import Page.TenantEdit
import Page.TenantNew
import Page.TenantOverview
import Page.Tenants
import Page.Webhooks
import Pages.Overlays
import Pages.Shown exposing (Shown(..), isStaff, shown)
import Pages.Types as Types exposing (Msg(..))
import Route exposing (Route)


type alias Model =
    Types.Model


type alias Msg =
    Types.Msg


init : Model
init =
    Types.init


{-| The dialogs of the page that is shown, for `AppShell.overlays`.
-}
overlays : Context -> Route -> Model -> List (Overlay Msg)
overlays =
    Pages.Overlays.overlays


{-| The changes poll named entities that were written: the page that shows them asks again.
-}
refresh : Context -> Route -> List String -> Model -> ( Model, Cmd Msg, List Out )
refresh =
    Pages.Overlays.refresh


{-| The language changed: the words a page put into its model follow it (the names of the fixed views).
-}
reworded : Settings -> Model -> ( Model, Cmd Msg )
reworded settings model =
    let
        ( tenants, tenantsCmd ) =
            Page.Tenants.reworded settings model.tenants

        ( deliveries, deliveriesCmd ) =
            Page.DeliveriesArea.reworded settings model.deliveries
    in
    ( { model | tenants = tenants, deliveries = deliveries }
    , Cmd.batch [ Cmd.map TenantsMsg tenantsCmd, Cmd.map DeliveriesMsg deliveriesCmd ]
    )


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
    Page.TenantEdit.isDirty model.edit || Page.TenantNew.isDirty model.new || Page.Roles.isDirty model.roles || Page.Role.isDirty model.role || Page.ApiKeyNew.isDirty model.apiKeyNew || Page.ApiKeys.isDirty model.apiKeys || Page.Webhooks.isDirty model.webhooks || Page.FlagsArea.isDirty model.flags || Page.DeliveriesArea.isDirty model.deliveries || Page.AdminArea.isDirty model.admin || Page.Sso.isDirty model.sso || Page.PlansArea.isDirty model.plans || Page.InviteMembers.isDirty model.invite


{-| "Leave" gave the unsaved work up: every page that `isDirty` asks starts from the server next
time. A page left out here would ask again on the next page.
-}
discard : Model -> Model
discard model =
    { model | edit = Page.TenantEdit.init, new = Page.TenantNew.init, roles = Page.Roles.init, role = Page.Role.init, sso = Page.Sso.init, flags = Page.FlagsArea.discard model.flags, plans = Page.PlansArea.discard model.plans, invite = Page.InviteMembers.init, apiKeyNew = Page.ApiKeyNew.init, apiKeys = Page.ApiKeys.init, webhooks = Page.Webhooks.init, deliveries = Page.DeliveriesArea.init, admin = Page.AdminArea.init }


{-| The session ended (a 401): nothing is kept but an open draft, which is there again after
the person signs in (C13).
-}
keepDraft : Model -> Model
keepDraft model =
    { init | edit = Page.TenantEdit.kept model.edit, new = Page.TenantNew.kept model.new }


{-| The route was entered, or its address changed (the query is what follows the `?`).
-}
enter : Context -> Route -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context route query model =
    case shown context route of
        Dashboard ->
            Page.Dashboard.enter context model.dashboard
                |> (\( next, cmd, out ) -> ( { model | dashboard = next }, Cmd.map DashboardMsg cmd, out ))

        HomeOf id ->
            Page.OrgHome.enter context id model.orgHome
                |> (\( next, cmd, out ) -> ( { model | orgHome = next }, Cmd.map OrgHomeMsg cmd, out ))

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

        SecurityOf 0 ->
            ( model, Cmd.none, [] )

        SecurityOf id ->
            Page.Security.enter context id model.security
                |> (\( next, cmd, out ) -> ( { model | security = next }, Cmd.map SecurityMsg cmd, out ))

        SsoOf id ->
            Page.Sso.enter context id model.sso
                |> (\( next, cmd, out ) -> ( { model | sso = next }, Cmd.map SsoMsg cmd, out ))

        Sessions ->
            Page.Impersonations.enter context query model.sessions
                |> (\( next, cmd, out ) -> ( { model | sessions = next }, Cmd.map SessionsMsg cmd, out ))

        AuditOf ->
            Page.Audit.enter context query model.audit
                |> (\( next, cmd, out ) -> ( { model | audit = next }, Cmd.map AuditMsg cmd, out ))

        ReportRevenueOf ->
            Page.ReportRevenue.enter context query model.reportRevenue
                |> (\( next, cmd, out ) -> ( { model | reportRevenue = next }, Cmd.map ReportRevenueMsg cmd, out ))

        ReportUsageOf ->
            Page.ReportUsage.enter context query model.reportUsage
                |> (\( next, cmd, out ) -> ( { model | reportUsage = next }, Cmd.map ReportUsageMsg cmd, out ))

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

        AdminOf ->
            Page.AdminArea.enter context route query model.admin
                |> (\( next, cmd, out ) -> ( { model | admin = next }, Cmd.map AdminMsg cmd, out ))

        _ ->
            ( model, Cmd.none, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        OrgHomeMsg inner ->
            Page.OrgHome.update context inner model.orgHome
                |> (\( next, cmd, out ) -> ( { model | orgHome = next }, Cmd.map OrgHomeMsg cmd, out ))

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

        SsoMsg inner ->
            Page.Sso.update context inner model.sso
                |> (\( next, cmd, out ) -> ( { model | sso = next }, Cmd.map SsoMsg cmd, out ))

        SecurityMsg inner ->
            Page.Security.update context inner model.security
                |> (\( next, cmd, out ) -> ( { model | security = next }, Cmd.map SecurityMsg cmd, out ))

        MfaMsg inner ->
            Page.MfaEnrol.update context context.secondFactor inner model.mfa
                |> (\( next, cmd, out ) -> ( { model | mfa = next }, Cmd.map MfaMsg cmd, out ))

        SupportMsg inner ->
            Page.SupportAccess.update context inner model.support
                |> (\( next, cmd, out ) -> ( { model | support = next }, Cmd.map SupportMsg cmd, out ))

        SessionsMsg inner ->
            Page.Impersonations.update context inner model.sessions
                |> (\( next, cmd, out ) -> ( { model | sessions = next }, Cmd.map SessionsMsg cmd, out ))

        AuditMsg inner ->
            Page.Audit.update context inner model.audit
                |> (\( next, cmd, out ) -> ( { model | audit = next }, Cmd.map AuditMsg cmd, out ))

        ReportRevenueMsg inner ->
            Page.ReportRevenue.update context inner model.reportRevenue
                |> (\( next, cmd, out ) -> ( { model | reportRevenue = next }, Cmd.map ReportRevenueMsg cmd, out ))

        ReportUsageMsg inner ->
            Page.ReportUsage.update context inner model.reportUsage
                |> (\( next, cmd, out ) -> ( { model | reportUsage = next }, Cmd.map ReportUsageMsg cmd, out ))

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

        AdminMsg inner ->
            Page.AdminArea.update context inner model.admin
                |> (\( next, cmd, out ) -> ( { model | admin = next }, Cmd.map AdminMsg cmd, out ))

        AppearanceMsg inner ->
            ( model, Cmd.none, Page.Appearance.update inner )

        EditMsg inner ->
            Page.TenantEdit.update context inner model.edit
                |> (\( next, cmd, out ) -> ( { model | edit = next }, Cmd.map EditMsg cmd, out ))


view : Context -> Route -> Model -> { header : Html Msg, body : Html Msg }
view context route model =
    case shown context route of
        HomeOf _ ->
            wrap OrgHomeMsg (Page.OrgHome.view context model.orgHome)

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

        SecurityOf 0 ->
            wrap MfaMsg (Page.MfaEnrol.view context context.secondFactor model.mfa)

        SecurityOf _ ->
            wrap SecurityMsg (Page.Security.view context model.security)

        SsoOf _ ->
            wrap SsoMsg (Page.Sso.view context model.sso)

        Sessions ->
            wrap SessionsMsg (Page.Impersonations.view context model.sessions)

        AuditOf ->
            wrap AuditMsg (Page.Audit.view context model.audit)

        ReportRevenueOf ->
            wrap ReportRevenueMsg (Page.ReportRevenue.view context model.reportRevenue)

        ReportUsageOf ->
            wrap ReportUsageMsg (Page.ReportUsage.view context model.reportUsage)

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

        AdminOf ->
            wrap AdminMsg (Page.AdminArea.view context route model.admin)

        Denied permission ->
            { header = Html.text "", body = Page.NoAccess.view context permission }

        Missing ->
            { header = Html.text "", body = Page.NotFound.view context }


wrap : (a -> Msg) -> { header : Html a, body : Html a } -> { header : Html Msg, body : Html Msg }
wrap toMsg page =
    { header = Html.map toMsg page.header, body = Html.map toMsg page.body }
