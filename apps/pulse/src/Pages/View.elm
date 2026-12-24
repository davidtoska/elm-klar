module Pages.View exposing (fixed, printView, shortcuts, styleSettings, subscriptions, view)

{-| What the shown page draws, listens to and offers as keys. `Pages` opens and steps the pages.
-}

import Context exposing (Context)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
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
import Page.NoAccess as NoAccess
import Page.NotFound as NotFound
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
import Pages.Model exposing (Msg(..), Page(..))
import Route exposing (Route)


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

        ExplorePage model ->
            Sub.map ExploreMsg (ExplorePage.subscriptions model)

        DashboardPage model ->
            Sub.map DashboardMsg (Dashboard.subscriptions model)

        DashboardEditPage model ->
            Sub.map DashboardEditMsg (DashboardEdit.subscriptions model)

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

        ScheduleFormPage model ->
            Just (mapParts ScheduleFormMsg (ScheduleForm.view ctx model))

        PolicyFormPage model ->
            Just (mapParts PolicyFormMsg (PolicyForm.view ctx model))

        ExplorePage model ->
            Just (mapParts ExploreMsg (ExplorePage.view ctx model))

        DashboardsPage model ->
            Just (mapParts DashboardsMsg (Dashboards.view ctx model))

        DashboardPage model ->
            Just (mapParts DashboardMsg (Dashboard.view ctx model))

        DashboardEditPage model ->
            Just (mapParts DashboardEditMsg (DashboardEdit.view ctx model))

        ErrorsPage model ->
            Just (mapParts ErrorsMsg (Errors.view ctx model))

        ErrorGroupPage model ->
            Just (mapParts ErrorGroupMsg (ErrorGroup.view ctx model))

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

        DashboardEditPage model ->
            DashboardEdit.shortcuts ctx (DashboardEditMsg >> wrap) model

        StatusEditorPage model ->
            StatusEditor.shortcuts ctx (StatusEditorMsg >> wrap) model

        _ ->
            []
