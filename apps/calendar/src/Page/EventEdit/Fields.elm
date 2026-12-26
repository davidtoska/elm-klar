module Page.EventEdit.Fields exposing (Fields, Values, fields, fill, follow, form, newForm, prefill, shownLocation, startWall, toBody, withNames)

{-| The fields of the event editor and the three ways they get their first values: a new event,
a stored one, and the text the quick dialog had.
-}

import Api.EventEdit as EventEdit exposing (Editor)
import Context exposing (Context)
import Klar.Autocomplete as Autocomplete
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Select as Select
import Klar.TimePicker as TimePicker
import Klar.Validate as Validate
import Page.EventEdit.Guests as Guests
import Page.EventEdit.Wall exposing (dateOf, endOf, orHour, queryPairs, startOf, timeOf, timedText)


type alias Fields =
    { title : Form.Field String
    , allDay : Form.Field Bool
    , startDate : Form.Field (Maybe Date)
    , startTime : Form.Field (Maybe TimePicker.Time)
    , endDate : Form.Field (Maybe Date)
    , endTime : Form.Field (Maybe TimePicker.Time)
    , zone : Form.Field (Maybe String)
    , guests : Form.Field (List String)
    , location : Form.Field String
    , visibility : Form.Field (Maybe String)
    , description : Form.Field String
    }


type alias Values =
    { title : String
    , allDay : Bool
    , startDate : Date
    , startTime : Maybe TimePicker.Time
    , endDate : Date
    , endTime : Maybe TimePicker.Time
    , zone : String
    , guests : List String
    , location : Maybe String
    , visibility : String
    , description : Maybe String
    }


form : Form.Form () Fields Values
form =
    Spec.define "event-editor" Fields Values
        |> Spec.with (Spec.text "Title" |> named "Title" "Tittel" |> Spec.required |> Spec.rules [ Validate.maxLength 300 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.toggle "All day" |> named "All day" "Hele dagen" |> Spec.serverKey "allDay")
        |> Spec.with (Spec.date "Starts on" |> named "Starts on" "Starter" |> Spec.required |> Spec.serverKey "from")
        |> Spec.with (Spec.time "Start time" |> named "Start time" "Starttid" |> Spec.serverKey "start")
        |> Spec.with (Spec.date "Ends on" |> named "Ends on" "Slutter" |> Spec.required |> Spec.serverKey "to")
        |> Spec.with (Spec.time "End time" |> named "End time" "Sluttid" |> Spec.serverKey "end")
        |> Spec.with (Spec.choice Ids.string "Time zone" |> named "Time zone" "Tidssone" |> Spec.required |> Spec.serverKey "zone")
        |> Spec.with (Spec.choices Ids.string "Guests" |> named "Guests" "Gjester" |> Spec.serverKey "guests")
        |> Spec.with (Spec.text "Location" |> named "Location" "Sted" |> Spec.serverKey "location")
        |> Spec.with (Spec.choice Ids.string "Visibility" |> named "Visibility" "Synlighet" |> Spec.required |> Spec.serverKey "visibility" |> Spec.initial (Just "default"))
        |> Spec.with (Spec.text "Description" |> named "Description" "Beskrivelse" |> Spec.serverKey "description")
        |> Spec.shownWhen timed .startTime
        |> Spec.requiredWhen timed .startTime
        |> Spec.shownWhen timed .endTime
        |> Spec.requiredWhen timed .endTime
        |> Spec.build


named : String -> String -> Spec.Spec c o -> Spec.Spec c o
named en nb =
    Spec.label (\locale -> Locale.pick locale { en = en, nb = nb })


{-| An all-day event has dates only: the times are hidden and not sent.
-}
timed : Fields -> Form.State () -> Bool
timed handles state =
    not (Form.get handles.allDay state)


fields : Fields
fields =
    Form.fields form


{-| The values the quick dialog had (`More options`): `title`, `start` and `end` as a wall clock,
`location` and `description`, in the query of `#/event/new`. The form stays dirty with them.
-}
prefill : String -> Form.State () -> Form.State ()
prefill query state =
    let
        pairs =
            queryPairs query

        apply ( key, value ) s =
            case key of
                "title" ->
                    Form.set fields.title value s

                "start" ->
                    s |> Form.set fields.startDate (dateOf value) |> Form.set fields.startTime (timeOf value)

                "end" ->
                    s |> Form.set fields.endDate (dateOf value) |> Form.set fields.endTime (timeOf value)

                "location" ->
                    Form.set fields.location value s

                "description" ->
                    Form.set fields.description value s

                "guest" ->
                    let
                        guests =
                            Form.get fields.guests s ++ [ value ]
                    in
                    s |> Form.setOptions fields.guests (List.map (\g -> Select.option g g) guests) |> Form.set fields.guests guests

                _ ->
                    s
    in
    List.foldl apply state pairs


{-| The guests of the form by the names that are known now.
-}
withNames : Guests.Names -> Form.State () -> Form.State ()
withNames names state =
    Form.setOptions fields.guests (List.map (Guests.option names) (Form.get fields.guests state)) state


{-| The body of a save: the stored rule and calendar are kept, the version is the one the
form was loaded at.
-}
toBody : Maybe Editor -> String -> Values -> EventEdit.Body
toBody base ownCalendar v =
    { calendarId = base |> Maybe.map .calendarId |> Maybe.withDefault ownCalendar
    , title = v.title
    , allDay = v.allDay
    , start = timedText v.allDay v.startDate v.startTime
    , end = timedText v.allDay v.endDate v.endTime
    , from = Date.toIso v.startDate
    , to = Date.toIso v.endDate
    , zone = v.zone
    , rrule = base |> Maybe.map .rrule |> Maybe.withDefault ""
    , guests = v.guests
    , rooms = base |> Maybe.map .rooms |> Maybe.withDefault []
    , skipRoomOn = []
    , location = Maybe.withDefault "" v.location
    , visibility = v.visibility
    , description = Maybe.withDefault "" v.description
    , version = base |> Maybe.map .version
    }


{-| The start in the form as minutes on the wall, when its date and its time are both there.
-}
startWall : Form.State () -> Maybe Int
startWall state =
    wallMinutes (Form.get fields.startDate state) (Form.get fields.startTime state)


wallMinutes : Maybe Date -> Maybe TimePicker.Time -> Maybe Int
wallMinutes =
    Maybe.map2 (\date time -> Date.toEpochDay date * 1440 + time.hour * 60 + time.minute)


{-| The person moved the start: the end moves as far, so the event keeps its length. `before` is
the last whole start the form had.
-}
follow : Maybe Int -> Form.State () -> Form.State ()
follow before state =
    case ( before, startWall state, wallMinutes (Form.get fields.endDate state) (Form.get fields.endTime state) ) of
        ( Just old, Just new, Just end ) ->
            if old == new then
                state

            else
                let
                    wall =
                        end + new - old
                in
                state
                    |> Form.set fields.endDate (Just (Date.fromEpochDay (wall // 1440)))
                    |> Form.set fields.endTime (Just { hour = modBy 1440 wall // 60, minute = modBy 60 wall })

        _ ->
            state


{-| The location field shows the form's text when it was set from outside (a stored event, the
quick dialog, a merge); while the user types, the two are already the same.
-}
shownLocation : Form.State () -> Autocomplete.State String -> Autocomplete.State String
shownLocation state shown =
    if Autocomplete.text shown == Form.get fields.location state then
        shown

    else
        Autocomplete.setText (Form.get fields.location state) shown


newForm : Context -> Form.State ()
newForm ctx =
    let
        end =
            min (9 * 60 + ctx.eventMinutes) (23 * 60 + 55)
    in
    Form.init form
        |> Form.set fields.startDate (Just ctx.today)
        |> Form.set fields.startTime (Just { hour = 9, minute = 0 })
        |> Form.set fields.endDate (Just ctx.today)
        |> Form.set fields.endTime (Just { hour = end // 60, minute = modBy 60 end })
        |> Form.set fields.zone (Just ctx.zoneName)
        |> Form.set fields.visibility (Just "default")
        |> Form.markClean


{-| The form filled from a stored event, clean. An all-day event keeps 09:00 to 10:00 behind
its hidden times, so turning "All day" off gives an hour.
-}
fill : Editor -> Form.State () -> Form.State ()
fill e state =
    state
        |> Form.set fields.title e.title
        |> Form.set fields.allDay e.allDay
        |> Form.set fields.startDate (dateOf (startOf e))
        |> Form.set fields.startTime (orHour 9 (timeOf e.start))
        |> Form.set fields.endDate (dateOf (endOf e))
        |> Form.set fields.endTime (orHour 10 (timeOf e.end))
        |> Form.set fields.zone (Just e.zone)
        |> Form.setOptions fields.guests e.named
        |> Form.set fields.location e.location
        |> Form.set fields.visibility (Just e.visibility)
        |> Form.set fields.description e.description
        |> Form.markClean
