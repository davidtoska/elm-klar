module Page.DashboardCharts exposing (attentionList, deliveriesChart, mrrChart, overdueChart, signupsChart)

{-| The four charts and the attention list of the staff dashboard (S22). Each is a card that
reads one `Remote`, so a failing endpoint leaves the others drawn.
-}

import Api.DashboardMore exposing (Attention, AttentionItem, DeliverySeries, MrrSeries, Overdue, Signups)
import Copy.Dashboard as Texts
import Copy.Invoices as InvoiceTexts
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Route


card : Settings -> String -> String -> msg -> Remote a -> (a -> List (Html msg)) -> Html msg
card settings id title retry remote body =
    Card.view [ Card.title title ]
        [ Html.div [ Attr.id id ]
            (RemoteView.view [ RemoteView.settings settings, RemoteView.onRetry retry ] remote body)
        ]


mrrChart : Settings -> msg -> Remote MrrSeries -> Html msg
mrrChart settings retry remote =
    let
        locale =
            Settings.locale settings
    in
    card settings "chart-mrr" (Texts.chartMrr locale) retry remote <|
        \data ->
            [ Chart.bar
                [ Chart.title (Texts.chartMrr locale)
                , Chart.id "dashboard-mrr"
                , Chart.settings settings
                , Chart.categories data.months
                , Chart.stacked
                , Chart.legend
                , Chart.showTable
                , Chart.valueFormat (\v -> Format.int locale (round v))
                ]
                (List.map (\s -> Chart.series s.name (List.map (\v -> toFloat v / 100) s.values)) data.series)
            ]


signupsChart : Settings -> msg -> Remote Signups -> Html msg
signupsChart settings retry remote =
    let
        locale =
            Settings.locale settings
    in
    card settings "chart-signups" (Texts.chartSignups locale) retry remote <|
        \data ->
            [ Chart.line
                [ Chart.title (Texts.chartSignups locale)
                , Chart.id "dashboard-signups"
                , Chart.settings settings
                , Chart.categories data.months
                , Chart.legend
                , Chart.showTable
                , Chart.includeZero
                ]
                [ Chart.series (Texts.seriesSignups locale) (List.map toFloat data.signups)
                , Chart.series (Texts.seriesChurn locale) (List.map toFloat data.churn) |> Chart.dashed
                ]
            ]


deliveriesChart : Settings -> msg -> (Int -> msg) -> Remote DeliverySeries -> Html msg
deliveriesChart settings retry select remote =
    let
        locale =
            Settings.locale settings
    in
    card settings "chart-deliveries" (Texts.chartDeliveries locale) retry remote <|
        \data ->
            [ Chart.bar
                [ Chart.title (Texts.chartDeliveries locale)
                , Chart.id "dashboard-deliveries"
                , Chart.settings settings
                , Chart.categories (List.map (String.dropLeft 5) data.days)
                , Chart.stacked
                , Chart.legend
                , Chart.showTable
                , Chart.onSelect select
                ]
                [ Chart.series (Texts.outcomeName locale "delivered") (List.map toFloat data.delivered) |> Chart.withTone Theme.Success
                , Chart.series (Texts.outcomeName locale "failed") (List.map toFloat data.failed) |> Chart.withTone Theme.Danger
                , Chart.series (Texts.outcomeName locale "waiting") (List.map toFloat data.waiting)
                ]
            ]


overdueChart : Settings -> msg -> (Int -> msg) -> Remote Overdue -> Html msg
overdueChart settings retry select remote =
    let
        locale =
            Settings.locale settings
    in
    card settings "chart-overdue" (Texts.chartOverdue locale) retry remote <|
        \data ->
            [ Chart.bar
                [ Chart.title (Texts.chartOverdue locale)
                , Chart.id "dashboard-overdue"
                , Chart.settings settings
                , Chart.categories (List.indexedMap (\i _ -> InvoiceTexts.dunningStepName locale i) data.steps)
                , Chart.showTable
                , Chart.includeZero
                , Chart.onSelect select
                ]
                [ Chart.series (Texts.chartOverdue locale) (List.map toFloat data.steps) ]
            ]


{-| The route of one attention row: where the thing is fixed.
-}
target : AttentionItem -> String
target item =
    case ( item.kind, String.toInt item.ref ) of
        ( "endpointDisabled", Just endpoint ) ->
            Route.href (Route.TenantEndpoint item.tenantId endpoint)

        ( "paymentFailed", _ ) ->
            Route.href (Route.TenantBilling item.tenantId)

        ( "quotaReached", _ ) ->
            Route.href (Route.TenantUsage item.tenantId)

        ( "keyExpiring", _ ) ->
            Route.href (Route.TenantApiKeys item.tenantId)

        ( "vatMissing", _ ) ->
            Route.href (Route.TenantEdit item.tenantId)

        _ ->
            Route.href (Route.Tenant item.tenantId)


iconOf : String -> Icon.Icon
iconOf kind =
    case kind of
        "endpointDisabled" ->
            Icon.send

        "paymentFailed" ->
            Icon.creditCard

        "trialEnding" ->
            Icon.clock

        "quotaReached" ->
            Icon.barChart

        "keyExpiring" ->
            Icon.key

        _ ->
            Icon.fileText


{-| At most twelve rows, interleaved by the server so every kind that has an item shows one.
-}
attentionList : Settings -> msg -> Remote Attention -> Html msg
attentionList settings retry remote =
    let
        locale : Locale
        locale =
            Settings.locale settings

        row item =
            ListItem.view
                [ ListItem.href (target item)
                , ListItem.icon (iconOf item.kind)
                , ListItem.secondary (Texts.kindName locale item.kind)
                , ListItem.accent
                    (if item.kind == "paymentFailed" || item.kind == "endpointDisabled" then
                        Theme.Danger

                     else
                        Theme.Warning
                    )
                ]
                (Texts.attentionRow locale item)
    in
    card settings "attention" (Texts.attentionTitle locale) retry remote <|
        \data ->
            if List.isEmpty data.items then
                [ Text.paragraph (Texts.attentionEmpty locale) ]

            else
                [ ListItem.list [ ListItem.ariaLabel (Texts.attentionTitle locale) ]
                    (List.map row (List.take 12 data.items))
                ]
