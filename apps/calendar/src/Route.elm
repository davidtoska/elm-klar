module Route exposing (Mode(..), Page(..), Route(..), draft, eventsQuery, href, modeFromKey, modeKey, navPage, page, parse, title)

{-| The fragment routes of Northstar (the app is mounted under a prefix, so the
address is a fragment): the calendar, the same calendar on a date in a view, the
workplace, the invitations, the import page, the events list and one event.

An address the app does not know is `NotFound`, which Main shows as the Not found page
inside the shell. The empty address is the calendar.

-}

import Klar.Date as Date exposing (Date)
import Klar.Locale as Locale exposing (Locale)
import Url exposing (Url)


{-| The pages the side navigation lists.
-}
type Page
    = CalendarPage
    | WorkplacePage
    | InvitationsPage
    | ImportPage
    | EventsPage
    | RoomsPage
    | RoomRequestsPage
    | RoomListPage
    | RoomPage
    | RoomEditPage
    | RoomSignPage
    | EventPage
    | EventEditPage
    | SearchPage
    | DashboardPage
    | PeoplePage
    | PersonPage
    | SettingsPage
    | OrganizationPage
    | UsersPage
    | AuditPage
    | MeetingsReportPage
    | RoomsReportPage
    | CalendarsPage
    | NotFoundPage


{-| How the calendar page shows a period.
-}
type Mode
    = DayMode
    | WorkWeekMode
    | WeekMode
    | MonthMode
    | AgendaMode


type Route
    = Home
    | Dated Mode Date
    | Workplace
    | Invitations
    | Import
    | Events
    | RoomsBoard (Maybe { site : String, date : Date })
    | RoomRequests
    | RoomList
    | RoomDetail String
    | RoomEdit (Maybe String)
    | RoomSign String
    | EventDetail { calendarId : String, eventId : String, at : Maybe Int }
    | EventEdit (Maybe { calendarId : String, eventId : String })
    | EventFind (Maybe { calendarId : String, eventId : String })
    | Search
    | Dashboard
    | People
    | Person String
    | Settings
    | Organization
    | Users
    | Audit
    | MeetingsReport
    | RoomsReport
    | Calendars (Maybe String)
    | NotFound


parse : Url -> Route
parse url =
    case String.split "/" (fragmentPath url) of
        [ "" ] ->
            Home

        [ "", "" ] ->
            Home

        [ "", "events" ] ->
            Events

        [ "", "search" ] ->
            Search

        [ "", "dashboard" ] ->
            Dashboard

        [ "", "people" ] ->
            People

        [ "", "people", encoded ] ->
            case Url.percentDecode encoded of
                Just email ->
                    if String.isEmpty email then
                        People

                    else
                        Person email

                Nothing ->
                    NotFound

        [ "", "settings" ] ->
            Settings

        [ "", "admin", "organization" ] ->
            Organization

        [ "", "admin", "users" ] ->
            Users

        [ "", "audit" ] ->
            Audit

        [ "", "reports", "meetings" ] ->
            MeetingsReport

        [ "", "reports", "rooms" ] ->
            RoomsReport

        [ "", "calendars" ] ->
            Calendars Nothing

        [ "", "calendars", encoded ] ->
            case Url.percentDecode encoded of
                Just id ->
                    if String.isEmpty id then
                        Calendars Nothing

                    else
                        Calendars (Just id)

                Nothing ->
                    NotFound

        [ "", "rooms" ] ->
            RoomsBoard Nothing

        [ "", "rooms", "list" ] ->
            RoomList

        [ "", "rooms", "new" ] ->
            RoomEdit Nothing

        [ "", "rooms", encoded ] ->
            aRoom RoomDetail encoded

        [ "", "rooms", encoded, "edit" ] ->
            aRoom (Just >> RoomEdit) encoded

        [ "", "print", "room", encoded ] ->
            aRoom RoomSign encoded

        [ "", "rooms", "board", site, iso ] ->
            case ( Url.percentDecode site, Date.fromIso iso ) of
                ( Just id, Just date ) ->
                    if String.isEmpty id then
                        NotFound

                    else
                        RoomsBoard (Just { site = id, date = date })

                _ ->
                    NotFound

        [ "", "room-requests" ] ->
            RoomRequests

        [ "", "event", "new" ] ->
            EventEdit Nothing

        [ "", "event", "new", "find" ] ->
            EventFind Nothing

        [ "", "event", calendar, event, "edit" ] ->
            stored EventEdit calendar event

        [ "", "event", calendar, event, "edit", "find" ] ->
            stored EventFind calendar event

        [ "", "event", calendar, event ] ->
            case ( Url.percentDecode calendar, Url.percentDecode event ) of
                ( Just calendarId, Just eventId ) ->
                    if String.isEmpty calendarId || String.isEmpty eventId then
                        NotFound

                    else
                        EventDetail { calendarId = calendarId, eventId = eventId, at = atOf url }

                _ ->
                    NotFound

        [ "", "workplace" ] ->
            Workplace

        [ "", "invitations" ] ->
            Invitations

        [ "", "import" ] ->
            Import

        [ "", key, iso ] ->
            case ( modeOf key, Date.fromIso iso ) of
                ( Just mode, Just date ) ->
                    Dated mode date

                _ ->
                    NotFound

        _ ->
            NotFound


stored : (Maybe { calendarId : String, eventId : String } -> Route) -> String -> String -> Route
stored route calendar event =
    case ( Url.percentDecode calendar, Url.percentDecode event ) of
        ( Just calendarId, Just eventId ) ->
            if String.isEmpty calendarId || String.isEmpty eventId then
                NotFound

            else
                route (Just { calendarId = calendarId, eventId = eventId })

        _ ->
            NotFound


{-| The route as the leave guard sees it: "Find a time" is the editor with the same draft, so
going between them leaves nothing.
-}
draft : Route -> Route
draft route =
    case route of
        EventFind target ->
            EventEdit target

        other ->
            other


href : Route -> String
href route =
    case route of
        Home ->
            "#/"

        Dated mode date ->
            "#/" ++ modeKey mode ++ "/" ++ Date.toIso date

        Workplace ->
            "#/workplace"

        Invitations ->
            "#/invitations"

        Import ->
            "#/import"

        Events ->
            "#/events"

        RoomsBoard Nothing ->
            "#/rooms"

        RoomsBoard (Just t) ->
            "#/rooms/board/" ++ Url.percentEncode t.site ++ "/" ++ Date.toIso t.date

        RoomRequests ->
            "#/room-requests"

        RoomList ->
            "#/rooms/list"

        RoomDetail id ->
            "#/rooms/" ++ Url.percentEncode id

        RoomEdit Nothing ->
            "#/rooms/new"

        RoomEdit (Just id) ->
            "#/rooms/" ++ Url.percentEncode id ++ "/edit"

        RoomSign id ->
            "#/print/room/" ++ Url.percentEncode id

        EventDetail target ->
            "#/event/"
                ++ Url.percentEncode target.calendarId
                ++ "/"
                ++ Url.percentEncode target.eventId
                ++ (case target.at of
                        Just ms ->
                            "?at=" ++ String.fromInt ms

                        Nothing ->
                            ""
                   )

        EventEdit Nothing ->
            "#/event/new"

        EventEdit (Just t) ->
            "#/event/" ++ Url.percentEncode t.calendarId ++ "/" ++ Url.percentEncode t.eventId ++ "/edit"

        EventFind target ->
            href (EventEdit target) ++ "/find"

        Search ->
            "#/search"

        Dashboard ->
            "#/dashboard"

        People ->
            "#/people"

        Person email ->
            "#/people/" ++ Url.percentEncode email

        Settings ->
            "#/settings"

        Organization ->
            "#/admin/organization"

        Users ->
            "#/admin/users"

        Audit ->
            "#/audit"

        MeetingsReport ->
            "#/reports/meetings"

        RoomsReport ->
            "#/reports/rooms"

        Calendars Nothing ->
            "#/calendars"

        Calendars (Just id) ->
            "#/calendars/" ++ Url.percentEncode id

        NotFound ->
            "#/not-found"


page : Route -> Page
page route =
    case route of
        Home ->
            CalendarPage

        Dated _ _ ->
            CalendarPage

        Workplace ->
            WorkplacePage

        Invitations ->
            InvitationsPage

        Import ->
            ImportPage

        Events ->
            EventsPage

        RoomsBoard _ ->
            RoomsPage

        RoomRequests ->
            RoomRequestsPage

        RoomList ->
            RoomListPage

        RoomDetail _ ->
            RoomPage

        RoomEdit _ ->
            RoomEditPage

        RoomSign _ ->
            RoomSignPage

        EventDetail _ ->
            EventPage

        EventEdit _ ->
            EventEditPage

        EventFind _ ->
            EventEditPage

        Search ->
            SearchPage

        Dashboard ->
            DashboardPage

        People ->
            PeoplePage

        Person _ ->
            PersonPage

        Settings ->
            SettingsPage

        Organization ->
            OrganizationPage

        Users ->
            UsersPage

        Audit ->
            AuditPage

        MeetingsReport ->
            MeetingsReportPage

        RoomsReport ->
            RoomsReportPage

        Calendars _ ->
            CalendarsPage

        NotFound ->
            NotFoundPage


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

        SearchPage ->
            CalendarPage

        NotFoundPage ->
            CalendarPage

        other ->
            other


{-| The title of the document for a route. The calendar adds the period it shows.
-}
title : Locale -> Route -> String
title locale route =
    let
        pick en nb =
            if locale == Locale.nb then
                nb

            else
                en
    in
    case route of
        Home ->
            pick "Calendar" "Kalender"

        Dated _ _ ->
            pick "Calendar" "Kalender"

        Workplace ->
            pick "Company workspace · Northstar" "Bedriftsområde · Northstar"

        Invitations ->
            pick "Invitations · Calendar" "Invitasjoner · Kalender"

        Import ->
            pick "Import · Calendar" "Import · Kalender"

        Events ->
            pick "Events · Calendar" "Hendelser · Kalender"

        RoomsBoard _ ->
            pick "Rooms · Calendar" "Rom · Kalender"

        RoomRequests ->
            pick "Room requests · Calendar" "Romforespørsler · Kalender"

        EventDetail _ ->
            pick "Event · Calendar" "Hendelse · Kalender"

        EventEdit Nothing ->
            pick "New event · Calendar" "Ny hendelse · Kalender"

        EventEdit (Just _) ->
            pick "Edit event · Calendar" "Rediger hendelse · Kalender"

        EventFind _ ->
            pick "Find a time · Calendar" "Finn et tidspunkt · Kalender"

        Search ->
            pick "Search · Calendar" "Søk · Kalender"

        Dashboard ->
            pick "Dashboard · Calendar" "Dashbord · Kalender"

        People ->
            pick "People · Calendar" "Personer · Kalender"

        Person _ ->
            pick "Person · Calendar" "Person · Kalender"

        Settings ->
            pick "Settings · Calendar" "Innstillinger · Kalender"

        Organization ->
            pick "Organisation · Calendar" "Organisasjon · Kalender"

        Users ->
            pick "Users and roles · Calendar" "Brukere og roller · Kalender"

        RoomList ->
            pick "Room list · Calendar" "Romliste · Kalender"

        RoomDetail _ ->
            pick "Room · Calendar" "Rom · Kalender"

        RoomEdit Nothing ->
            pick "New room · Calendar" "Nytt rom · Kalender"

        RoomEdit (Just _) ->
            pick "Edit room · Calendar" "Rediger rom · Kalender"

        RoomSign _ ->
            pick "Door sign · Calendar" "Dørskilt · Kalender"

        MeetingsReport ->
            pick "Meeting load · Calendar" "Møtebelastning · Kalender"

        RoomsReport ->
            pick "Room utilisation · Calendar" "Rombruk · Kalender"

        Audit ->
            pick "Audit log · Calendar" "Revisjonslogg · Kalender"

        Calendars Nothing ->
            pick "Calendars · Calendar" "Kalendere · Kalender"

        Calendars (Just _) ->
            pick "One calendar · Calendar" "En kalender · Kalender"

        NotFound ->
            pick "Page not found · Calendar" "Siden finnes ikke · Kalender"


{-| The id of a room in an address.
-}
aRoom : (String -> Route) -> String -> Route
aRoom route encoded =
    case Url.percentDecode encoded of
        Just id ->
            if String.isEmpty id then
                NotFound

            else
                route id

        Nothing ->
            NotFound


{-| The fragment without its query: `/events?q=a` is `/events`.
-}
fragmentPath : Url -> String
fragmentPath url =
    Maybe.withDefault "" url.fragment
        |> String.split "?"
        |> List.head
        |> Maybe.withDefault ""


{-| The query of a page as the address holds it (`#/events?q=a&sort=title`),
without the question mark.
-}
eventsQuery : Url -> String
eventsQuery url =
    Maybe.withDefault "" url.fragment
        |> String.split "?"
        |> List.drop 1
        |> String.join "?"


{-| The `at` of the address (`#/event/a/b?at=1767000000000`): the start of the occurrence, in
milliseconds.
-}
atOf : Url -> Maybe Int
atOf url =
    eventsQuery url
        |> String.split "&"
        |> List.filterMap
            (\part ->
                case String.split "=" part of
                    [ "at", value ] ->
                        String.toInt value

                    _ ->
                        Nothing
            )
        |> List.head


modeOf : String -> Maybe Mode
modeOf key =
    case key of
        "day" ->
            Just DayMode

        "workweek" ->
            Just WorkWeekMode

        "week" ->
            Just WeekMode

        "month" ->
            Just MonthMode

        "agenda" ->
            Just AgendaMode

        _ ->
            Nothing


{-| A view from its key; an unknown key is the week.
-}
modeFromKey : String -> Mode
modeFromKey key =
    modeOf key |> Maybe.withDefault WeekMode


modeKey : Mode -> String
modeKey mode =
    case mode of
        DayMode ->
            "day"

        WorkWeekMode ->
            "workweek"

        WeekMode ->
            "week"

        MonthMode ->
            "month"

        AgendaMode ->
            "agenda"
