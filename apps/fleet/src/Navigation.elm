module Navigation exposing (Refusal(..), afterSwitch, chrome, demoMenu, entries, languageToggle, places, userMenu)

{-| The side navigation, by permission, and the parts of the top bar: the brand, the language
button and the user menu.
-}

import Api exposing (DemoUser, User)
import Context exposing (Context)
import Copy
import Copy.Admin as AdminWords
import Copy.Customers as CustomerWords
import Copy.Dispatch as Dispatch
import Copy.Driver as Driver
import Copy.Drivers as DriverWords
import Copy.Exceptions as ExceptionWords
import Copy.Failure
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
import Klar.Icon.People as People
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Route


{-| What the top bar asked for and did not get: the person who was signed in still is, and is told.
-}
type Refusal
    = SignOutFailed Remote.Problem
    | SwitchFailed Remote.Problem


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
chrome : Context -> { onLocale : Locale -> msg, onSignOut : msg, live : Html msg, stale : Maybe String, refusal : Maybe Refusal, onRefusalRead : msg } -> List (AppShell.Attribute msg)
chrome ctx config =
    let
        refused title problem =
            Alert.view
                [ Alert.banner, Alert.tone Theme.Danger, Alert.id "refusal", Alert.title title, Alert.onDismiss config.onRefusalRead, Alert.settings ctx.settings ]
                (Copy.Failure.text ctx.locale problem)
    in
    [ AppShell.brand (AppShell.brandLink { name = Copy.appName ctx.locale, href = Route.toPath Route.Dashboard, logo = Just (Icon.sized Icon.Large Icon.truck) })
    , AppShell.banner
        (case ( config.refusal, config.stale ) of
            ( Just (SignOutFailed problem), _ ) ->
                refused (Copy.signOutFailed ctx.locale) problem

            ( Just (SwitchFailed problem), _ ) ->
                refused (Copy.switchFailed ctx.locale) problem

            ( Nothing, Just notice ) ->
                Alert.view [ Alert.banner, Alert.tone Theme.Warning, Alert.id "live-stale", Alert.settings ctx.settings ] notice

            ( Nothing, Nothing ) ->
                Text.caption (Copy.demoSynthetic ctx.locale)
        )
    , AppShell.contentMaxWidth 1600
    , AppShell.actions
        [ config.live
        , languageToggle ctx config.onLocale
        , Button.iconOnly [ Button.ghost, Button.small, Button.onClick config.onSignOut, Button.settings ctx.settings ] Icon.logOut (Copy.signOut ctx.locale)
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


{-| A place of the navigation.
-}
type alias Place =
    { route : Route.Route, label : String, icon : Icon.Icon }


{-| The places a person may open, by permission: a place without its read permission is not there. A
driver holds the read permissions only for the own route, so a driver has the run sheet.
-}
sections : Context -> User -> List ( String, List Place )
sections ctx user =
    let
        locale =
            ctx.locale

        today =
            Date.fromPosix (Settings.zone ctx.settings) ctx.now |> Date.toIso

        item permission route label icon =
            if List.member permission user.permissions then
                Just (Place route label icon)

            else
                Nothing

        preferences =
            ( Copy.administration locale, [ Place Route.Settings (Copy.settingsTitle locale) Icon.settings ] )
    in
    if user.role == "driver" then
        [ ( Copy.operations locale, [ Place Route.MyRoute (Driver.myRoute locale) Logistics.route ] )
        , preferences
        ]

    else
        [ ( Copy.operations locale
          , List.filterMap identity
                [ item "report.read" Route.Dashboard (Copy.dashboard locale) Icon.home
                , item "order.read" Route.Orders (Copy.orders locale) Icon.package
                , item "customer.read" Route.Customers (CustomerWords.word locale "title") Icon.users
                , item "route.read" (Route.Plan today Nothing) (Plan.word locale "title") Calendar.calendarDays
                , item "route.read" Route.Routes (Words.routes locale) Logistics.route
                , item "route.read" (Route.Dispatch today Nothing) (Dispatch.word locale "title") Icon.columns
                , item "exception.read" Route.Exceptions (ExceptionWords.title locale) Icon.warning
                ]
          )
        , ( Copy.fleet locale
          , List.filterMap identity
                [ item "maintenance.read" Route.Maintenance (MaintenanceWords.word locale "title") Icon.wrench
                , item "vehicle.read" Route.Vehicles (Copy.vehicles locale) Icon.truck
                , item "driver.read" Route.Drivers (DriverWords.word locale "title") Icon.userCheck
                , item "shift.read" Route.Schedule (ScheduleWords.word locale "title") Calendar.calendarClock
                ]
          )
        , ( Copy.reports locale
          , List.filterMap identity
                [ item "report.read" Route.ReportOnTime (ReportWords.word locale "onTimeTitle") Icon.barChart
                , item "report.read" Route.ReportFailures (ReportWords.word locale "failuresTitle") Icon.pieChart
                , item "report.read" Route.ReportUtilisation (ReportWords.word locale "utilisationTitle") Icon.trendUp
                ]
          )
        , ( AdminWords.word locale "section"
          , List.filterMap identity
                [ item "audit.read" Route.Audit (AdminWords.word locale "auditTitle") Icon.history
                , item "user.admin" Route.AdminUsers (AdminWords.word locale "usersTitle") People.userCog
                , item "user.admin" Route.AdminRoles (AdminWords.word locale "rolesTitle") Icon.shieldCheck
                , item "user.admin" Route.AdminRules (AdminWords.word locale "rulesTitle") Icon.sliders
                ]
          )
        , preferences
        ]
            |> List.filter (Tuple.second >> List.isEmpty >> not)


{-| The places in one list, for the command palette.
-}
places : Context -> User -> List Place
places ctx user =
    sections ctx user |> List.concatMap Tuple.second


{-| The side navigation, with the number of open exceptions.
-}
entries : Context -> User -> Maybe Int -> List (SideNav.Entry String msg)
entries ctx user openCount =
    let
        entry place =
            SideNav.item Ids.string { key = Route.key place.route, label = place.label, href = Route.toPath place.route }
                |> SideNav.withIcon place.icon
                |> (case ( place.route, openCount ) of
                        ( Route.Exceptions, Just count ) ->
                            SideNav.withCount count

                        _ ->
                            identity
                   )
    in
    sections ctx user |> List.map (\( title, some ) -> SideNav.section title (List.map entry some))
