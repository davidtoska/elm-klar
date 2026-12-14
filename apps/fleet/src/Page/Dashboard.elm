module Page.Dashboard exposing (Config, view)

{-| The operations tiles of `GET /api/dashboard`.
-}

import Api exposing (Tiles)
import Context exposing (t)
import Copy exposing (Key(..))
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Stat as Stat


type alias Config msg =
    { settings : Settings.Settings
    , userName : String
    , tiles : Remote Tiles
    , onReload : msg
    }


view : Config msg -> Html msg
view config =
    let
        settings =
            config.settings

        stat label value =
            Stat.view [ Stat.label (t settings label), Stat.int value, Stat.settings settings ]
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t settings Dashboard)
            , PageHeader.subtitle (t settings (WelcomeBack config.userName))
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick config.onReload, Button.settings settings ] (t settings Refresh) ]
            ]
        , Layout.stack []
            (RemoteView.view [ RemoteView.id "dashboard-tiles", RemoteView.onRetry config.onReload, RemoteView.settings settings ]
                config.tiles
                (\tiles ->
                    [ Stat.row
                        [ stat OpenOrders tiles.openOrders
                        , stat OpenExceptions tiles.openExceptions
                        , stat RoutesToday tiles.todayRoutes
                        , stat VehiclesAvailable tiles.vehiclesAvailable
                        , stat VehiclesInMaintenance tiles.vehiclesInMaintenance
                        , stat ServiceDueSoon tiles.serviceDueSoon
                        , Stat.view [ Stat.label (t settings OnTimeRate), Stat.decimal 1 (tiles.onTimeRate * 100), Stat.unit "%", Stat.settings settings ]
                        ]
                    ]
                )
            )
        ]
