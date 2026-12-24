module Shortcuts exposing (Actions, Target(..), all, searchBoxOf)

{-| The one list of the keys of the frame (COMMON 5.1): the palette, help, create, the search box of
the page, and the `g` sequences. The command palette and the help sheet show this same list, and
`Shortcut.conflicts` of it is empty (tests/ShortcutsTest.elm). The issue page keeps its own list
for its own keys; none of them starts with `g`.
-}

import Copy.Flow as Flow
import Copy.Frame as F
import Copy.Import as I
import Copy.Roadmap as R
import Copy.Triage as Triage
import Klar.Locale exposing (Locale)
import Klar.Shortcut as Shortcut exposing (Shortcut)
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


all : Locale -> Actions msg -> List (Shortcut msg)
all l a =
    [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (F.groupSearch l) (F.paletteLabel l) a.palette |> Shortcut.inInputs
    , Shortcut.shortcut (Shortcut.char '?') (F.groupHelp l) (F.helpLabel l) a.help
    , Shortcut.shortcut (Shortcut.char '/') (F.groupSearch l) (F.focusSearch l) a.search
    , Shortcut.shortcut (Shortcut.mod (Shortcut.char 'z')) (F.groupHistory l) (F.undoLabel l) a.undo
    , Shortcut.shortcut (Shortcut.char 'c') (F.groupCreate l) (F.newIssue l) a.create
    , go l a Dashboard 'd' (F.goDashboard l)
    , go l a Issues 'i' (F.goIssues l)
    , go l a Backlog 'l' (F.goBacklog l)
    , go l a Board 'b' (F.goBoard l)
    , go l a Sprints 's' (F.goSprints l)
    , go l a Roadmap 'r' (R.goRoadmap l)
    , go l a Projects 'p' (F.goProjects l)
    , go l a Activity 'a' (F.goActivity l)
    , go l a Audit 'u' (F.goAudit l)
    , go l a Flow 'f' (Flow.goFlow l)
    , go l a Triage 't' (Triage.goTriage l)
    , go l a Trash 'x' (Flow.goTrash l)
    , go l a Calendar 'k' (R.goCalendar l)
    , go l a Import 'm' (I.goImport l)
    ]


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
