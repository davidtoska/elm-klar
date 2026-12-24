module Page.ReportReceivables exposing (view)

{-| Screen 31, the receivables report (H23): what each customer owes by age. The footer of the
table is the open total, and its overdue part is the finance dashboard's tile.
-}

import Api.Finance exposing (money)
import Api.Report exposing (Aged, Receivables)
import Context exposing (Context)
import Copy.Report as T
import Copy.Reports
import Html exposing (Html)
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote
import Klar.Stat as Stat
import Klar.Table as Table
import Route


view : Context -> { table : Table.Msg -> msg, open : String -> String -> msg } -> Table.State String -> Receivables -> Html msg
view ctx config table report =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        largest =
            List.take 12 report.rows

        bucket index =
            .buckets >> List.drop index >> List.head >> Maybe.withDefault 0
    in
    Layout.stack [ Layout.gap 5 ]
        [ Stat.row
            [ Stat.view [ Stat.id "report-total", Stat.label (T.openTotal locale), Stat.money (money "NOK" report.total), Stat.settings settings ]
            , Stat.view [ Stat.id "report-overdue", Stat.label (T.overdue locale), Stat.money (money "NOK" report.overdue), Stat.settings settings ]
            ]
        , Card.view []
            [ Chart.bar
                [ Chart.id "report-ages"
                , Chart.title (T.byAge locale)
                , Chart.description (T.largest locale)
                , Chart.horizontal
                , Chart.stacked
                , Chart.categories (List.map .name largest)
                , Chart.valueFormat (Format.decimalUpTo locale 1)
                , Chart.onSelect (\i -> largest |> List.drop i |> List.head |> Maybe.map .query |> Maybe.withDefault "direction=customer&quick=open" |> config.open "invoices")
                , Chart.settings settings
                , Chart.emptyText (T.nothingOwed locale)
                ]
                (List.indexedMap (\i name -> Chart.series (Copy.Reports.series locale name) (List.map (bucket i >> (\v -> toFloat v / 100000)) largest)) report.names)
            ]
        , Table.view config.table
            [ Table.ariaLabel (T.byAge locale)
            , Table.columns
                (Table.link (Table.columnId "name") (T.group locale "customer") { text = .name, target = \r -> Link.internal (Route.listHref ctx.user.actor.org "invoices" r.query) } [ Table.minWidth 200, Table.footer (\_ -> T.sum locale) ]
                    :: Table.int (Table.columnId "invoices") (T.invoices locale) .invoices [ Table.footerSum ]
                    :: List.indexedMap (\i name -> Table.money (Table.columnId name) (Copy.Reports.series locale name) (bucket i >> money "NOK") [ Table.footerSum ]) report.names
                    ++ [ Table.money (Table.columnId "total") (T.total locale) (.total >> money "NOK") [ Table.footerSum, Table.pinnedEnd ] ]
                )
            , Table.rowId Ids.string .customer
            , Table.rowLabel .name
            , Table.settings settings
            , Table.searchable
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.emptyState [ EmptyState.title (T.nothingOwed locale) ]
            , Table.remote (Remote.Loaded report.rows)
            ]
            table
        ]
