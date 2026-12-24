module Route exposing (Route(..), href, key, parse, permission, title)

{-| The addresses of Pulse: paths, not fragments (the Go server answers `index.html` for every
path that is not `/api` or a file). `Planned` is an address that belongs to a later slice: the
permission is checked, so a person without it sees No access naming it.
-}

import Klar.Locale as Locale exposing (Locale)
import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


type Route
    = Home
    | SignIn
    | Services
    | Service String
    | ServiceNew
    | ServiceEdit String
    | Settings
    | Simulator
    | Search
    | Logs
    | Tail
    | AlertRules
    | AlertRule Int
    | AlertRuleNew
    | AlertRuleEdit Int
    | Silences
    | Inbox
    | Deploys
    | Dependencies
    | Slos
    | Slo Int
    | Incidents
    | Incident Int
    | IncidentNew
    | PrintIncident Int
    | Postmortems
    | Postmortem Int
    | PostmortemEdit Int
    | ActionItems
    | PrintPostmortem Int
    | OnCall
    | Errors
    | Error Int
    | Explore
    | Dashboards
    | DashboardEdit Int
    | Dashboard Int
    | ScheduleNew
    | ScheduleEdit Int
    | PolicyNew
    | PolicyEdit Int
    | Schedule Int
    | Status
    | StatusPage
    | Audit
    | Users
    | UserNew
    | UserEdit Int
    | Teams
    | Roles
    | Reliability
    | AlertNoise
    | Planned { path : String, permission : String }
    | NotFound


parse : Url -> Route
parse url =
    Parser.parse parser url |> Maybe.withDefault NotFound


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Home Parser.top
        , Parser.map SignIn (Parser.s "sign-in")
        , Parser.map Services (Parser.s "services")
        , Parser.map ServiceNew (Parser.s "services" </> Parser.s "new")
        , Parser.map ServiceEdit (Parser.s "services" </> Parser.string </> Parser.s "edit")
        , Parser.map Service (Parser.s "services" </> Parser.string)
        , Parser.map Settings (Parser.s "settings")
        , Parser.map Simulator (Parser.s "simulator")
        , Parser.map Search (Parser.s "search")
        , Parser.map Logs (Parser.s "logs")
        , Parser.map Tail (Parser.s "logs" </> Parser.s "live")
        , Parser.map AlertRules (Parser.s "alert-rules")
        , Parser.map AlertRuleNew (Parser.s "alert-rules" </> Parser.s "new")
        , Parser.map AlertRuleEdit (Parser.s "alert-rules" </> Parser.int </> Parser.s "edit")
        , Parser.map AlertRule (Parser.s "alert-rules" </> Parser.int)
        , Parser.map Silences (Parser.s "silences")
        , Parser.map Inbox (Parser.s "alerts")
        , Parser.map Deploys (Parser.s "deploys")
        , Parser.map Dependencies (Parser.s "dependencies")
        , Parser.map Slos (Parser.s "slos")
        , Parser.map Slo (Parser.s "slos" </> Parser.int)
        , Parser.map Incidents (Parser.s "incidents")
        , Parser.map Incident (Parser.s "incidents" </> Parser.int)
        , Parser.map PrintIncident (Parser.s "print" </> Parser.s "incident" </> Parser.int)
        , Parser.map IncidentNew (Parser.s "incidents" </> Parser.s "new")
        , Parser.map Postmortems (Parser.s "postmortems")
        , Parser.map Postmortem (Parser.s "postmortems" </> Parser.int)
        , Parser.map PostmortemEdit (Parser.s "postmortems" </> Parser.int </> Parser.s "edit")
        , Parser.map ActionItems (Parser.s "action-items")
        , Parser.map PrintPostmortem (Parser.s "print" </> Parser.s "postmortem" </> Parser.int)
        , Parser.map Status (Parser.s "status")
        , Parser.map StatusPage (Parser.s "status-page")
        , Parser.map OnCall (Parser.s "oncall")
        , Parser.map Errors (Parser.s "errors")
        , Parser.map Error (Parser.s "errors" </> Parser.int)
        , Parser.map Explore (Parser.s "explore")
        , Parser.map Dashboards (Parser.s "dashboards")
        , Parser.map DashboardEdit (Parser.s "dashboards" </> Parser.int </> Parser.s "edit")
        , Parser.map Dashboard (Parser.s "dashboards" </> Parser.int)
        , Parser.map ScheduleNew (Parser.s "oncall" </> Parser.s "schedules" </> Parser.s "new")
        , Parser.map ScheduleEdit (Parser.s "oncall" </> Parser.s "schedules" </> Parser.int </> Parser.s "edit")
        , Parser.map PolicyNew (Parser.s "oncall" </> Parser.s "policies" </> Parser.s "new")
        , Parser.map PolicyEdit (Parser.s "oncall" </> Parser.s "policies" </> Parser.int </> Parser.s "edit")
        , Parser.map Schedule (Parser.s "oncall" </> Parser.s "schedules" </> Parser.int)
        , Parser.map Audit (Parser.s "audit")
        , Parser.map Users (Parser.s "admin" </> Parser.s "users")
        , Parser.map UserNew (Parser.s "admin" </> Parser.s "users" </> Parser.s "new")
        , Parser.map UserEdit (Parser.s "admin" </> Parser.s "users" </> Parser.int </> Parser.s "edit")
        , Parser.map Teams (Parser.s "admin" </> Parser.s "teams")
        , Parser.map Roles (Parser.s "admin" </> Parser.s "roles")
        , Parser.map Reliability (Parser.s "reports" </> Parser.s "reliability")
        , Parser.map AlertNoise (Parser.s "reports" </> Parser.s "alerts")
        ]


planned : String -> String -> Route
planned path needs =
    Planned { path = path, permission = needs }


href : Route -> String
href route =
    case route of
        Home ->
            "/"

        SignIn ->
            "/sign-in"

        Services ->
            "/services"

        Service k ->
            "/services/" ++ k

        ServiceNew ->
            "/services/new"

        ServiceEdit k ->
            "/services/" ++ k ++ "/edit"

        Settings ->
            "/settings"

        Simulator ->
            "/simulator"

        Search ->
            "/search"

        Logs ->
            "/logs"

        Tail ->
            "/logs/live"

        AlertRules ->
            "/alert-rules"

        AlertRule id ->
            "/alert-rules/" ++ String.fromInt id

        AlertRuleNew ->
            "/alert-rules/new"

        AlertRuleEdit id ->
            "/alert-rules/" ++ String.fromInt id ++ "/edit"

        Silences ->
            "/silences"

        Inbox ->
            "/alerts"

        Deploys ->
            "/deploys"

        Dependencies ->
            "/dependencies"

        Slos ->
            "/slos"

        Slo id ->
            "/slos/" ++ String.fromInt id

        Incidents ->
            "/incidents"

        Incident n ->
            "/incidents/" ++ String.fromInt n

        IncidentNew ->
            "/incidents/new"

        PrintIncident n ->
            "/print/incident/" ++ String.fromInt n

        Postmortems ->
            "/postmortems"

        Postmortem id ->
            "/postmortems/" ++ String.fromInt id

        PostmortemEdit id ->
            "/postmortems/" ++ String.fromInt id ++ "/edit"

        ActionItems ->
            "/action-items"

        PrintPostmortem id ->
            "/print/postmortem/" ++ String.fromInt id

        OnCall ->
            "/oncall"

        Errors ->
            "/errors"

        Error id ->
            "/errors/" ++ String.fromInt id

        Explore ->
            "/explore"

        Dashboards ->
            "/dashboards"

        DashboardEdit id ->
            "/dashboards/" ++ String.fromInt id ++ "/edit"

        Dashboard id ->
            "/dashboards/" ++ String.fromInt id

        ScheduleNew ->
            "/oncall/schedules/new"

        ScheduleEdit id ->
            "/oncall/schedules/" ++ String.fromInt id ++ "/edit"

        PolicyNew ->
            "/oncall/policies/new"

        PolicyEdit id ->
            "/oncall/policies/" ++ String.fromInt id ++ "/edit"

        Schedule id ->
            "/oncall/schedules/" ++ String.fromInt id

        Status ->
            "/status"

        StatusPage ->
            "/status-page"

        Audit ->
            "/audit"

        Users ->
            "/admin/users"

        UserNew ->
            "/admin/users/new"

        UserEdit id ->
            "/admin/users/" ++ String.fromInt id ++ "/edit"

        Teams ->
            "/admin/teams"

        Roles ->
            "/admin/roles"

        Reliability ->
            "/reports/reliability"

        AlertNoise ->
            "/reports/alerts"

        Planned p ->
            p.path

        NotFound ->
            "/not-found"


{-| The permission a person needs to open the route, if any.
-}
permission : Route -> Maybe String
permission route =
    case route of
        Home ->
            Just "service.read"

        Simulator ->
            Just "simulator.inject"

        Logs ->
            Just "logs.read"

        Tail ->
            Just "logs.read"

        AlertRules ->
            Just "alert.read"

        AlertRule _ ->
            Just "alert.read"

        AlertRuleNew ->
            Just "alert.edit"

        AlertRuleEdit _ ->
            Just "alert.edit"

        Silences ->
            Just "alert.read"

        Inbox ->
            Just "alert.read"

        Deploys ->
            Just "service.read"

        Dependencies ->
            Just "service.read"

        Slos ->
            Just "slo.read"

        Slo _ ->
            Just "slo.read"

        Services ->
            Just "service.read"

        Service _ ->
            Just "service.read"

        ServiceNew ->
            Just "service.edit"

        ServiceEdit _ ->
            Just "service.edit"

        Incidents ->
            Just "incident.read"

        Incident _ ->
            Just "incident.read"

        IncidentNew ->
            Just "incident.declare"

        PrintIncident _ ->
            Just "incident.read"

        Postmortems ->
            Just "incident.read"

        Postmortem _ ->
            Just "incident.read"

        PostmortemEdit _ ->
            Just "postmortem.edit"

        ActionItems ->
            Just "incident.read"

        PrintPostmortem _ ->
            Just "incident.read"

        OnCall ->
            Just "oncall.read"

        Errors ->
            Just "error.read"

        Error _ ->
            Just "error.read"

        Explore ->
            Just "metrics.read"

        Dashboards ->
            Just "dashboard.read"

        DashboardEdit _ ->
            Just "dashboard.edit"

        Dashboard _ ->
            Just "dashboard.read"

        ScheduleNew ->
            Just "oncall.edit"

        ScheduleEdit _ ->
            Just "oncall.edit"

        PolicyNew ->
            Just "oncall.edit"

        PolicyEdit _ ->
            Just "oncall.edit"

        Schedule _ ->
            Just "oncall.read"

        StatusPage ->
            Just "status.edit"

        Audit ->
            Just "audit.read"

        Users ->
            Just "user.admin"

        UserNew ->
            Just "user.admin"

        UserEdit _ ->
            Just "user.admin"

        Teams ->
            Just "team.admin"

        Roles ->
            Just "user.admin"

        Reliability ->
            Just "report.read"

        AlertNoise ->
            Just "alert.read"

        Planned p ->
            Just p.permission

        _ ->
            Nothing


{-| The navigation entry the route belongs to.
-}
key : Route -> String
key route =
    case route of
        Service _ ->
            "services"

        ServiceNew ->
            "services"

        ServiceEdit _ ->
            "services"

        Services ->
            "services"

        Settings ->
            "settings"

        Home ->
            "overview"

        Simulator ->
            "simulator"

        Search ->
            "search"

        Logs ->
            "logs"

        Tail ->
            "logs"

        AlertRules ->
            "alert-rules"

        AlertRule _ ->
            "alert-rules"

        AlertRuleNew ->
            "alert-rules"

        AlertRuleEdit _ ->
            "alert-rules"

        Silences ->
            "silences"

        Inbox ->
            "alerts"

        Deploys ->
            "deploys"

        Dependencies ->
            "dependencies"

        Slos ->
            "slos"

        Slo _ ->
            "slos"

        Incidents ->
            "incidents"

        Incident _ ->
            "incidents"

        IncidentNew ->
            "incidents"

        Postmortems ->
            "postmortems"

        Postmortem _ ->
            "postmortems"

        PostmortemEdit _ ->
            "postmortems"

        ActionItems ->
            "action-items"

        OnCall ->
            "oncall"

        Errors ->
            "errors"

        Error _ ->
            "errors"

        Explore ->
            "explore"

        Dashboards ->
            "dashboards"

        DashboardEdit _ ->
            "dashboards"

        Dashboard _ ->
            "dashboards"

        ScheduleNew ->
            "oncall"

        ScheduleEdit _ ->
            "oncall"

        PolicyNew ->
            "oncall"

        PolicyEdit _ ->
            "oncall"

        Schedule _ ->
            "oncall"

        StatusPage ->
            "status-page"

        Audit ->
            "audit"

        Users ->
            "users"

        UserNew ->
            "users"

        UserEdit _ ->
            "users"

        Teams ->
            "teams"

        Roles ->
            "roles"

        Reliability ->
            "reliability"

        AlertNoise ->
            "alert-noise"

        _ ->
            ""


title : Locale -> Route -> String
title locale route =
    let
        pick en nb =
            Locale.pick locale { en = en, nb = nb }
    in
    case route of
        Home ->
            pick "Overview" "Oversikt"

        Simulator ->
            pick "Simulator" "Simulator"

        Search ->
            pick "Search" "Søk"

        Logs ->
            pick "Logs" "Logger"

        Tail ->
            pick "Live tail" "Direktevisning"

        AlertRules ->
            pick "Alert rules" "Varselregler"

        AlertRule _ ->
            pick "Alert rule" "Varselregel"

        AlertRuleNew ->
            pick "New alert rule" "Ny varselregel"

        AlertRuleEdit _ ->
            pick "Edit alert rule" "Endre varselregel"

        Silences ->
            pick "Silences" "Dempinger"

        Inbox ->
            pick "Alert inbox" "Varselinnboks"

        Deploys ->
            pick "Deploys" "Utrullinger"

        Dependencies ->
            pick "Dependencies" "Avhengigheter"

        Slos ->
            pick "SLOs" "Tjenestemål"

        Slo _ ->
            pick "SLO" "Tjenestemål"

        Incidents ->
            pick "Incidents" "Hendelser"

        Incident n ->
            "INC-" ++ String.fromInt n

        PrintIncident n ->
            "INC-" ++ String.fromInt n

        IncidentNew ->
            pick "Declare incident" "Erklær hendelse"

        Postmortems ->
            pick "Postmortems" "Etteranalyser"

        Postmortem _ ->
            pick "Postmortem" "Etteranalyse"

        PostmortemEdit _ ->
            pick "Edit postmortem" "Endre etteranalyse"

        ActionItems ->
            pick "Action items" "Tiltak"

        PrintPostmortem _ ->
            pick "Postmortem" "Etteranalyse"

        OnCall ->
            pick "On call" "Vakt"

        Errors ->
            pick "Errors" "Feil"

        Error _ ->
            pick "Error" "Feil"

        Explore ->
            pick "Metric explorer" "Måleutforsker"

        Dashboards ->
            pick "Dashboards" "Dashbord"

        DashboardEdit _ ->
            pick "Edit dashboard" "Rediger dashbord"

        Dashboard _ ->
            pick "Dashboard" "Dashbord"

        ScheduleNew ->
            pick "New schedule" "Ny vaktplan"

        ScheduleEdit _ ->
            pick "Edit schedule" "Endre vaktplan"

        PolicyNew ->
            pick "New escalation policy" "Ny eskaleringsregel"

        PolicyEdit _ ->
            pick "Edit escalation policy" "Endre eskaleringsregel"

        Schedule _ ->
            pick "Schedule" "Vaktplan"

        Status ->
            pick "Status" "Status"

        StatusPage ->
            pick "Status page" "Statusside"

        Audit ->
            pick "Audit log" "Revisjonslogg"

        Users ->
            pick "Users" "Brukere"

        UserNew ->
            pick "New user" "Ny bruker"

        UserEdit _ ->
            pick "Edit user" "Endre bruker"

        Teams ->
            pick "Teams" "Team"

        Roles ->
            pick "Roles" "Roller"

        Reliability ->
            pick "Reliability report" "Pålitelighetsrapport"

        AlertNoise ->
            pick "Alert noise" "Varselstøy"

        SignIn ->
            pick "Sign in" "Logg inn"

        Services ->
            pick "Services" "Tjenester"

        Service k ->
            k

        ServiceNew ->
            pick "New service" "Ny tjeneste"

        ServiceEdit k ->
            pick ("Edit " ++ k) ("Endre " ++ k)

        Settings ->
            pick "Settings" "Innstillinger"

        Planned _ ->
            pick "No access" "Ingen tilgang"

        NotFound ->
            pick "Not found" "Finnes ikke"
