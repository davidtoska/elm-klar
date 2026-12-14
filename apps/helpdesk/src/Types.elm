module Types exposing (Model, Msg(..), Reply, Session(..), SignInForm, freshKey, modeFromKey, seed, withUser)

{-| The model and the messages of the application, shared by `Main` (update) and `View`.
-}

import Api
import Browser.Navigation as Nav
import Klar.AppShell as AppShell
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.PasswordInput as PasswordInput
import Klar.Remote exposing (Remote)
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Theme as Theme
import Page.Audit
import Page.Customers
import Page.Macros
import Page.MyQueue
import Page.NewTicket
import Page.Organisations
import Page.SignIn
import Page.Sla
import Page.Ticket
import Page.TicketEdit
import Page.Views
import Route exposing (Route)
import Time



-- MODEL


type Session
    = Booting
    | SignedOut (Maybe String)
    | SignedIn Api.User


type alias SignInForm =
    Page.SignIn.Form


type alias Reply =
    Page.Ticket.Reply


type alias Model =
    { key : Nav.Key
    , route : Route
    , shell : AppShell.State Route
    , settings : Settings
    , session : Session
    , signIn : SignInForm
    , userMenu : Menu.State
    , demoUsers : List Api.DemoUser
    , macroMenu : Menu.State
    , tickets : ServerList.State Int Api.Ticket
    , queues : Remote (List Api.QueueInfo)
    , dashboard : Remote Api.Dashboard
    , detailId : Int
    , detail : Remote Api.Detail
    , macros : Remote (List Api.Macro)
    , reply : Reply
    , customers : Page.Customers.State
    , organisations : Page.Organisations.State
    , myQueue : Page.MyQueue.State
    , macroPage : Page.Macros.State
    , sla : Page.Sla.State
    , views : Page.Views.State
    , audit : Page.Audit.State
    , shortcuts : Shortcut.State
    , newTicket : Page.NewTicket.State
    , edit : Page.TicketEdit.State
    , notice : Maybe ( Theme.Tone, String )
    , started : Int
    , writes : Int
    }


type Msg
    = ShellMsg AppShell.Msg
    | Clock Time.Zone Time.Posix
    | Tick Time.Posix
    | GotSession (Result Api.Failure Api.User)
    | EmailInput String
    | PasswordMsg PasswordInput.Msg
    | SubmitSignIn
    | DemoSignIn String String
    | SignedInAs (Result Api.Failure Api.User)
    | SignOut
    | GotDemoUsers (Result Api.Failure (List Api.DemoUser))
    | SwitchDemo String
    | Switched (Result Api.Failure Api.User)
    | SignedOutDone (Result Api.Failure ())
    | UserMenuMsg Menu.Msg
    | MacroMenuMsg Menu.Msg
    | TicketsMsg (ServerList.Msg Api.Ticket)
    | GotTickets ServerList.Request (Result Api.Failure (ServerList.Answer Api.Ticket))
    | CustomersMsg Page.Customers.Msg
    | OrganisationsMsg Page.Organisations.Msg
    | NewTicketMsg Page.NewTicket.Msg
    | QueueMsg Page.MyQueue.Msg
    | MacrosMsg Page.Macros.Msg
    | SlaMsg Page.Sla.Msg
    | ViewsMsg Page.Views.Msg
    | AuditMsg Page.Audit.Msg
    | ShortcutMsg Shortcut.Msg
    | EditMsg Page.TicketEdit.Msg
    | GotQueues (Result Api.Failure (List Api.QueueInfo))
    | GotDashboard (Result Api.Failure Api.Dashboard)
    | RetryDashboard
    | GotDetail Int (Result Api.Failure Api.Detail)
    | GotMacros (Result Api.Failure (List Api.Macro))
    | RetryDetail
    | ReplyInput String
    | ReplyInternal Bool
    | SendReply
    | Replied Int (Result Api.Failure Api.Detail)
    | AssignToMe
    | SetStatus String
    | ApplyMacro Int
    | Changed Int (Result Api.Failure Api.Detail)
    | SetLanguage String
    | SetMode String
    | SettingsSaved (Result Api.Failure ())
    | DismissNotice
    | Go Route
    | NoOp


{-| What makes the Idempotency-Keys of this page load different from every other.
-}
seed : Model -> String
seed model =
    "hd" ++ String.fromInt model.started ++ "-" ++ String.fromInt model.writes


{-| Take the language and the look from the signed-in user.
-}
withUser : Api.User -> Settings -> Settings
withUser user settings =
    settings
        |> Settings.withLocale (Locale.fromCode user.language |> Maybe.withDefault Locale.en)
        |> Settings.withMode (modeFromKey user.theme)


modeFromKey : String -> Theme.Mode
modeFromKey key =
    Theme.modeFromKey key |> Maybe.withDefault Theme.System


{-| The key of a write that may be sent again. A fresh one per attempt.
-}
freshKey : Model -> ( String, Model )
freshKey model =
    ( "hd-" ++ String.fromInt model.started ++ "-" ++ String.fromInt (model.writes + 1), { model | writes = model.writes + 1 } )
