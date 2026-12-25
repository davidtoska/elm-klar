module Page.AttendanceReport exposing (Model, Msg, init, update, view)

{-| Screen 18, the attendance report: a period (the last 8 weeks by default), the rate by week as
a line, by year level as bars, a heat map of weekday by period and a table with the same numbers.
All of it is built from one answer of `GET /api/reports/attendance`, so there is one request
and the picture and the table cannot disagree.
-}

import Api
import Api.AbsenceLog as Log exposing (Figures, Report)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Page.TimetableLesson exposing (text)
import Route
import RouteTitle
import Scoring
import Ui exposing (Effect(..))


type alias Model =
    { range : DateRangePicker.State
    , from : String
    , to : String
    , report : Remote Report
    , table : Table.State Int
    }


type Msg
    = RangeMsg DateRangePicker.Msg
    | Got (Result Api.Failure Report)
    | TableMsg Table.Msg
    | Retry


type alias Row =
    { id : Int
    , kind : String
    , label : String
    , figures : Figures
    }


init : Context -> ( Model, Cmd Msg )
init context =
    let
        ( from, to ) =
            case Settings.today context.settings of
                Just today ->
                    ( Date.addDays -55 today, today )

                Nothing ->
                    ( Date.fromEpochDay 0, Date.fromEpochDay 55 )

        model =
            { range = DateRangePicker.init "report-range" |> DateRangePicker.setValue (Just ( from, to ))
            , from = Date.toIso from
            , to = Date.toIso to
            , report = Remote.Loading
            , table = Table.init "report-table"
            }
    in
    ( model, load context model )


load : Context -> Model -> Cmd Msg
load context model =
    Ui.get context.settings ("/api/reports/attendance?from=" ++ model.from ++ "&to=" ++ model.to) Log.reportDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range
            in
            case DateRangePicker.value range of
                Just ( a, b ) ->
                    if Date.toIso a /= model.from || Date.toIso b /= model.to then
                        let
                            next =
                                { model | range = range, from = Date.toIso a, to = Date.toIso b, report = Remote.refresh model.report }
                        in
                        ( next, Cmd.batch [ Cmd.map RangeMsg cmd, load context next ], NoEffect )

                    else
                        ( { model | range = range }, Cmd.map RangeMsg cmd, NoEffect )

                Nothing ->
                    ( { model | range = range }, Cmd.map RangeMsg cmd, NoEffect )

        Got result ->
            let
                ( report, effect ) =
                    Ui.settle model.report result
            in
            ( { model | report = report }, Cmd.none, effect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        Retry ->
            ( { model | report = Remote.refresh model.report }, load context model, NoEffect )


percent : Int -> Float
percent bp =
    toFloat bp / 100


rows : Settings.Settings -> Report -> List Row
rows settings report =
    let
        locale =
            Settings.locale settings
    in
    List.indexedMap (\i ( week, f ) -> { id = i, kind = text locale "Uke" "Week", label = Ui.date settings week, figures = f }) report.weeks
        ++ List.indexedMap
            (\i ( year, f ) -> { id = 1000 + i, kind = text locale "Trinn" "Year level", label = String.fromInt year, figures = f })
            report.years


columns : Locale.Locale -> List (Table.Column Row Msg)
columns locale =
    let
        tx nb en =
            text locale nb en
    in
    [ Table.text (Table.columnId "kind") (tx "Type" "Kind") .kind [ Table.width 120 ]
    , Table.text (Table.columnId "label") (tx "Periode" "Period") .label [ Table.width 140 ]
    , Table.int (Table.columnId "marks") (tx "Registreringer" "Marks") (.figures >> .marks) [ Table.alignRight, Table.width 140 ]
    , Table.int (Table.columnId "absent") (tx "Udokumentert" "Absent") (.figures >> .absent) [ Table.alignRight, Table.width 110 ]
    , Table.int (Table.columnId "late") (tx "For sent" "Late") (.figures >> .late) [ Table.alignRight, Table.width 110 ]
    , Table.int (Table.columnId "excused") (tx "Dokumentert" "Excused") (.figures >> .excused) [ Table.alignRight, Table.width 110 ]
    , Table.text (Table.columnId "rate") (tx "Oppmøte" "Attendance") (.figures >> .rateBp >> Just >> Scoring.percentText locale) [ Table.alignRight, Table.width 120 ]
    ]


heatGrid : Locale.Locale -> Report -> Chart.Grid
heatGrid locale report =
    let
        cell day period =
            report.heat
                |> List.filter (\( d, p, _ ) -> d == day && p == period)
                |> List.head
                |> Maybe.map (\( _, _, f ) -> percent f.rateBp)
    in
    Chart.grid
        { rows = List.map (Locale.weekdayShort locale) [ 1, 2, 3, 4, 5 ]
        , columns = List.map String.fromInt report.periods
        , cells = List.map (\day -> List.map (cell day) report.periods) [ 1, 2, 3, 4, 5 ]
        }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        tile label id toStat =
            Stat.view [ Stat.label label, Stat.id id, Stat.onRetry Retry, Stat.remote model.report toStat, Stat.settings settings ]

        weekChart =
            Remote.map
                (\r ->
                    Chart.byDate (List.filterMap (Tuple.first >> Date.fromIso) r.weeks)
                        [ Chart.series (tx "Oppmøte per uke" "Attendance by week") (List.map (Tuple.second >> .rateBp >> percent) r.weeks) ]
                )
                model.report

        yearChart =
            Remote.map
                (\r ->
                    Chart.byCategory (List.map (Tuple.first >> String.fromInt) r.years)
                        [ Chart.series (tx "Oppmøte per trinn" "Attendance by year level") (List.map (Tuple.second >> .rateBp >> percent) r.years) ]
                )
                model.report

        heat =
            Remote.map (heatGrid locale) model.report

        common title =
            [ Chart.title title, Chart.settings settings, Chart.onRetry Retry, Chart.unit "%", Chart.emptyText (tx "Ingen data i perioden." "No data in this period.") ]

        csv =
            Html.a
                [ Attributes.href ("/api/reports/attendance.csv?from=" ++ model.from ++ "&to=" ++ model.to)
                , Attributes.download ""
                , Attributes.id "report-export"
                ]
                [ Html.text (tx "Last ned CSV" "Download CSV") ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale Route.AttendanceReport
            , subtitle = tx "Oppmøte per uke, trinn og time. Til stede og for sent regnes som oppmøte." "Attendance by week, year level and period. Present and late count as attending."
            , back = Nothing
            , actions = [ csv ]
            , badges = []
            }
        , DateRangePicker.view RangeMsg
            [ DateRangePicker.label (tx "Periode" "Period")
            , DateRangePicker.settings settings
            , DateRangePicker.maxRangeDays 366
            ]
            model.range
        , Layout.grid [ Layout.minColumn 200, Layout.gap 4 ]
            [ tile (tx "Oppmøte" "Attendance") "report-rate" (\r -> [ Stat.decimal 1 (percent r.total.rateBp), Stat.unit "%" ])
            , tile (tx "Registreringer" "Marks") "report-marks" (\r -> [ Stat.int r.total.marks ])
            , tile (tx "Udokumentert" "Absent") "report-absent" (\r -> [ Stat.int r.total.absent ])
            , tile (tx "Dokumentert fravær" "Excused") "report-excused" (\r -> [ Stat.int r.total.excused ])
            ]
        , Chart.lineRemote (Chart.id "report-weeks" :: Chart.yMax 100 :: common (tx "Oppmøte per uke" "Attendance by week")) weekChart
        , Layout.grid [ Layout.minColumn 320, Layout.gap 4 ]
            [ Chart.barRemote (Chart.id "report-years" :: Chart.yMax 100 :: Chart.valueLabels :: common (tx "Oppmøte per trinn" "Attendance by year level")) yearChart
            , Chart.heatmapRemote (Chart.id "report-heat" :: common (tx "Oppmøte per ukedag og time" "Attendance by weekday and period")) heat
            ]
        , Table.view TableMsg
            [ Table.ariaLabel (tx "Tallene bak diagrammene" "The numbers behind the charts")
            , Table.settings settings
            , Table.columns (columns locale)
            , Table.rowId Ids.int .id
            , Table.remote (Remote.map (rows settings) model.report)
            , Table.onRetry Retry
            ]
            model.table
        ]
