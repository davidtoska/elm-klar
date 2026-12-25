module Shortcuts exposing (Actions, Target(..), all, routeOf, searchBoxOf)

{-| The one list of the keys of the frame (COMMON 5.1): the palette, help, create, the search box of
the page, and the `g` sequences. The command palette and the help sheet show this same list, and
`Shortcut.conflicts` of it is empty (tests/ShortcutsTest.elm). The issue page keeps its own list
for its own keys; none of them starts with `g`. A key the person has no use for (a page they may not
open, a write they may not do) is not in the list, so it neither fires nor stands in the help.
-}

import Copy.Flow as Flow
import Copy.Frame as F
import Copy.Import as I
import Copy.Roadmap as R
import Copy.Triage as Triage
import Klar.Locale exposing (Locale)
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Navigation
import Route exposing (Route(..), SprintsTarget(..))


{-| Where a sequence goes; the project-bound ones use the current project.
-}
type Target
    = Dashboard
    | Issues
    | Backlog
    | Board
    | Sprints
    | Roadmap
    | Projects
    | Activity
    | Audit
    | Flow
    | Trash
    | Triage
    | Calendar
    | Import


type alias Actions msg =
    { palette : msg
    , help : msg
    , create : msg
    , search : msg
    , undo : msg
    , go : Target -> msg
    }


{-| The keys of one who holds the permissions `can` answers for.
-}
all : (String -> Bool) -> Locale -> Actions msg -> List (Shortcut msg)
all can l a =
    let
        when allowed shortcut =
            if allowed then
                Just shortcut

            else
                Nothing

        to target char label =
            when (Navigation.allowed can (routeOf target)) (go l a target char label)
    in
    List.filterMap identity
        [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (F.groupSearch l) (F.paletteLabel l) a.palette |> Shortcut.inInputs |> Just
        , Just <| Shortcut.shortcut (Shortcut.char '?') (F.groupHelp l) (F.helpLabel l) a.help
        , Just <| Shortcut.shortcut (Shortcut.char '/') (F.groupSearch l) (F.focusSearch l) a.search
        , when (can "issue.edit" || can "issue.editOwn") (Shortcut.shortcut (Shortcut.mod (Shortcut.char 'z')) (F.groupHistory l) (F.undoLabel l) a.undo)
        , when (Navigation.allowed can NewIssueRoute) (Shortcut.shortcut (Shortcut.char 'c') (F.groupCreate l) (F.newIssue l) a.create)
        , to Dashboard 'd' (F.goDashboard l)
        , to Issues 'i' (F.goIssues l)
        , to Backlog 'l' (F.goBacklog l)
        , to Board 'b' (F.goBoard l)
        , to Sprints 's' (F.goSprints l)
        , to Roadmap 'r' (R.goRoadmap l)
        , to Projects 'p' (F.goProjects l)
        , to Activity 'a' (F.goActivity l)
        , to Audit 'u' (F.goAudit l)
        , to Flow 'f' (Flow.goFlow l)
        , to Triage 't' (Triage.goTriage l)
        , to Trash 'x' (Flow.goTrash l)
        , to Calendar 'k' (R.goCalendar l)
        , to Import 'm' (I.goImport l)
        ]


{-| The page a sequence opens, without the project of a project-bound one: what permission it needs.
-}
routeOf : Target -> Route
routeOf target =
    case target of
        Dashboard ->
            DashboardRoute

        Issues ->
            BacklogRoute

        Backlog ->
            ProjectBacklogRoute

        Board ->
            BoardRoute

        Sprints ->
            SprintsRoute SprintsListing

        Roadmap ->
            ProjectsRoute (Route.ProjectsRoadmap "")

        Projects ->
            ProjectsRoute Route.ProjectsListing

        Activity ->
            ActivityRoute

        Audit ->
            AdminRoute Route.AdminAudit

        Flow ->
            WorkspaceRoute Route.WorkspaceFlow

        Trash ->
            WorkspaceRoute Route.WorkspaceTrash

        Triage ->
            WorkspaceRoute Route.WorkspaceTriage

        Calendar ->
            WorkspaceRoute Route.WorkspaceCalendar

        Import ->
            WorkspaceRoute Route.WorkspaceImport


go : Locale -> Actions msg -> Target -> Char -> String -> Shortcut msg
go l a target second label =
    Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char second ]) (F.groupGoTo l) label (a.go target)


{-| The DOM id of the search box of the table on a route, for the `/` key (`<table id>-search`).
-}
searchBoxOf : Route -> String
searchBoxOf route =
    case route of
        MyRoute tab ->
            "my-" ++ Route.myCode tab ++ "-search"

        BacklogRoute ->
            "issues-search"

        ProjectsRoute _ ->
            "projects-search"

        WorkspaceRoute Route.WorkspaceTrash ->
            "trash-search"

        AdminRoute Route.AdminAudit ->
            "audit-search"

        AdminRoute Route.AdminUsers ->
            "users-search"

        ProjectBacklogRoute ->
            "backlog-table-search"

        SearchRoute ->
            "search-text"

        _ ->
            ""
