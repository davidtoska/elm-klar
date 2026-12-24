module Pages.Types exposing (Model, Msg(..), init)

{-| The model and message of the pages behind one union (split from `Pages` in S21).
-}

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


type alias Model =
    { dashboard : Page.Dashboard.Model
    , orgHome : Page.OrgHome.Model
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
    , security : Page.Security.Model
    , sso : Page.Sso.Model
    , mfa : Page.MfaEnrol.Model
    , sessions : Page.Impersonations.Model
    , audit : Page.Audit.Model
    , reportRevenue : Page.ReportRevenue.Model
    , reportUsage : Page.ReportUsage.Model
    , tenantAudit : Page.TenantAudit.Model
    , search : Page.Search.Model
    , flags : Page.FlagsArea.Model
    , deliveries : Page.DeliveriesArea.Model
    , plans : Page.PlansArea.Model
    , billing : Page.BillingArea.Model
    , admin : Page.AdminArea.Model
    }


type Msg
    = DashboardMsg Page.Dashboard.Msg
    | OrgHomeMsg Page.OrgHome.Msg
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
    | SecurityMsg Page.Security.Msg
    | SsoMsg Page.Sso.Msg
    | MfaMsg Page.MfaEnrol.Msg
    | SessionsMsg Page.Impersonations.Msg
    | AuditMsg Page.Audit.Msg
    | ReportRevenueMsg Page.ReportRevenue.Msg
    | ReportUsageMsg Page.ReportUsage.Msg
    | TenantAuditMsg Page.TenantAudit.Msg
    | SearchMsg Page.Search.Msg
    | FlagsMsg Page.FlagsArea.Msg
    | DeliveriesMsg Page.DeliveriesArea.Msg
    | PlansMsg Page.PlansArea.Msg
    | BillingMsg Page.BillingArea.Msg
    | AdminMsg Page.AdminArea.Msg


init : Model
init =
    { dashboard = Page.Dashboard.init
    , orgHome = Page.OrgHome.init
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
    , security = Page.Security.init
    , sso = Page.Sso.init
    , mfa = Page.MfaEnrol.init
    , sessions = Page.Impersonations.init
    , audit = Page.Audit.init
    , reportRevenue = Page.ReportRevenue.init
    , reportUsage = Page.ReportUsage.init
    , tenantAudit = Page.TenantAudit.init
    , search = Page.Search.init
    , flags = Page.FlagsArea.init
    , deliveries = Page.DeliveriesArea.init
    , plans = Page.PlansArea.init
    , billing = Page.BillingArea.init
    , admin = Page.AdminArea.init
    }
