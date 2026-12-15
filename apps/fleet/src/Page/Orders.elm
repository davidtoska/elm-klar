module Page.Orders exposing (Config, view)

{-| The orders list on `ServerList`: the query is in the address (Main writes it), the status is
a parameter of the page, the window line says how the list was cut and the CSV link downloads
the whole answer.
-}

import Api exposing (Order)
import Context exposing (Context)
import Copy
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
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Text as Text
import Lists
import Ui


type alias Config msg =
    { context : Context
    , page : Lists.Page Order
    , toMsg : Lists.Msg Order -> msg
    , onOpen : String -> msg
    , canWrite : Bool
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
    in
    -- KLAR GAP: Menu.item takes only a message, so a menu entry cannot be a link (no href, no
    -- new tab); the entries navigate through a Main message instead.
    List.concat
        [ [ Menu.item (Words.openOrder locale) (config.onOpen path) |> Menu.withIcon Icon.eye ]
        , if config.canWrite && List.member order.status [ "new", "on_hold", "planned" ] then
            [ Menu.item (FormWords.edit locale) (config.onOpen (path ++ "/edit")) |> Menu.withIcon Icon.edit ]

          else
            []
        , if config.canWrite then
            [ Menu.item (FormWords.duplicate locale) (config.onOpen (path ++ "/duplicate")) |> Menu.withIcon Icon.copy ]

          else
            []
        , [ Menu.item (Words.deliveryNote locale) (config.onOpen ("/print/delivery-note/" ++ String.fromInt order.id)) |> Menu.withIcon Icon.print ]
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
                    ++ [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick (config.toMsg Lists.Refresh), Button.settings settings ] (Copy.refresh locale) ]
                )
            ]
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
        , Ui.exportLink config.context (Api.exportUrl "orders" (ServerList.query config.page.list) (ServerList.params config.page.list))
        , ServerList.viewTable (config.toMsg << Lists.Table)
            [ Table.rowId Ids.int .id
            , Table.rowLabel .number
            , Table.columns
                [ Table.link (Table.columnId "number")
                    (Words.number locale)
                    { text = .number, target = \o -> Link.internal ("/orders/" ++ String.fromInt o.id) }
                    [ Table.minWidth 110 ]
                , Table.text (Table.columnId "customer") (Words.customer locale) .customer [ Table.minWidth 180 ]
                , Table.text (Table.columnId "city") (Words.city locale) .city []
                , Table.text (Table.columnId "depot") (Words.depot locale) .depotName []
                , Table.text (Table.columnId "dueOn") (Words.window locale) (\o -> Ui.dateText settings o.dueOn ++ " " ++ Ui.windowMinutes o.windowFromMin o.windowToMin) [ Table.minWidth 190 ]
                , Table.int (Table.columnId "weight") (Words.weight locale) (\o -> o.weightG // 1000) [ Table.alignRight ]
                , Table.badge (Table.columnId "priority") (Words.priorityLabel locale) (\o -> ( Ui.priorityTone o.priority, Copy.priority locale o.priority )) []
                , Table.status (Table.columnId "status") (Copy.statusLabel locale) (\o -> ( Ui.orderTone o.status, Copy.status locale o.status )) []
                ]
            , Table.rowActions (rowMenu config)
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
