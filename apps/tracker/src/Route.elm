module Route exposing
    ( AdminTab(..)
    , Condition
    , MyTab(..)
    , ProjectTab(..)
    , ProjectsTarget(..)
    , Route(..)
    , SettingsTab(..)
    , SprintsTarget(..)
    , WorkspaceTarget(..)
    , href
    , issuesRule
    , issuesWhere
    , myCode
    , parse
    , title
    , workspacePermission
    )

{-| The addresses of the client, as paths (`/issues/WEB-12`), parsed with `Url.Parser`.
`parse (href route) == route` for every route (tests/RouteTest.elm). The targets of the
projects and sprints screens live here so that the router does not import its pages.
-}

import Copy
import Copy.Admin as CopyAdmin
import Copy.Flow as CopyFlow
import Copy.Frame as CopyFrame
import Copy.Import as CopyImport
import Copy.Live as CopyLive
import Copy.Releases as CopyReleases
import Copy.Roadmap as CopyRoadmap
import Copy.Triage as CopyTriage
import Copy.Views as CopyViews
import CopyReports
import Json.Encode as E
import Klar.Locale exposing (Locale)
import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


{-| The tabs of a project's settings, each an address of its own.
-}
type ProjectTab
    = TabGeneral
    | TabMembers
    | TabLabels


{-| The screens over all projects that `Page.Workspace` draws.
-}
type WorkspaceTarget
    = WorkspaceFlow
    | WorkspaceCalendar
    | WorkspaceTrash
    | WorkspaceTriage
    | WorkspaceImport


{-| Projects are addressed by key (`/projects/WEB`); a number is not a key and is not found.
-}
type ProjectsTarget
    = ProjectsListing
    | ProjectsCreate
    | ProjectsOverview String
    | ProjectsSettings String ProjectTab
    | ProjectsWorkflow String
    | ProjectsRoadmap String
    | ProjectsSchedule String
    | ProjectsReleases String
    | ProjectsRelease Int
    | ProjectsReleasePrint Int


type SprintsTarget
    = SprintsListing
    | SprintsDetail Int
    | SprintsPlan Int
    | SprintsPrint Int


{-| The tabs of Settings, each an address of its own.
-}
type SettingsTab
    = SettingsAppearance
    | SettingsProfile
    | SettingsNotifications
    | SettingsShortcuts


{-| The three screens of Administration, each an address of its own.
-}
type AdminTab
    = AdminUsers
    | AdminRoles
    | AdminAudit


type MyTab
    = MyAssigned
    | MyReported
    | MyWatching


type Route
    = BacklogRoute
    | ProjectBacklogRoute
    | MyRoute MyTab
    | ViewsRoute
    | DashboardRoute
    | VelocityRoute
    | WorkspaceRoute WorkspaceTarget
    | BoardRoute
    | AdminRoute AdminTab
    | ActivityRoute
    | IssueRoute String
    | NewIssueRoute
    | EditIssueRoute String
    | ProjectsRoute ProjectsTarget
    | SprintsRoute SprintsTarget
    | SettingsRoute SettingsTab
    | InboxRoute
    | SearchRoute
    | NotFoundRoute


{-| The name of a tab in the texts and the ids of its list.
-}
myCode : MyTab -> String
myCode tab =
    case tab of
        MyAssigned ->
            "assigned"

        MyReported ->
            "reported"

        MyWatching ->
            "watching"


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map DashboardRoute Parser.top
        , Parser.map BacklogRoute (Parser.s "issues")
        , Parser.map ProjectBacklogRoute (Parser.s "backlog")
        , Parser.map (MyRoute MyAssigned) (Parser.s "my")
        , Parser.map (MyRoute MyReported) (Parser.s "my" </> Parser.s "reported")
        , Parser.map (MyRoute MyWatching) (Parser.s "my" </> Parser.s "watching")
        , Parser.map ViewsRoute (Parser.s "views")
        , Parser.map DashboardRoute (Parser.s "dashboard")
        , Parser.map (WorkspaceRoute WorkspaceFlow) (Parser.s "reports" </> Parser.s "flow")
        , Parser.map (WorkspaceRoute WorkspaceCalendar) (Parser.s "calendar")
        , Parser.map (WorkspaceRoute WorkspaceTriage) (Parser.s "triage")
        , Parser.map (WorkspaceRoute WorkspaceTrash) (Parser.s "trash")
        , Parser.map (WorkspaceRoute WorkspaceImport) (Parser.s "import")
        , Parser.map VelocityRoute (Parser.s "reports" </> Parser.s "velocity")
        , Parser.map BoardRoute (Parser.s "board")
        , Parser.map (AdminRoute AdminUsers) (Parser.s "admin" </> Parser.s "users")
        , Parser.map (AdminRoute AdminRoles) (Parser.s "admin" </> Parser.s "roles")
        , Parser.map (AdminRoute AdminAudit) (Parser.s "admin" </> Parser.s "audit")
        , Parser.map ActivityRoute (Parser.s "activity")
        , Parser.map NewIssueRoute (Parser.s "issues" </> Parser.s "new")
        , Parser.map EditIssueRoute (Parser.s "issues" </> Parser.string </> Parser.s "edit")
        , Parser.map IssueRoute (Parser.s "issues" </> Parser.string)
        , Parser.map (ProjectsRoute ProjectsListing) (Parser.s "projects")
        , Parser.map (ProjectsRoute ProjectsCreate) (Parser.s "projects" </> Parser.s "new")
        , Parser.map (\k -> ProjectsRoute (ProjectsOverview k)) (Parser.s "projects" </> projectKey)
        , Parser.map (\k -> ProjectsRoute (ProjectsWorkflow k)) (Parser.s "projects" </> projectKey </> Parser.s "workflow")
        , Parser.map (\k -> ProjectsRoute (ProjectsReleases k)) (Parser.s "projects" </> projectKey </> Parser.s "releases")
        , Parser.map (\id -> ProjectsRoute (ProjectsRelease id)) (Parser.s "releases" </> Parser.int)
        , Parser.map (\id -> ProjectsRoute (ProjectsReleasePrint id)) (Parser.s "print" </> Parser.s "release" </> Parser.int)
        , Parser.map (\k -> ProjectsRoute (ProjectsRoadmap k)) (Parser.s "projects" </> projectKey </> Parser.s "roadmap")
        , Parser.map (\k -> ProjectsRoute (ProjectsSchedule k)) (Parser.s "projects" </> projectKey </> Parser.s "roadmap" </> Parser.s "schedule")
        , Parser.map (\k -> ProjectsRoute (ProjectsSettings k TabGeneral)) (Parser.s "projects" </> projectKey </> Parser.s "settings")
        , Parser.map (\k -> ProjectsRoute (ProjectsSettings k TabMembers)) (Parser.s "projects" </> projectKey </> Parser.s "settings" </> Parser.s "members")
        , Parser.map (\k -> ProjectsRoute (ProjectsSettings k TabLabels)) (Parser.s "projects" </> projectKey </> Parser.s "settings" </> Parser.s "labels")
        , Parser.map (SprintsRoute SprintsListing) (Parser.s "sprints")
        , Parser.map (\id -> SprintsRoute (SprintsPlan id)) (Parser.s "sprints" </> Parser.int </> Parser.s "plan")
        , Parser.map (\id -> SprintsRoute (SprintsPrint id)) (Parser.s "print" </> Parser.s "sprint" </> Parser.int)
        , Parser.map (\id -> SprintsRoute (SprintsDetail id)) (Parser.s "sprints" </> Parser.int)
        , Parser.map (SettingsRoute SettingsAppearance) (Parser.s "settings")
        , Parser.map (SettingsRoute SettingsProfile) (Parser.s "settings" </> Parser.s "profile")
        , Parser.map (SettingsRoute SettingsNotifications) (Parser.s "settings" </> Parser.s "notifications")
        , Parser.map (SettingsRoute SettingsShortcuts) (Parser.s "settings" </> Parser.s "shortcuts")
        , Parser.map InboxRoute (Parser.s "inbox")
        , Parser.map SearchRoute (Parser.s "search")
        ]


{-| A project key: 2 to 6 capitals or digits, starting with a capital (the server's rule).
-}
projectKey : Parser (String -> a) a
projectKey =
    Parser.custom "KEY" <|
        \s ->
            if String.length s >= 2 && String.length s <= 6 && String.all (\c -> Char.isUpper c || Char.isDigit c) s && String.all Char.isUpper (String.left 1 s) then
                Just s

            else
                Nothing


parse : Url -> Route
parse url =
    Parser.parse parser url |> Maybe.withDefault NotFoundRoute


href : Route -> String
href route =
    case route of
        BacklogRoute ->
            "/issues"

        ProjectBacklogRoute ->
            "/backlog"

        MyRoute MyAssigned ->
            "/my"

        MyRoute MyReported ->
            "/my/reported"

        MyRoute MyWatching ->
            "/my/watching"

        ViewsRoute ->
            "/views"

        DashboardRoute ->
            "/"

        VelocityRoute ->
            "/reports/velocity"

        WorkspaceRoute WorkspaceFlow ->
            "/reports/flow"

        WorkspaceRoute WorkspaceCalendar ->
            "/calendar"

        WorkspaceRoute WorkspaceTrash ->
            "/trash"

        WorkspaceRoute WorkspaceTriage ->
            "/triage"

        WorkspaceRoute WorkspaceImport ->
            "/import"

        BoardRoute ->
            "/board"

        AdminRoute AdminUsers ->
            "/admin/users"

        AdminRoute AdminRoles ->
            "/admin/roles"

        AdminRoute AdminAudit ->
            "/admin/audit"

        ActivityRoute ->
            "/activity"

        IssueRoute key ->
            "/issues/" ++ key

        NewIssueRoute ->
            "/issues/new"

        EditIssueRoute key ->
            "/issues/" ++ key ++ "/edit"

        ProjectsRoute ProjectsListing ->
            "/projects"

        ProjectsRoute ProjectsCreate ->
            "/projects/new"

        ProjectsRoute (ProjectsOverview k) ->
            "/projects/" ++ k

        ProjectsRoute (ProjectsWorkflow k) ->
            "/projects/" ++ k ++ "/workflow"

        ProjectsRoute (ProjectsReleases k) ->
            "/projects/" ++ k ++ "/releases"

        ProjectsRoute (ProjectsRelease id) ->
            "/releases/" ++ String.fromInt id

        ProjectsRoute (ProjectsReleasePrint id) ->
            "/print/release/" ++ String.fromInt id

        ProjectsRoute (ProjectsRoadmap k) ->
            "/projects/" ++ k ++ "/roadmap"

        ProjectsRoute (ProjectsSchedule k) ->
            "/projects/" ++ k ++ "/roadmap/schedule"

        ProjectsRoute (ProjectsSettings k TabGeneral) ->
            "/projects/" ++ k ++ "/settings"

        ProjectsRoute (ProjectsSettings k TabMembers) ->
            "/projects/" ++ k ++ "/settings/members"

        ProjectsRoute (ProjectsSettings k TabLabels) ->
            "/projects/" ++ k ++ "/settings/labels"

        SprintsRoute SprintsListing ->
            "/sprints"

        SprintsRoute (SprintsPlan id) ->
            "/sprints/" ++ String.fromInt id ++ "/plan"

        SprintsRoute (SprintsPrint id) ->
            "/print/sprint/" ++ String.fromInt id

        SprintsRoute (SprintsDetail id) ->
            "/sprints/" ++ String.fromInt id

        SettingsRoute SettingsAppearance ->
            "/settings"

        SettingsRoute SettingsProfile ->
            "/settings/profile"

        SettingsRoute SettingsNotifications ->
            "/settings/notifications"

        SettingsRoute SettingsShortcuts ->
            "/settings/shortcuts"

        InboxRoute ->
            "/inbox"

        SearchRoute ->
            "/search"

        NotFoundRoute ->
            "/not-found"


{-| The address of All issues with these conditions, each `field is value`, in the list's own
`rule` parameter (so the list shows them as chips and keeps them in the address).
-}
issuesWhere : List ( String, String ) -> String
issuesWhere conditions =
    issuesRule (List.map (\( field, value ) -> { field = field, operator = "is", values = [ value ] }) conditions)


{-| One condition of the issue list's filter rule, in the rule's own words (`is`, `anyOf`,
`true`, `false`, `between`).
-}
type alias Condition =
    { field : String, operator : String, values : List String }


{-| The address of All issues with these conditions.
-}
issuesRule : List Condition -> String
issuesRule conditions =
    let
        condition c =
            E.object
                [ ( "type", E.string "condition" )
                , ( "field", E.string c.field )
                , ( "operator", E.string c.operator )
                , ( "values", E.list E.string c.values )
                ]

        rule =
            E.object
                [ ( "type", E.string "group" )
                , ( "combinator", E.string "all" )
                , ( "not", E.bool False )
                , ( "children", E.list condition conditions )
                ]
    in
    "/issues?rule=" ++ Url.percentEncode (E.encode 0 rule)


{-| The heading of the page and the start of the document title.
-}
title : Locale -> Route -> String
title l route =
    case route of
        BacklogRoute ->
            Copy.allIssues l

        ProjectBacklogRoute ->
            Copy.backlog l

        MyRoute _ ->
            CopyViews.myIssues l

        ViewsRoute ->
            CopyViews.viewsTitle l

        IssueRoute issueKey ->
            issueKey

        NewIssueRoute ->
            Copy.newIssue l

        EditIssueRoute issueKey ->
            Copy.editIssue l ++ " " ++ issueKey

        ProjectsRoute (ProjectsRoadmap _) ->
            CopyRoadmap.roadmap l

        ProjectsRoute (ProjectsSchedule _) ->
            CopyRoadmap.roadmap l

        ProjectsRoute (ProjectsReleases _) ->
            CopyReleases.releases l

        ProjectsRoute (ProjectsRelease _) ->
            CopyReleases.releases l

        ProjectsRoute (ProjectsReleasePrint _) ->
            CopyReleases.notes l

        ProjectsRoute _ ->
            Copy.projects l

        SprintsRoute _ ->
            Copy.sprints l

        DashboardRoute ->
            CopyReports.dashboardTitle l

        VelocityRoute ->
            CopyReports.velocityTitle l

        WorkspaceRoute WorkspaceFlow ->
            CopyFlow.title l

        WorkspaceRoute WorkspaceCalendar ->
            CopyRoadmap.calendar l

        WorkspaceRoute WorkspaceTrash ->
            CopyFlow.trash l

        WorkspaceRoute WorkspaceTriage ->
            CopyTriage.title l

        WorkspaceRoute WorkspaceImport ->
            CopyImport.title l

        BoardRoute ->
            CopyReports.boardTitle l

        AdminRoute AdminUsers ->
            CopyAdmin.usersTitle l

        AdminRoute AdminRoles ->
            CopyAdmin.rolesTitle l

        AdminRoute AdminAudit ->
            CopyAdmin.auditTitle l

        ActivityRoute ->
            CopyReports.activityTitle l

        SettingsRoute _ ->
            Copy.settings l

        InboxRoute ->
            CopyLive.inbox l

        SearchRoute ->
            CopyFrame.searchTitle l

        NotFoundRoute ->
            Copy.notFound l


{-| The permission a workspace screen needs.
-}
workspacePermission : WorkspaceTarget -> String
workspacePermission target =
    case target of
        WorkspaceFlow ->
            "report.read"

        WorkspaceCalendar ->
            "report.read"

        WorkspaceTrash ->
            "trash.restore"

        WorkspaceTriage ->
            "issue.edit"

        WorkspaceImport ->
            "issue.import"
