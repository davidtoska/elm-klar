module Route exposing
    ( MyTab(..)
    , ProjectsTarget(..)
    , Route(..)
    , SprintsTarget(..)
    , href
    , issuesWhere
    , myCode
    , parse
    , title
    )

{-| The addresses of the client, as paths (`/issues/WEB-12`), parsed with `Url.Parser`.
`parse (href route) == route` for every route (tests/RouteTest.elm). The targets of the
projects and sprints screens live here so that the router does not import its pages.
-}

import Copy
import Copy.Frame as CopyFrame
import Copy.Views as CopyViews
import CopyReports
import Json.Encode as E
import Klar.Locale exposing (Locale)
import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


type ProjectsTarget
    = ProjectsListing
    | ProjectsDetail Int
    | ProjectsCreate
    | ProjectsEdit Int


type SprintsTarget
    = SprintsListing
    | SprintsDetail Int
    | SprintsPlan Int
    | SprintsPrint Int
    | SprintsCreate
    | SprintsEdit Int


type MyTab
    = MyAssigned
    | MyReported
    | MyWatching


type Route
    = BacklogRoute
    | MyRoute MyTab
    | ViewsRoute
    | DashboardRoute
    | BoardRoute
    | AuditRoute
    | ActivityRoute
    | IssueRoute String
    | NewIssueRoute
    | EditIssueRoute String
    | ProjectsRoute ProjectsTarget
    | SprintsRoute SprintsTarget
    | SettingsRoute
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
        [ Parser.map BacklogRoute Parser.top
        , Parser.map BacklogRoute (Parser.s "issues")
        , Parser.map (MyRoute MyAssigned) (Parser.s "my")
        , Parser.map (MyRoute MyReported) (Parser.s "my" </> Parser.s "reported")
        , Parser.map (MyRoute MyWatching) (Parser.s "my" </> Parser.s "watching")
        , Parser.map ViewsRoute (Parser.s "views")
        , Parser.map DashboardRoute (Parser.s "dashboard")
        , Parser.map BoardRoute (Parser.s "board")
        , Parser.map AuditRoute (Parser.s "audit")
        , Parser.map ActivityRoute (Parser.s "activity")
        , Parser.map NewIssueRoute (Parser.s "issues" </> Parser.s "new")
        , Parser.map EditIssueRoute (Parser.s "issues" </> Parser.string </> Parser.s "edit")
        , Parser.map IssueRoute (Parser.s "issues" </> Parser.string)
        , Parser.map (ProjectsRoute ProjectsListing) (Parser.s "projects")
        , Parser.map (ProjectsRoute ProjectsCreate) (Parser.s "projects" </> Parser.s "new")
        , Parser.map (\id -> ProjectsRoute (ProjectsEdit id)) (Parser.s "projects" </> Parser.int </> Parser.s "edit")
        , Parser.map (\id -> ProjectsRoute (ProjectsDetail id)) (Parser.s "projects" </> Parser.int)
        , Parser.map (SprintsRoute SprintsListing) (Parser.s "sprints")
        , Parser.map (SprintsRoute SprintsCreate) (Parser.s "sprints" </> Parser.s "new")
        , Parser.map (\id -> SprintsRoute (SprintsEdit id)) (Parser.s "sprints" </> Parser.int </> Parser.s "edit")
        , Parser.map (\id -> SprintsRoute (SprintsPlan id)) (Parser.s "sprints" </> Parser.int </> Parser.s "plan")
        , Parser.map (\id -> SprintsRoute (SprintsPrint id)) (Parser.s "print" </> Parser.s "sprint" </> Parser.int)
        , Parser.map (\id -> SprintsRoute (SprintsDetail id)) (Parser.s "sprints" </> Parser.int)
        , Parser.map SettingsRoute (Parser.s "settings")
        , Parser.map SearchRoute (Parser.s "search")
        ]


parse : Url -> Route
parse url =
    Parser.parse parser url |> Maybe.withDefault NotFoundRoute


href : Route -> String
href route =
    case route of
        BacklogRoute ->
            "/issues"

        MyRoute MyAssigned ->
            "/my"

        MyRoute MyReported ->
            "/my/reported"

        MyRoute MyWatching ->
            "/my/watching"

        ViewsRoute ->
            "/views"

        DashboardRoute ->
            "/dashboard"

        BoardRoute ->
            "/board"

        AuditRoute ->
            "/audit"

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

        ProjectsRoute (ProjectsEdit id) ->
            "/projects/" ++ String.fromInt id ++ "/edit"

        ProjectsRoute (ProjectsDetail id) ->
            "/projects/" ++ String.fromInt id

        SprintsRoute SprintsListing ->
            "/sprints"

        SprintsRoute SprintsCreate ->
            "/sprints/new"

        SprintsRoute (SprintsEdit id) ->
            "/sprints/" ++ String.fromInt id ++ "/edit"

        SprintsRoute (SprintsPlan id) ->
            "/sprints/" ++ String.fromInt id ++ "/plan"

        SprintsRoute (SprintsPrint id) ->
            "/print/sprint/" ++ String.fromInt id

        SprintsRoute (SprintsDetail id) ->
            "/sprints/" ++ String.fromInt id

        SettingsRoute ->
            "/settings"

        SearchRoute ->
            "/search"

        NotFoundRoute ->
            "/not-found"


{-| The address of All issues with these conditions, each `field is value`, in the list's own
`rule` parameter (so the list shows them as chips and keeps them in the address).
-}
issuesWhere : List ( String, String ) -> String
issuesWhere conditions =
    let
        condition ( field, value ) =
            E.object
                [ ( "type", E.string "condition" )
                , ( "field", E.string field )
                , ( "operator", E.string "is" )
                , ( "values", E.list E.string [ value ] )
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

        ProjectsRoute _ ->
            Copy.projects l

        SprintsRoute _ ->
            Copy.sprints l

        DashboardRoute ->
            CopyReports.dashboardTitle l

        BoardRoute ->
            CopyReports.boardTitle l

        AuditRoute ->
            CopyReports.auditTitle l

        ActivityRoute ->
            CopyReports.activityTitle l

        SettingsRoute ->
            Copy.settings l

        SearchRoute ->
            CopyFrame.searchTitle l

        NotFoundRoute ->
            Copy.notFound l
