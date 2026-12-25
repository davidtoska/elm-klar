module Pages exposing (Msg, Page, carryDraft, isDirty, none, open, undo, update, urlChanged)

{-| The pages that keep a model: the step from a route to a page, a new address, and their messages. Main keeps the
session, the shell and the guard; the types are in `Pages.Model` and the drawing in `Pages.View`.
-}

import Api
import Context exposing (Context, Out(..), Undo)
import Copy
import Json.Decode as D
import Klar.Form as Form
import Klar.Settings as Settings
import Klar.Theme as Theme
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
import Pages.Model exposing (Msg(..), Page(..), Step, step)
import Route exposing (Route)


type alias Page =
    Pages.Model.Page


type alias Msg =
    Pages.Model.Msg


none : Page
none =
    NoPage


{-| The page of a route; `NoPage` for a route whose screen keeps no model (settings, not found).
-}
open : Context -> Route -> String -> Step
open ctx route query =
    case route of
        Route.Home ->
            Overview.init ctx query |> step OverviewPage OverviewMsg

        Route.Simulator ->
            Simulator.init ctx |> step SimulatorPage SimulatorMsg

        Route.Search ->
            Search.init ctx query |> step SearchPage SearchMsg

        Route.Logs ->
            Logs.init ctx query |> step LogsPage LogsMsg

        Route.Tail ->
            Tail.init ctx query |> step TailPage TailMsg

        Route.AlertRules ->
            AlertRules.init ctx query |> step AlertRulesPage AlertRulesMsg

        Route.AlertRule id ->
            AlertRule.init ctx id |> step AlertRulePage AlertRuleMsg

        Route.AlertRuleNew ->
            AlertRuleForm.init ctx Nothing query |> step RuleFormPage RuleFormMsg

        Route.AlertRuleEdit id ->
            AlertRuleForm.init ctx (Just id) query |> step RuleFormPage RuleFormMsg

        Route.Silences ->
            Silences.init ctx query |> step SilencesPage SilencesMsg

        Route.Inbox ->
            Inbox.init ctx |> step InboxPage InboxMsg

        Route.Deploys ->
            Deploys.init ctx query |> step DeploysPage DeploysMsg

        Route.Dependencies ->
            Dependencies.init ctx |> step DependenciesPage DependenciesMsg

        Route.Slos ->
            Slos.init ctx query |> step SlosPage SlosMsg

        Route.Slo id ->
            Slo.init ctx id |> step SloPage SloMsg

        Route.Incidents ->
            Incidents.init ctx query |> step IncidentsPage IncidentsMsg

        Route.Incident number ->
            Incident.init ctx number |> step IncidentPage IncidentMsg

        Route.PrintIncident number ->
            PrintIncident.init ctx number |> step PrintIncidentPage PrintIncidentMsg

        Route.Postmortems ->
            Postmortems.init ctx query |> step PostmortemsPage PostmortemsMsg

        Route.Postmortem id ->
            Postmortem.init ctx id |> step PostmortemPage PostmortemMsg

        Route.PostmortemEdit id ->
            PostmortemForm.init ctx id |> step PostmortemFormPage PostmortemFormMsg

        Route.ActionItems ->
            ActionItems.init ctx query |> step ActionItemsPage ActionItemsMsg

        Route.PrintPostmortem id ->
            PrintPostmortem.init ctx id |> step PrintPostmortemPage PrintPostmortemMsg

        Route.IncidentNew ->
            DeclareIncident.init ctx query |> step DeclarePage DeclareMsg

        Route.ScheduleNew ->
            ScheduleForm.init ctx Nothing |> step ScheduleFormPage ScheduleFormMsg

        Route.ScheduleEdit id ->
            ScheduleForm.init ctx (Just id) |> step ScheduleFormPage ScheduleFormMsg

        Route.PolicyNew ->
            PolicyForm.init ctx Nothing |> step PolicyFormPage PolicyFormMsg

        Route.PolicyEdit id ->
            PolicyForm.init ctx (Just id) |> step PolicyFormPage PolicyFormMsg

        Route.Explore ->
            ExplorePage.init ctx query |> step ExplorePage ExploreMsg

        Route.Dashboards ->
            Dashboards.init ctx |> step DashboardsPage DashboardsMsg

        Route.Dashboard id ->
            Dashboard.init ctx id query |> step DashboardPage DashboardMsg

        Route.DashboardEdit id ->
            DashboardEdit.init ctx id |> step DashboardEditPage DashboardEditMsg

        Route.Errors ->
            Errors.init ctx query |> step ErrorsPage ErrorsMsg

        Route.Error id ->
            ErrorGroup.init ctx id |> step ErrorGroupPage ErrorGroupMsg

        Route.OnCall ->
            OnCallNow.init ctx |> step OnCallPage OnCallMsg

        Route.Schedule id ->
            Schedule.init ctx id |> step SchedulePage ScheduleMsg

        Route.StatusPage ->
            StatusEditor.init ctx |> step StatusEditorPage StatusEditorMsg

        Route.Audit ->
            Audit.init ctx query |> step AuditPage AuditMsg

        Route.Users ->
            Users.init ctx query |> step UsersPage UsersMsg

        Route.UserNew ->
            UserForm.init ctx Nothing |> step UserFormPage UserFormMsg

        Route.UserEdit id ->
            UserForm.init ctx (Just id) |> step UserFormPage UserFormMsg

        Route.Teams ->
            Teams.init ctx |> step TeamsPage TeamsMsg

        Route.Roles ->
            Roles.init ctx |> step RolesPage RolesMsg

        Route.Reliability ->
            Reliability.init ctx query |> step ReliabilityPage ReliabilityMsg

        Route.AlertNoise ->
            AlertNoise.init ctx query |> step AlertNoisePage AlertNoiseMsg

        Route.Services ->
            Services.init ctx query |> step ServicesPage ServicesMsg

        Route.Service key ->
            Service.init ctx key query |> step ServicePage ServiceMsg

        Route.ServiceNew ->
            ServiceForm.init ctx Nothing |> step FormPage FormMsg

        Route.ServiceEdit key ->
            ServiceForm.init ctx (Just key) |> step FormPage FormMsg

        _ ->
            ( NoPage, Cmd.none, [] )


{-| A new address for the page that is shown (its query), or `Nothing` when the route needs a new page.
-}
urlChanged : Context -> Route -> String -> Page -> Maybe Step
urlChanged ctx route query page =
    case ( page, route ) of
        ( SearchPage model, Route.Search ) ->
            Just (Search.urlChanged ctx query model |> step SearchPage SearchMsg)

        ( OverviewPage model, Route.Home ) ->
            Just (Overview.urlChanged ctx query model |> step OverviewPage OverviewMsg)

        ( LogsPage model, Route.Logs ) ->
            Just (Logs.urlChanged ctx query model |> step LogsPage LogsMsg)

        ( TailPage model, Route.Tail ) ->
            Just (Tail.urlChanged ctx query model |> step TailPage TailMsg)

        ( AlertRulesPage model, Route.AlertRules ) ->
            Just (AlertRules.urlChanged ctx query model |> step AlertRulesPage AlertRulesMsg)

        ( SilencesPage model, Route.Silences ) ->
            Just (Silences.urlChanged ctx query model |> step SilencesPage SilencesMsg)

        ( DeploysPage model, Route.Deploys ) ->
            Just (Deploys.urlChanged ctx query model |> step DeploysPage DeploysMsg)

        ( SlosPage model, Route.Slos ) ->
            Just (Slos.urlChanged ctx query model |> step SlosPage SlosMsg)

        ( SloPage model, Route.Slo id ) ->
            if id == model.id then
                Just ( page, Cmd.none, [] )

            else
                Nothing

        ( IncidentsPage model, Route.Incidents ) ->
            Just (Incidents.urlChanged ctx query model |> step IncidentsPage IncidentsMsg)

        ( IncidentPage model, Route.Incident number ) ->
            if number == model.number then
                Just ( page, Cmd.none, [] )

            else
                Nothing

        ( PostmortemsPage model, Route.Postmortems ) ->
            Just (Postmortems.urlChanged ctx query model |> step PostmortemsPage PostmortemsMsg)

        ( ActionItemsPage model, Route.ActionItems ) ->
            Just (ActionItems.urlChanged ctx query model |> step ActionItemsPage ActionItemsMsg)

        ( PostmortemPage model, Route.Postmortem id ) ->
            if id == model.id then
                Just ( page, Cmd.none, [] )

            else
                Nothing

        ( ExplorePage model, Route.Explore ) ->
            Just (ExplorePage.urlChanged ctx query model |> step ExplorePage ExploreMsg)

        ( DashboardPage model, Route.Dashboard id ) ->
            if id == model.id then
                Just (Dashboard.urlChanged ctx query model |> step DashboardPage DashboardMsg)

            else
                Nothing

        ( ErrorsPage model, Route.Errors ) ->
            Just (Errors.urlChanged ctx query model |> step ErrorsPage ErrorsMsg)

        ( AuditPage model, Route.Audit ) ->
            Just (Audit.urlChanged ctx query model |> step AuditPage AuditMsg)

        ( UsersPage model, Route.Users ) ->
            Just (Users.urlChanged ctx query model |> step UsersPage UsersMsg)

        ( ServicesPage model, Route.Services ) ->
            Just (Services.urlChanged ctx query model |> step ServicesPage ServicesMsg)

        ( ServicePage model, Route.Service key ) ->
            if key == model.key then
                Just (Service.urlChanged ctx query model |> (\( m, c ) -> ( ServicePage m, Cmd.map ServiceMsg c, [] )))

            else
                Nothing

        _ ->
            Nothing


update : Context -> Msg -> Page -> Step
update ctx msg page =
    case ( msg, page ) of
        ( OverviewMsg inner, OverviewPage model ) ->
            Overview.update ctx inner model |> step OverviewPage OverviewMsg

        ( SimulatorMsg inner, SimulatorPage model ) ->
            Simulator.update ctx inner model |> step SimulatorPage SimulatorMsg

        ( SearchMsg inner, SearchPage model ) ->
            Search.update ctx inner model |> step SearchPage SearchMsg

        ( LogsMsg inner, LogsPage model ) ->
            Logs.update ctx inner model |> step LogsPage LogsMsg

        ( TailMsg inner, TailPage model ) ->
            Tail.update ctx inner model |> step TailPage TailMsg

        ( AlertRulesMsg inner, AlertRulesPage model ) ->
            AlertRules.update ctx inner model |> step AlertRulesPage AlertRulesMsg

        ( AlertRuleMsg inner, AlertRulePage model ) ->
            AlertRule.update ctx inner model |> step AlertRulePage AlertRuleMsg

        ( RuleFormMsg inner, RuleFormPage model ) ->
            AlertRuleForm.update ctx inner model |> step RuleFormPage RuleFormMsg

        ( SilencesMsg inner, SilencesPage model ) ->
            Silences.update ctx inner model |> step SilencesPage SilencesMsg

        ( InboxMsg inner, InboxPage model ) ->
            Inbox.update ctx inner model |> step InboxPage InboxMsg

        ( DeploysMsg inner, DeploysPage model ) ->
            Deploys.update ctx inner model |> step DeploysPage DeploysMsg

        ( DependenciesMsg inner, DependenciesPage model ) ->
            Dependencies.update ctx inner model |> step DependenciesPage DependenciesMsg

        ( SlosMsg inner, SlosPage model ) ->
            Slos.update ctx inner model |> step SlosPage SlosMsg

        ( SloMsg inner, SloPage model ) ->
            Slo.update ctx inner model |> step SloPage SloMsg

        ( IncidentsMsg inner, IncidentsPage model ) ->
            Incidents.update ctx inner model |> step IncidentsPage IncidentsMsg

        ( IncidentMsg inner, IncidentPage model ) ->
            Incident.update ctx inner model |> step IncidentPage IncidentMsg

        ( PrintIncidentMsg inner, PrintIncidentPage model ) ->
            PrintIncident.update ctx inner model |> step PrintIncidentPage PrintIncidentMsg

        ( PostmortemsMsg inner, PostmortemsPage model ) ->
            Postmortems.update ctx inner model |> step PostmortemsPage PostmortemsMsg

        ( PostmortemMsg inner, PostmortemPage model ) ->
            Postmortem.update ctx inner model |> step PostmortemPage PostmortemMsg

        ( PostmortemFormMsg inner, PostmortemFormPage model ) ->
            PostmortemForm.update ctx inner model |> step PostmortemFormPage PostmortemFormMsg

        ( ActionItemsMsg inner, ActionItemsPage model ) ->
            ActionItems.update ctx inner model |> step ActionItemsPage ActionItemsMsg

        ( UndoMsg undoing, _ ) ->
            ( page
            , Api.send (Settings.locale ctx.settings) "POST" undoing.path undoing.key (Just undoing.body) (D.succeed ()) Undone
            , []
            )

        ( Undone (Ok ()), _ ) ->
            case page of
                ActionItemsPage model ->
                    ActionItems.reload ctx model |> step ActionItemsPage ActionItemsMsg |> (\( p, cmd, outs ) -> ( p, cmd, undone ctx :: outs ))

                ErrorsPage model ->
                    Errors.reload ctx model |> step ErrorsPage ErrorsMsg |> (\( p, cmd, outs ) -> ( p, cmd, undone ctx :: outs ))

                ErrorGroupPage model ->
                    ErrorGroup.reload ctx model |> step ErrorGroupPage ErrorGroupMsg |> (\( p, cmd, outs ) -> ( p, cmd, undone ctx :: outs ))

                InboxPage model ->
                    Inbox.reload ctx model |> step InboxPage InboxMsg |> (\( p, cmd, outs ) -> ( p, cmd, undone ctx :: outs ))

                _ ->
                    ( page, Cmd.none, [ undone ctx ] )

        ( Undone (Err failure), _ ) ->
            ( page
            , Cmd.none
            , if Api.endsSession failure then
                [ SessionEnded ]

              else
                [ Notify Theme.Danger failure.message ]
            )

        ( PrintPostmortemMsg inner, PrintPostmortemPage model ) ->
            PrintPostmortem.update ctx inner model |> step PrintPostmortemPage PrintPostmortemMsg

        ( DeclareMsg inner, DeclarePage model ) ->
            DeclareIncident.update ctx inner model |> step DeclarePage DeclareMsg

        ( ScheduleFormMsg inner, ScheduleFormPage model ) ->
            ScheduleForm.update ctx inner model |> step ScheduleFormPage ScheduleFormMsg

        ( PolicyFormMsg inner, PolicyFormPage model ) ->
            PolicyForm.update ctx inner model |> step PolicyFormPage PolicyFormMsg

        ( ExploreMsg inner, ExplorePage model ) ->
            ExplorePage.update ctx inner model |> step ExplorePage ExploreMsg

        ( DashboardsMsg inner, DashboardsPage model ) ->
            Dashboards.update ctx inner model |> step DashboardsPage DashboardsMsg

        ( DashboardMsg inner, DashboardPage model ) ->
            Dashboard.update ctx inner model |> step DashboardPage DashboardMsg

        ( DashboardEditMsg inner, DashboardEditPage model ) ->
            DashboardEdit.update ctx inner model |> step DashboardEditPage DashboardEditMsg

        ( ErrorsMsg inner, ErrorsPage model ) ->
            Errors.update ctx inner model |> step ErrorsPage ErrorsMsg

        ( ErrorGroupMsg inner, ErrorGroupPage model ) ->
            ErrorGroup.update ctx inner model |> step ErrorGroupPage ErrorGroupMsg

        ( OnCallMsg inner, OnCallPage model ) ->
            OnCallNow.update ctx inner model |> step OnCallPage OnCallMsg

        ( ScheduleMsg inner, SchedulePage model ) ->
            Schedule.update ctx inner model |> step SchedulePage ScheduleMsg

        ( StatusEditorMsg inner, StatusEditorPage model ) ->
            StatusEditor.update ctx inner model |> step StatusEditorPage StatusEditorMsg

        ( AuditMsg inner, AuditPage model ) ->
            Audit.update ctx inner model |> step AuditPage AuditMsg

        ( UsersMsg inner, UsersPage model ) ->
            Users.update ctx inner model |> step UsersPage UsersMsg

        ( UserFormMsg inner, UserFormPage model ) ->
            UserForm.update ctx inner model |> step UserFormPage UserFormMsg

        ( TeamsMsg inner, TeamsPage model ) ->
            Teams.update ctx inner model |> step TeamsPage TeamsMsg

        ( RolesMsg inner, RolesPage model ) ->
            Roles.update ctx inner model |> step RolesPage RolesMsg

        ( ReliabilityMsg inner, ReliabilityPage model ) ->
            Reliability.update ctx inner model |> step ReliabilityPage ReliabilityMsg

        ( AlertNoiseMsg inner, AlertNoisePage model ) ->
            AlertNoise.update ctx inner model |> step AlertNoisePage AlertNoiseMsg

        ( ServicesMsg inner, ServicesPage model ) ->
            Services.update ctx inner model |> step ServicesPage ServicesMsg

        ( ServiceMsg inner, ServicePage model ) ->
            Service.update ctx inner model |> step ServicePage ServiceMsg

        ( FormMsg inner, FormPage model ) ->
            ServiceForm.update ctx inner model |> step FormPage FormMsg

        _ ->
            ( page, Cmd.none, [] )


undone : Context -> Out
undone ctx =
    Notify Theme.Success (Copy.undone (Settings.locale ctx.settings))


{-| The message of an Undo button in a toast.
-}
undo : Undo -> Msg
undo =
    UndoMsg


{-| After a session ended and the person signed in again (C13): the draft note of the incident that was open
comes back into the page opened for the same address.
-}
carryDraft : Page -> Step -> Step
carryDraft before ( page, cmd, outs ) =
    case ( before, page ) of
        ( IncidentPage old, IncidentPage new ) ->
            ( IncidentPage (Incident.carryDraft old new), cmd, outs )

        _ ->
            ( page, cmd, outs )


{-| Unsaved work on the page, for the leave guard.
-}
isDirty : Page -> Bool
isDirty page =
    case page of
        FormPage model ->
            Form.isDirty model.form

        RuleFormPage model ->
            AlertRuleForm.isDirty model

        DeclarePage model ->
            Form.isDirty model.form

        ScheduleFormPage model ->
            ScheduleForm.isDirty model

        PolicyFormPage model ->
            PolicyForm.isDirty model

        DashboardEditPage model ->
            DashboardEdit.isDirty model

        SchedulePage model ->
            Form.isDirty model.form

        UserFormPage model ->
            UserForm.isDirty model

        PostmortemPage model ->
            Postmortem.isDirty model

        IncidentPage model ->
            Incident.isDirty model

        TeamsPage model ->
            Teams.isDirty model

        PostmortemFormPage model ->
            PostmortemForm.isDirty model

        StatusEditorPage model ->
            StatusEditor.isDirty model

        _ ->
            False
