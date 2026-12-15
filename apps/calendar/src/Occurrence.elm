module Occurrence exposing
    ( Occurrence
    , between
    , clock
    , colorOf
    , covers
    , exdates
    , expand
    , ids
    , isLocked
    , monthName
    , rule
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

import Dict exposing (Dict)
import Gcal exposing (AccessRole(..), CalendarEntry, Event, EventTime(..), ResponseStatus(..))
import Klar.Color as Color
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Recurrence as Recurrence
import Klar.TimeGrid as TimeGrid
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
    event.recurrence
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
                    |> Recurrence.fromRRule { start = startDate event.start }
                    |> Result.toMaybe
            )
        |> Maybe.map (Recurrence.withExceptions (exdates event))


{-| The dates of the `EXDATE` lines (`EXDATE;TZID=Europe/Oslo:20261103T090000`,
`EXDATE;VALUE=DATE:20261103,20261110`).
-}
exdates : Event -> List Date
exdates event =
    event.recurrence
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



-- TEXT


monthName : Int -> String
monthName m =
    case m of
        1 ->
            "January"

        2 ->
            "February"

        3 ->
            "March"

        4 ->
            "April"

        5 ->
            "May"

        6 ->
            "June"

        7 ->
            "July"

        8 ->
            "August"

        9 ->
            "September"

        10 ->
            "October"

        11 ->
            "November"

        _ ->
            "December"


clock : Int -> String
clock minutes =
    let
        m =
            modBy 1440 minutes
    in
    String.padLeft 2 '0' (String.fromInt (m // 60)) ++ ":" ++ String.padLeft 2 '0' (String.fromInt (modBy 60 m))


{-| "10:00 – 11:30", "All day", or with dates when it spans days.
-}
timeRange : Occurrence -> String
timeRange occ =
    let
        startDay =
            floor (toFloat occ.start / 1440)

        endDay =
            floor (toFloat (occ.end - 1) / 1440)

        dayText d =
            Format.date Locale.en (Date.fromEpochDay d)
    in
    if occ.allDay then
        if endDay <= startDay then
            "All day"

        else
            dayText startDay ++ " – " ++ dayText endDay

    else if floor (toFloat occ.end / 1440) == startDay || occ.end == (startDay + 1) * 1440 then
        clock occ.start ++ " – " ++ clock occ.end

    else
        dayText startDay ++ " " ++ clock occ.start ++ " – " ++ dayText (floor (toFloat occ.end / 1440)) ++ " " ++ clock occ.end


{-| The title as the person may read it: "Busy" on a calendar they see only as
free and busy.
-}
title : Occurrence -> String
title occ =
    if occ.calendar.accessRole == FreeBusyReader then
        "Busy"

    else if occ.event.summary == "" then
        "(No title)"

    else
        occ.event.summary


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


{-| An occurrence that cannot be moved or resized on the grid: a recurring one
(the scope question comes with N10), one on a calendar the person may not write,
one seen as free and busy only, and one the person is a guest of.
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
    not (List.isEmpty occ.event.recurrence)
        || not (Gcal.canEdit occ.calendar)
        || occ.calendar.accessRole
        == FreeBusyReader
        || guest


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


{-| An occurrence as an event of `Klar.TimeGrid`: its color (the event's own or
its calendar's), the person's answer as the look (tentative for "maybe" and no
answer yet, declined for "no"), the location as the second line, and locked when
it may not be moved here.
-}
toGridEvent : Time.Zone -> Occurrence -> TimeGrid.Event String
toGridEvent zone occ =
    let
        busyOnly =
            occ.calendar.accessRole == FreeBusyReader

        answer =
            Gcal.selfAttendee occ.event
                |> Maybe.andThen
                    (\a ->
                        if a.organizer then
                            Nothing

                        else
                            Just a.responseStatus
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
            case Color.hex (colorOf occ) of
                Just c ->
                    TimeGrid.color c

                Nothing ->
                    TimeGrid.category 0
    in
    TimeGrid.event occ.key
        { title = title occ, when = whenOf zone occ }
        (color
            :: look
            ++ (if occ.event.location == "" || busyOnly then
                    []

                else
                    [ TimeGrid.detail occ.event.location ]
               )
            ++ (if isLocked occ then
                    [ TimeGrid.locked ]

                else
                    []
               )
        )


{-| The occurrences of the shown calendars between two dates. An event that is
on the person's own calendar and on a calendar shared with them (an
invitation they also see there) is shown once, from their own.
-}
between : List CalendarEntry -> Dict String (List Event) -> Date -> Date -> List Occurrence
between entries eventsByCalendar from to =
    let
        calendars =
            entries
                |> List.filter .selected
                |> List.sortBy
                    (\c ->
                        if c.primary then
                            0

                        else
                            1
                    )

        step_ calendar ( seen, acc ) =
            let
                events =
                    Dict.get calendar.id eventsByCalendar
                        |> Maybe.withDefault []
                        |> List.filter (\e -> not (List.member e.id seen))
            in
            ( List.map .id events ++ seen
            , acc ++ List.concatMap (expand { from = from, to = to } calendar) events
            )
    in
    List.foldl step_ ( [], [] ) calendars |> Tuple.second
