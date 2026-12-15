module Navigation exposing (entries)

{-| The side navigation, by role. A driver has Orders and settings only until F13 gives
the driver a run sheet; the others see dashboard, orders and vehicles.
-}

import Context exposing (Context)
import Copy
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.SideNav as SideNav
import Route


entries : Context -> String -> List (SideNav.Entry String msg)
entries ctx role =
    let
        locale =
            ctx.locale

        item route label icon =
            SideNav.item Ids.string { key = Route.key route, label = label, href = Route.toPath route }
                |> SideNav.withIcon icon

        preferences =
            SideNav.section (Copy.administration locale) [ item Route.Settings (Copy.settingsTitle locale) Icon.settings ]
    in
    if role == "driver" then
        [ SideNav.section (Copy.operations locale) [ item Route.Orders (Copy.orders locale) Icon.package ]
        , preferences
        ]

    else
        [ SideNav.section (Copy.operations locale)
            [ item Route.Dashboard (Copy.dashboard locale) Icon.home
            , item Route.Orders (Copy.orders locale) Icon.package
            , item Route.Vehicles (Copy.vehicles locale) Icon.truck
            ]
        , preferences
        ]
