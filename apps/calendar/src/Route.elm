module Route exposing (Mode(..), Page(..), Route(..), eventsQuery, href, modeFromKey, modeKey, page, parse, title)

{-| The fragment routes of Northstar (the app is mounted under a prefix, so the
address is a fragment): the calendar, the same calendar on a date in a view, the
workplace, the invitations and the import page.

An address the app does not know shows the calendar, as before.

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


parse : Url -> Route
parse url =
    case String.split "/" (fragmentPath url) of
        [ "", "events" ] ->
            Events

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
                    Home

        _ ->
            Home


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


{-| The fragment without its query: `/events?q=a` is `/events`.
-}
fragmentPath : Url -> String
fragmentPath url =
    Maybe.withDefault "" url.fragment
        |> String.split "?"
        |> List.head
        |> Maybe.withDefault ""


{-| The query of the events list as the address holds it (`#/events?q=a&sort=title`),
without the question mark.
-}
eventsQuery : Url -> String
eventsQuery url =
    Maybe.withDefault "" url.fragment
        |> String.split "?"
        |> List.drop 1
        |> String.join "?"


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
