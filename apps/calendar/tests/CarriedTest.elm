module CarriedTest exposing (suite)

{-| "More options": the event editor opens with everything the quick dialog had.
-}

import Api.EventEdit as EventEditApi
import Context exposing (Context)
import Editor exposing (Editor)
import Event.Carried as Carried
import Expect
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Locale as Locale
import Klar.MultiSelect as MultiSelect
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Page.EventEdit as EventEdit
import Page.EventEdit.Fields as Fields
import Page.EventEdit.Wall as Wall
import Route
import Test exposing (Test, describe, test)
import Time


day : Int -> Date
day d =
    Date.fromParts 2026 12 d |> Maybe.withDefault (Date.fromEpochDay 0)


context : Context
context =
    { settings = Settings.default
    , user = { name = "Bob Hansen", email = "bob@example.com" }
    , zone = Time.utc
    , zoneName = "Europe/Oslo"
    , now = Time.millisToPosix 0
    , today = day 14
    , calendars = []
    , people = []
    , permissions = []
    , eventMinutes = 30
    , address = ""
    , page = Route.EventEditPage
    }


{-| The quick dialog with every field filled in.
-}
dialog : Editor
dialog =
    let
        new =
            Editor.newEditor 30 (day 21) 615 "planning@example.com"
    in
    { new
        | summary = "Plan & review"
        , location = "Café = nord"
        , description = "First line\nsecond, 100 %"
        , color = Select.setValue (Just "11") new.color
        , guests = MultiSelect.setValues [ "dana@example.com", "o'neil+x@partner.example" ] new.guests
        , repeat =
            RecurrencePicker.setValue
                (Recurrence.fromRRule { start = day 21 } "FREQ=WEEKLY;COUNT=4;BYDAY=MO" |> Result.toMaybe)
                new.repeat
    }


allDay : Editor
allDay =
    { dialog
        | allDay = True
        , startDay = DatePicker.setValue (Just (day 22)) dialog.startDay
        , endDay = DatePicker.setValue (Just (day 23)) dialog.endDay
    }


{-| What the editor would send when it is saved as it opened.
-}
saved : Editor -> Maybe EventEditApi.Body
saved editor =
    let
        ( model, _ ) =
            EventEdit.enter context (Carried.query editor) Nothing (EventEdit.init "seed")
    in
    (Form.submit Locale.en Fields.form model.form).request
        |> Maybe.map
            (\r ->
                let
                    body =
                        EventEdit.toBody Nothing r.values
                in
                { body | rrule = Wall.ruleOf model.repeat (Remote.toMaybe model.base) }
            )


expected : EventEditApi.Body
expected =
    { calendarId = "planning@example.com"
    , title = "Plan & review"
    , allDay = False
    , start = "2026-12-21T10:15"
    , end = "2026-12-21T10:45"
    , from = "2026-12-21"
    , to = "2026-12-21"
    , zone = "Europe/Oslo"
    , rrule = "FREQ=WEEKLY;BYDAY=MO;COUNT=4"
    , guests = [ "dana@example.com", "o'neil+x@partner.example" ]
    , rooms = []
    , skipRoomOn = []
    , location = "Café = nord"
    , visibility = "default"
    , color = "11"
    , description = "First line\nsecond, 100 %"
    , version = Nothing
    }


suite : Test
suite =
    describe "Event.Carried"
        [ test "every field of the dialog is in the editor, and would be saved" <|
            \_ -> saved dialog |> Expect.equal (Just expected)
        , test "an all-day event stays one, on its own dates" <|
            \_ ->
                saved allDay
                    |> Expect.equal (Just { expected | allDay = True, start = "", end = "", from = "2026-12-22", to = "2026-12-23" })
        , test "all day turned off again has the hours of a new event" <|
            \_ ->
                EventEdit.enter context (Carried.query allDay) Nothing (EventEdit.init "seed")
                    |> Tuple.first
                    |> (\model -> ( Form.get Fields.fields.startTime model.form, Form.get Fields.fields.endTime model.form ))
                    |> Expect.equal ( Just { hour = 9, minute = 0 }, Just { hour = 9, minute = 30 } )
        , test "a repetition alone is unsaved work" <|
            \_ ->
                EventEdit.enter context "rrule=FREQ%3DDAILY" Nothing (EventEdit.init "seed")
                    |> Tuple.first
                    |> EventEdit.isDirty
                    |> Expect.equal True
        , test "a guest who is not an address is named, not dropped" <|
            \_ ->
                Editor.buildEvent { locale = Locale.en, zoneName = "Europe/Oslo", primaryId = "bob@example.com" }
                    { dialog | guests = MultiSelect.setValues [ "Maya" ] dialog.guests }
                    |> Result.map Tuple.first
                    |> Result.mapError (String.contains "Maya")
                    |> Expect.equal (Err True)
        ]
