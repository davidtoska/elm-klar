module Page.ReportWorkforce exposing (Model, Msg, init, update, view)

{-| Headcount and turnover (screen 27): headcount, hires and leavers by month, rolling
12-month turnover, voluntary against involuntary leavers, leavers by reason, and the table of
the same numbers with a CSV export. The definitions are printed under the charts.
-}

import Api exposing (Failure)
import Api.Reports as Reports exposing (Reason, WorkforceMonth, WorkforceReport)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Ui


type alias Model =
    { range : DateRangePicker.State
    , by : String
    , report : Remote WorkforceReport
    , months : Table.State String
    , groups : Table.State String
    }


type Msg
    = Got (Result Failure WorkforceReport)
    | RangeMsg DateRangePicker.Msg
    | ByChanged String
    | MonthsMsg Table.Msg
    | GroupsMsg Table.Msg
    | Retry


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        model =
            { range = DateRangePicker.init "workforce-range"
            , by = "department"
            , report = Remote.Loading
            , months = Table.init "workforce-months"
            , groups = Table.init "workforce-groups"
            }
    in
    ( model, fetch ctx model )


fetch : Context -> Model -> Cmd Msg
fetch ctx model =
    Api.get (Ui.lang ctx) (Reports.workforcePath (rangeOf model.range) model.by) Reports.workforceDecoder Got


rangeOf : DateRangePicker.State -> Maybe ( String, String )
rangeOf range =
    DateRangePicker.value range |> Maybe.map (\( from, to ) -> ( Date.toIso from, Date.toIso to ))


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        Got result ->
            ( { model | report = Ui.settle model.report result }, Cmd.none, Ui.expired result )

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range

                next =
                    { model | range = range }
            in
            if DateRangePicker.value range /= DateRangePicker.value model.range then
                ( { next | report = Remote.refresh model.report }, Cmd.batch [ Cmd.map RangeMsg cmd, fetch ctx next ], False )

            else
                ( next, Cmd.map RangeMsg cmd, False )

        ByChanged by ->
            let
                next =
                    { model | by = by, report = Remote.refresh model.report }
            in
            ( next, fetch ctx next, False )

        MonthsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.months
            in
            ( { model | months = table }, Cmd.map MonthsMsg cmd, False )

        GroupsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.groups
            in
            ( { model | groups = table }, Cmd.map GroupsMsg cmd, False )

        Retry ->
            ( { model | report = Remote.refresh model.report }, fetch ctx model, False )


reasonLabel : Context -> String -> String
reasonLabel ctx reason =
    case reason of
        "resignation" ->
            Ui.pick ctx "Oppsigelse fra ansatt" "Resignation"

        "dismissal" ->
            Ui.pick ctx "Oppsigelse fra arbeidsgiver" "Dismissal"

        "retirement" ->
            Ui.pick ctx "Pensjon" "Retirement"

        "contractEnd" ->
            Ui.pick ctx "Kontrakt utløpt" "Contract end"

        _ ->
            Ui.pick ctx "Annet" "Other"


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t "Ansatte og turnover" "Headcount and turnover")
            , PageHeader.subtitle (t "Standard er de siste 24 månedene." "The default is the last 24 months.")
            ]
        , Layout.row [ Layout.gap 4, Layout.alignEnd, Layout.wrap ]
            [ DateRangePicker.view RangeMsg
                [ DateRangePicker.label (t "Periode" "Period")
                , DateRangePicker.clearable
                , DateRangePicker.maxRangeDays 1800
                , DateRangePicker.settings ctx.settings
                ]
                model.range
            , SegmentedControl.view
                [ SegmentedControl.label (t "Fordel på" "Split by")
                , SegmentedControl.id "workforce-by"
                , SegmentedControl.options
                    [ SegmentedControl.option "department" (t "Avdeling" "Department")
                    , SegmentedControl.option "location" (t "Sted" "Location")
                    ]
                , SegmentedControl.selected model.by
                , SegmentedControl.onChange ByChanged
                , SegmentedControl.settings ctx.settings
                ]
            ]
        , Layout.stack [ Layout.gap 6 ] (Ui.block ctx Retry "workforce-body" model.report (body ctx model))
        ]


body : Context -> Model -> WorkforceReport -> List (Html Msg)
body ctx model report =
    let
        t =
            Ui.pick ctx

        last =
            List.reverse report.months |> List.head

        share =
            if report.totalLeavers == 0 then
                "0 %"

            else
                String.fromInt (round (toFloat report.firstYearLeavers / toFloat report.totalLeavers * 100)) ++ " %"
    in
    [ Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
        [ Stat.view
            [ Stat.id "report-headcount"
            , Stat.label (t "Ansatte ved periodens slutt" "Headcount at the end")
            , Stat.int (Maybe.map .headcount last |> Maybe.withDefault 0)
            , Stat.settings ctx.settings
            ]
        , Stat.view
            [ Stat.id "report-turnover"
            , Stat.label (t "Turnover siste 12 måneder" "Turnover, last 12 months")
            , Stat.decimal 1 (Maybe.map .turnover last |> Maybe.withDefault 0)
            , Stat.unit "%"
            , Stat.settings ctx.settings
            ]
        , Stat.view
            [ Stat.id "report-first-year"
            , Stat.label (t "Sluttet innen 12 måneder etter ansettelse" "Left within 12 months of hire")
            , Stat.int report.firstYearLeavers
            , Stat.caption (t "av " "of " ++ Format.int (Ui.lang ctx) report.totalLeavers ++ t " som sluttet (" " who left (" ++ share ++ ")")
            , Stat.settings ctx.settings
            ]
        ]
    , Layout.grid [ Layout.minColumn 460, Layout.gap 4 ]
        [ Card.view [ Card.id "report-card-flow", Card.title (t "Ansatte, nyansatte og avganger" "Headcount, hires and leavers") ]
            [ flowChart ctx report.months ]
        , Card.view [ Card.id "report-card-turnover", Card.title (t "Turnover, løpende 12 måneder" "Rolling 12-month turnover") ]
            [ turnoverChart ctx report.months ]
        , Card.view [ Card.id "report-card-voluntary", Card.title (t "Avganger: frivillige og ufrivillige" "Leavers: voluntary and involuntary") ]
            [ voluntaryChart ctx report.months ]
        , Card.view [ Card.id "report-card-reasons", Card.title (t "Avganger etter årsak" "Leavers by reason") ]
            [ reasonChart ctx report.reasons ]
        ]
    , Card.view [ Card.id "report-card-months", Card.title (t "Tallene per måned" "The numbers by month") ]
        [ monthsTable ctx model report.months ]
    , Card.view [ Card.id "report-card-groups", Card.title (t "Etter " "By " ++ groupName ctx report.by) ]
        [ groupsTable ctx model report ]
    , Card.view [ Card.id "report-definitions", Card.title (t "Definisjoner" "Definitions") ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Text.muted (t "Ansatte en dag: tilsatt senest den dagen og uten sluttdato før den." "Headcount of a day: hired on or before it and with no last day before it.")
            , Text.muted (t "Turnover: avganger de siste 12 månedene / gjennomsnittlig antall ansatte ved månedsslutt i de samme 12 månedene." "Turnover: leavers in the last 12 months / average headcount at month end over the same 12 months.")
            , Text.muted (t "Frivillig: oppsigelse fra ansatt og pensjon. Ufrivillig: oppsigelse fra arbeidsgiver, kontrakt utløpt og annet." "Voluntary: resignation and retirement. Involuntary: dismissal, contract end and other.")
            ]
        ]
    ]


groupName : Context -> String -> String
groupName ctx by =
    if by == "location" then
        Ui.pick ctx "sted" "location"

    else
        Ui.pick ctx "avdeling" "department"



-- Charts


flowChart : Context -> List WorkforceMonth -> Html Msg
flowChart ctx months =
    let
        t =
            Ui.pick ctx
    in
    Chart.combo
        [ Chart.categories (List.map (.month >> Ui.monthShort ctx) months)
        , Chart.id "chart-workforce-flow"
        , Chart.showTable
        , Chart.includeZero
        , Chart.ariaLabel (t "Ansatte, nyansatte og avganger per måned" "Headcount, hires and leavers by month")
        , Chart.emptyText (t "Ingen data" "No data")
        , Chart.settings ctx.settings
        ]
        [ Chart.series (t "Nyansatte" "Hires") (List.map (.hires >> toFloat) months) |> Chart.asBars
        , Chart.series (t "Avganger" "Leavers") (List.map (.leavers >> toFloat) months) |> Chart.asBars
        , Chart.series (t "Ansatte" "Headcount") (List.map (.headcount >> toFloat) months) |> Chart.asLine |> Chart.secondaryAxis
        ]


turnoverChart : Context -> List WorkforceMonth -> Html Msg
turnoverChart ctx months =
    let
        t =
            Ui.pick ctx
    in
    Chart.line
        [ Chart.categories (List.map (.month >> Ui.monthShort ctx) months)
        , Chart.id "chart-workforce-turnover"
        , Chart.showTable
        , Chart.unit "%"
        , Chart.hideLegend
        , Chart.includeZero
        , Chart.ariaLabel (t "Turnover, løpende 12 måneder, i prosent" "Rolling 12-month turnover in percent")
        , Chart.emptyText (t "Ingen data" "No data")
        , Chart.settings ctx.settings
        ]
        [ Chart.series "Turnover" (List.map .turnover months) ]


voluntaryChart : Context -> List WorkforceMonth -> Html Msg
voluntaryChart ctx months =
    let
        t =
            Ui.pick ctx
    in
    Chart.bar
        [ Chart.categories (List.map (.month >> Ui.monthShort ctx) months)
        , Chart.stacked
        , Chart.id "chart-workforce-voluntary"
        , Chart.showTable
        , Chart.includeZero
        , Chart.ariaLabel (t "Avganger per måned, frivillige og ufrivillige" "Leavers by month, voluntary and involuntary")
        , Chart.emptyText (t "Ingen data" "No data")
        , Chart.settings ctx.settings
        ]
        [ Chart.series (t "Frivillige" "Voluntary") (List.map (.voluntary >> toFloat) months)
        , Chart.series (t "Ufrivillige" "Involuntary") (List.map (.involuntary >> toFloat) months)
        ]


reasonChart : Context -> List Reason -> Html Msg
reasonChart ctx reasons =
    Chart.donut
        [ Chart.id "chart-workforce-reasons"
        , Chart.showTable
        , Chart.centerCaption (Ui.pick ctx "avganger" "leavers")
        , Chart.ariaLabel (Ui.pick ctx "Avganger etter årsak" "Leavers by reason")
        , Chart.emptyText (Ui.pick ctx "Ingen avganger i perioden" "No leavers in the period")
        , Chart.settings ctx.settings
        ]
        (List.map (\r -> Chart.segment (reasonLabel ctx r.reason) (toFloat r.count)) reasons)



-- Tables


monthsTable : Context -> Model -> List WorkforceMonth -> Html Msg
monthsTable ctx model months =
    let
        t =
            Ui.pick ctx
    in
    Table.view MonthsMsg
        [ Table.rowId Ids.string .month
        , Table.rowLabel (.month >> Ui.month ctx)
        , Table.remote (Remote.Loaded months)
        , Table.columns
            [ Table.text (Table.columnId "month") (t "Måned" "Month") .month [ Table.cell (\r -> Html.text (Ui.month ctx r.month)) ]
            , Table.int (Table.columnId "headcount") (t "Ansatte" "Headcount") .headcount []
            , Table.int (Table.columnId "hires") (t "Nyansatte" "Hires") .hires [ Table.footerSum ]
            , Table.int (Table.columnId "leavers") (t "Avganger" "Leavers") .leavers [ Table.footerSum ]
            , Table.int (Table.columnId "voluntary") (t "Frivillige" "Voluntary") .voluntary [ Table.footerSum ]
            , Table.int (Table.columnId "involuntary") (t "Ufrivillige" "Involuntary") .involuntary [ Table.footerSum ]
            , Table.float (Table.columnId "turnover") (t "Turnover %" "Turnover %") 1 .turnover []
            ]
        , Table.exportCsv "workforce-by-month.csv"
        , Table.ariaLabel (t "Ansatte og turnover per måned" "Headcount and turnover by month")
        , Table.settings ctx.settings
        ]
        model.months


groupsTable : Context -> Model -> WorkforceReport -> Html Msg
groupsTable ctx model report =
    let
        t =
            Ui.pick ctx
    in
    Table.view GroupsMsg
        [ Table.rowId Ids.string .name
        , Table.rowLabel .name
        , Table.remote (Remote.Loaded report.groups)
        , Table.columns
            [ Table.text (Table.columnId "name") (String.toUpper (String.left 1 (groupName ctx report.by)) ++ String.dropLeft 1 (groupName ctx report.by)) .name [ Table.minWidth 180 ]
            , Table.int (Table.columnId "headcount") (t "Ansatte" "Headcount") .headcount [ Table.footerSum ]
            , Table.int (Table.columnId "hires") (t "Nyansatte" "Hires") .hires [ Table.footerSum ]
            , Table.int (Table.columnId "leavers") (t "Avganger" "Leavers") .leavers [ Table.footerSum ]
            , Table.int (Table.columnId "voluntary") (t "Frivillige" "Voluntary") .voluntary [ Table.footerSum ]
            , Table.float (Table.columnId "turnover") (t "Turnover %" "Turnover %") 1 .turnover []
            ]
        , Table.exportCsv ("workforce-by-" ++ report.by ++ ".csv")
        , Table.ariaLabel (t "Ansatte og turnover etter gruppe" "Headcount and turnover by group")
        , Table.settings ctx.settings
        ]
        model.groups
