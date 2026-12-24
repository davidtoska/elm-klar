module Page.FeesReport exposing (Model, Msg, init, update, view)

{-| The fee report (S31): what is open by age and year level, and what was collected per month. One
currency at a time, since two are never added. The chart and the table read the same rows.
-}

import Api
import Api.Billing as Data exposing (Report)
import Context exposing (Context)
import Copy.Fees as Words
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Page.ListKit as ListKit
import Page.TermCalendarView as Months
import Ui exposing (Effect(..))


type alias Model =
    { currency : String, report : Remote Report, table : Table.State Int }


type Msg
    = Got String (Result Api.Failure Report)
    | In String
    | Retry
    | TableMsg Table.Msg


init : Context -> ( Model, Cmd Msg )
init context =
    ( { currency = "NOK", report = Remote.Loading, table = Table.init "fees-aged" }, load context "NOK" )


load : Context -> String -> Cmd Msg
load context currency =
    Ui.get context.settings ("/api/reports/fees?currency=" ++ currency) Data.reportDecoder (Got currency)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got currency result ->
            if currency == model.currency then
                Ui.settle model.report result |> (\( report, effect ) -> ( { model | report = report }, Cmd.none, effect ))

            else
                ( model, Cmd.none, NoEffect )

        In currency ->
            ( { model | currency = currency, report = Remote.Loading }, load context currency, NoEffect )

        Retry ->
            ( { model | report = Remote.refresh model.report }, load context model.currency, NoEffect )

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect ))


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


{-| A bar is drawn in whole units; the table has the exact amounts.
-}
units : Money -> Float
units =
    Money.toFloat


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx =
            text locale

        year level =
            tx (String.fromInt level ++ ". trinn") ("Year " ++ String.fromInt level)

        tile label id amount =
            Stat.view [ Stat.id id, Stat.label label, Stat.onRetry Retry, Stat.remote model.report (\r -> [ Stat.money (amount r) ]), Stat.settings settings ]

        ages =
            List.indexedMap Tuple.pair (Words.ages locale)

        at index row =
            row.ages |> List.drop index |> List.head |> Maybe.withDefault row.total

        month value =
            Date.fromIso (value ++ "-01") |> Maybe.map (\day -> String.left 3 (Months.monthName locale day) ++ " " ++ String.left 4 value) |> Maybe.withDefault value
    in
    ListKit.frame
        { title = tx "Økonomirapport" "Fee report"
        , intro = tx "Åpne beløp etter alder og trinn, og innbetalt per måned." "Open amounts by age and year level, and what was collected per month."
        , actions =
            [ Html.a [ Attributes.href ("/api/reports/fees.csv?currency=" ++ model.currency), Attributes.download "", Attributes.id "fees-export" ] [ Html.text (tx "Last ned CSV" "Download CSV") ] ]
        }
        (Layout.stack [ Layout.gap 4 ]
            [ SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (tx "Valuta" "Currency")
                , SegmentedControl.id "fees-currency"
                , SegmentedControl.options [ SegmentedControl.option "NOK" "NOK", SegmentedControl.option "EUR" "EUR" ]
                , SegmentedControl.selected model.currency
                , SegmentedControl.onChange In
                ]
            , Layout.grid [ Layout.minColumn 200, Layout.gap 4 ]
                [ tile (tx "Åpent" "Open") "fees-open" .total
                , tile (tx "Forfalt" "Overdue") "fees-overdue" .overdue
                , tile (tx "Innbetalt denne måneden" "Collected this month") "fees-this-month" .thisMonth
                , tile (tx "Innbetalt forrige måned" "Collected last month") "fees-last-month" .lastMonth
                ]
            , Chart.barRemote
                [ Chart.id "fees-aged-chart"
                , Chart.title (tx "Åpent etter alder, per trinn" "Open by age, per year level")
                , Chart.stacked
                , Chart.settings settings
                , Chart.onRetry Retry
                , Chart.emptyText (tx "Ingenting står åpent." "Nothing is open.")
                ]
                (Remote.map
                    (\r ->
                        Chart.byCategory (List.map (.yearLevel >> year) r.aged)
                            (List.map (\( index, label ) -> Chart.series label (List.map (at index >> units) r.aged)) ages)
                    )
                    model.report
                )
            , Table.view TableMsg
                [ Table.ariaLabel (tx "Åpent etter alder" "Open by age")
                , Table.settings settings
                , Table.rowId Ids.int .yearLevel
                , Table.remote (Remote.map .aged model.report)
                , Table.onRetry Retry
                , Table.columns
                    ([ Table.text (Table.columnId "year") (tx "Trinn" "Year") (.yearLevel >> year) [ Table.minWidth 80 ]
                     , Table.int (Table.columnId "invoices") (tx "Fakturaer" "Invoices") .invoices [ Table.width 95 ]
                     ]
                        ++ List.map (\( index, label ) -> Table.money (Table.columnId ("age" ++ String.fromInt index)) label (at index) [ Table.width 124 ]) ages
                        ++ [ Table.money (Table.columnId "total") (tx "Sum" "Total") .total [ Table.width 130 ] ]
                    )
                , Table.emptyState [ EmptyState.title (tx "Ingenting står åpent" "Nothing is open") ]
                ]
                model.table
            , Chart.barRemote
                [ Chart.id "fees-collected-chart"
                , Chart.title (tx "Innbetalt per måned" "Collected per month")
                , Chart.settings settings
                , Chart.onRetry Retry
                ]
                (Remote.map (\r -> Chart.byCategory (List.map (.month >> month) r.collected) [ Chart.series (tx "Innbetalt" "Collected") (List.map (.amount >> units) r.collected) ]) model.report)
            ]
        )
