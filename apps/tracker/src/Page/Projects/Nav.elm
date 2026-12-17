module Page.Projects.Nav exposing
    ( Msg
    , State
    , healthBadge
    , init
    , update
    , view
    )

{-| The head of a project's pages: its title, the health and archived badges and the tabs
(overview, general, members, labels), each tab an address of its own. A tab change goes
out as a `ProjectsTarget`; the page that owns the address redraws.
-}

import Api exposing (ProjectDetail)
import Copy.ProjectPages as T
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Layout as Layout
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


type alias State =
    Tabs.State Tab


type alias Msg =
    Tabs.Msg Tab


tabOf : ProjectsTarget -> Tab
tabOf target =
    case target of
        ProjectsSettings _ TabGeneral ->
            General

        ProjectsSettings _ TabMembers ->
            Members

        ProjectsSettings _ TabLabels ->
            Labels

        _ ->
            Overview


init : ProjectsTarget -> State
init target =
    Tabs.init "project-tabs" (tabOf target)


{-| A tab change: the new state and the address to go to, when the tab is another one.
-}
update : String -> Msg -> State -> ( State, Cmd Msg, Maybe ProjectsTarget )
update key msg state =
    let
        ( next, cmd ) =
            Tabs.update msg state

        target =
            if Tabs.active next == Tabs.active state then
                Nothing

            else
                Just
                    (case Tabs.active next of
                        Overview ->
                            ProjectsOverview key

                        General ->
                            ProjectsSettings key TabGeneral

                        Members ->
                            ProjectsSettings key TabMembers

                        Labels ->
                            ProjectsSettings key TabLabels
                    )
    in
    ( next, cmd, target )


view : Settings -> Bool -> String -> Maybe ProjectDetail -> (Msg -> msg) -> State -> Html msg -> Html msg
view settings canManage key detail toMsg state body =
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
            [ Tabs.tab Overview (T.overview l) ]
                ++ (if canManage then
                        [ Tabs.tab General (T.general l), Tabs.tab Members (T.members l), Tabs.tab Labels (T.labels l) ]

                    else
                        []
                   )
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = "/projects", label = T.projects l }
            , PageHeader.badges badges
            , PageHeader.tabs (Tabs.view toMsg [ Tabs.ariaLabel (T.projectTabs l), Tabs.tabs tabs, Tabs.settings settings ] state)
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
