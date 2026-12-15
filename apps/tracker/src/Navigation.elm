module Navigation exposing (Entry(..), entries, entryOf, routeAllowed)

{-| The side navigation: which entry a route belongs to, and which routes a person may open.
-}

import Api exposing (Session)
import Copy
import CopyReports
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Klar.SideNav as SideNav
import Route exposing (Route(..))


type Entry
    = EntryDashboard
    | EntryBoard
    | EntryActivity
    | EntryAudit
    | EntryBacklog
    | EntryProjects
    | EntrySprints
    | EntrySettings


entryOf : Route -> Maybe Entry
entryOf route =
    case route of
        BacklogRoute ->
            Just EntryBacklog

        DashboardRoute ->
            Just EntryDashboard

        BoardRoute ->
            Just EntryBoard

        AuditRoute ->
            Just EntryAudit

        ActivityRoute ->
            Just EntryActivity

        IssueRoute _ ->
            Just EntryBacklog

        NewIssueRoute ->
            Just EntryBacklog

        EditIssueRoute _ ->
            Just EntryBacklog

        ProjectsRoute _ ->
            Just EntryProjects

        SprintsRoute _ ->
            Just EntrySprints

        SettingsRoute ->
            Just EntrySettings

        NotFoundRoute ->
            Nothing


keys : Ids Entry
keys =
    Ids.list
        (\entry ->
            case entry of
                EntryBacklog ->
                    "backlog"

                EntryDashboard ->
                    "dashboard"

                EntryBoard ->
                    "board"

                EntryActivity ->
                    "activity"

                EntryAudit ->
                    "audit"

                EntryProjects ->
                    "projects"

                EntrySprints ->
                    "sprints"

                EntrySettings ->
                    "settings"
        )
        [ EntryDashboard, EntryBacklog, EntryBoard, EntryProjects, EntrySprints, EntryActivity, EntryAudit, EntrySettings ]


{-| The entries of the side menu. An entry the person's role cannot use is not built.
-}
entries : Locale -> Session -> List (SideNav.Entry Entry msg)
entries l session =
    [ SideNav.section "Tracker"
        (List.filterMap identity
            [ Just (item EntryDashboard (CopyReports.dashboardTitle l) "/dashboard" Icon.list)
            , Just (item EntryBacklog (Copy.backlog l) "/issues" Icon.list)
            , Just (item EntryBoard (CopyReports.boardTitle l) "/board" Icon.list)
            , Just (item EntryProjects (Copy.projects l) "/projects" Icon.list)
            , Just (item EntrySprints (Copy.sprints l) "/sprints" Icon.list)
            , whenCan "report.read" session (item EntryActivity (CopyReports.activityTitle l) "/activity" Icon.list)
            , whenCan "audit.read" session (item EntryAudit (CopyReports.auditTitle l) "/audit" Icon.list)
            , Just (item EntrySettings (Copy.settings l) "/settings" Icon.settings)
            ]
        )
    ]


item : Entry -> String -> String -> Icon.Icon -> SideNav.Entry Entry msg
item key label href icon =
    SideNav.item keys { key = key, label = label, href = href } |> SideNav.withIcon icon


whenCan : String -> Session -> a -> Maybe a
whenCan permission session value =
    if Api.can permission session then
        Just value

    else
        Nothing


{-| Whether a person with these permissions may open the route. The server decides; this only
decides where to land after a switch of demo user.
-}
routeAllowed : Session -> Route -> Bool
routeAllowed session route =
    case route of
        AuditRoute ->
            Api.can "audit.read" session

        ActivityRoute ->
            Api.can "report.read" session

        NewIssueRoute ->
            Api.can "issue.create" session

        _ ->
            True
