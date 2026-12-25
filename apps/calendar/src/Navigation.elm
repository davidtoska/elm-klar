module Navigation exposing (entries, keys, navPage, places)

{-| The side navigation: the pages a person may open, with the number of invitations waiting on
the invitations page. The room requests are only listed for those who decide them.
-}

import Copy.Pages as Pages
import Copy.Team
import Klar.Icon as Icon
import Klar.Icon.Calendar as CalendarIcon
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Klar.SideNav as SideNav
import Route exposing (Page(..))


keys : Ids Page
keys =
    Ids.list
        (\page ->
            case page of
                CalendarPage ->
                    "calendar"

                WorkplacePage ->
                    "workplace"

                InvitationsPage ->
                    "invitations"

                ImportPage ->
                    "import"

                EventsPage ->
                    "events"

                RoomsPage ->
                    "rooms"

                TeamPage ->
                    "team"

                RoomRequestsPage ->
                    "room-requests"

                -- Not entries of the navigation: `navPage` stands another page in for them.
                EventPage ->
                    "event"

                EventEditPage ->
                    "event-edit"

                SearchPage ->
                    "search"

                DashboardPage ->
                    "dashboard"

                PeoplePage ->
                    "people"

                PersonPage ->
                    "person"

                SettingsPage ->
                    "settings"

                OrganizationPage ->
                    "organization"

                UsersPage ->
                    "users"

                AuditPage ->
                    "audit"

                RoomListPage ->
                    "room-list"

                RoomPage ->
                    "room"

                RoomEditPage ->
                    "room-edit"

                RoomSignPage ->
                    "room-sign"

                RoomDisplayPage ->
                    "room-display"

                MeetingsReportPage ->
                    "meetings-report"

                RoomsReportPage ->
                    "rooms-report"

                CalendarsPage ->
                    "calendars"

                BookingPagesPage ->
                    "booking-pages"

                BookingPagePage ->
                    "booking-page"

                BookingEditPage ->
                    "booking-edit"

                BookPage ->
                    "book"

                BookManagePage ->
                    "book-manage"

                NotFoundPage ->
                    "not-found"
        )
        [ CalendarPage, DashboardPage, EventsPage, TeamPage, RoomsPage, RoomRequestsPage, PeoplePage, WorkplacePage, InvitationsPage, ImportPage, CalendarsPage, BookingPagesPage, SettingsPage, OrganizationPage, UsersPage, AuditPage, MeetingsReportPage, RoomsReportPage, RoomListPage ]


{-| A page a person may open: its entry in the navigation, in the command palette, and the letter
after `g` that opens it.
-}
type alias Place =
    { page : Page, label : String, href : String, icon : Icon.Icon, key : Maybe Char }


places : { a | permissions : List String, locale : Locale } -> List Place
places config =
    let
        may permission allowed =
            if List.member permission config.permissions then
                [ allowed ]

            else
                []

        place page name href icon key =
            { page = page, label = name config.locale, href = href, icon = icon, key = key }
    in
    List.concat
        [ [ place CalendarPage Pages.calendar "#/" Icon.calendar (Just 'c')
          , place DashboardPage Pages.dashboard "#/dashboard" Icon.dashboard (Just 'd')
          , place EventsPage Pages.events "#/events" Icon.list (Just 'e')
          , place TeamPage Copy.Team.team "#/team" CalendarIcon.calendarRange (Just 't')
          , place RoomsPage Pages.rooms "#/rooms" Icon.building (Just 'r')
          ]
        , may "room.read" (place RoomListPage Pages.roomList "#/rooms/list" Icon.building (Just 'l'))
        , may "room.decide" (place RoomRequestsPage Pages.roomRequests "#/room-requests" Icon.inbox (Just 'q'))
        , [ place PeoplePage Pages.people "#/people" Icon.users (Just 'p')
          , place WorkplacePage Pages.workplace "#/workplace" Icon.briefcase (Just 'w')
          , place InvitationsPage Pages.invitations "#/invitations" Icon.mail (Just 'i')
          ]
        , may "import.run" (place ImportPage Pages.importing "#/import" Icon.upload Nothing)
        , [ place CalendarsPage Pages.calendars "#/calendars" CalendarIcon.calendarDays (Just 'k')
          ]
        , may "booking.manage" (place BookingPagesPage Pages.bookingPages "#/booking-pages" CalendarIcon.calendarPlus (Just 'x'))
        , [ place SettingsPage Pages.settings "#/settings" Icon.settings (Just 's')
          ]
        , may "report.read" (place MeetingsReportPage Pages.meetingsReport "#/reports/meetings" Icon.barChart (Just 'm'))
        , may "report.read" (place RoomsReportPage Pages.roomsReport "#/reports/rooms" Icon.trendUp (Just 'b'))
        , may "org.manage" (place OrganizationPage Pages.organization "#/admin/organization" Icon.sliders (Just 'o'))
        , may "people.manage" (place UsersPage Pages.users "#/admin/users" Icon.lock (Just 'u'))
        , may "audit.read" (place AuditPage Pages.audit "#/audit" Icon.clock (Just 'a'))
        ]


entries : { invitations : Int, permissions : List String, locale : Locale } -> List (SideNav.Entry Page msg)
entries config =
    places config
        |> List.map
            (\place ->
                SideNav.item keys { key = place.page, label = place.label, href = place.href }
                    |> SideNav.withIcon place.icon
                    |> (if place.page == InvitationsPage && config.invitations > 0 then
                            SideNav.withCount config.invitations

                        else
                            identity
                       )
            )


{-| The entry of the side navigation that stands for a page: an event belongs to the events list,
and a page that was not found has none of its own, so the calendar stays marked.
-}
navPage : Page -> Page
navPage current =
    case current of
        EventPage ->
            EventsPage

        EventEditPage ->
            EventsPage

        PersonPage ->
            PeoplePage

        RoomPage ->
            RoomListPage

        RoomEditPage ->
            RoomListPage

        RoomSignPage ->
            RoomListPage

        RoomDisplayPage ->
            RoomListPage

        SearchPage ->
            CalendarPage

        BookingPagePage ->
            BookingPagesPage

        BookingEditPage ->
            BookingPagesPage

        NotFoundPage ->
            CalendarPage

        other ->
            other
