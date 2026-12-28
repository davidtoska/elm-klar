module App exposing
    ( Auth(..), Mark, Model, Msg(..), Source(..)
    , contextOf, contextFor, visitor, anyContext, isSignedIn, working, freshSeed, isOfSession
    , missingPermission, inviteCount, navEntries
    , andThen, withContext, withInbox, withNavigation
    )

{-| The shell's model and messages, and the questions the update and the view both ask of
them. Moved out of `Main` (N9, B25) so `Main` stays under 600 lines.

@docs Auth, Mark, Model, Msg, Source
@docs contextOf, contextFor, visitor, anyContext, isSignedIn, working, freshSeed, isOfSession
@docs missingPermission, inviteCount, navEntries
@docs andThen, withContext, withInbox, withNavigation

-}

import Api exposing (User)
import Away
import Browser
import Browser.Navigation as Nav
import Clock
import Context exposing (Context)
import Dialogs
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
import Klar.Remote exposing (Problem)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.SideNav as SideNav
import Klar.Toast as Toast
import Navigation
import Notices
import Page.Admin.Organization as OrganizationPage
import Page.Admin.Users as UsersPage
import Page.Audit as AuditPage
import Page.Book as BookPage
import Page.BookManage as BookManagePage
import Page.Booking.Detail as BookingPage
import Page.Booking.List as BookingList
import Page.Booking.Wizard as BookingWizard
import Page.Calendar as Calendar
import Page.Calendar.State as CalendarState
import Page.Calendars as CalendarsPage
import Page.Dashboard as DashboardPage
import Page.Event as EventDetailPage
import Page.EventEdit as EventEditPage
import Page.Events as Events
import Page.Import as Import
import Page.Inbox as Inbox
import Page.People.Detail as PersonPage
import Page.People.List as PeopleList
import Page.Reports.Meetings as MeetingsReport
import Page.Reports.Rooms as RoomsReport
import Page.Rooms.Board as RoomsBoard
import Page.Rooms.Detail as RoomPage
import Page.Rooms.Display as RoomDisplay
import Page.Rooms.Edit as RoomEditPage
import Page.Rooms.List as RoomList
import Page.Rooms.Print as RoomSign
import Page.Rooms.Requests as RoomRequests
import Page.Search as SearchPage
import Page.Settings as SettingsPage
import Page.SignIn as SignIn
import Page.Team as TeamPage
import Palette
import Preferences
import Route exposing (Page(..), Route)
import Work



-- MODEL


type Auth
    = Checking
    | SignedOut
    | SignedIn User


{-| Where an answer belongs: the number of sign-ins so far, of those with another person than the one before, and of
the pages opened. `Find a time` is the same visit as its editor.
-}
type alias Mark =
    { person : Int, signIns : Int, visit : Int }


{-| `person` is whose pages the model holds: the one who is signed in, or was when the session ended. `round` counts
the times that everything began again, so that no key of a write is used twice (`freshSeed`).
-}
type alias Model =
    { seed : String
    , round : Int
    , mark : Mark
    , person : Maybe User
    , shell : AppShell.State Page
    , page : Page
    , route : Route
    , key : Nav.Key
    , clock : Clock.Model
    , settings : Settings.Settings
    , userMenu : Menu.State
    , preferences : Preferences.Model
    , auth : Auth
    , signIn : SignIn.Model
    , signingOut : Bool
    , demoUsers : List User
    , role : String
    , permissions : List String
    , people : List User
    , inbox : Inbox.Model
    , toasts : Toast.State Msg
    , work : Work.Model
    , calendar : Calendar.Model
    , dialogs : Dialogs.Model
    , away : Away.Model
    , notices : Notices.Model
    , shortcuts : Shortcut.State
    , import_ : Import.Model
    , events : Events.Model
    , eventsQuery : String
    , eventPage : EventDetailPage.Model
    , eventEdit : EventEditPage.Model
    , rooms : RoomsBoard.Model
    , roomRequests : RoomRequests.Model
    , team : TeamPage.Model
    , palette : Palette.Model
    , search : SearchPage.Model
    , dashboard : DashboardPage.Model
    , peopleList : PeopleList.Model
    , personPage : PersonPage.Model
    , eventMinutes : Int
    , settingsPage : SettingsPage.Model
    , organization : OrganizationPage.Model
    , users : UsersPage.Model
    , audit : AuditPage.Model
    , roomList : RoomList.Model
    , room : RoomPage.Model
    , roomEdit : RoomEditPage.Model
    , roomSign : RoomSign.Model
    , roomDisplay : RoomDisplay.Model
    , meetingsReport : MeetingsReport.Model
    , roomsReport : RoomsReport.Model
    , calendarsPage : CalendarsPage.Model
    , bookingList : BookingList.Model
    , bookingPage : BookingPage.Model
    , bookingWizard : BookingWizard.Model
    , book : BookPage.Model
    , bookManage : BookManagePage.Model
    , address : String
    , keyHelp : ShortcutHelp.State
    , guard : LeaveGuard.Guard Source Route
    }


{-| What can hold unsaved work: the event editor, the working hours of a person, the settings,
the defaults of the organisation, the form of a room and that of a booking page.
-}
type Source
    = EditorSource
    | HoursSource
    | SettingsSource
    | OrganizationSource
    | RoomSource
    | BookingSource



-- MESSAGES


type Msg
    = From Mark Msg
    | ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | ToastMsg Toast.Msg
    | ClockMsg Clock.Msg
    | GotConfig (Result Problem { googleClientId : String, demo : List User })
      -- signing in and out
    | GotMe (Result Problem User)
    | SignInMsg SignIn.Msg
    | SignOut
    | SignedOutDone (Result Problem ())
      -- the session and the person's choices
    | GotSession (Result Problem Api.Session)
    | UserMenuMsg Menu.Msg
    | Choose (Settings.Settings -> Settings.Settings)
    | SavedPreferences (KlarApi.Reply ())
    | GotPeople (Result Problem (List User))
    | InboxMsg Inbox.Msg
    | Reload
    | WorkMsg Work.Msg
    | CalendarMsg Calendar.Msg
    | DialogsMsg Dialogs.Msg
    | AwayMsg Away.Msg
    | OpenAway
    | NoticesMsg Notices.Msg
    | ImportMsg Import.Msg
    | EventsMsg Events.Msg
    | EventMsg EventDetailPage.Msg
    | RoomsMsg RoomsBoard.Msg
    | RoomRequestsMsg RoomRequests.Msg
    | TeamMsg TeamPage.Msg
    | EventEditMsg EventEditPage.Msg
    | ShortcutMsg Shortcut.Msg
      -- from anywhere
    | Visit String
    | OpenPalette String
    | PaletteMsg Palette.Msg
    | OpenKeys String
    | KeysMsg ShortcutHelp.Msg
    | SearchMsg SearchPage.Msg
    | DashboardMsg DashboardPage.Msg
    | PeopleMsg PeopleList.Msg
    | PersonMsg PersonPage.Msg
    | SettingsMsg SettingsPage.Msg
    | OrganizationMsg OrganizationPage.Msg
    | UsersMsg UsersPage.Msg
    | AuditMsg AuditPage.Msg
    | RoomListMsg RoomList.Msg
    | RoomMsg RoomPage.Msg
    | RoomEditMsg RoomEditPage.Msg
    | RoomSignMsg RoomSign.Msg
    | RoomDisplayMsg RoomDisplay.Msg
    | MeetingsReportMsg MeetingsReport.Msg
    | RoomsReportMsg RoomsReport.Msg
    | CalendarsMsg CalendarsPage.Msg
    | BookingListMsg BookingList.Msg
    | BookingPageMsg BookingPage.Msg
    | BookingWizardMsg BookingWizard.Msg
    | BookMsg BookPage.Msg
    | BookManageMsg BookManagePage.Msg
    | SwitchUser User
    | Switched (Result Problem User)



-- QUESTIONS


{-| What every page is given, once someone is signed in.
-}
contextOf : Model -> Maybe Context
contextOf model =
    case model.auth of
        SignedIn user ->
            Just (contextFor user model)

        _ ->
            Nothing


contextFor : User -> Model -> Context
contextFor user model =
    { settings = model.settings
    , user = user
    , zone = model.clock.zone
    , zoneName = model.clock.zoneName
    , now = model.clock.now
    , today = model.clock.today
    , calendars = CalendarState.entries model.calendar
    , people = model.people
    , permissions = model.permissions
    , eventMinutes = model.eventMinutes
    , address = model.address
    , page = model.page
    }


{-| What the pages of a visitor are given, whoever is signed in.
-}
visitor : Model -> Context.Visitor
visitor model =
    { settings = model.settings, now = model.clock.now, address = model.address }


{-| Answers reach the calendar and the dialogs whoever is signed in, as before the split.
-}
anyContext : Model -> Context
anyContext model =
    contextOf model |> Maybe.withDefault (contextFor { name = "", email = "" } model)


isSignedIn : Model -> Bool
isSignedIn model =
    Maybe.map (\_ -> True) (contextOf model) |> Maybe.withDefault False


{-| A seed for the keys of the writes that no earlier page, dialog or person had.
-}
freshSeed : Model -> ( String, Model )
freshSeed model =
    ( model.seed ++ "-" ++ String.fromInt (model.round + 1), { model | round = model.round + 1 } )


{-| What the person who is signed in asked for or did. The rest is the shell's, the sign-in's or a visitor's.
-}
isOfSession : Msg -> Bool
isOfSession msg =
    case msg of
        From _ inner ->
            isOfSession inner

        ShellMsg _ ->
            False

        LinkClicked _ ->
            False

        GuardMsg _ ->
            False

        ToastMsg _ ->
            False

        ClockMsg _ ->
            False

        GotConfig _ ->
            False

        SignInMsg _ ->
            False

        UserMenuMsg _ ->
            False

        ShortcutMsg _ ->
            False

        KeysMsg _ ->
            False

        CalendarMsg inner ->
            not (Calendar.isOfScreen inner)

        BookMsg _ ->
            False

        BookManageMsg _ ->
            False

        _ ->
            True


{-| Signed in and not signing out: a request sent while the sign-out is on its way
would be refused (401).
-}
working : Model -> Bool
working model =
    isSignedIn model && not model.signingOut


{-| The permission a page needs that the person lacks, once the session has said what they have.
-}
missingPermission : Model -> Maybe String
missingPermission model =
    case model.page of
        EventsPage ->
            lacking "calendar.read" model

        TeamPage ->
            lacking "calendar.read" model

        DashboardPage ->
            lacking "calendar.read" model

        EventPage ->
            lacking "calendar.read" model

        PeoplePage ->
            lacking "directory.read" model

        PersonPage ->
            lacking "directory.read" model

        CalendarsPage ->
            lacking "calendar.read" model

        OrganizationPage ->
            lacking "org.manage" model

        UsersPage ->
            lacking "people.manage" model

        AuditPage ->
            lacking "audit.read" model

        MeetingsReportPage ->
            lacking "report.read" model

        RoomsReportPage ->
            lacking "report.read" model

        RoomsPage ->
            lacking "room.read" model

        RoomRequestsPage ->
            lacking "room.decide" model

        RoomListPage ->
            lacking "room.read" model

        RoomPage ->
            lacking "room.read" model

        RoomSignPage ->
            lacking "room.read" model

        RoomDisplayPage ->
            lacking "room.read" model

        RoomEditPage ->
            lacking "room.manage" model

        BookingPagesPage ->
            lacking "booking.manage" model

        BookingPagePage ->
            lacking "booking.manage" model

        BookingEditPage ->
            lacking "booking.manage" model

        EventEditPage ->
            lacking "calendar.write" model

        ImportPage ->
            lacking "import.run" model

        _ ->
            Nothing


lacking : String -> Model -> Maybe String
lacking permission model =
    if List.isEmpty model.permissions || List.member permission model.permissions then
        Nothing

    else
        Just permission


{-| The side navigation for the person, their role and language.
-}
navEntries : Model -> List (SideNav.Entry Page Msg)
navEntries model =
    Navigation.entries { invitations = inviteCount model, permissions = model.permissions, locale = Settings.locale model.settings }


inviteCount : Model -> Int
inviteCount model =
    Inbox.waiting model.inbox + Work.unread model.work



-- STEPS


andThen : (Model -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
andThen f ( model, cmd ) =
    let
        ( next, cmd2 ) =
            f model
    in
    ( next, Cmd.batch [ cmd, cmd2 ] )


{-| For the update of a page. After the session ended the page behind the sign-in still takes the answers to what it
asked for, so that it is not left waiting when the same person comes back.
-}
withContext : Model -> (Context -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withContext model f =
    case ( contextOf model, model.person ) of
        ( Just ctx, _ ) ->
            f ctx

        ( Nothing, Just user ) ->
            f (contextFor user model)

        ( Nothing, Nothing ) ->
            ( model, Cmd.none )


{-| The invitations, and their number in the navigation.
-}
withInbox : Inbox.Model -> Model -> Model
withInbox inbox model =
    withNavigation { model | inbox = inbox }


{-| The navigation follows the count, the permissions and the language.
-}
withNavigation : Model -> Model
withNavigation model =
    { model | shell = AppShell.setPage (navEntries model) (Navigation.navPage model.page) model.shell }
