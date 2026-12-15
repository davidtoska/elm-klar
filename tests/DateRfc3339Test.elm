module DateRfc3339Test exposing (suite)

{-| `Klar.Date.posixFromIso` against what real servers send: Go's
`time.RFC3339` and `time.RFC3339Nano`, the examples of RFC 3339 section 5.8,
and the separators RFC 3339 allows. `DateTimestampTest` covers the edges of
the parser; this file covers the wire formats.
-}

import Expect
import Klar.Date as Date
import Test exposing (Test, describe, test)
import Time


suite : Test
suite =
    describe "Klar.Date RFC 3339"
        [ goTests
        , offsetTests
        , fractionTests
        , separatorTests
        , rfcExampleTests
        , leapDayTests
        , rejectTests
        , writingTests
        ]


{-| 2026-12-15T21:16:45Z
-}
moment : Int
moment =
    1797369405000


reads : String -> Int -> Test
reads text millis =
    test ("reads " ++ text) <|
        \_ ->
            Date.posixFromIso text
                |> Expect.equal (Just (Time.millisToPosix millis))


rejects : String -> Test
rejects text =
    test ("rejects \"" ++ text ++ "\"") <|
        \_ ->
            Date.posixFromIso text
                |> Expect.equal Nothing


goTests : Test
goTests =
    describe "Go time.RFC3339 and time.RFC3339Nano"
        [ reads "2026-12-15T21:16:45Z" moment
        , reads "2026-12-15T22:16:45+01:00" moment
        , reads "2026-12-15T21:16:45.1Z" (moment + 100)
        , reads "2026-12-15T21:16:45.12Z" (moment + 120)
        , reads "2026-12-15T21:16:45.123Z" (moment + 123)
        , reads "2026-12-15T21:16:45.1234Z" (moment + 123)
        , reads "2026-12-15T21:16:45.12345Z" (moment + 123)
        , reads "2026-12-15T21:16:45.123456Z" (moment + 123)
        , reads "2026-12-15T21:16:45.1234567Z" (moment + 123)
        , reads "2026-12-15T21:16:45.12345678Z" (moment + 123)
        , reads "2026-12-15T21:16:45.123456789Z" (moment + 123)
        , reads "2026-12-15T22:16:45.123456789+01:00" (moment + 123)
        ]


offsetTests : Test
offsetTests =
    describe "offsets"
        [ reads "2026-12-15T22:16:45+01:00" moment
        , reads "2026-12-15T16:16:45-05:00" moment
        , reads "2026-12-16T02:46:45+05:30" moment
        , reads "2026-12-16T03:01:45+05:45" moment
        , reads "2026-12-15T17:46:45-03:30" moment
        , reads "2026-12-16T11:16:45+14:00" moment
        , reads "2026-12-15T09:16:45-12:00" moment
        , reads "2026-12-15T21:16:45+00:00" moment
        , reads "2026-12-15T21:16:45-00:00" moment
        , test "the same moment from every offset" <|
            \_ ->
                [ "2026-12-15T21:16:45Z", "2026-12-15T22:16:45+01:00", "2026-12-15T16:16:45-05:00", "2026-12-16T02:46:45+05:30" ]
                    |> List.filterMap Date.posixFromIso
                    |> List.map Time.posixToMillis
                    |> Expect.equal [ moment, moment, moment, moment ]
        , test "an offset that crosses midnight backwards changes the day" <|
            \_ ->
                Date.posixFromIso "2026-12-16T00:30:00+01:00"
                    |> Maybe.map (Date.fromPosix Time.utc >> Date.toIso)
                    |> Expect.equal (Just "2026-12-15")
        , test "an offset that crosses midnight forwards changes the day" <|
            \_ ->
                Date.posixFromIso "2026-12-15T23:30:00-01:00"
                    |> Maybe.map (Date.fromPosix Time.utc >> Date.toIso)
                    |> Expect.equal (Just "2026-12-16")
        , rejects "2026-12-15T21:16:45+14:01"
        , rejects "2026-12-15T21:16:45-12:01"
        , rejects "2026-12-15T21:16:45+23:59"
        , rejects "2026-12-15T21:16:45+01:60"
        , rejects "2026-12-15T21:16:45+0100"
        , rejects "2026-12-15T21:16:45+1:00"
        ]


fractionTests : Test
fractionTests =
    describe "fractions are cut to the millisecond, never rounded"
        [ reads "2026-12-15T21:16:45.9999Z" (moment + 999)
        , reads "2026-12-15T21:16:45.999999999Z" (moment + 999)
        , reads "2026-12-15T21:16:45.0005Z" moment
        , reads "2026-12-15T21:16:45.000000001Z" moment
        , reads "2026-12-15T21:16:45.000Z" moment
        , reads "2026-12-15T21:16:45.050Z" (moment + 50)
        , reads "1969-12-31T23:59:59.9999Z" -1
        , rejects "2026-12-15T21:16:45.Z"
        , rejects "2026-12-15T21:16:45,123Z"
        , rejects "2026-12-15T21:16.5Z"
        ]


separatorTests : Test
separatorTests =
    describe "separators RFC 3339 allows (section 5.6, note)"
        [ reads "2026-12-15t21:16:45z" moment
        , reads "2026-12-15 21:16:45Z" moment
        , reads "2026-12-15 22:16:45+01:00" moment
        , reads "2026-12-15t21:16:45.5z" (moment + 500)
        , rejects "2026-12-15_21:16:45Z"
        , rejects "2026-12-15  21:16:45Z"
        ]


rfcExampleTests : Test
rfcExampleTests =
    describe "the examples of RFC 3339 section 5.8"
        [ reads "1985-04-12T23:20:50.52Z" 482196050520
        , reads "1996-12-19T16:39:57-08:00" 851042397000
        , reads "1937-01-01T12:00:27.87+00:20" -1041337172130

        -- leap seconds: Time.Posix has none
        , rejects "1990-12-31T23:59:60Z"
        , rejects "1990-12-31T15:59:60-08:00"
        ]


leapDayTests : Test
leapDayTests =
    describe "leap days"
        [ reads "2024-02-29T23:59:59.999Z" 1709251199999
        , reads "2028-02-29T00:00:00Z" 1835395200000
        , reads "2000-02-29T00:00:00Z" 951782400000
        , rejects "2026-02-29T00:00:00Z"
        , rejects "1900-02-29T00:00:00Z"
        , rejects "2026-02-30T00:00:00Z"
        , rejects "2026-04-31T00:00:00Z"
        ]


rejectTests : Test
rejectTests =
    describe "rejects"
        [ rejects "2026-12-15T21:16:45"
        , rejects "2026-12-15T21:16:45.123"
        , rejects "2026-12-15 21:16:45"
        , rejects "2026-12-15"
        , rejects "2026-12-15T24:00:00Z"
        , rejects "2026-12-15T23:60:00Z"
        , rejects "2026-12-15T21:16:45 Z"
        , rejects "2026-12-15T21:16:45 +01:00"
        , rejects "2026-12-15T21:16:45UTC"
        , rejects "2026-12-15T21:16:45GMT+1"
        , rejects "20261215T211645Z"
        , rejects "1797369405000"
        , rejects ""
        ]


writingTests : Test
writingTests =
    describe "posixToIso writes what posixFromIso and Go's time.RFC3339 read"
        [ test "the fixed form" <|
            \_ ->
                Date.posixToIso (Time.millisToPosix (moment + 7))
                    |> Expect.equal "2026-12-15T21:16:45.007Z"
        , test "a leap day" <|
            \_ ->
                Date.posixToIso (Time.millisToPosix 1709251199999)
                    |> Expect.equal "2024-02-29T23:59:59.999Z"
        , test "reads back what it writes" <|
            \_ ->
                Date.posixFromIso (Date.posixToIso (Time.millisToPosix (moment + 123)))
                    |> Expect.equal (Just (Time.millisToPosix (moment + 123)))
        ]
