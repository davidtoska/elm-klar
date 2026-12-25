module Timetable exposing
    ( clock
    , event
    , lessonIds
    , moment
    , parts
    , pendingEvent
    , periodFor
    , roomIds
    , shortSection
    , weekEvent
    )

{-| The one place where school lessons become `TimeGrid` events and back (plan 3.3). A lesson
is wall-clock: a date and minutes from midnight in the school's zone. The grid wants moments;
this module makes them with the zone of the session, so a lesson at 10:00 is at 10:00 school
time on both sides of the clock change of 25 October, whatever zone the browser is in.
-}

import Api.Timetable exposing (Lesson, Period)
import Klar.Date as Date
import Klar.Ids as Ids exposing (Ids)
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Time


lessonIds : Ids Int
lessonIds =
    Ids.int


{-| Rooms are the resources of the grid, by their code.
-}
roomIds : Ids String
roomIds =
    Ids.string


{-| The moment of a date and a minute of the day in the zone. A lesson is never on the Sunday
the clock changes, so midnight plus the minutes is the wall-clock time.
-}
moment : Time.Zone -> String -> Int -> Maybe Time.Posix
moment zone isoDate minutes =
    Date.fromIso isoDate
        |> Maybe.map (\d -> Time.millisToPosix (Time.posixToMillis (Date.toPosix zone d) + minutes * 60000))


{-| The date and the minute of the day of a moment in the zone: the inverse of `moment`.
-}
parts : Time.Zone -> Time.Posix -> { date : String, minutes : Int }
parts zone at =
    { date = Date.toIso (Date.fromPosix zone at)
    , minutes = Time.toHour zone at * 60 + Time.toMinute zone at
    }


{-| The grid event of a lesson, in the room's column. A lesson whose date cannot be read has
no event.
-}
event : Time.Zone -> Lesson -> Maybe (TimeGrid.Event Int)
event =
    eventWith shortSection (\lesson -> String.join ", " (List.filter (not << String.isEmpty) [ teacherLine lesson, lesson.section ]))


{-| "MAT10-2" for the section "Mathematics 10-2": a room column is narrow, and the number is what tells
the sections of a course apart, so it must not be the part that is cut.
-}
shortSection : Lesson -> String
shortSection lesson =
    case ( lesson.courseCode, String.split "-" lesson.section |> List.reverse ) of
        ( "", _ ) ->
            lesson.section

        ( code, number :: _ :: _ ) ->
            code ++ "-" ++ number

        _ ->
            lesson.section


{-| The draft of a lesson being moved: the lesson as the gesture placed it, drawn dashed until it is saved.
-}
pendingEvent : Lesson -> String -> TimeGrid.When -> TimeGrid.Event Int
pendingEvent lesson room when =
    TimeGrid.event lesson.id
        { title = shortSection lesson, when = when }
        (TimeGrid.pending
            :: TimeGrid.detail lesson.teacher
            :: (if String.isEmpty room then
                    []

                else
                    [ TimeGrid.resource roomIds room ]
               )
        )


{-| The grid event of a lesson in a week of one teacher, room or group: the room and the
teacher are the detail, since a week has no room columns.
-}
weekEvent : Time.Zone -> Lesson -> Maybe (TimeGrid.Event Int)
weekEvent =
    eventWith .section (\lesson -> String.join ", " (List.filter (not << String.isEmpty) [ lesson.room, teacherLine lesson ]))


eventWith : (Lesson -> String) -> (Lesson -> String) -> Time.Zone -> Lesson -> Maybe (TimeGrid.Event Int)
eventWith title detail zone lesson =
    Maybe.map2
        (\start end ->
            TimeGrid.event lesson.id
                { title = title lesson, when = TimeGrid.Timed { start = start, end = end } }
                (List.filterMap identity
                    [ Just (TimeGrid.resource roomIds lesson.room)
                    , Just (TimeGrid.detail (detail lesson))
                    , statusAttribute lesson
                    , toneOf lesson |> Maybe.map TimeGrid.tone
                    ]
                )
        )
        (moment zone lesson.date lesson.startsMin)
        (moment zone lesson.date lesson.endsMin)


teacherLine : Lesson -> String
teacherLine lesson =
    if lesson.status == "substituted" && lesson.substitute /= "" then
        lesson.substitute

    else
        lesson.teacher


statusAttribute : Lesson -> Maybe TimeGrid.EventAttribute
statusAttribute lesson =
    if lesson.status == "cancelled" then
        Just TimeGrid.cancelled

    else
        Nothing


toneOf : Lesson -> Maybe Theme.Tone
toneOf lesson =
    case lesson.status of
        "cancelled" ->
            Just Theme.Danger

        "substituted" ->
            Just Theme.Warning

        _ ->
            Nothing


{-| The period a start belongs to: a start inside a period is that period, a start within the
15 minutes before a period snaps to it, and any other time (the break) is none (plan 5.2).
-}
periodFor : List Period -> Int -> Maybe Period
periodFor periods minutes =
    periods
        |> List.filter (\p -> (minutes >= p.startsMin && minutes < p.endsMin) || (minutes < p.startsMin && minutes >= p.startsMin - 15))
        |> List.sortBy .startsMin
        |> List.head


{-| "10:00" from minutes after midnight.
-}
clock : Int -> String
clock minutes =
    let
        two n =
            if n < 10 then
                "0" ++ String.fromInt n

            else
                String.fromInt n
    in
    two (minutes // 60) ++ ":" ++ two (modBy 60 minutes)
