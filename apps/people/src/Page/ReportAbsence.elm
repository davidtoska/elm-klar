module Page.ReportAbsence exposing (Model, Msg, init, update, view)

{-| Absence (screen 28): the sick-leave rate by month, a heat map of sick days by weekday and
month, the table by department grouped by type, and three tiles. The rate is sick days over the
possible working days of each person's own work pattern; the definition is printed below.
-}

import Api exposing (Failure)
import Api.Reports as Reports exposing (AbsenceMonth, AbsenceReport, AbsenceRow, HeatRow)
import Context exposing (Context)
import Copy.Leave as Leave
import Html exposing (Html)
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Ui


type alias Model =
    { range : DateRangePicker.State
    , report : Remote AbsenceReport
    , table : Table.State String
    }


type Msg
    = Got (Result Failure AbsenceReport)
    | RangeMsg DateRangePicker.Msg
    | TableMsg Table.Msg
    | Retry


init : Context -> ( Model, Cmd Msg )
init ctx =
    let
        model =
            { range = DateRangePicker.init "absence-range"
            , report = Remote.Loading
            , table = Table.init "absence-table"
            }
    in
    ( model, fetch ctx model )


fetch : Context -> Model -> Cmd Msg
fetch ctx model =
    Api.get (Ui.lang ctx)
        (Reports.absencePath (DateRangePicker.value model.range |> Maybe.map (\( from, to ) -> ( Date.toIso from, Date.toIso to ))))
        Reports.absenceDecoder
        Got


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

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, False )

        Retry ->
            ( { model | report = Remote.refresh model.report }, fetch ctx model, False )


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t "Fravær" "Absence")
            , PageHeader.subtitle (t "Standard er de siste 24 månedene." "The default is the last 24 months.")
            ]
        , DateRangePicker.view RangeMsg
            [ DateRangePicker.label (t "Periode" "Period")
            , DateRangePicker.clearable
            , DateRangePicker.maxRangeDays 1800
            , DateRangePicker.settings ctx.settings
            ]
            model.range
        , Layout.stack [ Layout.gap 6 ] (Ui.block ctx Retry "absence-body" model.report (body ctx model))
        ]


body : Context -> Model -> AbsenceReport -> List (Html Msg)
body ctx model report =
    let
        t =
            Ui.pick ctx

        tiles =
            report.tiles
    in
    [ Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
        [ Card.view []
            [ Stat.view
                [ Stat.id "absence-rate"
                , Stat.label (t "Sykefraværsprosent" "Sick-leave rate")
                , Stat.decimal 1 tiles.rate
                , Stat.unit "%"
                , Stat.settings ctx.settings
                ]
            ]
        , Card.view []
            [ Stat.view
                [ Stat.id "absence-spells"
                , Stat.label (t "Fraværsperioder per ansatt" "Spells per person")
                , Stat.decimal 2 tiles.spellsPerPerson
                , Stat.caption (String.fromInt tiles.spells ++ t " perioder" " spells")
                , Stat.settings ctx.settings
                ]
            ]
        , Card.view []
            [ Stat.view
                [ Stat.id "absence-certificate"
                , Stat.label (t "Andel med sykemelding" "Share with a certificate")
                , Stat.decimal 1 tiles.certificateShare
                , Stat.unit "%"
                , Stat.caption (String.fromInt tiles.certified ++ t " av " " of " ++ String.fromInt tiles.spells)
                , Stat.settings ctx.settings
                ]
            ]
        ]
    , Layout.grid [ Layout.minColumn 460, Layout.gap 4 ]
        [ Card.view [ Card.id "absence-card-rate", Card.title (t "Sykefraværsprosent per måned" "Sick-leave rate by month") ]
            [ rateChart ctx report.months ]
        , Card.view [ Card.id "absence-card-heat", Card.title (t "Sykedager etter ukedag og måned" "Sick days by weekday and month") ]
            [ heatChart ctx report ]
        ]
    , Card.view [ Card.id "absence-card-table", Card.title (t "Fravær etter type og avdeling" "Absence by type and department") ]
        [ typeTable ctx model report.rows ]
    , Card.view [ Card.id "absence-definitions", Card.title (t "Definisjoner" "Definitions") ]
        [ Text.muted (t "Sykefraværsprosent: sykedager (en delvis dag teller sin del) / mulige arbeidsdager." "Sick-leave rate: sick days (a part day counts its part) / possible working days.")
        , Text.muted (t "Mulige arbeidsdager følger hver persons arbeidsmønster fra tilsatt til sluttdato; helligdager trekkes ikke fra." "Possible working days follow each person's work pattern from hire to last day; public holidays are not taken off.")
        , Text.muted (t "Fraværsperiode: en sykmelding med minst én dag i perioden. Andel med sykemelding: perioder som krever legeerklæring." "Spell: a sick-leave request with at least one day in the period. Share with a certificate: spells that need a medical certificate.")
        ]
    ]


rateChart : Context -> List AbsenceMonth -> Html Msg
rateChart ctx months =
    let
        t =
            Ui.pick ctx
    in
    Chart.line
        [ Chart.categories (List.map .month months)
        , Chart.id "chart-absence-rate"
        , Chart.showTable
        , Chart.unit "%"
        , Chart.hideLegend
        , Chart.includeZero
        , Chart.ariaLabel (t "Sykefraværsprosent per måned" "Sick-leave rate by month, percent")
        , Chart.emptyText (t "Ingen data" "No data")
        , Chart.settings ctx.settings
        ]
        [ Chart.series (t "Sykefravær" "Sick leave") (List.map .rate months) ]


weekdayName : Context -> Int -> String
weekdayName ctx day =
    Ui.pick ctx
        (case day of
            1 ->
                "Mandag"

            2 ->
                "Tirsdag"

            3 ->
                "Onsdag"

            4 ->
                "Torsdag"

            5 ->
                "Fredag"

            6 ->
                "Lørdag"

            _ ->
                "Søndag"
        )
        (case day of
            1 ->
                "Monday"

            2 ->
                "Tuesday"

            3 ->
                "Wednesday"

            4 ->
                "Thursday"

            5 ->
                "Friday"

            6 ->
                "Saturday"

            _ ->
                "Sunday"
        )


heatChart : Context -> AbsenceReport -> Html Msg
heatChart ctx report =
    let
        t =
            Ui.pick ctx

        shown : List HeatRow
        shown =
            List.filter (\row -> row.weekday <= 5 || List.any (\c -> c > 0) row.sickC) report.heat
    in
    Chart.heatmap
        [ Chart.id "chart-absence-heat"
        , Chart.showTable
        , Chart.ariaLabel (t "Sykedager etter ukedag og måned" "Sick days by weekday and month")
        , Chart.emptyText (t "Ingen data" "No data")
        , Chart.settings ctx.settings
        ]
        (Chart.grid
            { rows = List.map (.weekday >> weekdayName ctx) shown
            , columns = List.map .month report.months
            , cells = List.map (\row -> List.map (\c -> Just (toFloat c / 100)) row.sickC) shown
            }
        )


typeTable : Context -> Model -> List AbsenceRow -> Html Msg
typeTable ctx model rows =
    let
        t =
            Ui.pick ctx

        days row =
            toFloat row.daysC / 100
    in
    Table.view TableMsg
        [ Table.rowId Ids.string (\r -> r.kind ++ "/" ++ r.department)
        , Table.rowLabel (\r -> r.department ++ ", " ++ Leave.kindName (Ui.lang ctx) r.kind)
        , Table.remote (Remote.Loaded rows)
        , Table.columns
            [ Table.text (Table.columnId "type") (t "Type" "Type") (\r -> Leave.kindName (Ui.lang ctx) r.kind) [ Table.hiddenByDefault ]
            , Table.text (Table.columnId "department") (t "Avdeling" "Department") .department [ Table.minWidth 180 ]
            , Table.float (Table.columnId "days") (t "Dager" "Days") 2 days [ Table.footerSum ]
            , Table.int (Table.columnId "people") (t "Personer" "People") .people []
            , Table.float (Table.columnId "perPerson") (t "Dager per person" "Days per person") 2 (\r -> days r / toFloat (max 1 r.people)) []
            ]
        , Table.groupBy (Table.columnId "type")
        , Table.exportCsv "absence-by-type-and-department.csv"
        , Table.ariaLabel (t "Fravær etter type og avdeling" "Absence by type and department")
        , Table.settings ctx.settings
        ]
        model.table
