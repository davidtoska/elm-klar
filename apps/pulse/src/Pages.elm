module Pages exposing (Msg, Page, carryDraft, fixed, isDirty, none, open, printView, shortcuts, styleSettings, subscriptions, undo, update, urlChanged, view)

{-| The pages that keep a model: which one is shown, its messages, and the step from a route to a
page. Main keeps the session, the shell and the guard; this module keeps it under its size limit
(plan S4: Main under 600 lines).
-}

import Api
import Context exposing (Context, Out(..), Undo)
import Copy
import Html exposing (Html)
import Json.Decode as D
import Klar.Form as Form
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Theme as Theme
import Page.ActionItems as ActionItems
import Page.AlertRule as AlertRule
import Page.AlertRuleForm as AlertRuleForm
import Page.AlertRules as AlertRules
import Page.Audit as Audit
import Page.DeclareIncident as DeclareIncident
import Page.Dependencies as Dependencies
import Page.Deploys as Deploys
import Page.Inbox as Inbox
import Page.Incident as Incident
import Page.Incidents as Incidents
import Page.Logs as Logs
import Page.NoAccess as NoAccess
import Page.NotFound as NotFound
import Page.OnCallNow as OnCallNow
import Page.Overview as Overview
import Page.Postmortem as Postmortem
import Page.PostmortemForm as PostmortemForm
import Page.Postmortems as Postmortems
import Page.PrintIncident as PrintIncident
import Page.PrintPostmortem as PrintPostmortem
import Page.Reports.AlertNoise as AlertNoise
import Page.Reports.Reliability as Reliability
import Page.Roles as Roles
import Page.Schedule as Schedule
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
import Route exposing (Route)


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


none : Page
none =
    NoPage


step : (a -> Page) -> (b -> Msg) -> ( a, Cmd b, List Out ) -> Step
step wrap toMsg ( page, cmd, outs ) =
    ( wrap page, Cmd.map toMsg cmd, outs )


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

        SchedulePage model ->
            Form.isDirty model.form

        UserFormPage model ->
            UserForm.isDirty model

        PostmortemPage model ->
            Postmortem.isDirty model

        PostmortemFormPage model ->
            PostmortemForm.isDirty model

        StatusEditorPage model ->
            StatusEditor.isDirty model

        _ ->
            False


mapParts : (a -> Msg) -> { header : Html a, body : Html a, overlays : List (Overlay a) } -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
mapParts toMsg parts =
    { header = Html.map toMsg parts.header, body = Html.map toMsg parts.body, overlays = List.map (Overlay.map toMsg) parts.overlays }


{-| The timers a page runs: the refresh of the overview, the service's charts and the simulator.
-}
subscriptions : Page -> Sub Msg
subscriptions page =
    case page of
        OverviewPage model ->
            Sub.map OverviewMsg (Overview.subscriptions model)

        ServicePage model ->
            Sub.map ServiceMsg (Service.subscriptions model)

        SimulatorPage _ ->
            Sub.map SimulatorMsg Simulator.subscriptions

        LogsPage model ->
            Sub.map LogsMsg (Logs.subscriptions model)

        TailPage model ->
            Sub.map TailMsg (Tail.subscriptions model)

        IncidentPage _ ->
            Sub.map IncidentMsg Incident.subscriptions

        InboxPage _ ->
            Sub.map InboxMsg Inbox.subscriptions

        _ ->
            Sub.none


view : Context -> Page -> Maybe { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx page =
    case page of
        OverviewPage model ->
            Just (mapParts OverviewMsg (Overview.view ctx model))

        SimulatorPage model ->
            Just (mapParts SimulatorMsg (Simulator.view ctx model))

        SearchPage model ->
            Just (mapParts SearchMsg (Search.view ctx model))

        LogsPage model ->
            Just (mapParts LogsMsg (Logs.view ctx model))

        TailPage model ->
            Just (mapParts TailMsg (Tail.view ctx model))

        AlertRulesPage model ->
            Just (mapParts AlertRulesMsg (AlertRules.view ctx model))

        AlertRulePage model ->
            Just (mapParts AlertRuleMsg (AlertRule.view ctx model))

        RuleFormPage model ->
            Just (mapParts RuleFormMsg (AlertRuleForm.view ctx model))

        SilencesPage model ->
            Just (mapParts SilencesMsg (Silences.view ctx model))

        InboxPage model ->
            Just (mapParts InboxMsg (Inbox.view ctx model))

        DeploysPage model ->
            Just (mapParts DeploysMsg (Deploys.view ctx model))

        DependenciesPage model ->
            Just (mapParts DependenciesMsg (Dependencies.view ctx model))

        SlosPage model ->
            Just (mapParts SlosMsg (Slos.view ctx model))

        SloPage model ->
            Just (mapParts SloMsg (Slo.view ctx model))

        AuditPage model ->
            Just (mapParts AuditMsg (Audit.view ctx model))

        UsersPage model ->
            Just (mapParts UsersMsg (Users.view ctx model))

        UserFormPage model ->
            Just (mapParts UserFormMsg (UserForm.view ctx model))

        TeamsPage model ->
            Just (mapParts TeamsMsg (Teams.view ctx model))

        RolesPage model ->
            Just (mapParts RolesMsg (Roles.view ctx model))

        ReliabilityPage model ->
            Just (mapParts ReliabilityMsg (Reliability.view ctx model))

        AlertNoisePage model ->
            Just (mapParts AlertNoiseMsg (AlertNoise.view ctx model))

        ServicesPage model ->
            Just (mapParts ServicesMsg (Services.view ctx model))

        ServicePage model ->
            Just (mapParts ServiceMsg (Service.view ctx model))

        FormPage model ->
            Just (mapParts FormMsg (ServiceForm.view ctx model))

        IncidentsPage model ->
            Just (mapParts IncidentsMsg (Incidents.view ctx model))

        IncidentPage model ->
            Just (mapParts IncidentMsg (Incident.view ctx model))

        PostmortemsPage model ->
            Just (mapParts PostmortemsMsg (Postmortems.view ctx model))

        PostmortemPage model ->
            Just (mapParts PostmortemMsg (Postmortem.view ctx model))

        PostmortemFormPage model ->
            Just (mapParts PostmortemFormMsg (PostmortemForm.view ctx model))

        ActionItemsPage model ->
            Just (mapParts ActionItemsMsg (ActionItems.view ctx model))

        OnCallPage model ->
            Just (mapParts OnCallMsg (OnCallNow.view ctx model))

        SchedulePage model ->
            Just (mapParts ScheduleMsg (Schedule.view ctx model))

        StatusEditorPage model ->
            Just (mapParts StatusEditorMsg (StatusEditor.view ctx model))

        DeclarePage model ->
            Just (mapParts DeclareMsg (DeclareIncident.view ctx model))

        _ ->
            Nothing


{-| A page that is a document of its own (COMMON 1.19): no shell, light whatever the person's mode is.
-}
printView : Context -> Page -> Maybe (Html Msg)
printView ctx page =
    case page of
        PrintIncidentPage model ->
            Just (Html.map PrintIncidentMsg (PrintIncident.view { ctx | settings = styleSettings page ctx.settings } model))

        PrintPostmortemPage model ->
            Just (Html.map PrintPostmortemMsg (PrintPostmortem.view { ctx | settings = styleSettings page ctx.settings } model))

        _ ->
            Nothing


styleSettings : Page -> Settings -> Settings
styleSettings page settings =
    case page of
        PrintPostmortemPage _ ->
            Settings.withMode Theme.Light settings

        PrintIncidentPage _ ->
            Settings.withMode Theme.Light settings

        _ ->
            settings


{-| What stands in place of a page: No access naming the missing permission, or Not found.
-}
fixed : Context -> Route -> Maybe { header : Html msg, body : Html msg }
fixed ctx route =
    case
        ( Route.permission route
            |> Maybe.andThen
                (\p ->
                    if ctx.can p then
                        Nothing

                    else
                        Just p
                )
        , route
        )
    of
        ( Just permission, _ ) ->
            Just (NoAccess.view ctx.settings permission)

        ( _, Route.NotFound ) ->
            Just (NotFound.view ctx.settings)

        ( _, Route.Planned _ ) ->
            Just (NotFound.view ctx.settings)

        _ ->
            Nothing


{-| The keys of the page that is shown, in the root list the shell listens to (Klar.Shortcut, "Shortcuts of one page").
-}
shortcuts : Context -> (Msg -> msg) -> Page -> List (Shortcut.Shortcut msg)
shortcuts ctx wrap page =
    case page of
        IncidentPage _ ->
            Incident.shortcuts ctx (IncidentMsg >> wrap)

        LogsPage _ ->
            Logs.shortcuts ctx (LogsMsg >> wrap)

        TailPage _ ->
            Tail.shortcuts ctx (TailMsg >> wrap)

        InboxPage _ ->
            Inbox.shortcuts ctx (InboxMsg >> wrap)

        StatusEditorPage model ->
            StatusEditor.shortcuts ctx (StatusEditorMsg >> wrap) model

        _ ->
            []
