module Page.Usage exposing (Model, Msg, enter, init, meterView, seatsMeter, update, view)

{-| Usage (screen 33, S18): the meters of one organisation against its plan, the daily use as lines
with a dashed quota (months as bars), a heat map of the last seven days' requests and the calls
per key. The period is chosen with a segmented control; the CSV follows it.
-}

import Api
import Api.Usage as Usage exposing (ByKey, Heatmap, Meter, SeriesAnswer, Summary)
import Context exposing (Context, Out(..))
import Copy.Billing as Texts
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui
import Url.Builder


type alias Model =
    { tenantId : Int
    , period : String
    , summary : Remote Summary
    , series : Remote SeriesAnswer
    , heat : Remote Heatmap
    , byKey : Remote (List ByKey)
    , table : Table.State Int
    }


type Msg
    = GotSummary String (Result Api.Failure Summary)
    | GotSeries String (Result Api.Failure SeriesAnswer)
    | GotHeat (Result Api.Failure Heatmap)
    | GotByKey (Result Api.Failure (List ByKey))
    | ChangePeriod String
    | TableMsg Table.Msg
    | Retry


init : Model
init =
    { tenantId = 0
    , period = "thisMonth"
    , summary = Remote.NotAsked
    , series = Remote.NotAsked
    , heat = Remote.NotAsked
    , byKey = Remote.NotAsked
    , table = Table.init "usage-by-key"
    }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId model =
    let
        base =
            if model.tenantId == tenantId then
                model

            else
                { init | tenantId = tenantId }

        next =
            { base | summary = Remote.refresh base.summary, series = Remote.refresh base.series, heat = Remote.refresh base.heat, byKey = Remote.refresh base.byKey }
    in
    ( next, fetchAll context next, [] )


path : Model -> String -> List Url.Builder.QueryParameter -> String
path model tail query =
    Url.Builder.absolute [ "api", "tenants", String.fromInt model.tenantId, "usage", tail ] query


fetchAll : Context -> Model -> Cmd Msg
fetchAll context model =
    let
        locale =
            Settings.locale context.settings

        period =
            [ Url.Builder.string "period" model.period ]
    in
    Cmd.batch
        [ Api.request { locale = locale, method = "GET", path = path model "summary" period, key = "", body = Nothing, decoder = Usage.summaryDecoder, toMsg = GotSummary model.period }
        , Api.request { locale = locale, method = "GET", path = path model "series" period, key = "", body = Nothing, decoder = Usage.seriesDecoder, toMsg = GotSeries model.period }
        , Api.request { locale = locale, method = "GET", path = path model "heatmap" [], key = "", body = Nothing, decoder = Usage.heatmapDecoder, toMsg = GotHeat }
        , Api.request { locale = locale, method = "GET", path = path model "by-key" [], key = "", body = Nothing, decoder = Usage.byKeyDecoder, toMsg = GotByKey }
        ]


ended : Api.Failure -> List Out
ended failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        GotSummary period (Ok summary) ->
            if period /= model.period then
                ( model, Cmd.none, [] )

            else
                ( { model | summary = Remote.Loaded summary }, Cmd.none, [] )

        GotSummary _ (Err failure) ->
            ( { model | summary = Remote.settle model.summary (Err (Api.toProblem failure)) }, Cmd.none, ended failure )

        GotSeries period (Ok series) ->
            if period /= model.period then
                ( model, Cmd.none, [] )

            else
                ( { model | series = Remote.Loaded series }, Cmd.none, [] )

        GotSeries _ (Err failure) ->
            ( { model | series = Remote.settle model.series (Err (Api.toProblem failure)) }, Cmd.none, ended failure )

        GotHeat (Ok heat) ->
            ( { model | heat = Remote.Loaded heat }, Cmd.none, [] )

        GotHeat (Err failure) ->
            ( { model | heat = Remote.settle model.heat (Err (Api.toProblem failure)) }, Cmd.none, ended failure )

        GotByKey (Ok rows) ->
            ( { model | byKey = Remote.Loaded rows }, Cmd.none, [] )

        GotByKey (Err failure) ->
            ( { model | byKey = Remote.settle model.byKey (Err (Api.toProblem failure)) }, Cmd.none, ended failure )

        ChangePeriod period ->
            let
                next =
                    { model | period = period, summary = Remote.refresh model.summary, series = Remote.refresh model.series }
            in
            ( next, fetchAll context next, [] )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        Retry ->
            let
                next =
                    { model | summary = Remote.refresh model.summary, series = Remote.refresh model.series, heat = Remote.refresh model.heat, byKey = Remote.refresh model.byKey }
            in
            ( next, fetchAll context next, [] )



-- VIEW


number : Int -> String
number n =
    let
        group digits =
            if String.length digits <= 3 then
                digits

            else
                group (String.dropRight 3 digits) ++ "\u{00A0}" ++ String.right 3 digits
    in
    group (String.fromInt n)


unitOf : String -> String
unitOf metric =
    if metric == "storage_gb" then
        " GB"

    else
        ""


meterView : Context -> Meter -> Html msg
meterView context meter =
    let
        locale =
            Settings.locale context.settings

        title =
            Texts.meterTitle locale meter.metric
    in
    Card.view [ Card.title title ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Chart.meter
                [ Chart.title title
                , Chart.id ("usage-meter-" ++ meter.metric)
                , Chart.range 0 120
                , Chart.unit "%"
                , Chart.settings context.settings
                , Chart.thresholds
                    [ { upTo = 80, label = "OK", tone = Theme.Success }
                    , { upTo = 100, label = "80 %", tone = Theme.Warning }
                    , { upTo = 120, label = "100 %", tone = Theme.Danger }
                    ]
                ]
                (min 120 meter.percent)
            , Html.p [ Attr.id ("usage-text-" ++ meter.metric) ]
                [ Html.text
                    (String.fromFloat meter.percent
                        ++ " %. "
                        ++ Texts.projection locale (number meter.used ++ unitOf meter.metric) (number meter.projected ++ unitOf meter.metric) (number meter.included ++ unitOf meter.metric)
                    )
                ]
            ]
        ]


seatsMeter : Context -> Summary -> Html msg
seatsMeter context summary =
    let
        locale =
            Settings.locale context.settings

        percent =
            if summary.seatsIncluded <= 0 then
                0

            else
                toFloat (summary.seatsUsed * 1000 // summary.seatsIncluded) / 10
    in
    Card.view [ Card.title (Texts.seatsTitle locale) ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Chart.meter
                [ Chart.title (Texts.seatsTitle locale)
                , Chart.id "usage-meter-seats"
                , Chart.range 0 120
                , Chart.unit "%"
                , Chart.settings context.settings
                , Chart.thresholds
                    [ { upTo = 80, label = "OK", tone = Theme.Success }
                    , { upTo = 100, label = "80 %", tone = Theme.Warning }
                    , { upTo = 120, label = "100 %", tone = Theme.Danger }
                    ]
                ]
                (min 120 percent)
            , Html.p [ Attr.id "usage-text-seats" ] [ Html.text (String.fromInt summary.seatsUsed ++ " / " ++ String.fromInt summary.seatsIncluded) ]
            ]
        ]


seriesChart : Context -> SeriesAnswer -> Usage.Series -> Html Msg
seriesChart context answer series =
    let
        locale =
            Settings.locale context.settings

        name =
            Texts.metricName locale series.metric

        values =
            List.map toFloat series.values

        quota =
            List.map (\_ -> toFloat series.included) series.values

        common =
            [ Chart.id ("usage-chart-" ++ series.metric), Chart.settings context.settings, Chart.showTable, Chart.includeZero ]
    in
    if answer.granularity == "month" then
        Chart.bar
            (Chart.title (Texts.perMonthBars locale name)
                :: Chart.categories answer.labels
                :: Chart.referenceLine (toFloat series.included) (Texts.included locale)
                :: common
            )
            [ Chart.series name values ]

    else
        let
            dates =
                List.filterMap Date.fromIso answer.labels
        in
        Chart.line
            (Chart.title name
                :: Chart.dates dates
                :: Chart.legend
                :: common
            )
            [ Chart.series name values
            , Chart.series (Texts.included locale) quota |> Chart.dashed
            ]


heatCard : Context -> Heatmap -> Html Msg
heatCard context heat =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.heatTitle locale) ]
        [ Chart.heatmap
            [ Chart.title (Texts.heatTitle locale), Chart.id "usage-heatmap", Chart.settings context.settings ]
            (Chart.grid
                { rows = Texts.weekdays locale
                , columns = List.map (\h -> String.padLeft 2 '0' (String.fromInt h)) (List.range 0 23)
                , cells = List.map (List.map (\n -> Just (toFloat n))) heat.cells
                }
            )
        ]


keyCard : Context -> Model -> List ByKey -> Html Msg
keyCard context model rows =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.byKeyTitle locale) ]
        [ if List.isEmpty rows then
            Text.paragraph (Texts.byKeyEmpty locale)

          else
            Table.view TableMsg
                [ Table.ariaLabel (Texts.byKeyTitle locale)
                , Table.settings context.settings
                , Table.unpaged
                , Table.columns
                    [ Table.text (Table.columnId "key") (Texts.colKey locale) (\r -> r.name ++ " (" ++ r.prefix ++ ")") [ Table.minWidth 220 ]
                    , Table.int (Table.columnId "calls") (Texts.colCalls locale) .calls [ Table.width 120 ]
                    , Table.int (Table.columnId "errors") (Texts.colErrors locale) .errors [ Table.width 120 ]
                    , Table.dateTime (Table.columnId "last") (Texts.colLast locale) .lastAt [ Table.width 170 ]
                    ]
                , Table.remote (Remote.Loaded rows)
                , Table.rowId Ids.int .keyId
                ]
                model.table
        ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        periods =
            [ "thisMonth", "lastMonth", "last30", "last12" ]

        csv =
            Url.Builder.absolute [ "api", "tenants", String.fromInt model.tenantId, "usage", "export.csv" ] [ Url.Builder.string "period" model.period ]
    in
    { header =
        Ui.pageHeader
            { title = Texts.usageTitle locale
            , subtitle = Texts.usageIntro locale
            , actions =
                if Context.canInTenant context "usage.export" || Context.can context "usage.export" then
                    [ Button.view
                        [ Button.secondary
                        , Button.id "usage-export"
                        , Button.icon Icon.download
                        , Button.href (Link.serverFile { url = csv, fileName = "usage.csv" })
                        , Button.settings context.settings
                        ]
                        (Texts.exportCsv locale)
                    ]

                else
                    []
            }
    , body =
        Layout.stack [ Layout.gap 4 ]
            ([ SegmentedControl.view
                [ SegmentedControl.options (List.map (\p -> SegmentedControl.option p (Texts.periodLabel locale p)) periods)
                , SegmentedControl.selected model.period
                , SegmentedControl.onChange ChangePeriod
                , SegmentedControl.label (Texts.period locale)
                , SegmentedControl.id "usage-period"
                , SegmentedControl.settings context.settings
                ]
             ]
                ++ RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                    model.summary
                    (\summary ->
                        (if summary.hardCapReached then
                            [ Alert.view
                                [ Alert.tone Theme.Danger
                                , Alert.title (Texts.hardCapTitle locale)
                                , Alert.id "usage-hard-cap"
                                , Alert.settings context.settings
                                , Alert.actions
                                    [ Button.view [ Button.secondary, Button.id "usage-change-plan", Button.href (Link.internal (Route.href Route.Plans)), Button.settings context.settings ] (Texts.changePlan locale) ]
                                ]
                                (Texts.hardCapText locale)
                            ]

                         else
                            []
                        )
                            ++ [ Layout.grid [ Layout.gap 3, Layout.minColumn 280 ]
                                    (List.map (meterView context) summary.meters ++ [ seatsMeter context summary ])
                               ]
                    )
                ++ RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                    model.series
                    (\answer -> List.map (\s -> Card.view [] [ seriesChart context answer s ]) answer.series)
                ++ RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ] model.heat (\heat -> [ heatCard context heat ])
                ++ RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ] model.byKey (\rows -> [ keyCard context model rows ])
            )
    }
