module Page.Vehicles exposing (Config, view)

{-| The vehicles list on `ServerList`, as the orders list but without a window.
-}

import Api exposing (Vehicle)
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
import Ui


type alias Config msg =
    { settings : Settings.Settings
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
            config.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (t settings Vehicles)
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick config.onReload, Button.settings settings ] (t settings Refresh) ]
            ]
        , Select.view config.statusMsg
            [ Select.label (t settings StatusFilter)
            , Select.placeholder (t settings AllStatuses)
            , Select.clearable
            , Select.options (Ui.statusOptions locale [ "in_service", "workshop", "retired" ])
            , Select.settings settings
            ]
            config.status
        , Ui.exportLink settings (Api.exportUrl "vehicles" (ServerList.query config.vehicles) (ServerList.params config.vehicles))
        , ServerList.viewTable config.toMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .plate
            , Table.columns
                [ Table.text (Table.columnId "plate") (t settings Plate) .plate [ Table.minWidth 120 ]
                , Table.text (Table.columnId "depot") (t settings Depot) .depotName []
                , Table.text (Table.columnId "kind") (t settings Kind) (\v -> Copy.status locale v.kind) []
                , Table.int (Table.columnId "capacity") (t settings Capacity) (\v -> v.capacityG // 1000) [ Table.alignRight ]
                , Table.int (Table.columnId "odometer") (t settings Odometer) .odometerKm [ Table.alignRight ]
                , Table.text (Table.columnId "service") (t settings NextService) (\v -> v.nextDueOn |> Maybe.map (Ui.dateText settings) |> Maybe.withDefault "") []
                , Table.status (Table.columnId "status") (t settings Status) (\v -> ( Ui.vehicleTone v.status, Copy.status locale v.status )) []
                ]
            , Table.sortableColumns (List.map Table.columnId [ "plate", "depot", "kind", "capacity", "odometer", "status" ])
            , Table.searchable
            , Table.searchPlaceholder (t settings SearchVehicles)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (t settings Vehicles)
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (t settings NoVehicles), EmptyState.description (t settings TryAnotherSearch) ]
            ]
            config.vehicles
        ]
