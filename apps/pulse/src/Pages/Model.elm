module Pages.Model exposing (Msg(..), Page(..), Step, step)

{-| The page that is shown with its model, and the messages of every page. `Pages` steps them and `Pages.View` draws them.
-}

import Api
import Context exposing (Out, Undo)
import Page.ActionItems as ActionItems
import Page.AlertRule as AlertRule
import Page.AlertRuleForm as AlertRuleForm
import Page.AlertRules as AlertRules
import Page.Audit as Audit
import Page.Dashboard as Dashboard
import Page.DashboardEdit as DashboardEdit
import Page.Dashboards as Dashboards
import Page.DeclareIncident as DeclareIncident
import Page.Dependencies as Dependencies
import Page.Deploys as Deploys
import Page.ErrorGroup as ErrorGroup
import Page.Errors as Errors
import Page.Explore as ExplorePage
import Page.Inbox as Inbox
import Page.Incident as Incident
import Page.Incidents as Incidents
import Page.Logs as Logs
import Page.OnCallNow as OnCallNow
import Page.Overview as Overview
import Page.PolicyForm as PolicyForm
import Page.Postmortem as Postmortem
import Page.PostmortemForm as PostmortemForm
import Page.Postmortems as Postmortems
import Page.PrintIncident as PrintIncident
import Page.PrintPostmortem as PrintPostmortem
import Page.Reports.AlertNoise as AlertNoise
import Page.Reports.Reliability as Reliability
import Page.Roles as Roles
import Page.Schedule as Schedule
import Page.ScheduleForm as ScheduleForm
import Page.Search as Search
import Page.Service as Service
import Page.ServiceForm as ServiceForm
import Page.Services as Services
import Page.Silences as Silences
import Page.Simulator as Simulator
import Page.Slo as Slo
import Page.Slos as Slos
import Page.StatusEditor as StatusEditor
import Page.Tail as Tail
import Page.Teams as Teams
import Page.UserForm as UserForm
import Page.Users as Users


type Page
    = NoPage
    | OverviewPage Overview.Model
    | ServicesPage Services.Model
    | ServicePage Service.Model
    | FormPage ServiceForm.Model
    | SimulatorPage Simulator.Model
    | LogsPage Logs.Model
    | TailPage Tail.Model
    | AlertRulesPage AlertRules.Model
    | AlertRulePage AlertRule.Model
    | RuleFormPage AlertRuleForm.Model
    | SilencesPage Silences.Model
    | InboxPage Inbox.Model
    | DeploysPage Deploys.Model
    | DependenciesPage Dependencies.Model
    | SlosPage Slos.Model
    | SloPage Slo.Model
    | IncidentsPage Incidents.Model
    | IncidentPage Incident.Model
    | PrintIncidentPage PrintIncident.Model
    | PostmortemsPage Postmortems.Model
    | PostmortemPage Postmortem.Model
    | PostmortemFormPage PostmortemForm.Model
    | ActionItemsPage ActionItems.Model
    | PrintPostmortemPage PrintPostmortem.Model
    | DeclarePage DeclareIncident.Model
    | OnCallPage OnCallNow.Model
    | ErrorGroupPage ErrorGroup.Model
    | ErrorsPage Errors.Model
    | DashboardEditPage DashboardEdit.Model
    | DashboardPage Dashboard.Model
    | DashboardsPage Dashboards.Model
    | ExplorePage ExplorePage.Model
    | PolicyFormPage PolicyForm.Model
    | ScheduleFormPage ScheduleForm.Model
    | SchedulePage Schedule.Model
    | StatusEditorPage StatusEditor.Model
    | SearchPage Search.Model
    | AuditPage Audit.Model
    | UsersPage Users.Model
    | UserFormPage UserForm.Model
    | TeamsPage Teams.Model
    | RolesPage Roles.Model
    | ReliabilityPage Reliability.Model
    | AlertNoisePage AlertNoise.Model


type Msg
    = OverviewMsg Overview.Msg
    | ServicesMsg Services.Msg
    | ServiceMsg Service.Msg
    | FormMsg ServiceForm.Msg
    | SimulatorMsg Simulator.Msg
    | LogsMsg Logs.Msg
    | TailMsg Tail.Msg
    | AlertRulesMsg AlertRules.Msg
    | AlertRuleMsg AlertRule.Msg
    | RuleFormMsg AlertRuleForm.Msg
    | SilencesMsg Silences.Msg
    | InboxMsg Inbox.Msg
    | DeploysMsg Deploys.Msg
    | DependenciesMsg Dependencies.Msg
    | SlosMsg Slos.Msg
    | SloMsg Slo.Msg
    | IncidentsMsg Incidents.Msg
    | IncidentMsg Incident.Msg
    | PrintIncidentMsg PrintIncident.Msg
    | PostmortemsMsg Postmortems.Msg
    | PostmortemMsg Postmortem.Msg
    | PostmortemFormMsg PostmortemForm.Msg
    | ActionItemsMsg ActionItems.Msg
    | UndoMsg Undo
    | Undone (Result Api.Failure ())
    | PrintPostmortemMsg PrintPostmortem.Msg
    | DeclareMsg DeclareIncident.Msg
    | OnCallMsg OnCallNow.Msg
    | ErrorGroupMsg ErrorGroup.Msg
    | ErrorsMsg Errors.Msg
    | DashboardEditMsg DashboardEdit.Msg
    | DashboardMsg Dashboard.Msg
    | DashboardsMsg Dashboards.Msg
    | ExploreMsg ExplorePage.Msg
    | PolicyFormMsg PolicyForm.Msg
    | ScheduleFormMsg ScheduleForm.Msg
    | ScheduleMsg Schedule.Msg
    | StatusEditorMsg StatusEditor.Msg
    | SearchMsg Search.Msg
    | AuditMsg Audit.Msg
    | UsersMsg Users.Msg
    | UserFormMsg UserForm.Msg
    | TeamsMsg Teams.Msg
    | RolesMsg Roles.Msg
    | ReliabilityMsg Reliability.Msg
    | AlertNoiseMsg AlertNoise.Msg


type alias Step =
    ( Page, Cmd Msg, List Out )


step : (a -> Page) -> (b -> Msg) -> ( a, Cmd b, List Out ) -> Step
step wrap toMsg ( page, cmd, outs ) =
    ( wrap page, Cmd.map toMsg cmd, outs )
