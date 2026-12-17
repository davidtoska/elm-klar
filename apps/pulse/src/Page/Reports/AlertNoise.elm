module Page.Reports.AlertNoise exposing (Model, Msg, init, update, view)

{-| Reports: alert noise (X10). Firings per day over a period and the rules by number of firings, with the
share that paged, the median time spent firing and how many recovered in under five minutes. Each rule is a
link to its page. The days and the rules come from one answer, so the table's firings add up to the bars.
-}

import Api
import Api.Reports as Reports exposing (AlertNoise)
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
import Route
import Ui.Report as Report


type alias Model =
    { period : Report.Period
    , data : Remote AlertNoise
    , table : Table.State Int
    }


type Msg
    = PeriodMsg Report.Msg
    | Got (Result Api.Failure AlertNoise)
    | Retry
    | TableMsg Table.Msg


path : String
path =
    "/reports/alerts"


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        period =
            Report.init "alerts-period" ctx.settings query
    in
    ( { period = period, data = Remote.Loading, table = Table.init "alerts-rules" }
    , load ctx period
    , Report.replace (Route.href Route.AlertNoise) period
    )


load : Context -> Report.Period -> Cmd Msg
load ctx period =
    Api.get (Settings.locale ctx.settings) (Report.withRange path period) Reports.alertNoiseDecoder Got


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
                , Report.replace (Route.href Route.AlertNoise) period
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
                    ( { model | data = data }
                    , Cmd.none
                    , if ended then
                        [ SessionEnded ]

                      else
                        []
                    )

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


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.alertsTitle l)
            , PageHeader.subtitle (Copy.alertsLead l)
            , PageHeader.actions
                [ Html.a [ Attr.href (Report.csvHref path model.period), Attr.attribute "download" "alert-noise.csv", Attr.id "report-csv" ] [ Text.text (Copy.exportCsv l) ] ]
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            (Html.map PeriodMsg (Report.view ctx.settings model.period)
                :: (if Remote.isNotAsked model.data then
                        []

                    else
                        RemoteView.view [ RemoteView.id "alerts-body", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                            model.data
                            (body ctx model)
                   )
            )
    , overlays = []
    }


body : Context -> Model -> AlertNoise -> List (Html Msg)
body ctx model r =
    let
        l =
            Settings.locale ctx.settings
    in
    if r.firings == 0 then
        [ EmptyState.view [ EmptyState.title (Copy.emptyTitle l), EmptyState.description (Copy.emptyBody l), EmptyState.settings ctx.settings ] ]

    else
        [ Layout.stack [ Layout.gap 3 ]
            [ tiles ctx r
            , daysChart ctx r
            , rulesTable ctx model r
            ]
        ]


seconds : Settings.Settings -> Maybe Int -> String
seconds settings value =
    case value of
        Just s ->
            Format.duration (Settings.locale settings) (s * 1000)

        Nothing ->
            Copy.dashNoValue


percent : Int -> Int -> String
percent part whole =
    if whole == 0 then
        Copy.dashNoValue

    else
        String.fromInt (round (100 * toFloat part / toFloat whole)) ++ " %"


tiles : Context -> AlertNoise -> Html Msg
tiles ctx r =
    let
        l =
            Settings.locale ctx.settings
    in
    Stat.row
        [ Report.tile ctx.settings "tile-firings" (Copy.tileFirings l) (Stat.int r.firings)
        , Report.tile ctx.settings "tile-rules" (Copy.tileRules l) (Stat.int r.rules)
        , Report.tile ctx.settings "tile-paged" (Copy.tilePaged l) (Stat.value (percent r.paged r.firings))
        , Report.tile ctx.settings "tile-median" (Copy.tileMedian l) (Stat.value (seconds ctx.settings r.medianSeconds))
        ]


daysChart : Context -> AlertNoise -> Html Msg
daysChart ctx r =
    let
        l =
            Settings.locale ctx.settings
    in
    Chart.bar
        [ Chart.id "alerts-days"
        , Chart.title (Copy.chartAlerts l)
        , Chart.ariaLabel (Copy.chartAlerts l)
        , Chart.dates (List.filterMap (.date >> Date.fromIso) r.days)
        , Chart.height 220
        , Chart.settings ctx.settings
        ]
        [ Chart.series (Copy.firingsPerDay l) (List.map (.firings >> toFloat) r.days) ]


rulesTable : Context -> Model -> AlertNoise -> Html Msg
rulesTable ctx model r =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    Table.view TableMsg
        [ Table.columns
            [ Table.custom (id "rule")
                (Copy.colRule l)
                (\row -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.AlertRule row.id))) row.name)
                [ Table.minWidth 220, Table.sortText .name ]
            , Table.int (id "firings") (Copy.colFirings l) .firings [ Table.width 130, Table.footerSum ]
            , Table.text (id "paged") (Copy.colPaged l) (\row -> percent row.paged row.firings) [ Table.width 120, Table.alignRight, Table.unsortable ]
            , Table.text (id "median") (Copy.colMedian l) (.medianSeconds >> seconds ctx.settings) [ Table.width 170, Table.alignRight, Table.unsortable ]
            , Table.int (id "quick") (Copy.colQuick l) .recoveredQuickly [ Table.width 200 ]
            ]
        , Table.remote (Remote.Loaded r.ruleRows)
        , Table.rowId Ids.int .id
        , Table.ariaLabel (Copy.tableAlerts l)
        , Table.settings ctx.settings
        ]
        model.table
