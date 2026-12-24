module Navigation exposing (entries, keys, places)

{-| The side navigation: the pages a person may open, with the number of invitations waiting on
the invitations page. The room requests are only listed for those who decide them.
-}

import Klar.Icon as Icon
import Klar.Icon.Calendar as CalendarIcon
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale exposing (Locale)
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

                RoomRequestsPage ->
                    "room-requests"

                -- Not entries of the navigation: `Route.navPage` stands another page in for them.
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

                MeetingsReportPage ->
                    "meetings-report"

                RoomsReportPage ->
                    "rooms-report"

                CalendarsPage ->
                    "calendars"

                NotFoundPage ->
                    "not-found"
        )
        [ CalendarPage, DashboardPage, EventsPage, RoomsPage, RoomRequestsPage, PeoplePage, WorkplacePage, InvitationsPage, ImportPage, CalendarsPage, SettingsPage, OrganizationPage, UsersPage, AuditPage, MeetingsReportPage, RoomsReportPage, RoomListPage ]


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

        place page en nb href icon key =
            { page = page, label = Locale.pick config.locale { en = en, nb = nb }, href = href, icon = icon, key = key }
    in
    List.concat
        [ [ place CalendarPage "Calendar" "Kalender" "#/" Icon.calendar (Just 'c')
          , place DashboardPage "Dashboard" "Dashbord" "#/dashboard" Icon.dashboard (Just 'd')
          , place EventsPage "Events" "Hendelser" "#/events" Icon.list (Just 'e')
          , place RoomsPage "Rooms" "Rom" "#/rooms" Icon.building (Just 'r')
          ]
        , may "room.read" (place RoomListPage "Room list" "Romliste" "#/rooms/list" Icon.building (Just 'l'))
        , may "room.decide" (place RoomRequestsPage "Room requests" "Romforespørsler" "#/room-requests" Icon.inbox (Just 'q'))
        , [ place PeoplePage "People" "Personer" "#/people" Icon.users (Just 'p')
          , place WorkplacePage "Company workspace" "Bedriftsområde" "#/workplace" Icon.briefcase (Just 'w')
          , place InvitationsPage "Invitations" "Invitasjoner" "#/invitations" Icon.mail (Just 'i')
          , place ImportPage "Connections and import" "Tilkoblinger og import" "#/import" Icon.upload Nothing
          , place CalendarsPage "Calendars" "Kalendere" "#/calendars" CalendarIcon.calendarDays (Just 'k')
          , place SettingsPage "Settings" "Innstillinger" "#/settings" Icon.settings (Just 's')
          ]
        , may "report.read" (place MeetingsReportPage "Meeting load" "Møtebelastning" "#/reports/meetings" Icon.barChart (Just 'm'))
        , may "report.read" (place RoomsReportPage "Room utilisation" "Rombruk" "#/reports/rooms" Icon.trendUp (Just 'b'))
        , may "org.manage" (place OrganizationPage "Organisation" "Organisasjon" "#/admin/organization" Icon.sliders (Just 'o'))
        , may "people.manage" (place UsersPage "Users and roles" "Brukere og roller" "#/admin/users" Icon.lock (Just 'u'))
        , may "audit.read" (place AuditPage "Audit log" "Revisjonslogg" "#/audit" Icon.clock (Just 'a'))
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
