module Occurrence exposing
    ( Occurrence
    , calendarName
    , clock
    , colorOf
    , covers
    , exdates
    , expand
    , fromServed
    , ids
    , isHoliday
    , isInvitation
    , isLocked
    , isUnsupported
    , movedFrom
    , needsWhole
    , pageAddress
    , rule
    , ruleFrom
    , timeRange
    , title
    , toGridEvent
    , wallOf
    , whenOf
    )

{-| The events of a period as the calendar draws them: a recurring event becomes
one occurrence per date (with `Klar.Recurrence`), and each occurrence becomes an
event of `Klar.TimeGrid`, which lays out the overlaps.

Times are "wall minutes": the epoch day times 1440 plus the minute of the day,
on the wall clock of the zone the events were fetched in.

-}

import Api.Occurrences as Served
import Copy.Calendar as Copy
import Copy.Holidays
import Gcal exposing (AccessRole(..), CalendarEntry, Event, EventTime(..), ResponseStatus(..))
import Klar.Color as Color
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Klar.Recurrence as Recurrence
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Route
import Time
import Zone


type alias Occurrence =
    { key : String
    , event : Event
    , calendar : CalendarEntry
    , start : Int
    , end : Int
    , allDay : Bool
    , date : Date
    , served : Maybe Served.Occurrence
    }


wallOf : EventTime -> Int
wallOf time =
    case time of
        AllDay date ->
            Date.toEpochDay date * 1440

        Timed t ->
            Date.toEpochDay t.date * 1440 + t.minute


startDate : EventTime -> Date
startDate time =
    case time of
        AllDay date ->
            date

        Timed t ->
            t.date


{-| The rule of a recurring event, if `Klar.Recurrence` can read it. Parts it
does not know (`WKST`, the time of an `UNTIL`) are dropped first.
-}
rule : Event -> Maybe Recurrence.Rule
rule event =
    ruleFrom (startDate event.start) event.recurrence


{-| The address of the page of an occurrence (`#/event/<calendar>/<event>?at=<start>`). A served
occurrence knows which calendar the event is really in (an invitation is in the organiser's).
-}
pageAddress : Occurrence -> String
pageAddress occ =
    Route.href
        (Route.EventDetail
            { calendarId = occ.served |> Maybe.map .calendarId |> Maybe.withDefault occ.calendar.id
            , eventId = occ.served |> Maybe.map .eventId |> Maybe.withDefault occ.event.id
            , at = occ.served |> Maybe.map .startMs
            }
        )


{-| The same for the recurrence lines of an event that starts on `start`: the event page
reads them from the server's answer, with no `Event` at hand.
-}
ruleFrom : Date -> List String -> Maybe Recurrence.Rule
ruleFrom start lines =
    lines
        |> List.filter (String.startsWith "RRULE:")
        |> List.head
        |> Maybe.andThen
            (\line ->
                String.dropLeft 6 line
                    |> String.split ";"
                    |> List.filter (\part -> not (String.startsWith "WKST=" part))
                    |> List.map
                        (\part ->
                            if String.startsWith "UNTIL=" part then
                                String.left 14 part

                            else
                                part
                        )
                    |> String.join ";"
                    |> Recurrence.fromRRule { start = start }
                    |> Result.toMaybe
            )
        |> Maybe.map (Recurrence.withExceptions (exdatesOf lines))


{-| The dates of the `EXDATE` lines (`EXDATE;TZID=Europe/Oslo:20261103T090000`,
`EXDATE;VALUE=DATE:20261103,20261110`).
-}
exdates : Event -> List Date
exdates event =
    exdatesOf event.recurrence


exdatesOf : List String -> List Date
exdatesOf lines =
    lines
        |> List.filter (String.startsWith "EXDATE")
        |> List.concatMap
            (\line ->
                case String.split ":" line |> List.reverse |> List.head of
                    Just values ->
                        String.split "," values
                            |> List.filterMap
                                (\v ->
                                    Date.fromParts
                                        (String.toInt (String.left 4 v) |> Maybe.withDefault 0)
                                        (String.toInt (String.slice 4 6 v) |> Maybe.withDefault 0)
                                        (String.toInt (String.slice 6 8 v) |> Maybe.withDefault 0)
                                )

                    Nothing ->
                        []
            )


{-| Does an occurrence touch the period from `from` (inclusive) to `to`
(exclusive), in wall minutes?
-}
covers : Int -> Int -> Occurrence -> Bool
covers from to occ =
    occ.start < to && (occ.end > from || (occ.end == occ.start && occ.start >= from))


{-| The occurrences of an event between two dates (`to` exclusive). A recurring
event whose rule cannot be read shows only its first date.
-}
expand : { from : Date, to : Date } -> CalendarEntry -> Event -> List Occurrence
expand { from, to } calendar event =
    let
        start =
            wallOf event.start

        length =
            max 0 (wallOf event.end - start)

        first =
            startDate event.start

        allDay =
            case event.start of
                AllDay _ ->
                    True

                Timed _ ->
                    False

        fromWall =
            Date.toEpochDay from * 1440

        toWall =
            Date.toEpochDay to * 1440

        at date =
            let
                shift =
                    Date.diffDays first date * 1440
            in
            { key = event.id ++ "/" ++ Date.toIso date
            , event = event
            , calendar = calendar
            , start = start + shift
            , end = start + shift + length
            , allDay = allDay
            , date = date
            , served = Nothing
            }

        dates =
            case rule event of
                Just r ->
                    let
                        found =
                            Recurrence.between
                                { start = first
                                , from = Date.addDays (negate (length // 1440 + 1)) from
                                , to = to
                                }
                                r

                        excluded =
                            exdates event
                    in
                    (if List.member first excluded then
                        found.dates

                     else
                        first :: found.dates
                    )
                        |> List.map Date.toEpochDay
                        |> List.sort
                        |> unique
                        |> List.map Date.fromEpochDay

                Nothing ->
                    [ first ]
    in
    List.map at dates
        |> List.filter (covers fromWall toWall)


unique : List comparable -> List comparable
unique sorted =
    case sorted of
        a :: b :: rest ->
            if a == b then
                unique (b :: rest)

            else
                a :: unique (b :: rest)

        _ ->
            sorted



-- THE SERVER'S OCCURRENCES


{-| The prefix of the id of a public-holiday calendar.
-}
holidayPrefix : String
holidayPrefix =
    "holidays-"


isHoliday : Occurrence -> Bool
isHoliday occ =
    String.startsWith holidayPrefix occ.calendar.id


{-| An occurrence of `api/occurrences` as the page works with it, in the wall minutes
of the person's zone. The event is what the list holds (title, place, time); the
details dialog fetches the whole event before it opens.
-}
fromServed : Time.Zone -> List CalendarEntry -> Served.Occurrence -> Occurrence
fromServed zone entries item =
    let
        calendar =
            entries
                |> List.filter (\c -> c.id == item.calendarId)
                |> List.head
                |> Maybe.withDefault
                    (if item.invited then
                        entries |> List.filter .primary |> List.head |> Maybe.withDefault (strangerEntry item)

                     else
                        strangerEntry item
                    )

        ( start, end ) =
            case ( item.allDay, item.from, item.to ) of
                ( True, Just from, Just to ) ->
                    ( Date.toEpochDay from * 1440, (Date.toEpochDay to + 1) * 1440 )

                _ ->
                    ( Zone.posixToWall zone (Time.millisToPosix item.startMs)
                    , Zone.posixToWall zone (Time.millisToPosix item.endMs)
                    )

        dayOf wall =
            Date.fromEpochDay (floor (toFloat wall / 1440))

        timeOf wall =
            if item.allDay then
                AllDay (dayOf wall)

            else
                Timed { date = dayOf wall, minute = wall - Date.toEpochDay (dayOf wall) * 1440, offset = "", timeZone = item.zone }

        base =
            Gcal.emptyEvent (timeOf start) (timeOf end)
    in
    { key = Served.key item
    , event =
        { base
            | id = item.eventId
            , status = item.status
            , summary = item.title
            , location = item.location
            , colorId = item.color
            , transparency =
                if item.transparent then
                    "transparent"

                else
                    ""
        }
    , calendar = calendar
    , start = start
    , end = end
    , allDay = item.allDay
    , date = dayOf start
    , served = Just item
    }


{-| The calendar of an occurrence the person sees only as a guest or as a holiday: not
one of their own list.
-}
strangerEntry : Served.Occurrence -> CalendarEntry
strangerEntry item =
    { id = item.calendarId
    , summary =
        if String.startsWith holidayPrefix item.calendarId then
            ""

        else
            item.organizerName
    , description = ""
    , timeZone = item.zone
    , backgroundColor = "#6b7280"
    , foregroundColor = "#ffffff"
    , accessRole = Reader
    , primary = False
    , selected = True
    }



-- TEXT


clock : Int -> String
clock minutes =
    let
        m =
            modBy 1440 minutes
    in
    String.padLeft 2 '0' (String.fromInt (m // 60)) ++ ":" ++ String.padLeft 2 '0' (String.fromInt (modBy 60 m))


{-| "10:00 – 11:30", "All day", or with dates when it spans days.
-}
timeRange : Locale -> Occurrence -> String
timeRange l occ =
    let
        startDay =
            floor (toFloat occ.start / 1440)

        endDay =
            floor (toFloat (occ.end - 1) / 1440)

        dayText d =
            Format.date l (Date.fromEpochDay d)
    in
    if occ.allDay then
        if endDay <= startDay then
            Copy.allDay l

        else
            dayText startDay ++ " – " ++ dayText endDay

    else if floor (toFloat occ.end / 1440) == startDay || occ.end == (startDay + 1) * 1440 then
        clock occ.start ++ " – " ++ clock occ.end

    else
        dayText startDay ++ " " ++ clock occ.start ++ " – " ++ dayText (floor (toFloat occ.end / 1440)) ++ " " ++ clock occ.end


{-| The name of its calendar; the holidays of a country are in no calendar of the list.
-}
calendarName : Locale -> Occurrence -> String
calendarName l occ =
    if isHoliday occ then
        Copy.holidays l

    else
        occ.calendar.summary


{-| The title as the person may read it: "Busy" on a calendar they see only as
free and busy.
-}
title : Locale -> Occurrence -> String
title l occ =
    if occ.calendar.accessRole == FreeBusyReader then
        Copy.busy l

    else if holidayCode occ /= "" then
        Copy.Holidays.name l (holidayCode occ)

    else if occ.event.summary == "" then
        Copy.noTitle l

    else
        occ.event.summary


holidayCode : Occurrence -> String
holidayCode occ =
    occ.served |> Maybe.map .holiday |> Maybe.withDefault ""


{-| The color of the event (its own Google color) or else of its calendar, as a
hex value.
-}
colorOf : Occurrence -> String
colorOf occ =
    Gcal.eventColors
        |> List.filter (\c -> c.id == occ.event.colorId)
        |> List.head
        |> Maybe.map .hex
        |> Maybe.withDefault occ.calendar.backgroundColor



-- THE GRID


{-| The ids of the grid's events: the occurrence keys (`<event id>/<date>`).
-}
ids : Ids String
ids =
    Ids.string


{-| An occurrence that cannot be moved or resized on the grid: one of a series whose
rule the app does not read, one on a calendar the person may not write, one seen as
free and busy only, and one the person is a guest of.
-}
isLocked : Occurrence -> Bool
isLocked occ =
    let
        guest =
            case Gcal.selfAttendee occ.event of
                Just a ->
                    not a.organizer

                Nothing ->
                    False
    in
    servedLock occ
        || not (Gcal.canEdit occ.calendar)
        || occ.calendar.accessRole
        == FreeBusyReader
        || guest


servedLock : Occurrence -> Bool
servedLock occ =
    case occ.served of
        Just item ->
            item.masked /= Served.Unmasked || (item.invited && item.role == "attendee") || item.unsupported

        Nothing ->
            False


{-| The time of an occurrence for the grid. All-day dates are inclusive; a
timed occurrence is two moments of the wall clock in the zone.
-}
whenOf : Time.Zone -> Occurrence -> TimeGrid.When
whenOf zone occ =
    if occ.allDay then
        let
            from =
                Date.fromEpochDay (floor (toFloat occ.start / 1440))

            last =
                Date.fromEpochDay (floor (toFloat (occ.end - 1) / 1440))
        in
        TimeGrid.AllDay
            { from = from
            , to =
                if Date.compare last from == LT then
                    from

                else
                    last
            }

    else
        TimeGrid.Timed { start = Zone.wallToPosix zone occ.start, end = Zone.wallToPosix zone (max occ.end occ.start) }


{-| Where a changed occurrence of a series was: "moved from 16 Dec 09:00" in the viewer's
zone, "moved" when the server did not say, and nothing for an occurrence that keeps its time.
-}
movedFrom : Locale -> Time.Zone -> Occurrence -> String
movedFrom l zone occ =
    case occ.served of
        Just item ->
            case ( item.moved, item.originalStartMs ) of
                ( True, Just ms ) ->
                    let
                        at =
                            Time.millisToPosix ms
                    in
                    Copy.movedFrom l ++ Format.dateShort l (Date.fromPosix zone at) ++ " " ++ Format.time zone at

                ( True, Nothing ) ->
                    Copy.moved l

                _ ->
                    ""

        Nothing ->
            ""


{-| A series whose rule the app does not read is shown read-only (plan 5 B): one occurrence,
the raw rule on its page, no move or edit.
-}
isUnsupported : Occurrence -> Bool
isUnsupported occ =
    occ.served |> Maybe.map .unsupported |> Maybe.withDefault False


{-| An occurrence as an event of `Klar.TimeGrid`: its color (the event's own or
its calendar's), the person's answer as the look (tentative for "maybe" and no
answer yet, declined for "no"), the location as the second line, and locked when
it may not be moved here. Where many overlap, the person's own stay in sight before
those of other calendars.
-}
toGridEvent : Locale -> Time.Zone -> Occurrence -> TimeGrid.Event String
toGridEvent l zone occ =
    let
        busyOnly =
            occ.calendar.accessRole == FreeBusyReader

        answer =
            case occ.served of
                Just item ->
                    if item.invited then
                        case item.response of
                            "declined" ->
                                Just Declined

                            "tentative" ->
                                Just Tentative

                            "needsAction" ->
                                Just NeedsAction

                            _ ->
                                Nothing

                    else
                        Nothing

                Nothing ->
                    Gcal.selfAttendee occ.event
                        |> Maybe.andThen
                            (\a ->
                                if a.organizer then
                                    Nothing

                                else
                                    Just a.responseStatus
                            )

        neutral =
            isHoliday occ || (occ.served |> Maybe.map (\item -> item.masked /= Served.Unmasked) |> Maybe.withDefault False)

        detailText =
            String.join " · "
                (List.filter ((/=) "")
                    [ if busyOnly then
                        ""

                      else
                        occ.event.location
                    , movedFrom l zone occ
                    ]
                )

        look =
            case answer of
                Just Declined ->
                    [ TimeGrid.declined ]

                Just Tentative ->
                    [ TimeGrid.tentative ]

                Just NeedsAction ->
                    [ TimeGrid.tentative ]

                _ ->
                    []

        color =
            if neutral then
                TimeGrid.tone Theme.Neutral

            else
                case Color.hex (colorOf occ) of
                    Just c ->
                        TimeGrid.color c

                    Nothing ->
                        TimeGrid.category 1
    in
    TimeGrid.event occ.key
        { title = title l occ, when = whenOf zone occ }
        (color
            :: look
            ++ (if detailText == "" then
                    []

                else
                    [ TimeGrid.detail detailText ]
               )
            ++ (if isLocked occ then
                    [ TimeGrid.locked ]

                else
                    []
               )
            ++ (if isOwn occ then
                    [ TimeGrid.keepInSight ]

                else
                    []
               )
        )


{-| An event the person takes part in: in their own calendar, or one they are invited to and have not
declined.
-}
isOwn : Occurrence -> Bool
isOwn occ =
    case occ.served of
        Just item ->
            (occ.calendar.primary || item.invited) && not (isHoliday occ) && item.response /= "declined"

        Nothing ->
            occ.calendar.primary


{-| Does the details dialog need the whole event first? Not for a holiday or an
event the server has masked.
-}
needsWhole : Occurrence -> Bool
needsWhole occ =
    case occ.served of
        Just item ->
            item.masked == Served.Unmasked && not (isHoliday occ)

        Nothing ->
            False


isInvitation : Occurrence -> Bool
isInvitation occ =
    occ.served |> Maybe.map .invited |> Maybe.withDefault False
