module Page.Dashboard exposing (Config, view)

{-| The operations tiles of `GET /api/dashboard`.
-}

import Api exposing (Tiles)
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat


type alias Config msg =
    { context : Context
    , userName : String
    , tiles : Remote Tiles
    , onReload : msg
    }


view : Config msg -> Html msg
view config =
    let
        settings =
            config.context.settings

        locale =
            config.context.locale

        stat field value =
            Stat.view [ Stat.label (Copy.tile locale field), Stat.int value, Stat.settings settings ]
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.dashboard locale)
            , PageHeader.subtitle (Copy.welcomeBack locale config.userName)
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick config.onReload, Button.settings settings ] (Copy.refresh locale) ]
            ]
        , Layout.stack []
            (RemoteView.view [ RemoteView.id "dashboard-tiles", RemoteView.onRetry config.onReload, RemoteView.settings settings ]
                config.tiles
                (\tiles ->
                    [ Stat.row
                        [ stat "openOrders" tiles.openOrders
                        , stat "openExceptions" tiles.openExceptions
                        , stat "todayRoutes" tiles.todayRoutes
                        , stat "vehiclesAvailable" tiles.vehiclesAvailable
                        , stat "vehiclesInMaintenance" tiles.vehiclesInMaintenance
                        , stat "serviceDueSoon" tiles.serviceDueSoon
                        , Stat.view [ Stat.label (Copy.tile locale "onTimeRate"), Stat.decimal 1 (tiles.onTimeRate * 100), Stat.unit "%", Stat.settings settings ]
                        ]
                    ]
                )
            )
        ]
