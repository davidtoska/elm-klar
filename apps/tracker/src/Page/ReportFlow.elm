module Page.ReportFlow exposing
    ( Model
    , Msg
    , init
    , update
    , view
    )

{-| The flow report (screen 31): how many issues lie in each state day by day, how long finished
issues took, and what has been in progress longest. Three answers from the server, each with its
own loading, failure and retry; the client only draws.
-}

import Api exposing (Failure)
import Api.Flow as Wire exposing (Aging, AgingIssue, Cycle, Flow)
import Context exposing (Context, Out(..))
import Copy
import Copy.Flow as T
import Copy.Releases as CopyReleases
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Url.Builder


type alias Model =
    { projects : Remote (List Api.Project)
    , project : Select.State String
    , period : DateRangePicker.State
    , flow : Remote Flow
    , cycle : Remote Cycle
    , aging : Remote Aging
    , table : Table.State String
    , generation : Int
    }


type Msg
    = ProjectsGot (Result Failure (List Api.Project))
    | ProjectMsg (Select.Msg String)
    | PeriodMsg DateRangePicker.Msg
    | FlowGot Int (Result Failure Flow)
    | CycleGot Int (Result Failure Cycle)
    | AgingGot Int (Result Failure Aging)
    | TableMsg Table.Msg
    | Reload


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        empty =
            DateRangePicker.init "flow-period"
    in
    ( { projects = Remote.Loading
      , project = Select.init "flow-project" |> Select.setValue ctx.currentProject
      , period =
            Date.fromIso ctx.today
                |> Maybe.map (\today -> DateRangePicker.setValue (Just ( Date.addMonths -3 today, today )) empty)
                |> Maybe.withDefault empty
      , flow = Remote.NotAsked
      , cycle = Remote.NotAsked
      , aging = Remote.NotAsked
      , table = Table.init "aging"
      , generation = 0
      }
    , Api.get "projects" Api.projectsDecoder ProjectsGot
    )


{-| The project and the period, once both are chosen, as the parameters of the three requests.
-}
question : Model -> Maybe (List Url.Builder.QueryParameter)
question model =
    Maybe.map2
        (\key ( from, to ) ->
            [ Url.Builder.string "project" key, Url.Builder.string "from" (Date.toIso from), Url.Builder.string "to" (Date.toIso to) ]
        )
        (Select.value model.project)
        (DateRangePicker.value model.period)


load : Model -> ( Model, Cmd Msg )
load model =
    case question model of
        Just params ->
            let
                generation =
                    model.generation + 1

                path name =
                    Url.Builder.relative [ "reports", name ] params
            in
            ( { model | generation = generation, flow = Remote.refresh model.flow, cycle = Remote.refresh model.cycle, aging = Remote.refresh model.aging }
            , Cmd.batch
                [ Api.get (path "flow") Wire.flowDecoder (FlowGot generation)
                , Api.get (path "cycle-time") Wire.cycleDecoder (CycleGot generation)
                , Api.get (path "aging") Wire.agingDecoder (AgingGot generation)
                ]
            )

        Nothing ->
            ( model, Cmd.none )


settle : Remote a -> Result Failure a -> Remote a
settle remote result =
    Remote.settle remote (Result.mapError Api.failureProblem result)


expired : Result Failure a -> List Out
expired result =
    case result of
        Err failure ->
            if failure.status == 401 then
                [ SessionEnded ]

            else
                []

        Ok _ ->
            []


update : Msg -> Model -> ( Model, Cmd Msg, List Out )
update msg model =
    let
        answer generation next result =
            if generation == model.generation then
                ( next, Cmd.none, expired result )

            else
                ( model, Cmd.none, [] )

        reloaded cmd next changed =
            if changed then
                let
                    ( loaded, request ) =
                        load next
                in
                ( loaded, Cmd.batch [ cmd, request ], [] )

            else
                ( next, cmd, [] )
    in
    case msg of
        ProjectsGot result ->
            let
                projects =
                    Result.withDefault [] result |> List.filter (not << .archived)

                known =
                    Select.value model.project |> Maybe.map (\key -> List.any (\p -> p.key == key) projects) |> Maybe.withDefault False

                chosen =
                    if known then
                        Select.value model.project

                    else
                        List.head projects |> Maybe.map .key

                ( loaded, cmd ) =
                    load { model | projects = settle model.projects result, project = Select.setValue chosen model.project }
            in
            ( loaded, cmd, expired result )

        ProjectMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.project
            in
            reloaded (Cmd.map ProjectMsg cmd) { model | project = select } (Select.value select /= Select.value model.project)

        PeriodMsg inner ->
            let
                ( period, cmd ) =
                    DateRangePicker.update inner model.period
            in
            reloaded (Cmd.map PeriodMsg cmd) { model | period = period } (DateRangePicker.value period /= DateRangePicker.value model.period)

        FlowGot generation result ->
            answer generation { model | flow = settle model.flow result } (Result.map (always ()) result)

        CycleGot generation result ->
            answer generation { model | cycle = settle model.cycle result } (Result.map (always ()) result)

        AgingGot generation result ->
            answer generation { model | aging = settle model.aging result } (Result.map (always ()) result)

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        Reload ->
            reloaded Cmd.none model True


view : Settings -> Model -> Html Msg
view settings model =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (T.title l), PageHeader.subtitle (T.hint l) ]
        , Layout.row [ Layout.gap 4, Layout.alignEnd, Layout.wrap ]
            [ Select.view ProjectMsg
                [ Select.label (Copy.project l)
                , Select.options (Remote.toMaybe model.projects |> Maybe.withDefault [] |> List.filter (not << .archived) |> List.map (\p -> Select.option p.key (p.key ++ " · " ++ p.name)))
                , Select.settings settings
                ]
                model.project
            , DateRangePicker.view PeriodMsg [ DateRangePicker.settings settings, DateRangePicker.maxRangeDays 730 ] model.period
            ]
        , stats settings model
        , flowCard settings model
        , Layout.grid [ Layout.columns 2, Layout.minColumn 360, Layout.gap 4 ] [ scatterCard settings model, weeksCard settings model ]
        , agingCard settings model
        ]


stats : Settings -> Model -> Html Msg
stats settings model =
    let
        l =
            Settings.locale settings

        now =
            Remote.map (.days >> List.reverse >> List.head) model.flow

        tile id label remote attributes =
            Stat.view [ Stat.id id, Stat.label label, Stat.onRetry Reload, Stat.remote remote attributes, Stat.settings settings ]

        cycle value c =
            if c.count == 0 then
                []

            else
                [ Stat.decimal 1 (value c), Stat.unit (T.days l) ]
    in
    Stat.row
        [ tile "flow-todo" (T.toDoNow l) now (Maybe.map (\d -> [ Stat.int d.todo ]) >> Maybe.withDefault [])
        , tile "flow-doing" (T.doingNow l) now (Maybe.map (\d -> [ Stat.int d.doing ]) >> Maybe.withDefault [])
        , tile "flow-median" (T.median l) model.cycle (\c -> cycle .median c ++ [ Stat.caption (T.lastDays l c.count) ])
        , tile "flow-high" (T.high l) model.cycle (\c -> cycle .p85 c ++ [ Stat.caption (T.lastDays l c.count) ])
        ]


{-| The cumulative flow: each line is the sum of the states below it.

KLAR GAP: `Chart.stacked` stacks bars only, so the lines are summed here and named after their sum.

-}
flowCard : Settings -> Model -> Html Msg
flowCard settings model =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.id "flow-chart-card", Card.title (T.flowChart l) ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Text.muted (T.flowChartHint l)
            , Chart.lineRemote
                [ Chart.id "flow-chart", Chart.ariaLabel (T.flowChart l), Chart.legend, Chart.area, Chart.pointsOnHover, Chart.height 280, Chart.onRetry Reload, Chart.settings settings ]
                (Remote.map
                    (\flow ->
                        Chart.byDate (List.filterMap (.date >> Date.fromIso) flow.days)
                            [ Chart.series (T.lineAll l) (List.map (\d -> toFloat (d.todo + d.doing + d.done)) flow.days)
                            , Chart.series (T.lineStarted l) (List.map (\d -> toFloat (d.doing + d.done)) flow.days)
                            , Chart.series (T.lineDone l) (List.map (.done >> toFloat) flow.days)
                            ]
                    )
                    model.flow
                )
            ]
        ]


scatterCard : Settings -> Model -> Html Msg
scatterCard settings model =
    let
        l =
            Settings.locale settings

        day =
            Date.fromIso >> Maybe.map Date.toEpochDay >> Maybe.withDefault 0 >> toFloat
    in
    Card.view [ Card.id "cycle-chart-card", Card.title (T.scatter l) ]
        [ case Remote.toMaybe model.cycle of
            Just cycle ->
                if cycle.truncated then
                    Alert.view [ Alert.tone Theme.Info, Alert.id "cycle-truncated", Alert.settings settings ] (T.truncated l (List.length cycle.points) cycle.count)

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , Chart.scatterRemote
            [ Chart.id "cycle-chart"
            , Chart.ariaLabel (T.scatter l)
            , Chart.xAxisLabel (T.finishedOn l)
            , Chart.yAxisLabel (T.daysTaken l)
            , Chart.xValueFormat (round >> Date.fromEpochDay >> Format.dateShort l)
            , Chart.includeZero
            , Chart.emptyText (T.noFinished l)
            , Chart.onRetry Reload
            , Chart.settings settings
            ]
            (Remote.map
                (\cycle ->
                    [ Chart.pointSeries (CopyReleases.issues l) (List.map (\p -> Chart.point (day p.closed) p.days |> Chart.pointLabel (p.key ++ " " ++ p.title)) cycle.points) ]
                )
                model.cycle
            )
        ]


weeksCard : Settings -> Model -> Html Msg
weeksCard settings model =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.id "weeks-chart-card", Card.title (T.weekly l) ]
        [ Chart.lineRemote
            [ Chart.id "weeks-chart"
            , Chart.ariaLabel (T.weekly l)
            , Chart.legend
            , Chart.includeZero
            , Chart.unit (T.days l)
            , Chart.emptyText (T.noFinished l)
            , Chart.onRetry Reload
            , Chart.settings settings
            ]
            (Remote.map
                (\cycle ->
                    Chart.byDate (List.filterMap (.start >> Date.fromIso) cycle.weeks)
                        [ Chart.series (T.median l) (List.map .median cycle.weeks)
                        , Chart.series (T.high l) (List.map .p85 cycle.weeks)
                        ]
                )
                model.cycle
            )
        ]


agingCard : Settings -> Model -> Html Msg
agingCard settings model =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.id "aging-card", Card.title (T.aging l) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ case Remote.toMaybe model.aging of
                Just aging ->
                    Text.muted (T.agingHint l { over = aging.over, total = aging.total, days = Format.decimal l 1 aging.p85 })

                Nothing ->
                    Html.text ""
            , Table.view TableMsg
                [ Table.columns (agingColumns settings l)
                , Table.remote (Remote.map .items model.aging)
                , Table.rowId Ids.string .key
                , Table.rowLabel .key
                , Table.ariaLabel (T.aging l)
                , Table.settings settings
                , Table.onRetry Reload
                , Table.emptyState [ EmptyState.title (T.noAging l), EmptyState.settings settings ]
                ]
                model.table
            ]
        ]


agingColumns : Settings -> Locale -> List (Table.Column AgingIssue Msg)
agingColumns settings l =
    [ Table.link (Table.columnId "key") (Copy.key l) { text = .key, target = \row -> Link.internal ("/issues/" ++ row.key) } [ Table.width 105 ]
    , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 170 ]
    , Table.text (Table.columnId "status") (Copy.status l) .statusName [ Table.width 110 ]
    , Table.text (Table.columnId "assignee") (Copy.assignee l) .assignee [ Table.width 135 ]
    , Table.float (Table.columnId "status-days") (T.inStatusFor l) 1 .statusDays [ Table.width 135 ]
    , Table.float (Table.columnId "days") (T.inProgressFor l) 1 .days [ Table.width 150 ]
    , Table.custom (Table.columnId "over")
        ""
        (\row ->
            if row.over then
                Badge.view [ Badge.tone Theme.Warning, Badge.settings settings ] (T.late l)

            else
                Html.text ""
        )
        [ Table.width 90, Table.unsortable ]
    ]
