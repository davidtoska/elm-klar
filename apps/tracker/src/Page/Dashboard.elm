module Page.Dashboard exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , update
    , view
    )

{-| The dashboard: counts, charts by status, type and priority, created against closed per
week, workload, and the burn-down of an active sprint. All numbers come from the server.
-}

import Api exposing (Failure)
import Copy
import Copy.Project as Copy
import CopyReports as Text
import Html exposing (Html)
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Text as KText
import Klar.Theme as Theme
import Reports exposing (Burndown, Count, Dashboard)


type Event
    = Expired


type alias Model =
    { projects : Remote (List Api.Project)
    , projectFilter : Select.State Int
    , sprintSelect : Select.State Int
    , dashboard : Remote Dashboard
    , burndown : Remote Burndown
    , generation : Int
    , burnGeneration : Int
    }


type Msg
    = ProjectsReply (Result Failure (List Api.Project))
    | ProjectMsg (Select.Msg Int)
    | SprintMsg (Select.Msg Int)
    | DashboardReply Int (Result Failure Dashboard)
    | BurndownReply Int (Result Failure Burndown)
    | Reload
    | ReloadBurndown


init : ( Model, Cmd Msg )
init =
    load
        { projects = Remote.Loading
        , projectFilter = Select.init "dashboard-project"
        , sprintSelect = Select.init "dashboard-sprint"
        , dashboard = Remote.NotAsked
        , burndown = Remote.NotAsked
        , generation = 0
        , burnGeneration = 0
        }
        |> (\( model, cmd ) -> ( model, Cmd.batch [ cmd, Api.get "projects" Api.projectsDecoder ProjectsReply ] ))


load : Model -> ( Model, Cmd Msg )
load model =
    let
        generation =
            model.generation + 1

        query =
            case Select.value model.projectFilter of
                Just project ->
                    "?project=" ++ String.fromInt project

                Nothing ->
                    ""
    in
    ( { model | generation = generation, dashboard = Remote.refresh model.dashboard }
    , Api.get ("dashboard" ++ query) Reports.dashboardDecoder (DashboardReply generation)
    )


loadBurndown : Int -> Model -> ( Model, Cmd Msg )
loadBurndown sprint model =
    let
        generation =
            model.burnGeneration + 1
    in
    ( { model | burnGeneration = generation, sprintSelect = Select.setValue (Just sprint) model.sprintSelect, burndown = Remote.refresh model.burndown }
    , Api.get ("sprints/" ++ String.fromInt sprint ++ "/burndown") Reports.burndownDecoder (BurndownReply generation)
    )


settle : Remote a -> Result Failure a -> Remote a
settle remote result =
    Remote.settle remote (Result.mapError Api.failureProblem result)


expiredOf : Result Failure a -> Maybe Event
expiredOf result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just Expired

            else
                Nothing

        Ok _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update msg model =
    case msg of
        ProjectsReply result ->
            ( { model | projects = settle model.projects result }, Cmd.none, expiredOf result )

        ProjectMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.projectFilter

                moved =
                    { model | projectFilter = select }
            in
            if Select.value select /= Select.value model.projectFilter then
                let
                    ( loaded, request ) =
                        load moved
                in
                ( loaded, Cmd.batch [ Cmd.map ProjectMsg cmd, request ], Nothing )

            else
                ( moved, Cmd.map ProjectMsg cmd, Nothing )

        SprintMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.sprintSelect
            in
            case Select.value select of
                Just sprint ->
                    if Select.value select /= Select.value model.sprintSelect then
                        let
                            ( loaded, request ) =
                                loadBurndown sprint { model | sprintSelect = select }
                        in
                        ( loaded, Cmd.batch [ Cmd.map SprintMsg cmd, request ], Nothing )

                    else
                        ( { model | sprintSelect = select }, Cmd.map SprintMsg cmd, Nothing )

                Nothing ->
                    ( { model | sprintSelect = select }, Cmd.map SprintMsg cmd, Nothing )

        Reload ->
            let
                ( loaded, cmd ) =
                    load model
            in
            ( loaded, cmd, Nothing )

        ReloadBurndown ->
            case Select.value model.sprintSelect of
                Just sprint ->
                    let
                        ( loaded, cmd ) =
                            loadBurndown sprint model
                    in
                    ( loaded, cmd, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        DashboardReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                let
                    next =
                        { model | dashboard = settle model.dashboard result }
                in
                case result of
                    Ok dashboard ->
                        let
                            -- Keep the chosen sprint when it is still active, else take the first active one.
                            current =
                                Select.value model.sprintSelect

                            chosen =
                                if List.any (\sprint -> Just sprint.id == current) dashboard.activeSprints then
                                    current

                                else
                                    List.head dashboard.activeSprints |> Maybe.map .id
                        in
                        case chosen of
                            Just sprint ->
                                let
                                    ( loaded, cmd ) =
                                        loadBurndown sprint next
                                in
                                ( loaded, cmd, Nothing )

                            Nothing ->
                                ( { next | sprintSelect = Select.setValue Nothing model.sprintSelect, burndown = Remote.NotAsked }, Cmd.none, Nothing )

                    Err _ ->
                        ( next, Cmd.none, expiredOf result )

        BurndownReply generation result ->
            if generation /= model.burnGeneration then
                ( model, Cmd.none, Nothing )

            else
                ( { model | burndown = settle model.burndown result }, Cmd.none, expiredOf result )


countSeries : String -> List Count -> Chart.Series
countSeries name counts =
    Chart.series name (List.map (.count >> toFloat) counts)


view : Settings -> Model -> Html Msg
view settings model =
    let
        l =
            Settings.locale settings

        data =
            model.dashboard

        typeName count =
            Copy.issueType l count.key

        priorityName count =
            Copy.priorityName l count.key

        stat label value =
            Stat.view [ Stat.label label, Stat.int value, Stat.settings settings ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Text.dashboardTitle l)
            , PageHeader.subtitle
                (case Remote.toMaybe data of
                    Just d ->
                        Text.dashboardHint l ++ " " ++ Text.dashboardAsOf l d.asOf

                    Nothing ->
                        Text.dashboardHint l
                )
            ]
        , Select.view ProjectMsg
            [ Select.label (Copy.project l)
            , Select.options (Remote.toMaybe model.projects |> Maybe.withDefault [] |> List.filter (not << .archived) |> List.map (\p -> Select.option p.id (p.key ++ " · " ++ p.name)))
            , Select.clearable
            , Select.placeholder (Copy.projectAll l)
            , Select.settings settings
            ]
            model.projectFilter
        , case Remote.toMaybe data of
            Just d ->
                Stat.row
                    [ stat (Text.totalIssuesLabel l) d.totals.issues
                    , stat (Text.openLabel l) d.totals.open
                    , stat (Text.unassignedLabel l) d.totals.unassigned
                    , stat (Text.overdueLabel l) d.totals.overdue
                    , stat (Text.openPointsLabel l) d.totals.openPoints
                    ]

            Nothing ->
                Html.text ""
        , Layout.grid [ Layout.columns 2, Layout.gap 4 ]
            [ card (Text.byStatusTitle l)
                (Chart.barRemote
                    [ Chart.title (Text.byStatusTitle l), Chart.horizontal, Chart.valueLabels, Chart.hideLegend, Chart.onRetry Reload, Chart.settings settings ]
                    (Remote.map (\d -> Chart.byCategory (List.map .name d.byStatus) [ countSeries (Copy.issues l) d.byStatus ]) data)
                )
            , card (Text.byTypeTitle l)
                (Chart.donutRemote
                    [ Chart.title (Text.byTypeTitle l), Chart.centerCaption (Text.totalIssuesLabel l), Chart.onRetry Reload, Chart.settings settings ]
                    (Remote.map (\d -> List.map (\c -> Chart.segment (typeName c) (toFloat c.count)) d.byType) data)
                )
            , card (Text.byPriorityTitle l)
                (Chart.barRemote
                    [ Chart.title (Text.byPriorityTitle l), Chart.valueLabels, Chart.hideLegend, Chart.onRetry Reload, Chart.settings settings ]
                    (Remote.map (\d -> Chart.byCategory (List.map priorityName d.byPriority) [ countSeries (Copy.issues l) d.byPriority ]) data)
                )
            , card (Text.workloadTitle l)
                (Chart.barRemote
                    [ Chart.title (Text.workloadTitle l), Chart.horizontal, Chart.valueLabels, Chart.hideLegend, Chart.onRetry Reload, Chart.settings settings ]
                    (Remote.map
                        (\d ->
                            Chart.byCategory (List.map .name d.workload)
                                [ Chart.series (Text.openLabel l) (List.map (.open >> toFloat) d.workload) ]
                        )
                        data
                    )
                )
            ]
        , card (Text.weeklyTitle l)
            (Chart.lineRemote
                [ Chart.title (Text.weeklyTitle l), Chart.legend, Chart.includeZero, Chart.onRetry Reload, Chart.settings settings ]
                (Remote.map
                    (\d ->
                        Chart.byCategory (List.map .start d.weekly)
                            [ Chart.series (Text.createdLabel l) (List.map (.created >> toFloat) d.weekly)
                            , Chart.series (Text.closedLabel l) (List.map (.closed >> toFloat) d.weekly) |> Chart.withSlot 3
                            ]
                    )
                    data
                )
            )
        , burndownCard settings model
        ]


card : String -> Html msg -> Html msg
card title body =
    Card.view [ Card.title title ] [ body ]


burndownCard : Settings -> Model -> Html Msg
burndownCard settings model =
    let
        l =
            Settings.locale settings

        sprints =
            Remote.toMaybe model.dashboard |> Maybe.map .activeSprints |> Maybe.withDefault []
    in
    Card.view [ Card.title (Text.burndownTitle l) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ if List.length sprints > 1 then
                Select.view SprintMsg
                    [ Select.label (Copy.sprint l)
                    , Select.options (List.map (\s -> Select.option s.id (s.projectKey ++ " · " ++ s.name)) sprints)
                    , Select.settings settings
                    ]
                    model.sprintSelect

              else
                case List.head sprints of
                    Just s ->
                        KText.caption (s.projectKey ++ " · " ++ s.name ++ " · " ++ s.startDate ++ " – " ++ s.endDate)

                    Nothing ->
                        Html.text ""
            , if Remote.isLoaded model.dashboard && List.isEmpty sprints then
                EmptyState.view [ EmptyState.title (Text.noActiveSprint l), EmptyState.settings settings ]

              else
                Chart.lineRemote
                    [ Chart.title (Text.burndownTitle l), Chart.legend, Chart.includeZero, Chart.onRetry ReloadBurndown, Chart.settings settings ]
                    (Remote.map
                        (\b ->
                            Chart.byCategory (List.map .date b.days)
                                [ Chart.seriesMaybe (Text.remainingLabel l) (List.map (.remaining >> Maybe.map toFloat) b.days)
                                , Chart.series (Text.idealLabel l) (List.map (.ideal >> toFloat) b.days) |> Chart.dashed |> Chart.withTone Theme.Neutral
                                ]
                        )
                        model.burndown
                    )
            ]
        ]
