module ScheduleTest exposing (suite)

import Api.Schedule as Schedule
import Copy.Schedule as Words
import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "the week of the schedule"
        [ test "a day with routes says how many are covered, one without says its shifts" <|
            \_ ->
                [ Words.cover Locale.en { shifts = 5, routes = 4, covered = 3 }
                , Words.cover Locale.nb { shifts = 1, routes = 0, covered = 0 }
                , Words.cover Locale.en { shifts = 0, routes = 0, covered = 0 }
                ]
                    |> Expect.equal [ "3 of 4 covered", "1 vakt", "0 shifts" ]
        , test "hours against the contract have one decimal at most, in the way of the language" <|
            \_ ->
                [ Words.hoursOf Locale.en 1830 2250, Words.hoursOf Locale.nb 1830 2250, Words.hoursOf Locale.en 0 2400 ]
                    |> Expect.equal [ "30.5 / 37.5 h", "30,5 / 37,5 t", "0 / 40 h" ]
        , test "the answer of a copy names who was skipped and why" <|
            \_ ->
                D.decodeString Schedule.copiedDecoder """{"created":2,"skipped":[{"driverId":3,"driverName":"Jonas Lie","day":"2026-12-21","reason":"The driver is absent at this time."}]}"""
                    |> Expect.equal (Ok { created = 2, skipped = [ { driverName = "Jonas Lie", day = "2026-12-21", reason = "The driver is absent at this time." } ] })
        , test "one shift is not plural" <|
            \_ -> Words.copied Locale.en 1 0 |> Expect.equal "1 shift is planned."
        ]
