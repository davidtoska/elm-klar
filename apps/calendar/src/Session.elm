module Session exposing (adoptPersonal, forget, signedIn)

{-| Somebody signs in, their own settings arrive, and somebody leaves. Moved out of `Main` (E4).
-}

import Api exposing (User)
import Api.Settings
import App exposing (Auth(..), Model, Msg(..), andThen)
import Away
import Clock
import Enter
import Json.Decode as Decode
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
import Page.Events as Events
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


{-| Nothing of the person who left stays on the page.
-}
forget : Model -> Model
forget model =
    let
        session =
            Work.session model.work + 1
    in
    { model
        | calendar = CalendarState.signedOut model.calendar
        , inbox = Inbox.init
        , permissions = []
        , rooms = RoomsBoard.init
        , roomRequests = RoomRequests.init
        , team = TeamPage.init
        , away = Away.init session
        , notices = Notices.init session
        , toasts = Toast.dismissAll model.toasts
        , people = []
        , work = Work.init session
        , events = Events.init
        , eventPage = EventDetailPage.init
        , palette = Palette.init
        , search = SearchPage.init
        , dashboard = DashboardPage.init
        , peopleList = PeopleList.init
        , person = PersonPage.init
        , settingsPage = SettingsPage.init
        , organization = OrganizationPage.init
        , users = UsersPage.init
        , audit = AuditPage.init
        , roomList = RoomList.init
        , room = RoomPage.init
        , roomEdit = RoomEditPage.init
        , roomSign = RoomSign.init
        , roomDisplay = RoomDisplay.init
        , meetingsReport = MeetingsReport.init
        , roomsReport = RoomsReport.init
        , calendarsPage = CalendarsPage.init
        , bookingList = BookingList.init
        , bookingPage = BookingPage.init
        , bookingWizard = BookingWizard.init
    }


signedIn : User -> Model -> ( Model, Cmd Msg )
signedIn user model =
    let
        ( work, workCmd ) =
            Work.load (Work.session model.work + 1)

        ( calendar, calendarCmd ) =
            Calendar.loadCalendars model.calendar
    in
    ( { model | auth = SignedIn user, preferences = Preferences.untouch model.preferences, calendar = calendar, work = work }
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
