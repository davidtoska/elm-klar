module Navigation exposing (Entry(..), allowed, currentProject, entries, entryOf, home, refused, routeAllowed)

{-| The side navigation: which entry a route belongs to, and which routes a person may open.
-}

import Api exposing (Session)
import Api.Views
import Copy
import Copy.Admin as CopyAdmin
import Copy.Flow as CopyFlow
import Copy.Import as CopyImport
import Copy.IssueForm as CopyForm
import Copy.Live as CopyLive
import Copy.Releases as CopyReleases
import Copy.Roadmap as CopyRoadmap
import Copy.Triage as CopyTriage
import Copy.Views as CopyViews
import CopyReports
import Klar.Icon as Icon
import Klar.Icon.Calendar as Calendar
import Klar.Icon.People as People
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Klar.SideNav as SideNav
import Route exposing (AdminTab(..), MyTab(..), ProjectsTarget(..), Route(..), WorkspaceTarget(..))
import Url


type Entry
    = EntryDashboard
    | EntryBoard
    | EntryActivity
    | EntryVelocity
    | EntryFlow
    | EntryTrash
    | EntryTriage
    | EntryImport
    | EntryCalendar
    | EntryAudit
    | EntryUsers
    | EntryRoles
    | EntryBacklog
    | EntryProjectBacklog
    | EntryMy
    | EntryViews
    | EntryView Int
    | EntryProjects
    | EntrySprints
    | EntryRoadmap
    | EntryReleases
    | EntryInbox
    | EntrySettings


entryOf : Route -> Maybe Entry
entryOf route =
    case route of
        BacklogRoute ->
            Just EntryBacklog

        ProjectBacklogRoute ->
            Just EntryProjectBacklog

        MyRoute _ ->
            Just EntryMy

        ViewsRoute ->
            Just EntryViews

        DashboardRoute ->
            Just EntryDashboard

        VelocityRoute ->
            Just EntryVelocity

        WorkspaceRoute WorkspaceFlow ->
            Just EntryFlow

        WorkspaceRoute WorkspaceCalendar ->
            Just EntryCalendar

        WorkspaceRoute WorkspaceTriage ->
            Just EntryTriage

        WorkspaceRoute WorkspaceImport ->
            Just EntryImport

        WorkspaceRoute WorkspaceTrash ->
            Just EntryTrash

        BoardRoute ->
            Just EntryBoard

        AdminRoute AdminUsers ->
            Just EntryUsers

        AdminRoute AdminRoles ->
            Just EntryRoles

        AdminRoute AdminAudit ->
            Just EntryAudit

        ActivityRoute ->
            Just EntryActivity

        IssueRoute _ ->
            Just EntryBacklog

        NewIssueRoute ->
            Just EntryBacklog

        EditIssueRoute _ ->
            Just EntryBacklog

        ProjectsRoute (ProjectsReleases _) ->
            Just EntryReleases

        ProjectsRoute (ProjectsRelease _) ->
            Just EntryReleases

        ProjectsRoute (ProjectsReleasePrint _) ->
            Just EntryReleases

        ProjectsRoute (ProjectsRoadmap _) ->
            Just EntryRoadmap

        ProjectsRoute (ProjectsSchedule _) ->
            Just EntryRoadmap

        ProjectsRoute _ ->
            Just EntryProjects

        SprintsRoute _ ->
            Just EntrySprints

        SettingsRoute _ ->
            Just EntrySettings

        InboxRoute ->
            Just EntryInbox

        SearchRoute ->
            Nothing

        NotFoundRoute ->
            Nothing


keys : Ids Entry
keys =
    Ids.make { toKey = keyOf, fromKey = \text -> List.filter (\entry -> keyOf entry == text) fixed |> List.head |> orElse (viewOf text) }


fixed : List Entry
fixed =
    [ EntryDashboard, EntryBacklog, EntryMy, EntryInbox, EntryViews, EntryBoard, EntryProjects, EntrySprints, EntryRoadmap, EntryReleases, EntryActivity, EntryVelocity, EntryFlow, EntryTriage, EntryImport, EntryTrash, EntryCalendar, EntryAudit, EntryUsers, EntryRoles, EntrySettings ]


viewOf : String -> Maybe Entry
viewOf text =
    if String.startsWith "view-" text then
        String.dropLeft 5 text |> String.toInt |> Maybe.map EntryView

    else
        Nothing


keyOf : Entry -> String
keyOf entry =
    case entry of
        EntryBacklog ->
            "backlog"

        EntryProjectBacklog ->
            "project-backlog"

        EntryMy ->
            "my"

        EntryViews ->
            "views"

        EntryView id ->
            "view-" ++ String.fromInt id

        EntryDashboard ->
            "dashboard"

        EntryBoard ->
            "board"

        EntryActivity ->
            "activity"

        EntryVelocity ->
            "velocity"

        EntryFlow ->
            "flow"

        EntryTriage ->
            "triage"

        EntryImport ->
            "import"

        EntryTrash ->
            "trash"

        EntryCalendar ->
            "calendar"

        EntryAudit ->
            "audit"

        EntryUsers ->
            "users"

        EntryRoles ->
            "roles"

        EntryProjects ->
            "projects"

        EntryReleases ->
            "releases"

        EntryRoadmap ->
            "roadmap"

        EntrySprints ->
            "sprints"

        EntryInbox ->
            "inbox"

        EntrySettings ->
            "settings"


{-| The entries of the side menu. An entry the person's role cannot use is not built.
-}
entries : Locale -> Session -> List Api.Views.Record -> { unread : Int, untriaged : Int } -> List (SideNav.Entry Entry msg)
entries l session views counts =
    [ SideNav.section "Tracker"
        (List.filterMap identity
            [ whenTeam session (item EntryDashboard (CopyReports.dashboardTitle l) "/" Icon.home)
            , Just (counted counts.unread (item EntryInbox (CopyLive.inbox l) "/inbox" Icon.inbox))
            , Just (item EntryMy (CopyViews.myIssues l) (Route.href (MyRoute MyAssigned)) Icon.checkSquare)
            , Just
                (item EntryBacklog
                    (if isGuest session then
                        CopyForm.myRequests l

                     else
                        Copy.allIssues l
                    )
                    "/issues"
                    Icon.list
                )
            , whenCan "issue.edit" session (counted counts.untriaged (item EntryTriage (CopyTriage.title l) "/triage" Icon.filter))
            , whenTeam session (item EntryProjects (Copy.projects l) "/projects" Icon.folder)
            , whenCan "report.read" session (item EntryActivity (CopyReports.activityTitle l) "/activity" Icon.activity)
            , whenCan "report.read" session (item EntryVelocity (CopyReports.velocityTitle l) "/reports/velocity" Icon.trendUp)
            , whenCan "report.read" session (item EntryCalendar (CopyRoadmap.calendar l) "/calendar" Icon.calendar)
            , whenCan "report.read" session (item EntryFlow (CopyFlow.title l) "/reports/flow" Icon.layers)
            , whenCan "issue.import" session (item EntryImport (CopyImport.title l) "/import" Icon.upload)
            , whenCan "trash.restore" session (item EntryTrash (CopyFlow.trash l) "/trash" Icon.trash)
            , Just (item EntrySettings (Copy.settings l) "/settings" Icon.settings)
            ]
        )
    ]
        ++ projectSection l session
        ++ adminSection l session
        ++ [ SideNav.section (CopyViews.navViews l)
                (List.map (\r -> item (EntryView r.id) r.name ("/issues?view=" ++ Url.percentEncode r.name) Icon.bookmark) (Api.Views.navigation session.user.id views)
                    ++ [ item EntryViews (CopyViews.allViews l) (Route.href ViewsRoute) Icon.bookmark ]
                )
           ]


{-| The screens of the project the person works in, under its key; a customer has none.
-}
projectSection : Locale -> Session -> List (SideNav.Entry Entry msg)
projectSection l session =
    if isGuest session then
        []

    else
        [ SideNav.section (Copy.project l ++ Maybe.withDefault "" (Maybe.map ((++) " ") session.currentProject))
            [ item EntryBoard (CopyReports.boardTitle l) "/board" Icon.columns
            , item EntryProjectBacklog (Copy.backlog l) "/backlog" Icon.layers
            , item EntrySprints (Copy.sprints l) "/sprints" Calendar.timer
            , item EntryRoadmap (CopyRoadmap.roadmap l) (Maybe.map (\key -> Route.href (ProjectsRoute (ProjectsRoadmap key))) session.currentProject |> Maybe.withDefault "/projects") Icon.map
            , item EntryReleases (CopyReleases.releases l) (Maybe.map (\key -> Route.href (ProjectsRoute (ProjectsReleases key))) session.currentProject |> Maybe.withDefault "/projects") Icon.flag
            ]
        ]


{-| The Administration section; nobody without a permission of it sees the heading.
-}
adminSection : Locale -> Session -> List (SideNav.Entry Entry msg)
adminSection l session =
    case
        List.filterMap identity
            [ whenCan "user.manage" session (item EntryUsers (CopyAdmin.usersTitle l) "/admin/users" Icon.users)
            , whenCan "user.manage" session (item EntryRoles (CopyAdmin.rolesTitle l) "/admin/roles" People.userShield)
            , whenCan "audit.read" session (item EntryAudit (CopyAdmin.auditTitle l) "/admin/audit" Icon.history)
            ]
    of
        [] ->
            []

        found ->
            [ SideNav.section (CopyAdmin.adminSection l) found ]


{-| The number of items that wait on an entry; at zero the entry shows no number.
-}
counted : Int -> SideNav.Entry Entry msg -> SideNav.Entry Entry msg
counted n entry =
    if n > 0 then
        SideNav.withCount n entry

    else
        entry


item : Entry -> String -> String -> Icon.Icon -> SideNav.Entry Entry msg
item key label href icon =
    SideNav.item keys { key = key, label = label, href = href } |> SideNav.withIcon icon


isGuest : Session -> Bool
isGuest session =
    session.user.role == "guest"


{-| A customer sees their requests and their settings, not the team's dashboard, board, projects and sprints.
-}
whenTeam : Session -> a -> Maybe a
whenTeam session value =
    if isGuest session then
        Nothing

    else
        Just value


{-| Where a person lands: the team on the dashboard, a customer on their requests.
-}
home : Session -> Route
home session =
    if isGuest session then
        BacklogRoute

    else
        DashboardRoute


whenCan : String -> Session -> a -> Maybe a
whenCan permission session value =
    if Api.can permission session then
        Just value

    else
        Nothing


{-| Whether a person with these permissions may open the route.
-}
routeAllowed : Session -> Route -> Bool
routeAllowed session route =
    refused session route == Nothing


{-| The permission a route needs and the person lacks: the page is then `Page.NoAccess`, and nothing
is asked of the server, which decides for itself.
-}
refused : Session -> Route -> Maybe String
refused session route =
    lacking (\permission -> Api.can permission session) route


{-| `routeAllowed` for one who has the `can` of a `Context` and not the session.
-}
allowed : (String -> Bool) -> Route -> Bool
allowed can route =
    lacking can route == Nothing


lacking : (String -> Bool) -> Route -> Maybe String
lacking can route =
    permissionOf route
        |> Maybe.andThen
            (\permission ->
                if can permission then
                    Nothing

                else
                    Just permission
            )


{-| The permission a page needs; none for the pages everyone has.
-}
permissionOf : Route -> Maybe String
permissionOf route =
    case route of
        DashboardRoute ->
            Just "report.read"

        BoardRoute ->
            Just "report.read"

        ProjectBacklogRoute ->
            Just "report.read"

        ProjectsRoute ProjectsCreate ->
            Just "project.create"

        ProjectsRoute _ ->
            Just "report.read"

        SprintsRoute _ ->
            Just "report.read"

        AdminRoute AdminUsers ->
            Just "user.manage"

        AdminRoute AdminRoles ->
            Just "role.read"

        AdminRoute AdminAudit ->
            Just "audit.read"

        ActivityRoute ->
            Just "report.read"

        VelocityRoute ->
            Just "report.read"

        WorkspaceRoute target ->
            Just (Route.workspacePermission target)

        NewIssueRoute ->
            Just "issue.create"

        EditIssueRoute _ ->
            Just "issue.edit"

        BacklogRoute ->
            Nothing

        MyRoute _ ->
            Nothing

        ViewsRoute ->
            Nothing

        IssueRoute _ ->
            Nothing

        SettingsRoute _ ->
            Nothing

        InboxRoute ->
            Nothing

        SearchRoute ->
            Nothing

        NotFoundRoute ->
            Nothing


{-| The project a route works in: an issue of project `WEB` or a page under `/projects/WEB` makes
`WEB` the current project; any other route leaves it as it was.
-}
currentProject : Maybe String -> Route -> Maybe String
currentProject current route =
    case route of
        IssueRoute key ->
            projectOfKey key |> orElse current

        EditIssueRoute key ->
            projectOfKey key |> orElse current

        ProjectsRoute (ProjectsOverview key) ->
            Just key

        ProjectsRoute (ProjectsSettings key _) ->
            Just key

        ProjectsRoute (ProjectsWorkflow key) ->
            Just key

        ProjectsRoute (ProjectsReleases key) ->
            Just key

        ProjectsRoute (ProjectsRoadmap key) ->
            Just key

        ProjectsRoute (ProjectsSchedule key) ->
            Just key

        _ ->
            current


projectOfKey : String -> Maybe String
projectOfKey issueKey =
    case String.split "-" issueKey of
        [ project, number ] ->
            if project /= "" && String.toInt number /= Nothing then
                Just (String.toUpper project)

            else
                Nothing

        _ ->
            Nothing


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback first =
    case first of
        Just _ ->
            first

        Nothing ->
            fallback
