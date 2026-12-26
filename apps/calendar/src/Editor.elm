module Editor exposing (Editor, Written, buildEvent, editorFor, exdateLine, fromWall, guestsOf, isAddress, newEditor, toWall, written)

{-| The event editor's form: the fields of the dialog, how an event or the click of
an empty slot fills them, and how they become an event to save.
-}

import Api.EventEdit as EventEdit
import Copy.Calendar as Copy
import Gcal exposing (Event, EventTime(..), ResponseStatus(..))
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Select as Select
import Occurrence exposing (Occurrence)


type alias Editor =
    { original : Maybe Occurrence
    , summary : String
    , allDay : Bool
    , start : DateTimePicker.State
    , end : DateTimePicker.State
    , startDay : DatePicker.State
    , endDay : DatePicker.State
    , repeat : RecurrencePicker.State
    , calendar : Select.State String
    , color : Select.State String
    , location : String
    , description : String
    , guests : MultiSelect.State String
    , problem : Maybe String
    , busy : Bool
    }


{-| What the person has chosen and typed, without the state of the fields: two of them tell whether a
form was changed.
-}
type alias Written =
    { texts : List String
    , guests : List String
    , allDay : Bool
    , times : List (Maybe DateTimePicker.DateTime)
    , days : List (Maybe Date)
    , repeat : Maybe Recurrence.Rule
    , choices : List (Maybe String)
    }


written : Editor -> Written
written editor =
    { texts = [ editor.summary, editor.location, editor.description ]
    , guests = MultiSelect.values editor.guests
    , allDay = editor.allDay
    , times = [ DateTimePicker.value editor.start, DateTimePicker.value editor.end ]
    , days = [ DatePicker.value editor.startDay, DatePicker.value editor.endDay ]
    , repeat = RecurrencePicker.value editor.repeat
    , choices = [ Select.value editor.calendar, Select.value editor.color ]
    }


{-| A new event of so many minutes on a date, from a minute of the day.
-}
newEditor : Int -> Date -> Int -> String -> Editor
newEditor length date minute calendarId =
    let
        toTime m =
            { hour = modBy 1440 m // 60, minute = modBy 60 m }

        endMinute =
            min (minute + length) (23 * 60 + 45)
    in
    { original = Nothing
    , summary = ""
    , allDay = False
    , start = DateTimePicker.init "event-start" |> DateTimePicker.setValue (Just { date = date, time = toTime minute })
    , end = DateTimePicker.init "event-end" |> DateTimePicker.setValue (Just { date = date, time = toTime endMinute })
    , startDay = DatePicker.init "event-start-day" |> DatePicker.setValue (Just date)
    , endDay = DatePicker.init "event-end-day" |> DatePicker.setValue (Just date)
    , repeat = RecurrencePicker.init "event-repeat" date
    , calendar = Select.init "event-calendar" |> Select.setValue (Just calendarId)
    , color = Select.init "event-color" |> Select.setValue (Just "")
    , location = ""
    , description = ""
    , guests = MultiSelect.init "event-guests"
    , problem = Nothing
    , busy = False
    }


toWall : DateTimePicker.DateTime -> Int
toWall dt =
    Date.toEpochDay dt.date * 1440 + dt.time.hour * 60 + dt.time.minute


fromWall : Int -> DateTimePicker.DateTime
fromWall wall =
    let
        day =
            floor (toFloat wall / 1440)

        minute =
            wall - day * 1440
    in
    { date = Date.fromEpochDay day, time = { hour = minute // 60, minute = modBy 60 minute } }


{-| The editor for an existing event: a recurring event is edited as a series,
from its first date.
-}
editorFor : Occurrence -> Editor
editorFor occ =
    let
        event =
            occ.event

        base =
            newEditor 60 occ.date 540 occ.calendar.id
    in
    { base
        | original = Just occ
        , summary = event.summary
        , location = event.location
        , description = event.description
        , color = Select.init "event-color" |> Select.setValue (Just event.colorId)
        , guests = MultiSelect.init "event-guests" |> MultiSelect.setOptions (guestsOf event)
    }
        |> (\e ->
                case ( event.start, event.end ) of
                    ( AllDay s, AllDay en ) ->
                        { e
                            | allDay = True
                            , startDay = DatePicker.setValue (Just s) e.startDay
                            , endDay = DatePicker.setValue (Just (Date.addDays -1 en)) e.endDay
                            , repeat = RecurrencePicker.init "event-repeat" s |> RecurrencePicker.setValue (Occurrence.rule event)
                        }

                    _ ->
                        let
                            s =
                                fromWall (Occurrence.wallOf event.start)

                            en =
                                fromWall (Occurrence.wallOf event.end)
                        in
                        { e
                            | allDay = False
                            , start = DateTimePicker.setValue (Just s) e.start
                            , end = DateTimePicker.setValue (Just en) e.end
                            , startDay = DatePicker.setValue (Just s.date) e.startDay
                            , endDay = DatePicker.setValue (Just en.date) e.endDay
                            , repeat = RecurrencePicker.init "event-repeat" s.date |> RecurrencePicker.setValue (Occurrence.rule event)
                        }
           )


buildEvent : { locale : Locale, zoneName : String, primaryId : String } -> Editor -> Result String ( String, Event )
buildEvent env editor =
    let
        times =
            if editor.allDay then
                case ( DatePicker.value editor.startDay, DatePicker.value editor.endDay ) of
                    ( Just s, Just e ) ->
                        if Date.compare e s == LT then
                            Err (Copy.endsBefore env.locale)

                        else
                            Ok ( AllDay s, AllDay (Date.addDays 1 e) )

                    _ ->
                        Err (Copy.chooseDays env.locale)

            else
                case ( DateTimePicker.value editor.start, DateTimePicker.value editor.end ) of
                    ( Just s, Just e ) ->
                        if toWall e <= toWall s then
                            Err (Copy.endAfter env.locale)

                        else
                            Ok
                                ( Timed { date = s.date, minute = s.time.hour * 60 + s.time.minute, offset = "", timeZone = env.zoneName }
                                , Timed { date = e.date, minute = e.time.hour * 60 + e.time.minute, offset = "", timeZone = env.zoneName }
                                )

                    _ ->
                        Err (Copy.chooseTimes env.locale)

        original =
            Maybe.map .event editor.original

        recurrence startTime =
            case RecurrencePicker.value editor.repeat of
                Just r ->
                    let
                        keptExdates =
                            case original of
                                Just o ->
                                    if Occurrence.wallOf o.start == Occurrence.wallOf startTime then
                                        List.filter (String.startsWith "EXDATE") o.recurrence

                                    else
                                        []

                                Nothing ->
                                    []
                    in
                    Ok (("RRULE:" ++ Recurrence.toRRule r) :: keptExdates)

                Nothing ->
                    case RecurrencePicker.problem editor.repeat of
                        Just problem ->
                            Err (RecurrencePicker.problemText env.locale problem)

                        Nothing ->
                            Ok []

        previousAnswer email =
            original
                |> Maybe.map .attendees
                |> Maybe.withDefault []
                |> List.filter (\a -> a.email == email)
                |> List.head

        attendees =
            MultiSelect.values editor.guests
                |> List.map String.toLower
                |> List.map
                    (\email ->
                        previousAnswer email
                            |> Maybe.withDefault { email = email, displayName = "", self = False, organizer = False, optional = False, responseStatus = NeedsAction, resource = False }
                    )
                |> (\guests ->
                        case original of
                            Just o ->
                                List.filter kept o.attendees ++ guests

                            Nothing ->
                                guests
                   )

        notAnAddress =
            MultiSelect.values editor.guests
                |> List.filter (\guest -> not (isAddress guest) && previousAnswer (String.toLower guest) == Nothing)
                |> List.head
                |> Maybe.map (Copy.guestInvalid env.locale >> Err)
    in
    Maybe.withDefault times notAnAddress
        |> Result.andThen
            (\( start, end ) ->
                recurrence start
                    |> Result.map
                        (\rec ->
                            let
                                base =
                                    Maybe.withDefault (Gcal.emptyEvent start end) original
                            in
                            ( Select.value editor.calendar |> Maybe.withDefault env.primaryId
                            , { base
                                | summary = String.trim editor.summary
                                , location = String.trim editor.location
                                , description = editor.description
                                , start = start
                                , end = end
                                , recurrence = rec
                                , attendees =
                                    if List.all .organizer attendees then
                                        []

                                    else
                                        attendees
                                , colorId = Select.value editor.color |> Maybe.withDefault ""
                                , organizer = Nothing
                                , iCalUID = ""
                              }
                            )
                        )
            )


isAddress : String -> Bool
isAddress text =
    case String.split "@" text of
        [ name, host ] ->
            name /= "" && String.contains "." host && not (String.endsWith "." host)

        _ ->
            False


{-| The guests the form shows, by name.
-}
guestsOf : Event -> List (Select.Option String)
guestsOf event =
    List.filter (not << kept) event.attendees |> List.map (\a -> EventEdit.person a.email a.displayName)


{-| An attendee the form does not show and a save keeps: the organiser, and a room (it is booked in
the full editor).
-}
kept : Gcal.Attendee -> Bool
kept attendee =
    attendee.organizer || attendee.resource


exdateLine : String -> Occurrence -> String
exdateLine zoneName occ =
    let
        compact =
            String.replace "-" "" (Date.toIso occ.date)
    in
    if occ.allDay then
        "EXDATE;VALUE=DATE:" ++ compact

    else
        let
            minute =
                modBy 1440 occ.start
        in
        "EXDATE;TZID="
            ++ zoneName
            ++ ":"
            ++ compact
            ++ "T"
            ++ String.padLeft 2 '0' (String.fromInt (minute // 60))
            ++ String.padLeft 2 '0' (String.fromInt (modBy 60 minute))
            ++ "00"
