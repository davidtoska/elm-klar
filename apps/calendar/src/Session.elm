module Session exposing (adoptPersonal, forget, signedIn)

{-| Somebody signs in, their own settings arrive, and somebody leaves. Moved out of `Main` (E4).
-}

import Api exposing (User)
import Api.Settings
import App exposing (Auth(..), Model, Msg(..), Source(..), andThen, freshSeed)
import Away
import Clock
import Dialogs
import Enter
import Json.Decode as Decode
import Klar.LeaveGuard as LeaveGuard
import Klar.Toast as Toast
import Notices
import Page.Admin.Organization as OrganizationPage
import Page.Admin.Users as UsersPage
import Page.Audit as AuditPage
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
import Page.Team as TeamPage
import Palette
import Preferences
import Route exposing (Page(..))
import Work


{-| The person's own settings: the length of a new event, the calendar's view and week, and the
clock of the zone they chose.
-}
adoptPersonal : Decode.Value -> Model -> ( Model, Cmd Msg )
adoptPersonal value model =
    case Decode.decodeValue Api.Settings.personal value of
        Ok personal ->
            let
                ( calendar, calendarCmd ) =
                    Calendar.adopt model.clock.zoneName personal model.calendar

                ( clock, clockCmd ) =
                    Clock.choose personal.settings.zone model.clock
            in
            ( { model | eventMinutes = Api.Settings.eventMinutes personal personal.settings.minutes, calendar = calendar, clock = clock }
            , Cmd.batch
                [ Cmd.map CalendarMsg calendarCmd
                , Cmd.map ClockMsg clockCmd
                , if model.page == CalendarPage && not model.calendar.opened then
                    -- The first settings of a sign-in say which view is open, and so whether it has hours.
                    Cmd.map CalendarMsg (Calendar.scrollToMorning calendar)

                  else
                    Cmd.none
                ]
            )
                |> andThen
                    (\next ->
                        if next.eventMinutes == model.eventMinutes then
                            ( next, Cmd.none )

                        else
                            Enter.newEvent next
                    )

        Err _ ->
            ( model, Cmd.none )


{-| Nothing of the person who left stays on the page, and no write of the next one has a key of theirs.
-}
forget : Model -> Model
forget before =
    let
        session =
            Work.session before.work + 1

        ( seed, model ) =
            freshSeed before
    in
    { model
        | person = Nothing
        , signingOut = False
        , guard = List.foldl (\source guard -> LeaveGuard.setDirty source False guard) model.guard [ EditorSource, HoursSource, SettingsSource, OrganizationSource, RoomSource, BookingSource ]
        , preferences = Preferences.init seed
        , role = ""
        , eventMinutes = 30
        , dialogs = Dialogs.init seed
        , import_ = Import.init
        , eventEdit = EventEditPage.init seed
        , calendar = CalendarState.signedOut seed model.calendar
        , inbox = Inbox.init seed
        , permissions = []
        , rooms = RoomsBoard.init seed
        , roomRequests = RoomRequests.init seed
        , team = TeamPage.init seed
        , away = Away.init seed
        , notices = Notices.init seed
        , toasts = Toast.dismissAll model.toasts
        , people = []
        , work = Work.init seed session
        , events = Events.init seed
        , eventPage = EventDetailPage.init seed
        , palette = Palette.init
        , search = SearchPage.init
        , dashboard = DashboardPage.init
        , peopleList = PeopleList.init
        , personPage = PersonPage.init seed
        , settingsPage = SettingsPage.init seed
        , organization = OrganizationPage.init seed
        , users = UsersPage.init seed
        , audit = AuditPage.init
        , roomList = RoomList.init seed
        , room = RoomPage.init seed
        , roomEdit = RoomEditPage.init seed
        , roomSign = RoomSign.init
        , roomDisplay = RoomDisplay.init seed
        , meetingsReport = MeetingsReport.init
        , roomsReport = RoomsReport.init
        , calendarsPage = CalendarsPage.init seed
        , bookingList = BookingList.init seed
        , bookingPage = BookingPage.init seed
        , bookingWizard = BookingWizard.init seed
    }


{-| Somebody signed in. The person whose session ended finds the page as it was left; for anybody else everything
begins again, and what was asked for before is not theirs (`App.Mark`).
-}
signedIn : User -> Model -> ( Model, Cmd Msg )
signedIn user before =
    let
        same =
            Maybe.map .email before.person == Just user.email

        ( seed, model ) =
            freshSeed
                (if same then
                    before

                 else
                    forget before
                )

        ( work, workCmd ) =
            Work.load seed (Work.session model.work + 1)

        mark =
            { signIns = model.mark.signIns + 1
            , visit = model.mark.visit
            , person =
                if same then
                    model.mark.person

                else
                    model.mark.person + 1
            }

        ( calendar, calendarCmd ) =
            Calendar.loadCalendars model.calendar
    in
    ( { model | auth = SignedIn user, person = Just user, mark = mark, signingOut = False, preferences = Preferences.untouch model.preferences, calendar = calendar, work = work }
    , Cmd.batch
        [ Api.session GotSession
        , Cmd.map CalendarMsg calendarCmd
        , Api.people GotPeople
        , Cmd.map WorkMsg workCmd
        , Cmd.map NoticesMsg Notices.start
        ]
    )
        |> andThen Enter.inbox
        |> andThen
            (\next ->
                if next.page == InvitationsPage then
                    ( next, Cmd.none )

                else
                    Enter.route False next
            )
