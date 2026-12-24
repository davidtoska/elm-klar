module App exposing
    ( Auth(..), Model, Msg(..), Source(..)
    , contextOf, contextFor, anyContext, isSignedIn, working
    , pageShortcuts, missingPermission, inviteCount, navEntries
    )

{-| The shell's model and messages, and the questions the update and the view both ask of
them. Moved out of `Main` (N9, B25) so `Main` stays under 600 lines.

@docs Auth, Model, Msg, Source
@docs contextOf, contextFor, anyContext, isSignedIn, working
@docs pageShortcuts, missingPermission, inviteCount, navEntries

-}

import Api exposing (User)
import Away
import Browser
import Browser.Navigation as Nav
import Clock
import Context exposing (Context)
import Dialogs
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
import Klar.Remote exposing (Problem)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Toast as Toast
import Navigation
import Notices
import Page.Calendar as Calendar
import Page.Event as EventDetailPage
import Page.EventEdit as EventEditPage
import Page.Events as Events
import Page.Import as Import
import Page.Inbox as Inbox
import Page.Rooms.Board as RoomsBoard
import Page.Rooms.Requests as RoomRequests
import Page.SignIn as SignIn
import Preferences
import Route exposing (Page(..), Route)
import Work



-- MODEL


type Auth
    = Checking
    | SignedOut
    | SignedIn User


type alias Model =
    { shell : AppShell.State Page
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
    , guard : LeaveGuard.Guard Source Route
    }


{-| What can hold unsaved work: the event editor.
-}
type Source
    = EditorSource



-- MESSAGES


type Msg
    = ShellMsg AppShell.Msg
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
    | GotSession (Result Api.Failure Api.Session)
    | UserMenuMsg Menu.Msg
    | Choose (Settings.Settings -> Settings.Settings)
    | SavedPreferences (Result Api.Failure ())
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
    | EventEditMsg EventEditPage.Msg
    | ShortcutMsg Shortcut.Msg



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
    , calendars = Calendar.entries model.calendar
    , people = model.people
    , permissions = model.permissions
    }


{-| Answers reach the calendar and the dialogs whoever is signed in, as before the split.
-}
anyContext : Model -> Context
anyContext model =
    contextOf model |> Maybe.withDefault (contextFor { name = "", email = "" } model)


isSignedIn : Model -> Bool
isSignedIn model =
    Maybe.map (\_ -> True) (contextOf model) |> Maybe.withDefault False


{-| Signed in and not signing out: a request sent while the sign-out is on its way
would be refused (401).
-}
working : Model -> Bool
working model =
    isSignedIn model && not model.signingOut


{-| The keys of the page on screen: the calendar's, or those that answer an invitation.
-}
pageShortcuts : Model -> List (Shortcut.Shortcut Msg)
pageShortcuts model =
    case ( model.page, contextOf model ) of
        ( InvitationsPage, Just ctx ) ->
            Inbox.shortcuts InboxMsg ctx model.inbox

        ( RoomRequestsPage, Just ctx ) ->
            RoomRequests.shortcuts RoomRequestsMsg ctx model.roomRequests

        _ ->
            calendarShortcuts model


{-| The keys of the calendar page (plan section 7): only while it is shown and someone is
signed in. `Shortcut` does not fire them in a field or while a dialog is open.
-}
calendarShortcuts : Model -> List (Shortcut.Shortcut Msg)
calendarShortcuts model =
    if model.page == CalendarPage && isSignedIn model then
        let
            on key label msg =
                Shortcut.shortcut (Shortcut.char key) "Calendar" label (CalendarMsg msg)
        in
        [ on 'c' "Create event" Calendar.OpenNew
        , on 't' "Today" Calendar.GoToday
        , on 'j' "Next period" Calendar.GoNext
        , on 'n' "Next period" Calendar.GoNext
        , on 'k' "Previous period" Calendar.GoPrevious
        , on 'p' "Previous period" Calendar.GoPrevious
        , on 'd' "Day" (Calendar.SetMode "day")
        , on 'x' "Work week" (Calendar.SetMode "workweek")
        , on 'w' "Week" (Calendar.SetMode "week")
        , on 'm' "Month" (Calendar.SetMode "month")
        , on 'a' "Agenda" (Calendar.SetMode "agenda")
        , Shortcut.shortcut (Shortcut.char 'r') "Calendar" "Refresh" Reload
        ]

    else
        []


{-| The permission a page needs that the person lacks, once the session has said what they have.
-}
missingPermission : Model -> Maybe String
missingPermission model =
    case model.page of
        EventsPage ->
            lacking "calendar.read" model

        EventPage ->
            lacking "calendar.read" model

        RoomsPage ->
            lacking "room.read" model

        RoomRequestsPage ->
            lacking "room.decide" model

        EventEditPage ->
            lacking "calendar.write" model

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
