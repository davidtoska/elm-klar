module Frame exposing (Config, view)

{-| The frame of a signed-in page: the brand, the navigation, the clock, the user menu and the
overlays. Main gives it the pieces of its model and the messages to send; it knows no page.
-}

import Api.Session exposing (Session)
import Clock
import Copy
import Copy.Shell as Shell
import Html exposing (Html)
import Html.Attributes
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Text as Text
import Navigation
import Route exposing (Route)
import RouteTitle


type alias Config msg =
    { settings : Settings
    , session : Session
    , route : Route
    , pageKey : String
    , shell : AppShell.State Route
    , userMenu : Menu.State
    , toShell : AppShell.Msg -> msg
    , toUserMenu : Menu.Msg -> msg
    , signOut : msg
    , demoUsers : List Api.Session.DemoUser
    , switchTo : String -> msg
    , shortcuts : Html.Attribute msg
    , overlays : List (Overlay msg)
    , bell : Html msg
    }


{-| With the demo server: "Switch demo user" with the demo users, the signed-in one marked.
-}
switchItems : Locale -> Config msg -> List (Menu.Item msg)
switchItems locale config =
    if config.session.demo && not (List.isEmpty config.demoUsers) then
        [ Menu.submenu (Shell.switchDemoUser locale)
            (List.map
                (\user ->
                    Menu.radioItem (user.name ++ " (" ++ Copy.roleName locale user.role ++ ")") (user.email == config.session.user.email) (config.switchTo user.email)
                )
                config.demoUsers
            )
        , Menu.separator
        ]

    else
        []


view : Config msg -> Html msg -> Html msg
view config page =
    let
        locale =
            Settings.locale config.settings
    in
    AppShell.view
        [ AppShell.state config.toShell config.shell
        , AppShell.settings config.settings
        , AppShell.brand
            (AppShell.brandLink
                { name = Copy.appName locale
                , href = Route.href (Route.home (config.session.guardianId /= Nothing))
                , logo = Just (Icon.sized Icon.Large Icon.home)
                }
            )
        , AppShell.sidebar (AppShell.sideNav config.toShell [ SideNav.entries (Navigation.entries config.settings config.session.permissions), SideNav.settings config.settings ] config.shell)
        , AppShell.actions [ config.bell, Text.caption (Clock.label config.settings config.session) ]
        , AppShell.userName config.session.user.name
        , AppShell.userRole (Copy.roleName locale config.session.role)
        , AppShell.userMenu
            (Menu.view config.toUserMenu
                [ Menu.kebab (Shell.userMenu locale)
                , Menu.alignEnd
                , Menu.settings config.settings
                , Menu.items (switchItems locale config ++ [ Menu.item (Shell.signOut locale) config.signOut |> Menu.withIcon Icon.logOut ])
                ]
                config.userMenu
            )
        , AppShell.pageTitle (RouteTitle.title locale config.route)
        , AppShell.pageKey config.pageKey
        , AppShell.contentMaxWidth 1400
        , AppShell.shortcuts config.shortcuts
        , AppShell.overlays config.overlays
        ]
        [ page ]
