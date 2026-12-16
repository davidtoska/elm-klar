module RouteTest exposing (suite)

{-| The fragment routes: every route written and read again is itself, and an
address the app does not know is the calendar.
-}

import Expect
import Klar.Date as Date exposing (Date)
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
    [ Home, Workplace, Invitations, Import, Events ] ++ List.map (\mode -> Dated mode day) allModes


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
        , test "an unknown address shows the calendar" <|
            \_ -> Route.parse (at "/nowhere") |> Expect.equal Home
        , test "a date that does not exist shows the calendar" <|
            \_ -> Route.parse (at "/week/2027-13-45") |> Expect.equal Home
        , test "no fragment shows the calendar" <|
            \_ ->
                Route.parse { protocol = Url.Http, host = "localhost", port_ = Nothing, path = "/", query = Nothing, fragment = Nothing }
                    |> Expect.equal Home
        , test "every route belongs to a page" <|
            \_ ->
                List.map Route.page routes
                    |> List.all (\page -> List.member page [ Route.CalendarPage, Route.WorkplacePage, Route.InvitationsPage, Route.ImportPage, Route.EventsPage ])
                    |> Expect.equal True
        ]
