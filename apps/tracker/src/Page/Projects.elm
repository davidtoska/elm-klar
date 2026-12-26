module Page.Projects exposing
    ( Model
    , Msg(..)
    , init
    , isDirty
    , isMissing
    , overlays
    , typed
    , update
    , view
    )

{-| The projects screens. This module is the list (cards, a search and a switch between active
and archived projects) and the router to the pages of one project: the overview
(`Page.Project`), its settings (`Page.ProjectSettings`) and the create form (`Page.ProjectNew`).
-}

import Api exposing (Failure)
import Context exposing (Context)
import Copy
import Copy.Project as CopyProject
import Copy.ProjectPages as T
import Html exposing (Html)
import Json.Encode as E
import Klar.Avatar as Avatar
import Klar.Button as Button
import Klar.CardList as CardList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.SearchInput as SearchInput
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Page.Project as Project
import Page.ProjectNew as ProjectNew
import Page.ProjectSettings as ProjectSettings
import Page.Projects.Event as Event exposing (Event)
import Page.Projects.Nav as Nav
import Page.Release as Release
import Page.Releases as Releases
import Page.Roadmap as Roadmap
import Page.Schedule as Schedule
import Page.WorkflowEdit as WorkflowEdit
import Route exposing (ProjectsTarget(..))


type View
    = Active
    | Archived


type alias ListModel =
    { projects : Remote (List Api.Project)
    , search : SearchInput.State
    , view : View
    }


type Model
    = Listing ListModel
    | Creating ProjectNew.Model
    | Overview Project.Model
    | Settings ProjectSettings.Model
    | Workflow WorkflowEdit.Model
    | Roadmap Roadmap.Model
    | Schedule Schedule.Model
    | Releases Releases.Model
    | Release Release.Model
    | ReleasePrint Release.Model


type Msg
    = GotList (Result Failure (List Api.Project))
    | SearchMsg SearchInput.Msg
    | Switch View
    | Reload
    | NewMsg ProjectNew.Msg
    | OverviewMsg Project.Msg
    | SettingsMsg ProjectSettings.Msg
    | WorkflowMsg WorkflowEdit.Msg
    | RoadmapMsg Roadmap.Msg
    | ScheduleMsg Schedule.Msg
    | ReleasesMsg Releases.Msg
    | ReleaseMsg Release.Msg


init : Context -> ProjectsTarget -> Maybe E.Value -> ( Model, Cmd Msg )
init ctx target draft =
    case target of
        ProjectsListing ->
            load { projects = Remote.NotAsked, search = SearchInput.init "projects-search", view = Active }

        ProjectsCreate ->
            wrap Creating NewMsg (ProjectNew.init ctx draft)

        ProjectsOverview key ->
            wrap Overview OverviewMsg (Project.init ctx key)

        ProjectsSettings key tab ->
            wrap Settings SettingsMsg (ProjectSettings.init ctx key tab draft)

        ProjectsWorkflow key ->
            wrap Workflow WorkflowMsg (WorkflowEdit.init ctx key draft)

        ProjectsRoadmap key ->
            wrap Roadmap RoadmapMsg (Roadmap.init ctx key)

        ProjectsSchedule key ->
            wrap Schedule ScheduleMsg (Schedule.init ctx key)

        ProjectsReleases key ->
            wrap Releases ReleasesMsg (Releases.init ctx key)

        ProjectsRelease id ->
            wrap Release ReleaseMsg (Release.init ctx id)

        ProjectsReleasePrint id ->
            wrap ReleasePrint ReleaseMsg (Release.init ctx id)


wrap : (a -> Model) -> (b -> Msg) -> ( a, Cmd b ) -> ( Model, Cmd Msg )
wrap toModel toMsg ( a, cmd ) =
    ( toModel a, Cmd.map toMsg cmd )


load : ListModel -> ( Model, Cmd Msg )
load model =
    ( Listing { model | projects = Remote.refresh model.projects }
    , Api.get "projects?archived=1" Api.projectsDecoder GotList
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    case ( msg, model ) of
        ( NewMsg inner, Creating page ) ->
            lift Creating NewMsg (ProjectNew.update ctx inner page)

        ( OverviewMsg inner, Overview page ) ->
            lift Overview OverviewMsg (Project.update ctx inner page)

        ( SettingsMsg inner, Settings page ) ->
            lift Settings SettingsMsg (ProjectSettings.update ctx inner page)

        ( WorkflowMsg inner, Workflow page ) ->
            lift Workflow WorkflowMsg (WorkflowEdit.update ctx inner page)

        ( RoadmapMsg inner, Roadmap page ) ->
            lift Roadmap RoadmapMsg (Roadmap.update ctx inner page)

        ( ScheduleMsg inner, Schedule page ) ->
            lift Schedule ScheduleMsg (Schedule.update ctx inner page)

        ( ReleasesMsg inner, Releases page ) ->
            lift Releases ReleasesMsg (Releases.update ctx inner page)

        ( ReleaseMsg inner, Release page ) ->
            lift Release ReleaseMsg (Release.update ctx inner page)

        ( ReleaseMsg inner, ReleasePrint page ) ->
            lift ReleasePrint ReleaseMsg (Release.update ctx inner page)

        ( _, Listing list ) ->
            updateList msg list

        _ ->
            ( model, Cmd.none, Nothing )


lift : (a -> Model) -> (b -> Msg) -> ( a, Cmd b, Maybe Event ) -> ( Model, Cmd Msg, Maybe Event )
lift toModel toMsg ( a, cmd, event ) =
    ( toModel a, Cmd.map toMsg cmd, event )


updateList : Msg -> ListModel -> ( Model, Cmd Msg, Maybe Event )
updateList msg model =
    case msg of
        Reload ->
            let
                ( next, cmd ) =
                    load model
            in
            ( next, cmd, Nothing )

        GotList result ->
            ( Listing { model | projects = Remote.settle model.projects (Result.mapError Api.failureProblem result) }
            , Cmd.none
            , case result of
                Err failure ->
                    if failure.status == 401 then
                        Just Event.Expired

                    else
                        Nothing

                Ok _ ->
                    Nothing
            )

        SearchMsg inner ->
            let
                ( search, cmd ) =
                    SearchInput.update inner model.search
            in
            ( Listing { model | search = search }, Cmd.map SearchMsg cmd, Nothing )

        Switch v ->
            ( Listing { model | view = v }, Cmd.none, Nothing )

        _ ->
            ( Listing model, Cmd.none, Nothing )


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    case model of
        Settings page ->
            List.map (Overlay.map SettingsMsg) (ProjectSettings.overlays ctx page)

        Workflow page ->
            List.map (Overlay.map WorkflowMsg) (WorkflowEdit.overlays ctx page)

        Schedule page ->
            List.map (Overlay.map ScheduleMsg) (Schedule.overlays ctx page)

        Releases page ->
            List.map (Overlay.map ReleasesMsg) (Releases.overlays ctx page)

        Release page ->
            List.map (Overlay.map ReleaseMsg) (Release.overlays ctx page)

        _ ->
            []


{-| The project or the release of the address does not exist, or the person may not know of it.
-}
isMissing : Model -> Bool
isMissing model =
    case model of
        Listing _ ->
            False

        Creating _ ->
            False

        Overview page ->
            Api.isMissing page.detail

        Settings page ->
            Api.isMissing page.detail

        Workflow page ->
            Api.isMissing page.detail

        Roadmap page ->
            Api.isMissing page.detail

        Schedule page ->
            Api.isMissing page.detail

        Releases page ->
            Api.isMissing page.detail

        Release page ->
            Api.isMissing page.detail

        ReleasePrint page ->
            Api.isMissing page.detail


{-| What is typed and not saved, on the pages that take it back after a sign-in.
-}
typed : Model -> Maybe E.Value
typed model =
    case model of
        Settings page ->
            ProjectSettings.typed page

        Workflow page ->
            WorkflowEdit.typed page

        Creating page ->
            ProjectNew.typed page

        _ ->
            Nothing


{-| Whether the page holds unsaved work (the workflow editor, the new project), for the leave guard.
-}
isDirty : Model -> Bool
isDirty model =
    case model of
        Workflow page ->
            WorkflowEdit.isDirty page

        Creating page ->
            ProjectNew.isDirty page

        _ ->
            False



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    case model of
        Listing list ->
            listView ctx list

        Creating page ->
            Html.map NewMsg (ProjectNew.view ctx page)

        Overview page ->
            Html.map OverviewMsg (Project.view ctx page)

        Settings page ->
            Html.map SettingsMsg (ProjectSettings.view ctx page)

        Workflow page ->
            Html.map WorkflowMsg (WorkflowEdit.view ctx page)

        Roadmap page ->
            Html.map RoadmapMsg (Roadmap.view ctx page)

        Schedule page ->
            Html.map ScheduleMsg (Schedule.view ctx page)

        Releases page ->
            Html.map ReleasesMsg (Releases.view ctx page)

        Release page ->
            Html.map ReleaseMsg (Release.view ctx page)

        ReleasePrint page ->
            Html.map ReleaseMsg (Release.printView ctx page)


matches : String -> Api.Project -> Bool
matches query p =
    let
        q =
            String.toLower (String.trim query)
    in
    q == "" || String.contains q (String.toLower (p.key ++ " " ++ p.name ++ " " ++ p.leadName))


listView : Context -> ListModel -> Html Msg
listView ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        shown =
            Remote.map
                (List.filter
                    (\p ->
                        matches (SearchInput.committed model.search) p
                            && (case model.view of
                                    Active ->
                                        not p.archived

                                    Archived ->
                                        p.archived
                               )
                    )
                )
                model.projects
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.projects l)
            , PageHeader.subtitle (CopyProject.projectsHint l)
            , PageHeader.actions
                (if ctx.can "project.create" then
                    [ Button.view [ Button.id "project-new", Button.primary, Button.href (Link.internal "/projects/new"), Button.settings settings ] (CopyProject.newProject l) ]

                 else
                    []
                )
            ]
        , Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
            [ SearchInput.view SearchMsg [ SearchInput.ariaLabel (T.searchProjects l), SearchInput.placeholder (T.searchProjects l), SearchInput.name "projects-search", SearchInput.settings settings ] model.search
            , SegmentedControl.view
                [ SegmentedControl.options [ SegmentedControl.option Active (CopyProject.active l), SegmentedControl.option Archived (CopyProject.archived l) ]
                , SegmentedControl.selected model.view
                , SegmentedControl.onChange Switch
                , SegmentedControl.label (Copy.status l)
                , SegmentedControl.labelHidden
                , SegmentedControl.id "projects-view"
                , SegmentedControl.settings settings
                ]
            ]
        , CardList.view [ CardList.id "projects-cards", CardList.href (\p -> Link.internal ("/projects/" ++ p.key)), CardList.onRetry Reload, CardList.settings settings ]
            { label = Copy.projects l
            , items = shown
            , ids = Ids.int
            , id = .id
            , title = \p -> p.key ++ " · " ++ p.name
            , fields =
                [ CardList.field (CopyProject.lead l) (\p -> Html.text (nonEmptyOr (CopyProject.noLead l) p.leadName))
                , CardList.field (T.health l) (\p -> Nav.healthBadge settings p.health)
                , CardList.field (T.openIssues l) (\p -> progress settings p)
                , CardList.field (T.people l) (\p -> Avatar.group [ Avatar.settings settings ] (List.map Avatar.entry p.people))
                ]
            }
        ]


progress : Settings -> Api.Project -> Html msg
progress settings p =
    Layout.stack [ Layout.gap 1 ]
        [ Html.text (String.fromInt p.openCount ++ " / " ++ String.fromInt p.issueCount)
        , Progress.view [ Progress.outOf (p.issueCount - p.openCount) p.issueCount, Progress.ariaLabel (T.doneShare (Settings.locale settings)), Progress.size Theme.Small, Progress.settings settings ]
        ]


nonEmptyOr : String -> String -> String
nonEmptyOr fallback value =
    if value == "" then
        fallback

    else
        value
