module Page.ReportSales exposing (view)

{-| Screen 29, the sales report (H23): revenue and margin by week, category or customer, quotations
won per month and what was lost. The chart and the table are the same rows; the footer is the headline.
-}

import Api.Finance exposing (money)
import Api.Report exposing (Sales, SalesRow)
import Context exposing (Context)
import Copy.Report as T
import Html exposing (Html)
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Stat as Stat
import Klar.Table as Table
import Route


view : Context -> { table : Table.Msg -> msg, open : String -> String -> msg } -> Table.State String -> Sales -> Html msg
view ctx config table sales =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        thousands minor =
            toFloat minor / 100000

        number =
            Chart.valueFormat (Format.decimalUpTo locale 1)

        open rows index =
            rows |> List.drop index |> List.head |> Maybe.map (\r -> config.open r.kind r.query)

        week =
            sales.group == "week"

        shown =
            if week then
                sales.rows

            else
                List.take 12 sales.rows

        margins =
            if sales.margin == Nothing then
                []

            else
                [ Chart.series (T.margin locale) (List.map (.margin >> Maybe.withDefault 0 >> thousands) shown) ]

        revenue =
            Chart.series (T.revenue locale) (List.map (.revenue >> thousands) shown)

        common =
            [ Chart.id "report-sales-chart"
            , Chart.title (T.salesChart locale sales.group)
            , Chart.description
                (if week then
                    T.thousands locale

                 else
                    T.largest locale
                )
            , Chart.settings settings
            , Chart.emptyText (T.nothing locale)
            , number
            ]

        selectable =
            if List.any (\r -> r.kind /= "") shown then
                [ Chart.onSelect (\i -> open shown i |> Maybe.withDefault (config.open "orders" "")) ]

            else
                []

        text row =
            if week then
                Date.fromIso row.label |> Maybe.map (Format.date locale) |> Maybe.withDefault row.label

            else if row.label == "" then
                "–"

            else
                row.label

        name =
            Table.columnId "label"

        labelColumn =
            if sales.group == "category" then
                Table.text name (T.group locale sales.group) text [ Table.minWidth 200, Table.footer (\_ -> T.sum locale) ]

            else
                Table.link name (T.group locale sales.group) { text = text, target = \r -> Link.internal (Route.listHref ctx.user.actor.org r.kind r.query) } [ Table.minWidth 200, Table.sortText .key, Table.footer (\_ -> T.sum locale) ]

        marginColumns =
            if sales.margin == Nothing then
                []

            else
                [ Table.money (Table.columnId "margin") (T.margin locale) (.margin >> Maybe.withDefault 0 >> money "NOK") [ Table.footerSum ]
                , Table.text (Table.columnId "share") (T.marginShare locale) (share locale) [ Table.alignRight, Table.sortNumber ratio, Table.footer (\_ -> shareText locale sales.revenue (Maybe.withDefault 0 sales.margin)) ]
                ]
    in
    Layout.stack [ Layout.gap 5 ]
        [ Stat.row
            (List.filterMap identity
                [ Just (Stat.view [ Stat.id "report-revenue", Stat.label (T.revenue locale), Stat.money (money "NOK" sales.revenue), Stat.settings settings ])
                , sales.margin |> Maybe.map (\margin -> Stat.view [ Stat.id "report-margin", Stat.label (T.margin locale), Stat.money (money "NOK" margin), Stat.caption (shareText locale sales.revenue margin), Stat.settings settings ])
                , Just (Stat.view [ Stat.id "report-orders", Stat.label (T.orders locale), Stat.int sales.orders, Stat.settings settings ])
                ]
            )
        , Card.view []
            [ if week then
                Chart.combo (Chart.dates (List.filterMap (.label >> Date.fromIso) shown) :: common ++ selectable) (Chart.asBars revenue :: margins)

              else
                Chart.bar (Chart.horizontal :: Chart.categories (List.map text shown) :: common ++ selectable) (revenue :: margins)
            ]
        , Table.view config.table
            [ Table.ariaLabel (T.salesChart locale sales.group)
            , Table.columns
                (labelColumn
                    :: Table.int (Table.columnId "orders")
                        (T.orders locale)
                        .orders
                        (if sales.group == "category" then
                            -- An order can have lines of several categories: a sum would count it twice.
                            []

                         else
                            [ Table.footerSum ]
                        )
                    :: Table.money (Table.columnId "revenue") (T.revenue locale) (.revenue >> money "NOK") [ Table.footerSum ]
                    :: marginColumns
                )
            , Table.rowId Ids.string .key
            , Table.rowLabel text
            , Table.settings settings
            , Table.pageSizes [ 50, 100 ]
            , Table.emptyState [ EmptyState.title (T.nothing locale) ]
            , Table.remote (Remote.Loaded sales.rows)
            ]
            table
        , Layout.grid [ Layout.minColumn 340, Layout.gap 4 ]
            [ Card.view []
                [ Chart.bar
                    [ Chart.id "report-conversion"
                    , Chart.title (T.conversion locale)
                    , Chart.description (T.conversionNote locale)
                    , Chart.categories (List.map .month sales.months)
                    , Chart.unit "%"
                    , Chart.yMax 100
                    , Chart.settings settings
                    , Chart.emptyText (T.nothing locale)
                    ]
                    [ Chart.series (T.won locale) (List.map (\m -> toFloat (round (1000 * toFloat m.won / toFloat (max 1 m.answered))) / 10) sales.months) ]
                ]
            , Card.view []
                [ Chart.bar
                    [ Chart.id "report-lost"
                    , Chart.title (T.lost locale)
                    , Chart.description (T.lostNote locale)
                    , Chart.horizontal
                    , Chart.categories (List.map (.reason >> T.lostReason locale) sales.lost)
                    , number
                    , Chart.onSelect (\i -> sales.lost |> List.drop i |> List.head |> Maybe.map .query |> Maybe.withDefault "quick=lost" |> config.open "quotations")
                    , Chart.settings settings
                    , Chart.emptyText (T.nothing locale)
                    ]
                    [ Chart.series (T.lost locale) (List.map (.value >> thousands) sales.lost) ]
                ]
            ]
        ]


ratio : SalesRow -> Float
ratio row =
    if row.revenue == 0 then
        0

    else
        toFloat (Maybe.withDefault 0 row.margin) / toFloat row.revenue


share : Locale -> SalesRow -> String
share locale row =
    shareText locale row.revenue (Maybe.withDefault 0 row.margin)


shareText : Locale -> Int -> Int -> String
shareText locale revenue margin =
    if revenue == 0 then
        "–"

    else
        Format.percent locale 1 (toFloat margin / toFloat revenue)
