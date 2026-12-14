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
import Klar.Menu as Menu
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Text as Text
import Navigation
import Route exposing (Route)


type alias Config msg =
    { settings : Settings
    , session : Session
    , route : Route
    , shell : AppShell.State Route
    , userMenu : Menu.State
    , toShell : AppShell.Msg -> msg
    , toUserMenu : Menu.Msg -> msg
    , signOut : msg
    , shortcuts : Html.Attribute msg
    , overlays : List (Overlay msg)
    }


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
        , AppShell.actions [ Text.caption (Clock.label config.settings config.session) ]
        , AppShell.userName config.session.user.name
        , AppShell.userRole (Copy.roleName locale config.session.role)
        , AppShell.userMenu
            (Menu.view config.toUserMenu
                [ Menu.kebab (Shell.userMenu locale)
                , Menu.alignEnd
                , Menu.settings config.settings
                , Menu.items [ Menu.item (Shell.signOut locale) config.signOut |> Menu.withIcon Icon.logOut ]
                ]
                config.userMenu
            )
        , AppShell.pageTitle (Route.title locale config.route)
        , AppShell.contentMaxWidth 1400
        , AppShell.shortcuts config.shortcuts
        , AppShell.overlays config.overlays
        ]
        [ page ]
