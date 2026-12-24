module Klar.AppShell.Types exposing (..)

{-| The internal records of `Klar.AppShell` that do not mention `Attribute`, `State` or `Msg`. Not exposed.
-}

import Browser.Navigation as Nav
import Html exposing (Html)
import Klar.AppShell.Address as Address
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Theme exposing (Density(..))
import Url exposing (Url)


{-| What `state` sets. It is kept apart and put on top of the other attributes after
they are folded, so that an `id` or a `drawerOpen` later in the list cannot pull the
frame away from the `State`.
-}
type alias StateParts msg =
    { id : String
    , collapsed : Bool
    , drawerOpen : Bool
    , onToggleSidebar : msg
    , onToggleDrawer : msg
    , onCloseDrawer : msg
    , onSkip : msg
    , onSidebarLinkKey : String -> msg
    , tipsHidden : Bool
    , onTipsHidden : Bool -> msg
    , focusWatch : Maybe Int
    , onFocusLost : msg
    , takingFocus : Bool
    , onFocusTakenFrom : String -> msg
    }


type alias Config msg =
    { fromState : Maybe (StateParts msg)
    , onSidebarLinkKey : Maybe (String -> msg)
    , pageTitle : String
    , id : String
    , brand : Maybe (Html msg)
    , sidebar : Maybe (Html msg)
    , collapsed : Bool
    , drawerOpen : Bool
    , onToggleSidebar : Maybe msg
    , onToggleDrawer : Maybe msg
    , onCloseDrawer : Maybe msg
    , onSearch : Maybe msg
    , searchPlaceholder : Maybe String
    , searchShortcut : Shortcut.Keys
    , actions : List (Html msg)
    , userName : Maybe String
    , userRole : Maybe String
    , userAvatar : Maybe (Html msg)
    , userMenu : Maybe (Html msg)
    , banner : Maybe (Html msg)
    , contentMaxWidth : Maybe Int
    , contentPadding : Int
    , pageKey : Maybe String
    , overlays : List (Overlay msg)
    , height : Maybe Int
    , width : Maybe Int
    , onSkip : Maybe msg
    , onStrayDrop : Maybe msg
    , shortcuts : Maybe (Html.Attribute msg)
    , locale : Locale
    , shared : Settings
    , density : Density
    }


{-| Puts the parts of the `State` on top of a folded `Config`.
-}
applyState : Config msg -> Config msg
applyState folded =
    case folded.fromState of
        Just parts ->
            { folded
                | id = parts.id
                , collapsed = parts.collapsed
                , drawerOpen = parts.drawerOpen
                , onToggleSidebar = Just parts.onToggleSidebar
                , onToggleDrawer = Just parts.onToggleDrawer
                , onCloseDrawer = Just parts.onCloseDrawer
                , onSkip = Just parts.onSkip
                , onSidebarLinkKey = Just parts.onSidebarLinkKey
            }

        Nothing ->
            folded


defaults : Config msg
defaults =
    { fromState = Nothing
    , onSidebarLinkKey = Nothing
    , pageTitle = ""
    , id = "klar-app-shell"
    , brand = Nothing
    , sidebar = Nothing
    , collapsed = False
    , drawerOpen = False
    , onToggleSidebar = Nothing
    , onToggleDrawer = Nothing
    , onCloseDrawer = Nothing
    , onSearch = Nothing
    , searchPlaceholder = Nothing
    , searchShortcut = Shortcut.mod (Shortcut.char 'k')
    , actions = []
    , userName = Nothing
    , userRole = Nothing
    , userAvatar = Nothing
    , userMenu = Nothing
    , banner = Nothing
    , contentMaxWidth = Nothing
    , contentPadding = 6
    , pageKey = Nothing
    , overlays = []
    , height = Nothing
    , width = Nothing
    , onSkip = Nothing
    , onStrayDrop = Nothing
    , shortcuts = Nothing
    , locale = Locale.default
    , shared = Settings.default
    , density = Normal
    }


type alias Inner page =
    { id : String
    , key : Nav.Key
    , url : Url
    , sideNav : SideNav.State page
    , current : Maybe page
    , collapsed : Bool
    , drawerOpen : Bool

    -- The link of the side menu that Enter was pressed on, before its click: when
    -- that link is followed, focus stays on it instead of going to the content.
    , enterOn : Maybe Url

    -- Where focus goes when the next new page arrives (see Address.Landing).
    , landing : Address.Landing

    -- Escape hid the tooltips (WCAG 1.4.13): until the pointer moves or focus moves.
    , tipsHidden : Bool

    -- A new page arrived and focus was left where it was (Address.WatchFocus): while
    -- this is `Just n`, the shell draws its focus guard, and focus that is on the body
    -- (nothing focused, or the focused element went with the old page) goes to the
    -- content. `n` tells the timer that ends this watch from an older one.
    , focusWatch : Maybe Int
    , focusWatches : Int

    -- The watch is sending focus to the content. If something on the page got focus in the
    -- same frame, the content area reports what it took it from, and that gets it back.
    , takingFocus : Bool
    }
