module Page.Orders exposing (Config, view)

{-| The orders list on `ServerList`: the query is in the address (Main writes it), the status is
a parameter of the page, the window line says how the list was cut and the CSV link downloads
the whole answer.
-}

import Api exposing (Order)
import Context exposing (Context)
import Copy
import Copy.Bulk as BulkWords
import Copy.Import as ImportWords
import Copy.OrderForm as FormWords
import Copy.OrderPage as Copy2
import Copy.Orders as Words
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Menu as Menu
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.SavedViews as SavedViews
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Tag as Tag
import Klar.Text as Text
import Lists
import Page.Orders.Bulk as Bulk
import StatusRule
import Ui


type alias Config msg =
    { context : Context
    , page : Lists.Page Order
    , toMsg : Lists.Msg Order -> msg
    , canWrite : Bool
    , canImport : Bool
    , canCancel : Bool
    , bulk : Bulk.Model
    , toBulk : Bulk.Msg -> msg
    }


{-| The row menu: open the order, edit it (while it can still be edited), duplicate it, or open its
delivery note.
-}
rowMenu : Config msg -> Order -> List (Menu.Item msg)
rowMenu config order =
    let
        locale =
            config.context.locale

        path =
            "/orders/" ++ String.fromInt order.id

        mine =
            config.canWrite && Context.mayChange order.depotId config.context
    in
    List.concat
        [ [ Menu.link (Words.openOrder locale) (Link.internal path) |> Menu.withIcon Icon.eye ]
        , if mine && List.member order.status [ "new", "on_hold", "planned" ] then
            [ Menu.link (FormWords.edit locale) (Link.internal (path ++ "/edit")) |> Menu.withIcon Icon.edit ]

          else
            []
        , if mine then
            [ Menu.link (FormWords.duplicate locale) (Link.internal (path ++ "/duplicate")) |> Menu.withIcon Icon.copy ]

          else
            []
        , [ Menu.link (Words.deliveryNote locale) (Link.internal ("/print/delivery-note/" ++ String.fromInt order.id)) |> Menu.withIcon Icon.print ]
        ]


view : Config msg -> Html msg
view config =
    let
        settings =
            config.context.settings

        locale =
            config.context.locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.orders locale)
            , PageHeader.actions
                ((if config.canWrite then
                    [ Button.view [ Button.primary, Button.id "orders-new", Button.icon Icon.plus, Button.href (Link.internal "/orders/new"), Button.settings settings ] (FormWords.newOrder locale) ]

                  else
                    []
                 )
                    ++ (if config.canImport then
                            [ Button.view [ Button.secondary, Button.id "orders-import", Button.icon Icon.upload, Button.href (Link.internal "/orders/import"), Button.settings settings ] (ImportWords.word locale "title") ]

                        else
                            []
                       )
                    ++ [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick (config.toMsg Lists.Refresh), Button.settings settings ] (Copy.refresh locale) ]
                )
            ]
        , Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
            [ ServerList.viewSavedViews (config.toMsg << Lists.Table)
                [ SavedViews.label (BulkWords.viewsLabel locale)
                , SavedViews.remote (Remote.map (\_ -> []) config.page.views)
                , SavedViews.onRetry (config.toMsg Lists.RetryViews)
                , SavedViews.settings settings
                ]
                config.page.list
            , customerChip config
            , importChip config
            , failedOnChip config
            ]
        , Bulk.notice config.context config.toBulk config.bulk
        , Select.view (config.toMsg << Lists.Status)
            [ Select.label (Words.statusFilter locale)
            , Select.placeholder (Words.allStatuses locale)
            , Select.clearable
            , Select.options (Ui.statusOptions locale [ "new", "planned", "dispatched", "out", "delivered", "failed", "returned", "on_hold", "cancelled" ])
            , Select.settings settings
            ]
            config.page.status
        , Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
            (List.map
                (\name ->
                    Button.view
                        [ Button.secondary
                        , Button.small
                        , Button.id ("quick-" ++ name)
                        , Button.onClick (config.toMsg (Lists.Quick name))
                        , Button.settings settings
                        ]
                        (Copy2.quickFilter locale name)
                )
                [ "unplanned", "today", "failed", "hold", "all" ]
            )
        , windowLine config
        , Ui.exportLink config.context (Api.exportUrl "orders" (ServerList.query config.page.list) (ServerList.params config.page.list ++ StatusRule.params (ServerList.rule config.page.list)))
        , ServerList.viewTable (config.toMsg << Lists.Table)
            [ Table.rowId Ids.int .id
            , Table.rowLabel .number
            , Table.columns
                [ Table.link (Table.columnId "number")
                    (Words.number locale)
                    { text = .number, target = \o -> Link.internal ("/orders/" ++ String.fromInt o.id) }
                    [ Table.width 115 ]
                , Table.text (Table.columnId "customer") (Words.customer locale) .customer [ Table.minWidth 180 ]
                , Table.text (Table.columnId "dueOn") (Words.window locale) (\o -> Ui.dateText settings o.dueOn ++ " " ++ Ui.windowMinutes o.windowFromMin o.windowToMin) [ Table.width 205 ]
                , Table.status (Table.columnId "status") (Copy.statusLabel locale) (\o -> ( Ui.orderTone o.status, Copy.status locale o.status )) [ Table.width 130 ]
                , Table.badge (Table.columnId "priority") (Words.priorityLabel locale) (\o -> ( Ui.priorityTone o.priority, Copy.priority locale o.priority )) [ Table.width 100 ]
                , Table.int (Table.columnId "weight") (Words.weight locale) (.weightG >> Ui.kilos) [ Table.width 100, Table.alignRight ]

                -- last: at 1280 px these two are what one scrolls to, not the status
                , Table.text (Table.columnId "city") (Words.city locale) .city []
                , Table.text (Table.columnId "depot") (Words.depot locale) .depotName []
                ]
            , Table.rowActions (rowMenu config)
            , if config.canWrite then
                Table.selectable

              else
                Table.rowLabel .number
            , if config.canWrite then
                Table.bulkActions (Bulk.buttons config.context config.canCancel config.toBulk)

              else
                Table.rowLabel .number
            , Table.sortableColumns (List.map Table.columnId [ "number", "customer", "dueOn", "status" ])
            , Table.searchable
            , Table.searchPlaceholder (Words.searchOrders locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (Copy.orders locale)
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Words.noOrders locale) ]
            , Table.noMatchState [ EmptyState.title (Copy2.noMatch locale), EmptyState.description (Words.tryAnotherSearch locale) ]
            ]
            config.page.list
        ]


{-| The list says how it was cut (plan 6.2), with the link that takes the cut away.
-}
windowLine : Config msg -> Html msg
windowLine config =
    case config.page.window of
        ( days, Just from ) ->
            Layout.row [ Layout.gap 2, Layout.alignCenter ]
                [ Text.caption (Words.windowLine config.context.locale days (Ui.dateText config.context.settings from))
                , Button.view [ Button.ghost, Button.small, Button.onClick (config.toMsg (Lists.Quick "allDates")), Button.settings config.context.settings ] (Words.allDatesLink config.context.locale)
                ]

        _ ->
            Layout.stack [] []


{-| The list shows the orders of one import (the `import` parameter, from the import page).
-}
importChip : Config msg -> Html msg
importChip config =
    case Api.paramValue "import" (ServerList.params config.page.list) of
        Nothing ->
            Layout.stack [] []

        Just id ->
            Tag.view
                [ Tag.onRemove (config.toMsg (Lists.Quick "clearImport"))
                , Tag.removeId "orders-import-chip-remove"
                , Tag.removeLabel (ImportWords.word config.context.locale "chipRemove")
                , Tag.settings config.context.settings
                ]
                (ImportWords.word config.context.locale "chip" ++ " #" ++ id)


{-| The list shows the orders behind a cell of the failure report (the `failedOn` parameter).
-}
failedOnChip : Config msg -> Html msg
failedOnChip config =
    case Api.paramValue "failedOn" (ServerList.params config.page.list) |> Maybe.map (String.split ",") of
        Just [ _, weekday, from, to ] ->
            Tag.view
                [ Tag.onRemove (config.toMsg (Lists.Quick "clearFailedOn"))
                , Tag.removeId "orders-failed-chip-remove"
                , Tag.removeLabel (BulkWords.chipFailedOnRemove config.context.locale)
                , Tag.settings config.context.settings
                ]
                (BulkWords.chipFailedOn config.context.locale
                    { area = config.page.failedArea
                    , weekday = String.toInt weekday |> Maybe.withDefault 0
                    , from = Ui.dateText config.context.settings from
                    , to = Ui.dateText config.context.settings to
                    }
                )

        _ ->
            Layout.stack [] []


{-| The list is narrowed to one customer (the `customer` parameter, from the customer page): say
so, with the name the rows carry, and a way to take it away.
-}
customerChip : Config msg -> Html msg
customerChip config =
    case Api.paramValue "customer" (ServerList.params config.page.list) of
        Nothing ->
            Layout.stack [] []

        Just id ->
            let
                name =
                    Remote.toMaybe (ServerList.rows config.page.list)
                        |> Maybe.andThen List.head
                        |> Maybe.map .customer
                        |> Maybe.withDefault ("#" ++ id)
            in
            Tag.view
                [ Tag.onRemove (config.toMsg (Lists.Quick "clearCustomer"))
                , Tag.removeId "orders-customer-chip-remove"
                , Tag.removeLabel (BulkWords.chipRemove config.context.locale)
                , Tag.settings config.context.settings
                ]
                (BulkWords.chipCustomer config.context.locale name)
