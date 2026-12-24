module RouteTest exposing (suite)

{-| The fragment routes: every route written and read again is itself, and an
address the app does not know is the calendar.
-}

import Expect
import Klar.Date as Date exposing (Date)
import Navigation
import Route exposing (Mode(..), Route(..))
import Test exposing (Test, describe, test)
import Url exposing (Url)


day : Date
day =
    Date.fromParts 2027 3 22 |> Maybe.withDefault (Date.fromEpochDay 0)


at : String -> Url
at fragment =
    Url.fromString ("http://localhost/calendar-app/#" ++ fragment)
        |> Maybe.withDefault
            { protocol = Url.Http, host = "localhost", port_ = Nothing, path = "/", query = Nothing, fragment = Nothing }


allModes : List Mode
allModes =
    [ DayMode, WorkWeekMode, WeekMode, MonthMode, AgendaMode ]


routes : List Route
routes =
    [ Home, Workplace, Invitations, Import, Events, RoomsBoard Nothing, RoomsBoard (Just { site = "new york/1", date = day }), TeamDay Nothing, TeamDay (Just day), RoomRequests, Search, Dashboard, People, Person "kim@example.com", Settings, Organization, BookingPages, BookingPage "a/b", BookingEdit Nothing, BookingEdit (Just "a/b"), Book "bob-intro", BookManage "abc", RoomDisplay "room/1", Calendars Nothing, Calendars (Just "team/a b@group.calendar.local"), NotFound ]
        ++ List.map (\mode -> Dated mode day) allModes
        ++ [ Route.EventEdit Nothing
           , Route.EventFind Nothing
           , Route.EventEdit (Just { calendarId = "olga@example.org", eventId = "a/b" })
           , Route.EventFind (Just { calendarId = "olga@example.org", eventId = "a/b" })
           , EventDetail { calendarId = "olga@example.org", eventId = "ev 1/odd", at = Nothing }
           , EventDetail { calendarId = "team/ops", eventId = "abc123", at = Just 1767000000000 }
           ]


fragmentOf : Route -> String
fragmentOf route =
    String.dropLeft 1 (Route.href route)


suite : Test
suite =
    describe "Route"
        [ describe "parse (href route) is the route"
            (List.map
                (\route ->
                    test (Route.href route) <|
                        \_ -> Route.parse (at (fragmentOf route)) |> Expect.equal route
                )
                routes
            )
        , test "the week of a date" <|
            \_ -> Route.parse (at "/week/2027-03-22") |> Expect.equal (Dated WeekMode day)
        , test "an unknown address is not found" <|
            \_ -> Route.parse (at "/nowhere") |> Expect.equal NotFound
        , test "a date that does not exist is not found" <|
            \_ -> Route.parse (at "/week/2027-13-45") |> Expect.equal NotFound
        , test "an event address with an occurrence" <|
            \_ ->
                Route.parse (at "/event/olga%40example.org/abc?at=1767000000000")
                    |> Expect.equal (EventDetail { calendarId = "olga@example.org", eventId = "abc", at = Just 1767000000000 })
        , test "an event address without a calendar or an event is not found" <|
            \_ ->
                List.map (\fragment -> Route.parse (at fragment)) [ "/event", "/event/a", "/event//b", "/event/a/", "/event/a/b/c" ]
                    |> Expect.equal (List.repeat 5 NotFound)
        , test "the empty address and the root are the calendar" <|
            \_ -> List.map (\fragment -> Route.parse (at fragment)) [ "", "/" ] |> Expect.equal [ Home, Home ]
        , test "Find a time is the editor with the same draft for the leave guard" <|
            \_ -> Route.draft (Route.EventFind Nothing) |> Expect.equal (Route.EventEdit Nothing)
        , test "an event belongs to the events entry of the navigation" <|
            \_ -> List.map Navigation.navPage [ Route.EventPage, Route.NotFoundPage, Route.EventsPage ] |> Expect.equal [ Route.EventsPage, Route.CalendarPage, Route.EventsPage ]
        , test "no fragment shows the calendar" <|
            \_ ->
                Route.parse { protocol = Url.Http, host = "localhost", port_ = Nothing, path = "/", query = Nothing, fragment = Nothing }
                    |> Expect.equal Home
        , test "every route belongs to a page" <|
            \_ ->
                List.map Route.page routes
                    |> List.all (\page -> List.member page [ Route.CalendarPage, Route.WorkplacePage, Route.InvitationsPage, Route.ImportPage, Route.EventsPage, Route.RoomsPage, Route.TeamPage, Route.RoomRequestsPage, Route.EventPage, Route.EventEditPage, Route.SearchPage, Route.DashboardPage, Route.PeoplePage, Route.PersonPage, Route.SettingsPage, Route.OrganizationPage, Route.CalendarsPage, Route.BookingPagesPage, Route.BookingPagePage, Route.BookingEditPage, Route.BookPage, Route.BookManagePage, Route.RoomDisplayPage, Route.NotFoundPage ])
                    |> Expect.equal True
        ]
