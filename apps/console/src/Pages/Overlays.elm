module Pages.Overlays exposing (overlays, refresh)

{-| The dialogs of the page that is shown and the refresh after a change poll (split from `Pages` in S21).
-}

import Context exposing (Context, Out)
import Klar.Overlay as Overlay exposing (Overlay)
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
import Page.NoAccess
import Page.NotFound
import Page.OrgHome
import Page.PlansArea
import Page.Profile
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
import Pages.Shown exposing (Shown(..), shown)
import Pages.Types exposing (Model, Msg(..))
import Route exposing (Route)


{-| The dialogs of the page that is shown, for `AppShell.overlays`.
-}
overlays : Context -> Route -> Model -> List (Overlay Msg)
overlays context route model =
    case shown context route of
        Overview _ ->
            List.map (Overlay.map OverviewMsg) (Page.TenantOverview.overlays context model.overview)

        Members _ ->
            List.map (Overlay.map MembersMsg) (Page.Members.overlays context model.members)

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

        SsoOf _ ->
            List.map (Overlay.map SsoMsg) (Page.Sso.overlays context model.sso)

        SecurityOf _ ->
            List.map (Overlay.map SecurityMsg) (Page.Security.overlays context model.security)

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

        PlansOf ->
            List.map (Overlay.map PlansMsg) (Page.PlansArea.overlays context route model.plans)

        BillingOf ->
            List.map (Overlay.map BillingMsg) (Page.BillingArea.overlays context route model.billing)

        AdminOf ->
            List.map (Overlay.map AdminMsg) (Page.AdminArea.overlays context route model.admin)

        _ ->
            []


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

        HomeOf id ->
            Page.OrgHome.enter context id model.orgHome
                |> (\( next, cmd, out ) -> ( { model | orgHome = next }, Cmd.map OrgHomeMsg cmd, out ))

        AuditOf ->
            Page.Audit.refresh context model.audit
                |> (\( next, cmd, out ) -> ( { model | audit = next }, Cmd.map AuditMsg cmd, out ))

        TenantAuditOf _ ->
            Page.TenantAudit.refresh context model.tenantAudit
                |> (\( next, cmd, out ) -> ( { model | tenantAudit = next }, Cmd.map TenantAuditMsg cmd, out ))

        _ ->
            ( model, Cmd.none, [] )
