module Navigation exposing (afterSwitch, chrome, demoMenu, entries, languageToggle, userMenu)

{-| The side navigation, by role. A driver has the run sheet and settings; the others
see dashboard, orders and vehicles. Also the language
button of the top bar.
-}

import Api exposing (DemoUser, User)
import Context exposing (Context)
import Copy
import Copy.Customers as CustomerWords
import Copy.Dispatch as Dispatch
import Copy.Driver as Driver
import Copy.Drivers as DriverWords
import Copy.Exceptions as ExceptionWords
import Copy.Maintenance as MaintenanceWords
import Copy.Plan as Plan
import Copy.Reports as ReportWords
import Copy.Routes as Words
import Copy.Schedule as ScheduleWords
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Date as Date
import Klar.Icon as Icon
import Klar.Icon.Calendar as Calendar
import Klar.Icon.Logistics as Logistics
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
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


{-| The user menu of the shell: only on a demo server that has other demo users to switch to.
-}
userMenu :
    Context
    -> { toMsg : Menu.Msg -> msg, onSwitch : String -> msg, state : Menu.State, users : Maybe (List DemoUser), user : User }
    -> List (AppShell.Attribute msg)
userMenu ctx config =
    if config.user.demo && config.users /= Just [] then
        [ AppShell.userMenu
            (demoMenu ctx
                { toMsg = config.toMsg
                , onSwitch = config.onSwitch
                , state = config.state
                , others = Maybe.withDefault [] config.users |> List.filter (\demo -> demo.email /= config.user.email)
                }
            )
        ]

    else
        []


{-| The brand, the demo banner, the width of the content and the buttons of the top bar.
-}
chrome : Context -> { onLocale : Locale -> msg, onSignOut : msg, live : Html msg, stale : Maybe String } -> List (AppShell.Attribute msg)
chrome ctx config =
    [ AppShell.brand (AppShell.brandLink { name = Copy.appName ctx.locale, href = Route.toPath Route.Dashboard, logo = Just (Icon.sized Icon.Large Icon.truck) })
    , AppShell.banner
        (case config.stale of
            Just notice ->
                Alert.view [ Alert.banner, Alert.tone Theme.Warning, Alert.id "live-stale", Alert.settings ctx.settings ] notice

            Nothing ->
                Text.caption (Copy.demoSynthetic ctx.locale)
        )
    , AppShell.contentMaxWidth 1600
    , AppShell.actions
        [ config.live
        , languageToggle ctx config.onLocale
        , Button.view [ Button.ghost, Button.small, Button.icon Icon.logOut, Button.onClick config.onSignOut, Button.settings ctx.settings ] (Copy.signOut ctx.locale)
        ]
    ]


{-| The addresses a driver may open after the demo switch: the run sheet, an order of it, settings.
-}
afterSwitch : String -> Route.Route -> Route.Route
afterSwitch role route =
    if role == "mechanic" && route == Route.Dashboard then
        Route.Maintenance

    else if role /= "driver" || (List.member (Route.key route) [ "my-route", "orders", "settings", "not-found" ] && route /= Route.Orders) then
        route

    else
        Route.Dashboard


entries : Context -> String -> Maybe Int -> List (SideNav.Entry String msg)
entries ctx role openCount =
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
        [ SideNav.section (Copy.operations locale) [ item Route.MyRoute (Driver.myRoute locale) Logistics.route ]
        , preferences
        ]

    else
        [ SideNav.section (Copy.operations locale)
            (List.concat
                [ if role == "mechanic" then
                    []

                  else
                    [ item Route.Dashboard (Copy.dashboard locale) Icon.home ]
                , [ item Route.Orders (Copy.orders locale) Icon.package ]
                , if role == "mechanic" then
                    []

                  else
                    [ item Route.Routes (Words.routes locale) Logistics.route
                    , item (Route.Plan (Date.fromPosix (Settings.zone ctx.settings) ctx.now |> Date.toIso) Nothing) (Plan.word locale "title") Calendar.calendarDays
                    , item (Route.Dispatch (Date.fromPosix (Settings.zone ctx.settings) ctx.now |> Date.toIso) Nothing) (Dispatch.word locale "title") Icon.columns
                    ]
                , if List.member role [ "admin", "manager", "dispatcher", "viewer" ] then
                    [ item Route.Exceptions (ExceptionWords.title locale) Icon.warning
                        |> (\entry -> Maybe.map (\n -> SideNav.withCount n entry) openCount |> Maybe.withDefault entry)
                    ]

                  else
                    []
                , if List.member role [ "admin", "manager", "dispatcher", "viewer" ] then
                    [ item Route.Customers (CustomerWords.word locale "title") Icon.users ]

                  else
                    []
                , if List.member role [ "admin", "manager", "dispatcher", "mechanic", "viewer" ] then
                    [ item Route.Drivers (DriverWords.word locale "title") Icon.userCheck
                    , item Route.Schedule (ScheduleWords.word locale "title") Calendar.calendarDays
                    ]

                  else
                    []
                , [ item Route.Vehicles (Copy.vehicles locale) Icon.truck ]
                , if List.member role [ "admin", "manager", "mechanic" ] then
                    [ item Route.Maintenance (MaintenanceWords.word locale "title") Icon.wrench ]

                  else
                    []
                , if List.member role [ "admin", "manager", "dispatcher", "viewer" ] then
                    [ item Route.ReportOnTime (ReportWords.word locale "onTimeTitle") Icon.barChart
                    , item Route.ReportFailures (ReportWords.word locale "failuresTitle") Icon.pieChart
                    ]

                  else
                    []
                ]
            )
        , preferences
        ]
