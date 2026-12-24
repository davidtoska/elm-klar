module Page.ReportDelivery exposing (view)

{-| Screen 30, the delivery report (H23): on time in full by week, why orders were late, and the
suppliers by their deliveries in time. A bar and a row open the orders or purchases they count.
-}

import Api.Report exposing (Delivery, OnTime)
import Context exposing (Context)
import Copy.Report as T
import Copy.Reports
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
import Klar.Text as Text
import Route


view : Context -> { table : Table.Msg -> msg, second : Table.Msg -> msg, open : String -> String -> msg } -> Table.State String -> Table.State String -> Delivery -> Html msg
view ctx config weeks suppliers delivery =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        whole v =
            if toFloat (round v) == v then
                Format.int locale (round v)

            else
                ""
    in
    Layout.stack [ Layout.gap 5 ]
        [ Stat.row
            [ Stat.view [ Stat.id "report-share", Stat.label (T.onTime locale), Stat.value (percentOf locale delivery.due delivery.onTime), Stat.settings settings ]
            , Stat.view [ Stat.id "report-due", Stat.label (T.promised locale), Stat.int delivery.due, Stat.settings settings ]
            , Stat.view [ Stat.id "report-late", Stat.label (T.late locale), Stat.int (delivery.due - delivery.onTime), Stat.settings settings ]
            ]
        , Layout.grid [ Layout.minColumn 340, Layout.gap 4 ]
            [ Card.view []
                [ Chart.line
                    [ Chart.id "report-on-time"
                    , Chart.title (T.weekly locale)
                    , Chart.description (T.weeklyNote locale)
                    , Chart.dates (List.filterMap (.label >> Date.fromIso) delivery.weeks)
                    , Chart.unit "%"
                    , Chart.yMin 0
                    , Chart.yMax 100
                    , Chart.settings settings
                    , Chart.emptyText (T.nothing locale)
                    ]
                    [ Chart.seriesMaybe (T.onTime locale) (List.map share delivery.weeks) ]
                ]
            , Card.view []
                [ Chart.bar
                    [ Chart.id "report-late-reasons"
                    , Chart.title (Copy.Reports.chart locale "late-reasons")
                    , Chart.horizontal
                    , Chart.valueLabels
                    , Chart.categories (List.map (.label >> Copy.Reports.code locale) delivery.reasons)
                    , Chart.valueFormat whole
                    , Chart.onSelect (\i -> delivery.reasons |> List.drop i |> List.head |> Maybe.map (\p -> config.open p.kind p.query) |> Maybe.withDefault (config.open "orders" "reason=any"))
                    , Chart.settings settings
                    , Chart.emptyText (T.nothing locale)
                    ]
                    [ Chart.seriesMaybe (T.orders locale) (List.map (.values >> List.head >> Maybe.andThen identity) delivery.reasons) ]
                ]
            ]
        , rowsTable ctx config.table weeks { label = T.group locale "week", name = T.weekly locale, due = T.promised locale, text = \r -> Date.fromIso r.label |> Maybe.map (Format.date locale) |> Maybe.withDefault r.label } (List.filter (\w -> w.due > 0) delivery.weeks)
        , if List.isEmpty delivery.suppliers then
            Html.text ""

          else
            Layout.stack [ Layout.gap 3 ]
                [ Text.heading (T.suppliers locale)
                , rowsTable ctx config.second suppliers { label = T.supplier locale, name = T.suppliers locale, due = T.purchases locale, text = .label } delivery.suppliers
                ]
        ]


rowsTable : Context -> (Table.Msg -> msg) -> Table.State String -> { label : String, name : String, due : String, text : OnTime -> String } -> List OnTime -> Html msg
rowsTable ctx toMsg state words rows =
    let
        locale =
            ctx.locale
    in
    Table.view toMsg
        [ Table.ariaLabel words.name
        , Table.columns
            [ Table.link (Table.columnId "label") words.label { text = words.text, target = \r -> Link.internal (Route.listHref ctx.user.actor.org r.kind r.query) } [ Table.minWidth 180, Table.sortText .key, Table.footer (\_ -> T.sum locale) ]
            , Table.int (Table.columnId "due") words.due .due [ Table.footerSum, Table.minWidth 140 ]
            , Table.int (Table.columnId "onTime") (T.onTime locale) .onTime [ Table.footerSum ]
            , Table.text (Table.columnId "share")
                (T.share locale)
                (\r -> percentOf locale r.due r.onTime)
                [ Table.alignRight, Table.sortNumber (share >> Maybe.withDefault 0), Table.footer (\all -> percentOf locale (List.sum (List.map .due all)) (List.sum (List.map .onTime all))) ]
            ]
        , Table.rowId Ids.string .key
        , Table.rowLabel words.text
        , Table.settings ctx.settings
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.emptyState [ EmptyState.title (T.nothing locale) ]
        , Table.remote (Remote.Loaded rows)
        ]
        state


share : OnTime -> Maybe Float
share row =
    if row.due == 0 then
        Nothing

    else
        Just (toFloat (round (1000 * toFloat row.onTime / toFloat row.due)) / 10)


percentOf : Locale -> Int -> Int -> String
percentOf locale whole part =
    if whole == 0 then
        "–"

    else
        Format.percent locale 1 (toFloat part / toFloat whole)
