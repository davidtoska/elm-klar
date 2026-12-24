module Page.Projects.Nav exposing
    ( healthBadge
    , manages
    , rights
    , view
    )

{-| The head of a project's pages: its title, the health and archived badges and the tabs
(overview, general, members, labels, workflow), each tab an address of its own: `Tabs.links`,
so a tab is a real link and the route alone says which one is current.
-}

import Api exposing (ProjectDetail)
import Context exposing (Context)
import Copy.ProjectPages as T
import Copy.Releases as CopyReleases
import Copy.Roadmap as R
import Copy.Workflow as W
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings exposing (Settings)
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Route exposing (ProjectTab(..), ProjectsTarget(..))


type Tab
    = Overview
    | General
    | Members
    | Labels
    | WorkflowTab
    | Roadmap
    | Releases


tabOf : ProjectsTarget -> Tab
tabOf target =
    case target of
        ProjectsSettings _ TabGeneral ->
            General

        ProjectsSettings _ TabMembers ->
            Members

        ProjectsSettings _ TabLabels ->
            Labels

        ProjectsWorkflow _ ->
            WorkflowTab

        ProjectsRoadmap _ ->
            Roadmap

        ProjectsSchedule _ ->
            Roadmap

        ProjectsReleases _ ->
            Releases

        _ ->
            Overview


hrefOf : String -> Tab -> Link.Target
hrefOf key tab =
    Link.internal
        ("/projects/"
            ++ key
            ++ (case tab of
                    Overview ->
                        ""

                    General ->
                        "/settings"

                    Members ->
                        "/settings/members"

                    Labels ->
                        "/settings/labels"

                    WorkflowTab ->
                        "/workflow"

                    Roadmap ->
                        "/roadmap"

                    Releases ->
                        "/releases"
               )
        )


view : Settings -> { canManage : Bool, canWorkflow : Bool } -> String -> Maybe ProjectDetail -> ProjectsTarget -> Html msg -> Html msg
view settings { canManage, canWorkflow } key detail current body =
    let
        l =
            Settings.locale settings

        title =
            case detail of
                Just d ->
                    d.project.key ++ " · " ++ d.project.name

                Nothing ->
                    key

        badges =
            case detail of
                Just d ->
                    [ healthBadge settings d.project.health ]
                        ++ (if d.project.archived then
                                [ Badge.status Theme.Neutral (T.archived l) ]

                            else
                                []
                           )

                Nothing ->
                    []

        tabs =
            [ Tabs.tab Overview (T.overview l), Tabs.tab Roadmap (R.roadmap l), Tabs.tab Releases (CopyReleases.releases l) ]
                ++ (if canManage then
                        [ Tabs.tab General (T.general l), Tabs.tab Members (T.members l), Tabs.tab Labels (T.labels l) ]

                    else
                        []
                   )
                ++ (if canWorkflow then
                        [ Tabs.tab WorkflowTab (W.workflow l) ]

                    else
                        []
                   )
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = "/projects", label = T.projects l }
            , PageHeader.badges badges
            , PageHeader.tabs (Tabs.links [ Tabs.ariaLabel (T.projectTabs l), Tabs.tabs tabs, Tabs.settings settings ] { current = tabOf current, href = hrefOf key })
            ]
        , case detail of
            Just d ->
                if d.project.archived then
                    Alert.view [ Alert.tone Theme.Warning, Alert.id "project-archived", Alert.settings settings ] (T.archivedBanner l)

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , body
        ]


{-| A permission held for this project: an admin everywhere, a lead in the projects they lead.
-}
manages : Context -> String -> ProjectDetail -> Bool
manages ctx permission d =
    ctx.can permission && (ctx.can "project.create" || List.member d.project.id ctx.leadOf)


{-| Which tabs the person gets: settings and workflow need the project's own permissions.
-}
rights : Context -> Maybe ProjectDetail -> { canManage : Bool, canWorkflow : Bool }
rights ctx detail =
    case detail of
        Just d ->
            { canManage = manages ctx "project.manage" d, canWorkflow = manages ctx "workflow.manage" d }

        Nothing ->
            { canManage = False, canWorkflow = False }


healthBadge : Settings -> String -> Html msg
healthBadge settings health =
    let
        l =
            Settings.locale settings
    in
    case health of
        "offTrack" ->
            Badge.status Theme.Danger (T.offTrack l)

        "atRisk" ->
            Badge.status Theme.Warning (T.atRisk l)

        _ ->
            Badge.status Theme.Success (T.onTrack l)
