module Page.Vehicles exposing (Config, view)

{-| The vehicles list on `ServerList`, as the orders list but without a window.
-}

import Api exposing (Vehicle)
import Context exposing (Context)
import Copy
import Copy.Orders as Words
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Table as Table
import Ui


type alias Config msg =
    { context : Context
    , vehicles : ServerList.State Int Vehicle
    , status : Select.State String
    , toMsg : ServerList.Msg Vehicle -> msg
    , statusMsg : Select.Msg String -> msg
    , onReload : msg
    }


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
            [ PageHeader.title (Copy.vehicles locale)
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick config.onReload, Button.settings settings ] (Copy.refresh locale) ]
            ]
        , Select.view config.statusMsg
            [ Select.label (Words.statusFilter locale)
            , Select.placeholder (Words.allStatuses locale)
            , Select.clearable
            , Select.options (Ui.statusOptions locale [ "in_service", "workshop", "retired" ])
            , Select.settings settings
            ]
            config.status
        , Ui.exportLink config.context (Api.exportUrl "vehicles" (ServerList.query config.vehicles) (ServerList.params config.vehicles))
        , ServerList.viewTable config.toMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .plate
            , Table.columns
                [ Table.text (Table.columnId "plate") (Words.plate locale) .plate [ Table.minWidth 120 ]
                , Table.text (Table.columnId "depot") (Words.depot locale) .depotName []
                , Table.text (Table.columnId "kind") (Words.kind locale) (\v -> Copy.status locale v.kind) []
                , Table.int (Table.columnId "capacity") (Words.capacity locale) (\v -> v.capacityG // 1000) [ Table.alignRight ]
                , Table.int (Table.columnId "odometer") (Words.odometer locale) .odometerKm [ Table.alignRight ]
                , Table.text (Table.columnId "service") (Words.nextService locale) (\v -> v.nextDueOn |> Maybe.map (Ui.dateText settings) |> Maybe.withDefault "") []
                , Table.status (Table.columnId "status") (Copy.statusLabel locale) (\v -> ( Ui.vehicleTone v.status, Copy.status locale v.status )) []
                ]
            , Table.sortableColumns (List.map Table.columnId [ "plate", "depot", "kind", "capacity", "odometer", "status" ])
            , Table.searchable
            , Table.searchPlaceholder (Words.searchVehicles locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (Copy.vehicles locale)
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Words.noVehicles locale), EmptyState.description (Words.tryAnotherSearch locale) ]
            ]
            config.vehicles
        ]
