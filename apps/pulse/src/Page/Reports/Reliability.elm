module Page.Reports.Reliability exposing (Model, Msg, init, update, view)

{-| Reports: reliability (X10). The incidents of a period: tiles, incidents per week by severity as stacked
bars, the two times as lines, and the services table. All four come from one answer, so the table's
incident total is the sum of the bars.
-}

import Api
import Api.Reports as Reports exposing (Reliability)
import Context exposing (Context, Out(..))
import Copy.Reports as Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui.Report as Report


type alias Model =
    { period : Report.Period
    , data : Remote Reliability
    , table : Table.State String
    }


type Msg
    = PeriodMsg Report.Msg
    | Got (Result Api.Failure Reliability)
    | Retry
    | TableMsg Table.Msg


path : String
path =
    "/reports/reliability"


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        period =
            Report.init "reliability-period" ctx.settings query
    in
    ( { period = period, data = Remote.Loading, table = Table.init "reliability-services" }
    , load ctx period
    , Report.replace (Route.href Route.Reliability) period
    )


load : Context -> Report.Period -> Cmd Msg
load ctx period =
    Api.get (Settings.locale ctx.settings) (Report.withRange path period) Reports.reliabilityDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        PeriodMsg inner ->
            let
                ( period, cmd, changed ) =
                    Report.update ctx.settings inner model.period
            in
            if changed then
                ( { model | period = period, data = Remote.refresh model.data }
                , Cmd.batch [ Cmd.map PeriodMsg cmd, load ctx period ]
                , Report.replace (Route.href Route.Reliability) period
                )

            else
                ( { model | period = period }, Cmd.map PeriodMsg cmd, [] )

        Got (Err failure) ->
            case ( failure.status, Report.problemOf failure ) of
                ( 422, Just problem ) ->
                    ( { model | period = Report.withProblem (Just problem) model.period, data = Remote.NotAsked }, Cmd.none, [] )

                _ ->
                    let
                        ( data, ended ) =
                            Api.settle model.data (Err failure)
                    in
                    ( { model | data = data }, Cmd.none, endOut ended )

        Got (Ok answer) ->
            ( { model | data = Remote.settle model.data (Ok answer) }, Cmd.none, [] )

        Retry ->
            ( { model | data = Remote.refresh model.data }, load ctx model.period, [] )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )


endOut : Bool -> List Out
endOut ended =
    if ended then
        [ SessionEnded ]

    else
        []


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.reliabilityTitle l)
            , PageHeader.subtitle (Copy.reliabilityLead l)
            , PageHeader.actions
                [ Html.a [ Attr.href (Report.csvHref path model.period), Attr.attribute "download" "reliability.csv", Attr.id "report-csv" ] [ Text.text (Copy.exportCsv l) ] ]
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            (Html.map PeriodMsg (Report.view ctx.settings model.period)
                :: (if Remote.isNotAsked model.data then
                        []

                    else
                        RemoteView.view [ RemoteView.id "reliability-body", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                            model.data
                            (body ctx model)
                   )
            )
    , overlays = []
    }


body : Context -> Model -> Reliability -> List (Html Msg)
body ctx model r =
    let
        l =
            Settings.locale ctx.settings
    in
    if r.incidents == 0 then
        [ EmptyState.view [ EmptyState.title (Copy.emptyTitle l), EmptyState.description (Copy.emptyBody l), EmptyState.settings ctx.settings ] ]

    else
        [ Layout.stack [ Layout.gap 3, Layout.id "reliability-report" ]
            [ tiles ctx r
            , weeksChart ctx r
            , timesChart ctx r
            , servicesTable ctx model r
            ]
        ]


seconds : Settings.Settings -> Maybe Int -> String
seconds settings value =
    case value of
        Just s ->
            Format.duration (Settings.locale settings) (s * 1000)

        Nothing ->
            Copy.dashNoValue


tiles : Context -> Reliability -> Html Msg
tiles ctx r =
    let
        l =
            Settings.locale ctx.settings
    in
    Stat.row
        [ Report.tile ctx.settings "tile-incidents" (Copy.tileIncidents l) (Stat.int r.incidents)
        , Report.tile ctx.settings "tile-mtta" (Copy.tileMtta l) (Stat.value (seconds ctx.settings r.mttaSeconds))
        , Report.tile ctx.settings "tile-mttr" (Copy.tileMttr l) (Stat.value (seconds ctx.settings r.mttrSeconds))
        , Report.tile ctx.settings "tile-impact" (Copy.tileImpact l) (Stat.int r.impactMinutes)
        ]


weekDates : Reliability -> List Date.Date
weekDates r =
    List.filterMap (.start >> Date.fromIso) r.weeks


weeksChart : Context -> Reliability -> Html Msg
weeksChart ctx r =
    let
        l =
            Settings.locale ctx.settings

        sev name get tone =
            Chart.series (Copy.severityName l name) (List.map (get >> toFloat) r.weeks) |> Chart.withTone tone
    in
    Chart.bar
        [ Chart.id "reliability-weeks"
        , Chart.title (Copy.chartWeeks l)
        , Chart.ariaLabel (Copy.chartWeeks l)
        , Chart.dates (weekDates r)
        , Chart.stacked
        , Chart.legend
        , Chart.height 240
        , Chart.settings ctx.settings
        ]
        [ sev "sev1" .sev1 Theme.Danger
        , sev "sev2" .sev2 Theme.Warning
        , sev "sev3" .sev3 Theme.Info
        , sev "sev4" .sev4 Theme.Neutral
        ]


timesChart : Context -> Reliability -> Html Msg
timesChart ctx r =
    let
        l =
            Settings.locale ctx.settings

        minutes get =
            List.map (get >> Maybe.map (\s -> toFloat s / 60)) r.weeks
    in
    Chart.line
        [ Chart.id "reliability-times"
        , Chart.title (Copy.chartTimes l)
        , Chart.ariaLabel (Copy.chartTimes l)
        , Chart.dates (weekDates r)
        , Chart.legend
        , Chart.height 220
        , Chart.valueFormat (Format.decimal l 1)
        , Chart.settings ctx.settings
        ]
        [ Chart.seriesMaybe (Copy.chartMtta l) (minutes .mttaSeconds)
        , Chart.seriesMaybe (Copy.chartMttr l) (minutes .mttrSeconds)
        ]


servicesTable : Context -> Model -> Reliability -> Html Msg
servicesTable ctx model r =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    Table.view TableMsg
        [ Table.columns
            [ Table.custom (id "service")
                (Copy.colService l)
                (\row -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Service row.key))) row.name)
                [ Table.minWidth 200, Table.sortText .name ]
            , Table.int (id "incidents") (Copy.colIncidents l) .incidents [ Table.width 130, Table.footerSum ]
            , Table.int (id "impact") (Copy.colImpact l) .impactMinutes [ Table.width 190, Table.footerSum ]
            , Table.text (id "mttr") (Copy.colMttr l) (.mttrSeconds >> seconds ctx.settings) [ Table.width 190, Table.alignRight, Table.unsortable ]
            ]
        , Table.remote (Remote.Loaded r.services)
        , Table.rowId Ids.string .key
        , Table.ariaLabel (Copy.tableServices l)
        , Table.settings ctx.settings
        ]
        model.table
