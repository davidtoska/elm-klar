module Page.ReportVelocity exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , update
    , view
    )

{-| The velocity report (screen 19): committed against completed points of a project's closed
sprints in a period, a line of the rolling three-sprint velocity, and the same numbers in a
table. The chart, the table and the CSV all come from one answer, so they agree.
-}

import Api exposing (Failure)
import Api.Home as Api exposing (Velocity, VelocityRow)
import Context exposing (Context)
import Copy
import Copy.Home as T
import CopyReports as Text
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Ui


type Event
    = Expired


type alias Model =
    { projects : Remote (List Api.Project)
    , project : Select.State String
    , period : DateRangePicker.State
    , report : Remote Velocity
    , table : Table.State Int
    , generation : Int
    }


type Msg
    = ProjectsGot (Result Failure (List Api.Project))
    | ProjectMsg (Select.Msg String)
    | PeriodMsg DateRangePicker.Msg
    | ReportGot Int (Result Failure Velocity)
    | TableMsg Table.Msg
    | Reload


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        period =
            case Date.fromIso ctx.today of
                Just today ->
                    DateRangePicker.setValue (Just ( Date.addYears -1 today, today )) (DateRangePicker.init "velocity-period")

                Nothing ->
                    DateRangePicker.init "velocity-period"
    in
    ( { projects = Remote.Loading
      , project = Select.init "velocity-project" |> Select.setValue ctx.currentProject
      , period = period
      , report = Remote.NotAsked
      , table = Table.init "velocity-table"
      , generation = 0
      }
    , Api.get "projects" Api.projectsDecoder ProjectsGot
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


{-| The project and the period the page asks about, once both are chosen.
-}
question : Model -> Maybe ( String, String, String )
question model =
    case ( Select.value model.project, DateRangePicker.value model.period ) of
        ( Just key, Just ( from, to ) ) ->
            Just ( key, Date.toIso from, Date.toIso to )

        _ ->
            Nothing


load : Model -> ( Model, Cmd Msg )
load model =
    case question model of
        Just ( key, from, to ) ->
            let
                generation =
                    model.generation + 1
            in
            ( { model | generation = generation, report = Remote.refresh model.report }
            , Api.get (Api.velocityPath False key from to) Api.velocityDecoder (ReportGot generation)
            )

        Nothing ->
            ( model, Cmd.none )


update : Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update msg model =
    case msg of
        ProjectsGot result ->
            let
                projects =
                    Result.withDefault [] result |> List.filter (not << .archived)

                chosen =
                    case Select.value model.project of
                        Just key ->
                            if List.any (\p -> p.key == key) projects then
                                Just key

                            else
                                List.head projects |> Maybe.map .key

                        Nothing ->
                            List.head projects |> Maybe.map .key

                ( loaded, cmd ) =
                    load { model | projects = settle model.projects result, project = Select.setValue chosen model.project }
            in
            ( loaded, cmd, expiredOf result )

        ProjectMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.project

                moved =
                    { model | project = select }
            in
            if Select.value select /= Select.value model.project then
                let
                    ( loaded, request ) =
                        load moved
                in
                ( loaded, Cmd.batch [ Cmd.map ProjectMsg cmd, request ], Nothing )

            else
                ( moved, Cmd.map ProjectMsg cmd, Nothing )

        PeriodMsg inner ->
            let
                ( period, cmd ) =
                    DateRangePicker.update inner model.period

                moved =
                    { model | period = period }
            in
            if DateRangePicker.value period /= DateRangePicker.value model.period then
                let
                    ( loaded, request ) =
                        load moved
                in
                ( loaded, Cmd.batch [ Cmd.map PeriodMsg cmd, request ], Nothing )

            else
                ( moved, Cmd.map PeriodMsg cmd, Nothing )

        ReportGot generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                ( { model | report = settle model.report result }, Cmd.none, expiredOf result )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, Nothing )

        Reload ->
            let
                ( loaded, cmd ) =
                    load model
            in
            ( loaded, cmd, Nothing )


view : Settings -> Model -> Html Msg
view settings model =
    let
        l =
            Settings.locale settings

        problem =
            DateRangePicker.problem [ DateRangePicker.settings settings ] model.period
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Text.velocityTitle l), PageHeader.subtitle (T.velocityHint l) ]
        , Layout.row [ Layout.gap 4, Layout.alignEnd, Layout.wrap ]
            [ Select.view ProjectMsg
                [ Select.label (Copy.project l)
                , Select.options (Remote.toMaybe model.projects |> Maybe.withDefault [] |> List.filter (not << .archived) |> List.map (\p -> Select.option p.key (p.key ++ " · " ++ p.name)))
                , Select.settings settings
                ]
                model.project
            , DateRangePicker.view PeriodMsg
                [ DateRangePicker.settings settings, DateRangePicker.maxRangeDays 731 ]
                model.period
            , case ( question model, problem ) of
                ( Just ( key, from, to ), Nothing ) ->
                    Button.view
                        [ Button.id "velocity-csv"
                        , Button.secondary
                        , Button.href (Link.serverFile { url = Api.basePath ++ Api.velocityPath True key from to, fileName = "tracker-velocity-" ++ key ++ ".csv" })
                        , Button.settings settings
                        ]
                        (T.exportCsv l)

                _ ->
                    Html.text ""
            ]
        , stats settings model
        , Layout.grid [ Layout.columns 2, Layout.minColumn 360, Layout.gap 4 ]
            [ Card.view [ Card.id "velocity-chart-card", Card.title (T.velocityChartTitle l) ]
                [ Chart.barRemote
                    [ Chart.id "velocity-chart", Chart.title (T.velocityChartTitle l), Chart.legend, Chart.includeZero, Chart.onRetry Reload, Chart.settings settings ]
                    (Remote.map
                        (\r ->
                            Chart.byCategory (List.map .name r.items)
                                [ Chart.series (T.committedLabel l) (List.map (.committed >> toFloat) r.items)
                                , Chart.series (T.completedLabel l) (List.map (.completed >> toFloat) r.items) |> Chart.withSlot 3
                                ]
                        )
                        model.report
                    )
                ]
            , Card.view [ Card.id "velocity-rolling-card", Card.title (T.rollingLabel l) ]
                [ Chart.lineRemote
                    [ Chart.id "velocity-rolling", Chart.title (T.rollingLabel l), Chart.hideLegend, Chart.includeZero, Chart.onRetry Reload, Chart.settings settings ]
                    (Remote.map
                        (\r ->
                            Chart.byCategory (List.map .name r.items)
                                [ Chart.series (T.rollingLabel l) (List.map (.rolling >> toFloat) r.items) ]
                        )
                        model.report
                    )
                ]
            ]
        , Table.view TableMsg
            [ Table.columns (columns settings)
            , Table.remote (Remote.map .items model.report)
            , Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.ariaLabel (T.velocityTableLabel l)
            , Table.settings settings
            , Table.onRetry Reload
            , Table.emptyState [ EmptyState.title (T.velocityEmpty l), EmptyState.settings settings ]
            ]
            model.table
        ]


stats : Settings -> Model -> Html Msg
stats settings model =
    let
        l =
            Settings.locale settings
    in
    Stat.row
        [ Stat.view
            [ Stat.id "velocity-average"
            , Stat.label (T.velocityAverage l)
            , Stat.onRetry Reload
            , Stat.remote model.report (\r -> [ Stat.int r.average ])
            , Stat.settings settings
            ]
        , Stat.view
            [ Stat.id "velocity-sprints"
            , Stat.label (Copy.sprints l)
            , Stat.onRetry Reload
            , Stat.remote model.report (\r -> [ Stat.int (List.length r.items) ])
            , Stat.settings settings
            ]
        ]


columns : Settings -> List (Table.Column VelocityRow Msg)
columns settings =
    let
        l =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "name") (Copy.sprint l) .name [ Table.minWidth 180 ]
    , Table.text (Table.columnId "end") (Copy.endDate l) (.endDate >> Ui.dayText settings) [ Table.width 130 ]
    , Table.int (Table.columnId "committed") (T.committedLabel l) .committed [ Table.width 120, Table.alignRight, Table.footerSum ]
    , Table.int (Table.columnId "completed") (T.completedLabel l) .completed [ Table.width 120, Table.alignRight, Table.footerSum ]
    , Table.int (Table.columnId "rolling") (T.rollingLabel l) .rolling [ Table.width 200, Table.alignRight ]
    ]
