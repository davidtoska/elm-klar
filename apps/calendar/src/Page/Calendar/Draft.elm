module Page.Calendar.Draft exposing (editorAt, eventTimes, nextHour, restored, shifted)

{-| What a finished gesture on the grid means as an event: its start and end, and the
editor of a new event at the time that was chosen.
-}

import Api.Occurrences as Served
import Context exposing (Context)
import Editor exposing (Editor, fromWall, newEditor)
import Gcal exposing (EventTime(..))
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.TimeGrid as TimeGrid
import Occurrence exposing (Occurrence)
import Time
import Zone


nextHour : Context -> Int
nextHour ctx =
    min (22 * 60) ((Time.toHour ctx.zone ctx.now + 1) * 60)


{-| The start and end of an event for a time of the grid: wall clock times in the
person's zone, or whole days with the exclusive end of the Google API.
-}
eventTimes : Context -> TimeGrid.When -> ( EventTime, EventTime )
eventTimes ctx when =
    case when of
        TimeGrid.Timed t ->
            let
                timed posix =
                    timedAt ctx (Zone.posixToWall ctx.zone posix)
            in
            ( timed t.start, timed t.end )

        TimeGrid.AllDay d ->
            ( AllDay d.from, AllDay (Date.addDays 1 d.to) )


{-| The fetched occurrences with a moved one drawn at its new time, until the list is fetched again.
-}
shifted : Occurrence -> TimeGrid.When -> List Served.Occurrence -> List Served.Occurrence
shifted occ when =
    let
        shift item =
            if item.calendarId == occ.calendar.id && item.eventId == occ.event.id then
                case when of
                    TimeGrid.Timed t ->
                        { item | startMs = Time.posixToMillis t.start, endMs = Time.posixToMillis t.end }

                    TimeGrid.AllDay _ ->
                        item

            else
                item
    in
    List.map shift


timedAt : Context -> Int -> EventTime
timedAt ctx wall =
    let
        day =
            floor (toFloat wall / 1440)
    in
    Timed { date = Date.fromEpochDay day, minute = wall - day * 1440, offset = "", timeZone = ctx.zoneName }


{-| The start and end an occurrence had, as they were on the wall of the person's zone:
what Undo writes back after a move.
-}
restored : Context -> { a | start : Int, end : Int, allDay : Bool } -> ( EventTime, EventTime )
restored ctx occ =
    if occ.allDay then
        ( AllDay (Date.fromEpochDay (occ.start // 1440)), AllDay (Date.fromEpochDay (occ.end // 1440)) )

    else
        ( timedAt ctx occ.start, timedAt ctx occ.end )


{-| The editor of a new event at a time chosen on the grid. `focus` is the date the page
shows and `calendarId` the calendar a new event goes to. One slot of the grid is a press, not a
length: the event gets the length a new event has.
-}
editorAt : Context -> { focus : Date, calendarId : String, slot : Int } -> TimeGrid.When -> Editor
editorAt ctx { focus, calendarId, slot } when =
    case eventTimes ctx when of
        ( Timed s, Timed e ) ->
            let
                base =
                    newEditor ctx.eventMinutes s.date s.minute calendarId

                drawn =
                    (Date.toEpochDay e.date - Date.toEpochDay s.date) * 1440 + e.minute - s.minute
            in
            if drawn == slot then
                base

            else
                { base
                    | end = DateTimePicker.setValue (Just (fromWall (Date.toEpochDay e.date * 1440 + e.minute))) base.end
                    , endDay = DatePicker.setValue (Just e.date) base.endDay
                }

        ( AllDay s, AllDay e ) ->
            let
                base =
                    newEditor ctx.eventMinutes s 540 calendarId
            in
            { base | allDay = True, endDay = DatePicker.setValue (Just (Date.addDays -1 e)) base.endDay }

        _ ->
            newEditor ctx.eventMinutes focus (nextHour ctx) calendarId
