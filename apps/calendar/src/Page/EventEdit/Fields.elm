module Page.EventEdit.Fields exposing (Fields, Values, fields, fill, form, newForm, prefill)

{-| The fields of the event editor and the three ways they get their first values: a new event,
a stored one, and the text the quick dialog had.
-}

import Api.EventEdit exposing (Editor)
import Context exposing (Context)
import Klar.Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Select as Select
import Klar.TimePicker as TimePicker
import Klar.Validate as Validate
import Page.EventEdit.Wall exposing (dateOf, endOf, orHour, queryPairs, startOf, timeOf)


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
        |> Form.setOptions fields.guests (List.map (\g -> Select.option g g) e.guests)
        |> Form.set fields.location e.location
        |> Form.set fields.visibility (Just e.visibility)
        |> Form.set fields.description e.description
        |> Form.markClean
