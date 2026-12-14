module Page.Orders exposing (Config, view)

{-| The orders list on `ServerList`: the query is in the address (Main writes it), the status is
a parameter of the page, the window line says how the list was cut and the CSV link downloads
the whole answer.
-}

import Api exposing (Order)
import Context exposing (t)
import Copy exposing (Key(..))
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Ui


type alias Config msg =
    { settings : Settings.Settings
    , orders : ServerList.State Int Order
    , status : Select.State String
    , window : ( Int, Maybe String )
    , toMsg : ServerList.Msg Order -> msg
    , statusMsg : Select.Msg String -> msg
    , onAllDates : msg
    , onReload : msg
    }


view : Config msg -> Html msg
view config =
    let
        settings =
            config.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (t settings Orders)
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick config.onReload, Button.settings settings ] (t settings Refresh) ]
            ]
        , Select.view config.statusMsg
            [ Select.label (t settings StatusFilter)
            , Select.placeholder (t settings AllStatuses)
            , Select.clearable
            , Select.options (Ui.statusOptions locale [ "new", "planned", "dispatched", "out", "delivered", "failed", "returned", "on_hold", "cancelled" ])
            , Select.settings settings
            ]
            config.status
        , windowLine config
        , Ui.exportLink settings (Api.exportUrl "orders" (ServerList.query config.orders) (ServerList.params config.orders))
        , ServerList.viewTable config.toMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .number
            , Table.columns
                [ Table.text (Table.columnId "number") (t settings Number) .number [ Table.minWidth 110 ]
                , Table.text (Table.columnId "customer") (t settings Customer) .customer [ Table.minWidth 180 ]
                , Table.text (Table.columnId "city") (t settings City) .city []
                , Table.text (Table.columnId "depot") (t settings Depot) .depotName []
                , Table.text (Table.columnId "dueOn") (t settings Window) (\o -> Ui.dateText settings o.dueOn ++ " " ++ Ui.windowMinutes o.windowFromMin o.windowToMin) [ Table.minWidth 190 ]
                , Table.int (Table.columnId "weight") (t settings Weight) (\o -> o.weightG // 1000) [ Table.alignRight ]
                , Table.badge (Table.columnId "priority") (t settings Priority) (\o -> ( Ui.priorityTone o.priority, Copy.priority locale o.priority )) []
                , Table.status (Table.columnId "status") (t settings Status) (\o -> ( Ui.orderTone o.status, Copy.status locale o.status )) []
                ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "customer", "dueOn", "status" ])
            , Table.searchable
            , Table.searchPlaceholder (t settings SearchOrders)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (t settings Orders)
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (t settings NoOrders), EmptyState.description (t settings TryAnotherSearch) ]
            ]
            config.orders
        ]


{-| The list says how it was cut (plan 6.2), with the link that takes the cut away.
-}
windowLine : Config msg -> Html msg
windowLine config =
    case config.window of
        ( days, Just from ) ->
            Layout.row [ Layout.gap 2, Layout.alignCenter ]
                [ Text.caption (t config.settings (WindowLine days (Ui.dateText config.settings from)))
                , Button.view [ Button.ghost, Button.small, Button.onClick config.onAllDates, Button.settings config.settings ] (t config.settings AllDatesLink)
                ]

        _ ->
            Layout.stack [] []
