module Shell.Types exposing (Auth(..), Model, Msg(..))

{-| The model and messages of Main, kept apart so the shell modules can share them.
-}

import Api.Session exposing (DemoUser, Session)
import Browser
import Browser.Events
import Browser.Navigation as Nav
import Dict exposing (Dict)
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
import Klar.Remote as Remote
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


{-| `keys` are those of the shell's own writes (a preference, the sign-out, the end of a support view), and
the bell has its own. `resume` is the person whose session ended by itself, whose draft is kept for them,
and `session` counts the people who have used the page (see `Main.update`).
-}
type alias Model =
    { route : Route
    , origin : String
    , query : String
    , settings : Settings
    , browser : Settings
    , shell : AppShell.State Route
    , navKey : Nav.Key
    , auth : Auth
    , seed : String
    , counter : Int
    , keys : KlarApi.Keys
    , resume : Maybe Int
    , session : Int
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
    = From Int Msg
    | ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | UserMenuMsg Menu.Msg
    | ToastMsg Toast.Msg
    | GotSession (Result Remote.Problem Session)
    | SignInMsg Page.SignIn.Msg
    | AcceptMsg Page.AcceptInvitation.Msg
    | ProviderMsg Page.SsoLogin.Msg
    | SignOutClicked
    | GotSignOut (KlarApi.Reply ())
    | PagesMsg Pages.Msg
    | GotTime ( Time.Zone, Time.Posix )
    | GotDemoUsers (Result Remote.Problem (List DemoUser))
    | SwitchTo String
    | GotSwitch (Result Remote.Problem Session)
    | Focused
    | PreferenceSaved (KlarApi.Reply ())
    | StopViewing
    | GotStop (KlarApi.Reply Int)
    | Reloaded Route (Result Remote.Problem Session)
    | Rechecked (Result Remote.Problem Session)
    | GotTenantName Int (Result Remote.Problem String)
    | Tick Time.Posix
    | LiveToggled
    | VisibilityChanged Browser.Events.Visibility
    | PollTick Time.Posix
    | GotChanges (Result Remote.Problem Live.Answer)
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
