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
import Page.Dashboard
import Page.Features
import Page.FlagsArea
import Page.Impersonations
import Page.Invitations
import Page.InviteMembers
import Page.Member
import Page.Members
import Page.NoAccess
import Page.NotFound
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
    , roles : Page.Roles.Model
    , role : Page.Role.Model
    , support : Page.SupportAccess.Model
    , sessions : Page.Impersonations.Model
    , audit : Page.Audit.Model
    , tenantAudit : Page.TenantAudit.Model
    , search : Page.Search.Model
    , flags : Page.FlagsArea.Model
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
    | RolesMsg Page.Roles.Msg
    | RoleMsg Page.Role.Msg
    | SupportMsg Page.SupportAccess.Msg
    | SessionsMsg Page.Impersonations.Msg
    | AuditMsg Page.Audit.Msg
    | TenantAuditMsg Page.TenantAudit.Msg
    | SearchMsg Page.Search.Msg
    | FlagsMsg Page.FlagsArea.Msg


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
    , roles = Page.Roles.init
    , role = Page.Role.init
    , support = Page.SupportAccess.init
    , sessions = Page.Impersonations.init
    , audit = Page.Audit.init
    , tenantAudit = Page.TenantAudit.init
    , search = Page.Search.init
    , flags = Page.FlagsArea.init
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
    Page.TenantEdit.isDirty model.edit || Page.TenantNew.isDirty model.new || Page.Roles.isDirty model.roles || Page.Role.isDirty model.role || Page.ApiKeyNew.isDirty model.apiKeyNew || Page.FlagsArea.isDirty model.flags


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


staffOnly : Context -> String -> Shown -> Shown
staffOnly context permission page =
    if not (isStaff context) then
        Missing

    else if Context.can context permission then
        page

    else
        Denied permission


shown : Context -> Route -> Shown
shown context route =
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
            let
                ( next, cmd, out ) =
                    Page.Dashboard.enter context model.dashboard
            in
            ( { model | dashboard = next }, Cmd.map DashboardMsg cmd, out )

        Tenants ->
            let
                ( next, cmd, out ) =
                    Page.Tenants.enter context query model.tenants
            in
            ( { model | tenants = next }, Cmd.map TenantsMsg cmd, out )

        Overview id ->
            let
                ( next, cmd, out ) =
                    Page.TenantOverview.enter context id model.overview
            in
            ( { model | overview = next }, Cmd.map OverviewMsg cmd, out )

        Members id ->
            let
                ( next, cmd, out ) =
                    Page.Members.enter context id query model.members
            in
            ( { model | members = next }, Cmd.map MembersMsg cmd, out )

        Edit id ->
            let
                ( next, cmd, out ) =
                    Page.TenantEdit.enter context id model.edit
            in
            ( { model | edit = next }, Cmd.map EditMsg cmd, out )

        Member id uid ->
            let
                ( next, cmd, out ) =
                    Page.Member.enter context id uid model.member
            in
            ( { model | member = next }, Cmd.map MemberMsg cmd, out )

        New ->
            let
                ( next, cmd, out ) =
                    Page.TenantNew.enter context model.new
            in
            ( { model | new = next }, Cmd.map NewMsg cmd, out )

        Invitations id ->
            let
                ( next, cmd, out ) =
                    Page.Invitations.enter context id query model.invitations
            in
            ( { model | invitations = next }, Cmd.map InvitationsMsg cmd, out )

        InviteNew id ->
            let
                ( next, cmd, out ) =
                    Page.InviteMembers.enter context id model.invite
            in
            ( { model | invite = next }, Cmd.map InviteMsg cmd, out )

        ApiKeysOf id ->
            let
                ( next, cmd, out ) =
                    Page.ApiKeys.enter context id model.apiKeys
            in
            ( { model | apiKeys = next }, Cmd.map ApiKeysMsg cmd, out )

        FeaturesOf id ->
            Page.Features.enter context (isStaff context) id model.features
                |> (\( next, cmd, out ) -> ( { model | features = next }, Cmd.map FeaturesMsg cmd, out ))

        ApiRequestsOf id ->
            let
                ( next, cmd, out ) =
                    Page.ApiRequests.enter context id query model.apiRequests
            in
            ( { model | apiRequests = next }, Cmd.map ApiRequestsMsg cmd, out )

        ApiKeyNewOf id ->
            let
                ( next, cmd, out ) =
                    Page.ApiKeyNew.enter context id model.apiKeyNew
            in
            ( { model | apiKeyNew = next }, Cmd.map ApiKeyNewMsg cmd, out )

        RolesOf id ->
            let
                ( next, cmd, out ) =
                    Page.Roles.enter context id model.roles
            in
            ( { model | roles = next }, Cmd.map RolesMsg cmd, out )

        RoleOf id rid ->
            let
                ( next, cmd, out ) =
                    Page.Role.enter context id rid model.role
            in
            ( { model | role = next }, Cmd.map RoleMsg cmd, out )

        SupportOf id ->
            let
                ( next, cmd, out ) =
                    Page.SupportAccess.enter context id model.support
            in
            ( { model | support = next }, Cmd.map SupportMsg cmd, out )

        Sessions ->
            let
                ( next, cmd, out ) =
                    Page.Impersonations.enter context query model.sessions
            in
            ( { model | sessions = next }, Cmd.map SessionsMsg cmd, out )

        AuditOf ->
            let
                ( next, cmd, out ) =
                    Page.Audit.enter context query model.audit
            in
            ( { model | audit = next }, Cmd.map AuditMsg cmd, out )

        TenantAuditOf id ->
            let
                ( next, cmd, out ) =
                    Page.TenantAudit.enter context id model.tenantAudit
            in
            ( { model | tenantAudit = next }, Cmd.map TenantAuditMsg cmd, out )

        Profile ->
            let
                ( next, cmd, out ) =
                    Page.Profile.enter context model.profile
            in
            ( { model | profile = next }, Cmd.map ProfileMsg cmd, out )

        SearchOf ->
            let
                ( next, cmd, out ) =
                    Page.Search.enter context query model.search
            in
            ( { model | search = next }, Cmd.map SearchMsg cmd, out )

        FlagsOf ->
            let
                ( next, cmd, out ) =
                    Page.FlagsArea.enter context route query model.flags
            in
            ( { model | flags = next }, Cmd.map FlagsMsg cmd, out )

        _ ->
            ( model, Cmd.none, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        DashboardMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Dashboard.update context inner model.dashboard
            in
            ( { model | dashboard = next }, Cmd.map DashboardMsg cmd, out )

        TenantsMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Tenants.update context inner model.tenants
            in
            ( { model | tenants = next }, Cmd.map TenantsMsg cmd, out )

        OverviewMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.TenantOverview.update context inner model.overview
            in
            ( { model | overview = next }, Cmd.map OverviewMsg cmd, out )

        MembersMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Members.update context inner model.members
            in
            ( { model | members = next }, Cmd.map MembersMsg cmd, out )

        ProfileMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Profile.update context inner model.profile
            in
            ( { model | profile = next }, Cmd.map ProfileMsg cmd, out )

        MemberMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Member.update context inner model.member
            in
            ( { model | member = next }, Cmd.map MemberMsg cmd, out )

        NewMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.TenantNew.update context inner model.new
            in
            ( { model | new = next }, Cmd.map NewMsg cmd, out )

        InvitationsMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Invitations.update context inner model.invitations
            in
            ( { model | invitations = next }, Cmd.map InvitationsMsg cmd, out )

        InviteMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.InviteMembers.update context inner model.invite
            in
            ( { model | invite = next }, Cmd.map InviteMsg cmd, out )

        ApiKeysMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.ApiKeys.update context inner model.apiKeys
            in
            ( { model | apiKeys = next }, Cmd.map ApiKeysMsg cmd, out )

        FeaturesMsg inner ->
            Page.Features.update context inner model.features
                |> (\( next, cmd, out ) -> ( { model | features = next }, Cmd.map FeaturesMsg cmd, out ))

        ApiRequestsMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.ApiRequests.update context inner model.apiRequests
            in
            ( { model | apiRequests = next }, Cmd.map ApiRequestsMsg cmd, out )

        ApiKeyNewMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.ApiKeyNew.update context inner model.apiKeyNew
            in
            ( { model | apiKeyNew = next }, Cmd.map ApiKeyNewMsg cmd, out )

        RolesMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Roles.update context inner model.roles
            in
            ( { model | roles = next }, Cmd.map RolesMsg cmd, out )

        RoleMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Role.update context inner model.role
            in
            ( { model | role = next }, Cmd.map RoleMsg cmd, out )

        SupportMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.SupportAccess.update context inner model.support
            in
            ( { model | support = next }, Cmd.map SupportMsg cmd, out )

        SessionsMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Impersonations.update context inner model.sessions
            in
            ( { model | sessions = next }, Cmd.map SessionsMsg cmd, out )

        AuditMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Audit.update context inner model.audit
            in
            ( { model | audit = next }, Cmd.map AuditMsg cmd, out )

        TenantAuditMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.TenantAudit.update context inner model.tenantAudit
            in
            ( { model | tenantAudit = next }, Cmd.map TenantAuditMsg cmd, out )

        SearchMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.Search.update context inner model.search
            in
            ( { model | search = next }, Cmd.map SearchMsg cmd, out )

        FlagsMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.FlagsArea.update context inner model.flags
            in
            ( { model | flags = next }, Cmd.map FlagsMsg cmd, out )

        AppearanceMsg inner ->
            ( model, Cmd.none, Page.Appearance.update inner )

        EditMsg inner ->
            let
                ( next, cmd, out ) =
                    Page.TenantEdit.update context inner model.edit
            in
            ( { model | edit = next }, Cmd.map EditMsg cmd, out )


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
            let
                ( next, cmd, out ) =
                    Page.Dashboard.enter context model.dashboard
            in
            ( { model | dashboard = next }, Cmd.map DashboardMsg cmd, out )

        AuditOf ->
            let
                ( next, cmd, out ) =
                    Page.Audit.refresh context model.audit
            in
            ( { model | audit = next }, Cmd.map AuditMsg cmd, out )

        TenantAuditOf _ ->
            let
                ( next, cmd, out ) =
                    Page.TenantAudit.refresh context model.tenantAudit
            in
            ( { model | tenantAudit = next }, Cmd.map TenantAuditMsg cmd, out )

        _ ->
            ( model, Cmd.none, [] )
