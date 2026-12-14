module Navigation exposing (entries)

{-| The side navigation, by role. A driver has Orders and settings only until F13 gives
the driver a run sheet; the others see dashboard, orders and vehicles.
-}

import Context exposing (t)
import Copy exposing (Key(..))
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Route


entries : Settings.Settings -> String -> List (SideNav.Entry String msg)
entries settings role =
    let
        item route label icon =
            SideNav.item Ids.string { key = Route.key route, label = label, href = Route.toPath route }
                |> SideNav.withIcon icon

        preferences =
            SideNav.section (t settings Administration) [ item Route.Settings (t settings SettingsTitle) Icon.settings ]
    in
    if role == "driver" then
        [ SideNav.section (t settings Operations) [ item Route.Orders (t settings Orders) Icon.package ]
        , preferences
        ]

    else
        [ SideNav.section (t settings Operations)
            [ item Route.Dashboard (t settings Dashboard) Icon.home
            , item Route.Orders (t settings Orders) Icon.package
            , item Route.Vehicles (t settings Vehicles) Icon.truck
            ]
        , preferences
        ]
