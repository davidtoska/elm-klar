module Ledger.Chrome exposing (Auth(..), Messages, Parts, Refusal(..), view)

{-| What is drawn around the screens: the checking page, the sign-in page and, for a signed-in
person, the shell with its navigation, top bar and overlays. `Main` owns the state and passes the
parts it needs; this module owns the layout.
-}

import Api.Session
import Browser
import Context
import Copy
import Copy.Shell as Shell
import Demo
import Frame
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Ledger.Content as Content
import Navigation
import Page.SignIn
import Pages
import Route exposing (Route)


type Auth
    = Checking
    | SignedOut
    | SignedIn Api.Session.Session


{-| What the user menu asked for and did not get: the person who was signed in still is, and is told.
-}
type Refusal
    = SignOutFailed Remote.Problem
    | SwitchFailed Remote.Problem


{-| The messages of the application that the drawn parts send.
-}
type alias Messages msg =
    { shell : AppShell.Msg -> msg
    , userMenu : Menu.Msg -> msg
    , signIn : Page.SignIn.Msg -> msg
    , pages : Pages.Msg -> msg
    , frame : Frame.Msg -> msg
    , settings : Content.Mappers msg
    , switchDemoUser : String -> msg
    , signOut : msg
    , refusalRead : msg
    }


{-| The state the drawing reads.
-}
type alias Parts msg =
    { auth : Auth
    , settings : Settings
    , seed : String
    , route : Route
    , shell : AppShell.State Route
    , userMenu : Menu.State
    , demoUsers : List Demo.User
    , signIn : Page.SignIn.Model
    , pages : Pages.Model
    , frame : Frame.Model
    , keys : List (Shortcut.Shortcut msg)
    , leave : Overlay msg
    , refusal : Maybe Refusal
    }


view : Messages msg -> Parts msg -> Browser.Document msg
view map parts =
    let
        locale =
            Settings.locale parts.settings
    in
    { title =
        (case parts.auth of
            SignedIn _ ->
                Route.title locale parts.route

            _ ->
                Shell.signIn locale
        )
            ++ " - "
            ++ Copy.appName locale
    , body =
        [ Klar.stylesheetFor
            (if Content.isPrint parts.route then
                Settings.withMode Theme.Light parts.settings

             else
                parts.settings
            )
        , case parts.auth of
            Checking ->
                Layout.container [ Layout.maxWidth 420, Layout.padding 6 ]
                    [ Text.title (Copy.appName locale)
                    , Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings parts.settings ] (Shell.checkingSession locale)
                    ]

            SignedOut ->
                Html.map map.signIn (Page.SignIn.view parts.settings parts.signIn)

            SignedIn session ->
                if Content.isPrint parts.route && Navigation.mayOpen session.permissions parts.route then
                    -- a document to print: no navigation, light mode (COMMON 1.19)
                    Html.map map.pages (Pages.view (Context.fromSession parts.settings parts.seed session) session.permissions session.user.name parts.route parts.pages)

                else
                    shell map parts session
        ]
    }


shell : Messages msg -> Parts msg -> Api.Session.Session -> Html msg
shell map parts session =
    let
        settings =
            parts.settings

        locale =
            Settings.locale settings
    in
    AppShell.view
        [ AppShell.state map.shell parts.shell
        , AppShell.settings settings
        , AppShell.brand
            (AppShell.brandLink
                { name = Copy.appName locale
                , href = Route.href Route.Dashboard
                , logo = Just (Icon.sized Icon.Large Icon.layers)
                }
            )
        , AppShell.sidebar (AppShell.sideNav map.shell [ SideNav.entries (Navigation.entries settings session.permissions), SideNav.settings settings ] parts.shell)
        , AppShell.userName session.user.name
        , AppShell.userRole (Copy.roleName locale session.user.role)
        , AppShell.userMenu
            (Menu.view map.userMenu
                [ Menu.kebab (Copy.settings locale)
                , Menu.alignEnd
                , Menu.settings settings
                , Menu.items (Demo.menuItem locale map.switchDemoUser session.user.email parts.demoUsers ++ [ Menu.item (Shell.signOut locale) map.signOut |> Menu.withIcon Icon.logOut ])
                ]
                parts.userMenu
            )
        , AppShell.shortcuts (Shortcut.listen (Frame.KeysMsg >> map.frame) parts.keys parts.frame.keys)
        , AppShell.onSearch (map.frame Frame.OpenPalette)
        , AppShell.searchPlaceholder (Shell.search locale)
        , AppShell.actions (List.map (Html.map map.frame) (Frame.actions settings parts.frame))
        , AppShell.banner (viewRefusal settings map.refusalRead parts.refusal)
        , AppShell.pageTitle (Route.title locale parts.route)
        , AppShell.pageKey (Route.kind parts.route)
        , AppShell.contentMaxWidth 1400
        , AppShell.overlays
            (parts.leave
                :: List.map (Overlay.map map.frame) (Frame.overlays settings session.permissions parts.keys parts.frame)
                ++ List.map (Overlay.map map.pages) (Pages.overlays settings parts.pages)
            )
        ]
        [ Content.view map.settings settings parts.seed session parts.route parts.pages parts.frame ]


viewRefusal : Settings -> msg -> Maybe Refusal -> Html msg
viewRefusal settings onDismiss refusal =
    let
        locale =
            Settings.locale settings

        alert title problem =
            Alert.view [ Alert.banner, Alert.tone Theme.Danger, Alert.id "refusal", Alert.title title, Alert.onDismiss onDismiss, Alert.settings settings ]
                (Remote.detail locale problem |> Maybe.withDefault (Remote.title locale problem))
    in
    case refusal of
        Just (SignOutFailed problem) ->
            alert (Shell.signOutFailed locale) problem

        Just (SwitchFailed problem) ->
            alert (Shell.switchFailed locale) problem

        Nothing ->
            Html.text ""
