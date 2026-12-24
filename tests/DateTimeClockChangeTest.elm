module DateTimeClockChangeTest exposing (suite)

{-| The recipes of the docs of `Klar.DateTimePicker.toPosix` and `Klar.TimePicker.Time`,
written out as they stand there and run for Europe/Oslo in 2026: summer time starts on 29
March (02:00 becomes 03:00) and ends on 25 October (03:00 becomes 02:00).
-}

import Expect
import Klar.Date as Date
import Klar.DateTimePicker as DateTimePicker
import Klar.TimePicker as TimePicker
import Test exposing (Test, describe, test)
import Time


{-| `elm/time` starts an era the minute after its `start`, so each starts a minute early
here to change at the right moment.
-}
oslo : Time.Zone
oslo =
    Time.customZone 60
        [ { start = minutes "2026-10-25T00:59:00Z", offset = 60 }
        , { start = minutes "2026-03-29T00:59:00Z", offset = 120 }
        ]


minutes : String -> Int
minutes iso =
    millis iso // 1000 // 60


millis : String -> Int
millis iso =
    Date.posixFromIso iso |> Maybe.map Time.posixToMillis |> Maybe.withDefault 0


isSkipped : Time.Zone -> DateTimePicker.DateTime -> Bool
isSkipped zone local =
    DateTimePicker.fromPosix zone (DateTimePicker.toPosix zone local) /= local


happensTwice : Time.Zone -> DateTimePicker.DateTime -> Bool
happensTwice zone local =
    let
        hourLater =
            Time.posixToMillis (DateTimePicker.toPosix zone local) + 3600000
    in
    DateTimePicker.fromPosix zone (Time.millisToPosix hourLater) == local


closingMinute : TimePicker.Time -> Int
closingMinute closes =
    if TimePicker.toMinutes closes == 0 then
        1440

    else
        TimePicker.toMinutes closes


{-| The moment, whether it is skipped, and whether it happens twice.
-}
moment : String -> String -> Bool -> Bool -> Test
moment local utc skipped twice =
    test (local ++ " in Oslo") <|
        \_ ->
            DateTimePicker.fromIso local
                |> Maybe.map
                    (\at ->
                        ( Time.posixToMillis (DateTimePicker.toPosix oslo at)
                        , isSkipped oslo at
                        , happensTwice oslo at
                        )
                    )
                |> Expect.equal (Just ( millis utc, skipped, twice ))


suite : Test
suite =
    describe "A local date and time as a moment"
        [ moment "2026-03-29T01:59" "2026-03-29T00:59:00Z" False False
        , moment "2026-03-29T02:00" "2026-03-29T01:00:00Z" True False
        , moment "2026-03-29T02:30" "2026-03-29T01:30:00Z" True False
        , moment "2026-03-29T03:00" "2026-03-29T01:00:00Z" False False
        , moment "2026-03-29T09:00" "2026-03-29T07:00:00Z" False False
        , moment "2026-10-25T01:59" "2026-10-24T23:59:00Z" False False
        , moment "2026-10-25T02:00" "2026-10-25T00:00:00Z" False True
        , moment "2026-10-25T02:59" "2026-10-25T00:59:00Z" False True
        , moment "2026-10-25T03:00" "2026-10-25T02:00:00Z" False False
        , moment "2026-10-25T09:00" "2026-10-25T08:00:00Z" False False
        , moment "2026-07-01T12:00" "2026-07-01T10:00:00Z" False False
        , test "adding the minutes to the start of the day is an hour off on such a day" <|
            \_ ->
                Date.fromIso "2026-10-25"
                    |> Maybe.map (\date -> Time.posixToMillis (Date.toPosix oslo date) + 9 * 3600000 == millis "2026-10-25T08:00:00Z")
                    |> Expect.equal (Just False)
        , test "a closing time of 00:00 is the end of the day, and shows as 00:00 again" <|
            \_ ->
                [ closingMinute { hour = 0, minute = 0 }, closingMinute { hour = 16, minute = 30 } ]
                    |> Expect.equal [ 1440, 990 ]
        , test "minute 1440 is 00:00 in the field" <|
            \_ -> TimePicker.fromMinutes 1440 |> Expect.equal { hour = 0, minute = 0 }
        ]
