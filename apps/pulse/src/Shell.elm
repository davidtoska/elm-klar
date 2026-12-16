module Shell exposing (Messages, Parts, frame, mapParts, navigation, paletteSections, plain, shortcuts)

{-| What the shell offers: the side menu by permission, the keyboard shortcuts and the palette's sections.
Main gives the messages, so this module holds no state.
-}

import Api.Catalogue exposing (ServiceRow)
import Context exposing (Context)
import Copy
import Copy.Alerts as Alerts
import Copy.Incidents as Incidents
import Copy.Logs as Logs
import Copy.Observe as Observe
import Html exposing (Html)
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.CommandPalette as CommandPalette
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Toast as Toast
import Palette
import Route exposing (Route)


type alias Messages msg =
    { openPalette : msg
    , openHelp : msg
    , signOut : msg
    , go : Route -> msg
    , shell : AppShell.Msg -> msg
    , palette : Palette.Msg -> msg
    , help : ShortcutHelp.Msg -> msg
    , toast : Toast.Msg -> msg
    , shortcut : Shortcut.Msg -> msg
    }


shortcuts : Settings -> Messages msg -> List (Shortcut.Shortcut msg) -> List (Shortcut.Shortcut msg)
shortcuts settings messages pageKeys =
    let
        l =
            Settings.locale settings

        goTo letter route label =
            Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char letter ]) (Copy.helpGroupNavigation l) label (messages.go route)
    in
    [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (Copy.helpGroupNavigation l) (Copy.openPalette l) messages.openPalette
        |> Shortcut.inInputs
    , goTo 'h' Route.Home (Observe.goToOverview l)
    , goTo 's' Route.Services (Copy.goToServices l)
    , goTo 'i' Route.Incidents (Incidents.goToIncidents l)
    , goTo 'p' Route.Settings (Copy.goToSettings l)
    , Shortcut.shortcut (Shortcut.char '?') (Copy.helpGroupGeneral l) (Copy.showShortcuts l) messages.openHelp
    ]
        ++ pageKeys


navigation : Context -> List (SideNav.Entry String msg)
navigation ctx =
    let
        l =
            Settings.locale ctx.settings

        item route label icon =
            SideNav.item Ids.string { key = Route.key route, label = label, href = Route.href route }
                |> SideNav.withIcon icon
    in
    [ SideNav.section (Copy.operations l)
        (List.concat
            [ if ctx.can "service.read" then
                [ item Route.Home (Observe.navOverview l) Icon.activity, item Route.Services (Copy.navServices l) Icon.server ]

              else
                []
            , if ctx.can "incident.read" then
                [ item Route.Incidents (Incidents.navIncidents l) Icon.alertOctagon ]

              else
                []
            , if ctx.can "oncall.read" then
                [ item Route.OnCall (Route.title l Route.OnCall) Icon.phone ]

              else
                []
            , if ctx.can "logs.read" then
                [ item Route.Logs (Logs.navLogs l) Icon.fileText ]

              else
                []
            , if ctx.can "alert.read" then
                [ item Route.AlertRules (Alerts.navRules l) Icon.bell, item Route.Silences (Alerts.navSilences l) Icon.pause ]

              else
                []
            , if ctx.can "simulator.inject" then
                [ item Route.Simulator (Observe.navSimulator l) Icon.zap ]

              else
                []
            ]
        )
    , SideNav.section (Copy.account l) [ item Route.Settings (Copy.navSettings l) Icon.settings ]
    ]


paletteSections : Context -> Messages msg -> Remote (List ServiceRow) -> List (CommandPalette.Section msg)
paletteSections ctx messages hits =
    let
        l =
            Settings.locale ctx.settings
    in
    [ CommandPalette.section (Copy.helpGroupNavigation l)
        ([ CommandPalette.item (Observe.goToOverview l) (messages.go Route.Home) |> CommandPalette.withIcon Icon.activity ]
            ++ (if ctx.can "simulator.inject" then
                    [ CommandPalette.item (Observe.goToSimulator l) (messages.go Route.Simulator) |> CommandPalette.withIcon Icon.zap ]

                else
                    []
               )
            ++ (if ctx.can "incident.read" then
                    [ CommandPalette.item (Incidents.goToIncidents l) (messages.go Route.Incidents) |> CommandPalette.withIcon Icon.alertOctagon ]

                else
                    []
               )
            ++ [ CommandPalette.item (Copy.goToServices l) (messages.go Route.Services) |> CommandPalette.withIcon Icon.server
               , CommandPalette.item (Copy.goToSettings l) (messages.go Route.Settings) |> CommandPalette.withIcon Icon.settings
               , CommandPalette.item (Copy.signOut l) messages.signOut |> CommandPalette.withIcon Icon.logOut
               , CommandPalette.item (Copy.showShortcuts l) messages.openHelp |> CommandPalette.withIcon Icon.keyboard
               ]
        )
    , CommandPalette.remote (Copy.searchServices l)
        (Remote.map (List.map (\row -> CommandPalette.item row.name (messages.go (Route.Service row.key)) |> CommandPalette.withDescription row.key)) hits)
    ]


type alias Parts msg =
    { shell : AppShell.State String
    , route : Route
    , palette : CommandPalette.State
    , hits : Remote (List ServiceRow)
    , help : ShortcutHelp.State
    , toasts : Toast.State msg
    , shortcuts : Shortcut.State
    , pageKeys : List (Shortcut.Shortcut msg)
    , overlays : List (Overlay msg)
    , live : Html msg
    , paged : Maybe (Html msg)
    , bell : Html msg
    , header : Html msg
    , body : Html msg
    }


{-| The signed-in frame: top bar, side menu, the page, and the overlays (palette, shortcut sheet, toasts)
that belong to the shell.
-}
frame : Context -> Messages msg -> Parts msg -> Html msg
frame ctx messages parts =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        listing =
            shortcuts settings messages parts.pageKeys
    in
    AppShell.view
        [ AppShell.state messages.shell parts.shell
        , AppShell.settings settings
        , AppShell.brand (AppShell.brandLink { name = "Pulse", href = Route.href Route.Home, logo = Just (Icon.sized Icon.Large Icon.activity) })
        , AppShell.userName ctx.user.name
        , AppShell.userRole (Copy.roleName l ctx.user.role)
        , AppShell.sidebar (AppShell.sideNav messages.shell [ SideNav.entries (navigation ctx), SideNav.settings settings ] parts.shell)
        , AppShell.pageTitle (Route.title l parts.route)
        , AppShell.banner (Layout.stack [] (List.filterMap identity [ parts.paged, Just (Text.caption (Copy.demoBanner l)) ]))
        , AppShell.contentMaxWidth 1600
        , AppShell.onSearch messages.openPalette
        , AppShell.searchPlaceholder (Copy.searchHint l)
        , AppShell.searchShortcut (Shortcut.mod (Shortcut.char 'k'))
        , AppShell.shortcuts (Shortcut.listen messages.shortcut listing parts.shortcuts)
        , AppShell.actions
            [ parts.live
            , parts.bell
            , Button.view [ Button.ghost, Button.small, Button.icon Icon.logOut, Button.id "sign-out", Button.onClick messages.signOut, Button.settings settings ] (Copy.signOut l)
            ]
        , AppShell.overlays
            (parts.overlays
                ++ [ CommandPalette.view (Palette.Inner >> messages.palette)
                        [ CommandPalette.sections (paletteSections ctx messages parts.hits)
                        , CommandPalette.placeholder (Copy.palettePlaceholder l)
                        , CommandPalette.settings settings
                        ]
                        parts.palette
                   , ShortcutHelp.view messages.help [ ShortcutHelp.title (Copy.skipHelp l), ShortcutHelp.settings settings ] listing parts.help
                   , Toast.view messages.toast [ Toast.settings settings ] parts.toasts
                   ]
            )
        ]
        [ Layout.stack [ Layout.gap 4 ] [ parts.header, parts.body ] ]


mapParts : (a -> msg) -> { header : Html a, body : Html a, overlays : List (Overlay a) } -> { header : Html msg, body : Html msg, overlays : List (Overlay msg) }
mapParts toMsg parts =
    { header = Html.map toMsg parts.header, body = Html.map toMsg parts.body, overlays = List.map (Overlay.map toMsg) parts.overlays }


plain : { header : Html msg, body : Html msg } -> { header : Html msg, body : Html msg, overlays : List (Overlay msg) }
plain parts =
    { header = parts.header, body = parts.body, overlays = [] }
