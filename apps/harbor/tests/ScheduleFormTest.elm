module ScheduleFormTest exposing (suite)

import Api
import Api.Schedule exposing (Booking)
import Dict
import Expect
import Klar.DateTimePicker as DateTimePicker
import Klar.Locale as Locale
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote
import Page.ScheduleForm as ScheduleForm exposing (Target(..))
import Test exposing (Test, describe, test)
import Time


booking : Booking
booking =
    { id = "b-1", workItem = "w-1", title = "Install", customer = "Beacon", revision = 1, resource = "team-1", start = Time.millisToPosix 1800000000000, end = Time.millisToPosix 1800007200000, done = False }


moving : ScheduleForm.Model
moving =
    ScheduleForm.init Time.utc (Move booking) { job = Nothing, resource = Just booking.resource, start = Just booking.start, hours = 2 }


suite : Test
suite =
    describe "The booking dialog asks before it is left only when something is changed (harbor-g2-1)"
        [ test "a booking that was opened" <|
            \_ -> ScheduleForm.isDirty moving |> Expect.equal False
        , test "a new one from the backlog, or from marked hours" <|
            \_ ->
                [ { job = Just "w-1", resource = Nothing, start = Nothing, hours = 4 }, { job = Nothing, resource = Just "team-1", start = Just booking.start, hours = 1.5 } ]
                    |> List.map (ScheduleForm.init Time.utc New >> ScheduleForm.isDirty)
                    |> Expect.equal [ False, False ]
        , test "a letter in the reason, and the letter removed again" <|
            \_ -> [ "x", "" ] |> List.map (\reason -> ScheduleForm.isDirty { moving | reason = reason }) |> Expect.equal [ True, False ]
        , test "another length, also one that is no number yet" <|
            \_ -> [ NumberInput.setValue (Just 3) moving.hours, NumberInput.clear moving.hours ] |> List.map (\hours -> ScheduleForm.isDirty { moving | hours = hours }) |> Expect.equal [ True, True ]
        , test "another start, and the same one again" <|
            \_ ->
                [ Time.millisToPosix 1800003600000, booking.start ]
                    |> List.map (\at -> ScheduleForm.isDirty { moving | start = DateTimePicker.setValue (Just (DateTimePicker.fromPosix Time.utc at)) moving.start })
                    |> Expect.equal [ True, False ]
        , test "a refusal of the server is not typing" <|
            \_ -> ScheduleForm.isDirty (ScheduleForm.failed Locale.en (Api.problem Remote.validation { code = "validation", message = "No", fields = Dict.empty }) moving) |> Expect.equal False
        ]
