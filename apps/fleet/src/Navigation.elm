module Navigation exposing (demoMenu, entries, languageToggle)

{-| The side navigation, by role. A driver has Orders and settings only until F13 gives
the driver a run sheet; the others see dashboard, orders and vehicles. Also the language
button of the top bar.
-}

import Api exposing (DemoUser)
import Context exposing (Context)
import Copy
import Copy.Routes as Words
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Icon.Logistics as Logistics
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.SideNav as SideNav
import Route


{-| The other language, one press away from any page: a form that is half filled keeps what
was typed and its labels change.
-}
languageToggle : Context -> (Locale -> msg) -> Html msg
languageToggle ctx toMsg =
    let
        ( other, label ) =
            if ctx.locale == Locale.en then
                ( Locale.nb, "Norsk" )

            else
                ( Locale.en, "English" )
    in
    Button.view [ Button.ghost, Button.small, Button.id "language-toggle", Button.onClick (toMsg other), Button.settings ctx.settings ] label


{-| The user menu of a demo server: the other demo users, one click each (COMMON 1.5).
-}
demoMenu :
    Context
    -> { toMsg : Menu.Msg -> msg, onSwitch : String -> msg, state : Menu.State, others : List DemoUser }
    -> Html msg
demoMenu ctx config =
    Menu.view config.toMsg
        [ Menu.kebab (Copy.switchDemoUser ctx.locale)
        , Menu.alignEnd
        , Menu.settings ctx.settings
        , Menu.items
            (Menu.heading (Copy.switchDemoUser ctx.locale)
                :: List.map (\demo -> Menu.item (demo.name ++ " · " ++ Copy.role ctx.locale demo.role) (config.onSwitch demo.email)) config.others
            )
        ]
        config.state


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
            (List.concat
                [ [ item Route.Dashboard (Copy.dashboard locale) Icon.home
                  , item Route.Orders (Copy.orders locale) Icon.package
                  ]
                , if role == "mechanic" then
                    []

                  else
                    [ item Route.Routes (Words.routes locale) Logistics.route ]
                , [ item Route.Vehicles (Copy.vehicles locale) Icon.truck ]
                ]
            )
        , preferences
        ]
