module Types exposing (Flags, Model, Msg(..), Session(..), Source(..), densityFromKey, freshKey, modeFromKey, seed, withUser)

{-| The model and the messages of the application, shared by `Main` (update) and `View`.
The pages own their state; Main holds one field per page and the session.
-}

import Api
import Api.Session as Api
import Browser
import Browser.Navigation as Nav
import Json.Decode as D
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
import Klar.Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Theme as Theme
import Live
import Page.Admin
import Page.Audit
import Page.AutomationRuns
import Page.Customer
import Page.CustomerForm
import Page.CustomerImport
import Page.Customers
import Page.Dashboard
import Page.Help
import Page.Inbox
import Page.Kb
import Page.Macros
import Page.Organisation
import Page.OrganisationForm
import Page.Organisations
import Page.Print
import Page.Reports
import Page.Search
import Page.Settings
import Page.Shifts
import Page.SignIn
import Page.Sla
import Page.Survey
import Page.Ticket
import Page.TicketNew
import Page.Tickets
import Page.Views
import Palette
import Route exposing (Route)
import Time



-- MODEL


{-| What `public/boot.js` hands over: a seed that is new at every page load, the browser's
language, and the preferences text kept in `localStorage` (or null).
-}
type alias Flags =
    { seed : String
    , language : String
    , preferences : Maybe String
    }


type Session
    = Booting
    | SignedOut (Maybe String)
    | SignedIn Api.User


{-| The places that can hold unsaved work: the leave guard asks before the person goes.
-}
type Source
    = TicketFormSource
    | CustomerFormSource
    | OrganisationFormSource
    | ArticleFormSource
    | SlaFormSource


type alias Model =
    { key : Nav.Key
    , route : Route
    , shell : AppShell.State Route
    , settings : Settings
    , clockSkew : Int -- milliseconds the server is ahead of this machine
    , session : Session
    , draftsOf : Maybe Int -- whose unsaved texts are kept, while nobody is signed in
    , signIn : Page.SignIn.Form
    , userMenu : Menu.State
    , demoMenu : Menu.State
    , demoUsers : List Api.DemoUser
    , dashboard : Page.Dashboard.State
    , reports : Page.Reports.State
    , tickets : Page.Tickets.State
    , ticket : Page.Ticket.State
    , customers : Page.Customers.State
    , customer : Page.Customer.State
    , organisations : Page.Organisations.State
    , organisation : Page.Organisation.State
    , organisationForm : Page.OrganisationForm.State
    , inbox : Page.Inbox.State
    , macroPage : Page.Macros.State
    , sla : Page.Sla.State
    , views : Page.Views.State
    , audit : Page.Audit.State
    , admin : Page.Admin.State
    , print : Page.Print.State
    , automationRuns : Page.AutomationRuns.State
    , search : Page.Search.State
    , kb : Page.Kb.State
    , settingsPage : Page.Settings.State
    , palette : Palette.State
    , shortcuts : Shortcut.State
    , newTicket : Page.TicketNew.State
    , customerForm : Page.CustomerForm.State
    , customerImport : Page.CustomerImport.State
    , shifts : Page.Shifts.State
    , guard : LeaveGuard.Guard Source Route
    , survey : Page.Survey.State
    , help : Page.Help.State
    , notice : Maybe ( Theme.Tone, String )
    , live : Live.State
    , pageSeed : String
    , writes : Int
    }


type Msg
    = ShellMsg AppShell.Msg
    | Clock Time.Zone Time.Posix
    | ServerClock Int Time.Posix
    | Tick Time.Posix
    | GotSession (Result Api.Failure Api.User)
    | SignInMsg Page.SignIn.Msg
    | SignOut
    | GotDemoUsers (Result Api.Failure (List Api.DemoUser))
    | SwitchDemo String
    | Switched (Result Api.Failure Api.User)
    | SignedOutDone (Result Api.Failure ())
    | UserMenuMsg Menu.Msg
    | DemoMenuMsg Menu.Msg
    | LiveMsg Live.Msg
    | TicketsMsg Page.Tickets.Msg
    | TicketMsg Page.Ticket.Msg
    | CustomersMsg Page.Customers.Msg
    | CustomerMsg Page.Customer.Msg
    | OrganisationsMsg Page.Organisations.Msg
    | OrganisationMsg Page.Organisation.Msg
    | OrganisationFormMsg Page.OrganisationForm.Msg
    | NewTicketMsg Page.TicketNew.Msg
    | CustomerFormMsg Page.CustomerForm.Msg
    | CustomerImportMsg Page.CustomerImport.Msg
    | ShiftsMsg Page.Shifts.Msg
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | InboxMsg Page.Inbox.Msg
    | MacrosMsg Page.Macros.Msg
    | SlaMsg Page.Sla.Msg
    | ViewsMsg Page.Views.Msg
    | AuditMsg Page.Audit.Msg
    | AdminMsg Page.Admin.Msg
    | PrintMsg Page.Print.Msg
    | AutomationRunsMsg Page.AutomationRuns.Msg
    | SearchMsg Page.Search.Msg
    | KbMsg Page.Kb.Msg
    | SurveyMsg Page.Survey.Msg
    | HelpMsg Page.Help.Msg
    | SettingsMsg Page.Settings.Msg
    | PaletteMsg Palette.Msg
    | OpenPalette
    | OpenHelp
    | FocusSearch
    | SetSingleKeys Bool
    | SetNotificationKind String Bool
    | ShortcutMsg Shortcut.Msg
    | DashboardMsg Page.Dashboard.Msg
    | ReportsMsg Page.Reports.Msg
    | SetLanguage String
    | SetMode String
    | SetDensity String
    | SettingsSaved (Result Api.Failure ())
    | DismissNotice
    | Go Route
    | NoOp


{-| What makes the Idempotency-Keys of this page load different from every other.
-}
seed : Model -> String
seed model =
    "hd" ++ model.pageSeed ++ "-" ++ String.fromInt model.writes


{-| Put the signed-in user's saved preferences (language, mode, density) on the settings.
Without saved preferences the settings stay as they were (the browser's and `localStorage`).
-}
withUser : Api.User -> Settings -> Settings
withUser user settings =
    case user.preferences of
        Just value ->
            D.decodeValue (Settings.preferencesDecoder settings) value |> Result.withDefault settings

        Nothing ->
            settings


modeFromKey : String -> Theme.Mode
modeFromKey key =
    Theme.modeFromKey key |> Maybe.withDefault Theme.System


densityFromKey : String -> Theme.Density
densityFromKey key =
    case key of
        "compact" ->
            Theme.Compact

        "comfortable" ->
            Theme.Comfortable

        _ ->
            Theme.Normal


{-| The key of a write that may be sent again. A fresh one per attempt.
-}
freshKey : Model -> ( String, Model )
freshKey model =
    ( "hd-" ++ model.pageSeed ++ "-" ++ String.fromInt (model.writes + 1), { model | writes = model.writes + 1 } )
