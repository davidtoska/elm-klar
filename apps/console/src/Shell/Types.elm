module Shell.Types exposing (Auth(..), Model, Msg(..))

{-| The model and messages of Main, kept apart so the shell modules can share them.
-}

import Api
import Api.Session exposing (DemoUser, Session)
import Browser
import Browser.Events
import Browser.Navigation as Nav
import Dict exposing (Dict)
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
import Klar.Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Toast as Toast
import Live
import Page.AcceptInvitation
import Page.SignIn
import Page.SsoLogin
import Pages
import Route exposing (Route)
import Shell.Bell as Bell
import Shell.Palette as Palette
import Time


type Auth
    = Checking
    | SignedOut
    | SignedIn Session


type alias Model =
    { route : Route
    , origin : String
    , query : String
    , settings : Settings
    , shell : AppShell.State Route
    , navKey : Nav.Key
    , auth : Auth
    , seed : String
    , counter : Int
    , zoneKey : String
    , browserZone : Time.Zone
    , demoUsers : List DemoUser
    , signIn : Page.SignIn.Model
    , accept : Page.AcceptInvitation.Model
    , provider : Page.SsoLogin.Model
    , userMenu : Menu.State
    , toasts : Toast.State Msg
    , pages : Pages.Model
    , guard : LeaveGuard.Guard () Route
    , live : Live.State
    , bell : Bell.Model
    , palette : Palette.Model
    , help : ShortcutHelp.State
    , shortcuts : Shortcut.State
    , tenantNames : Dict Int String
    }


type Msg
    = ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | UserMenuMsg Menu.Msg
    | ToastMsg Toast.Msg
    | GotSession (Result Api.Failure Session)
    | SignInMsg Page.SignIn.Msg
    | AcceptMsg Page.AcceptInvitation.Msg
    | ProviderMsg Page.SsoLogin.Msg
    | SignOutClicked
    | GotSignOut (Result Api.Failure ())
    | PagesMsg Pages.Msg
    | GotTime ( Time.Zone, Time.Posix )
    | GotDemoUsers (Result Api.Failure (List DemoUser))
    | SwitchTo String
    | GotSwitch (Result Api.Failure Session)
    | Focused
    | PreferenceSaved (Result Api.Failure ())
    | StopViewing
    | GotStop (Result Api.Failure Int)
    | Reloaded Route (Result Api.Failure Session)
    | Rechecked (Result Api.Failure Session)
    | GotTenantName Int (Result Api.Failure String)
    | Tick Time.Posix
    | LiveToggled
    | VisibilityChanged Browser.Events.Visibility
    | PollTick Time.Posix
    | GotChanges (Result Api.Failure Live.Answer)
    | BellMsg Bell.Msg
    | PaletteMsg Palette.Msg
    | PaletteRun Palette.Action
    | HelpMsg ShortcutHelp.Msg
    | ShortcutMsg Shortcut.Msg
    | OpenPalette
    | OpenHelp
    | KeyGo Char
    | KeyNew
    | KeyEdit
