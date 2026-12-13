module DateTimestampTest exposing (suite)

{-| Tests of the timestamps of `Klar.Date`: `posixFromIso` and `posixToIso`.
-}

import Expect
import Fuzz
import Klar.Date as Date
import Test exposing (Test, describe, fuzz2, test)
import Time


suite : Test
suite =
    describe "Klar.Date timestamps"
        [ readingTests
        , offsetTests
        , fractionTests
        , calendarTests
        , refusalTests
        , writingTests
        , roundTripTests
        ]


{-| 2026-10-20T14:05:00Z
-}
moment : Int
moment =
    1792505100000


reads : String -> Int -> Test
reads text millis =
    test ("reads " ++ text) <|
        \_ ->
            Date.posixFromIso text
                |> Expect.equal (Just (Time.millisToPosix millis))


refuses : String -> Test
refuses text =
    test ("refuses \"" ++ text ++ "\"") <|
        \_ ->
            Date.posixFromIso text
                |> Expect.equal Nothing


readingTests : Test
readingTests =
    describe "reading"
        [ reads "2026-10-20T14:05:00Z" moment
        , reads "2026-10-20T14:05Z" moment
        , reads "  2026-10-20T14:05:00Z  " moment
        , reads "1970-01-01T00:00:00Z" 0
        , reads "2000-01-01T00:00:00Z" 946684800000
        , reads "1969-12-31T23:59:59.999Z" -1
        , reads "1969-07-20T20:17:40Z" -14182940000
        ]


offsetTests : Test
offsetTests =
    describe "offsets"
        [ reads "2026-10-20T16:05:00+02:00" moment
        , reads "2026-10-20T19:35:00+05:30" moment
        , reads "2026-10-20T19:50:00+05:45" moment
        , reads "2026-10-20T10:35:00-03:30" moment
        , reads "2026-10-21T04:05:00+14:00" moment
        , reads "2026-10-20T02:05:00-12:00" moment
        , reads "2026-10-20T14:05:00+00:00" moment
        , reads "2026-10-20T14:05:00-00:00" moment
        , reads "2026-10-21T00:05:00+10:00" moment
        , refuses "2026-10-19T23:05:00-15:00"
        , refuses "2026-10-21T04:06:00+14:01"
        , refuses "2026-10-20T02:04:00-12:01"
        , refuses "2026-10-20T14:05:00+15:00"
        , refuses "2026-10-20T14:05:00+02:60"
        , refuses "2026-10-20T14:05:00+0200"
        , reads "2026-10-20T16:05:00+02" moment
        , reads "2026-10-20T11:05:00-03" moment
        , reads "2026-10-21T04:05+14" moment
        , reads "2026-10-20 16:05:00.123456+02" (moment + 123)
        , refuses "2026-10-20T14:05:00+15"
        , refuses "2026-10-20T14:05:00-13"
        , refuses "2026-10-20T14:05:00+2"
        , refuses "2026-10-20T14:05:00+020"
        , refuses "2026-10-20T14:05:00+02:0"
        , refuses "2026-10-20T14:05:00+2:00"
        , refuses "2026-10-20T14:05:00 +02:00"
        , test "the change to summer time: one second between 01:59:59+01:00 and 03:00:00+02:00" <|
            \_ ->
                Maybe.map2 (\a b -> Time.posixToMillis b - Time.posixToMillis a)
                    (Date.posixFromIso "2026-03-29T01:59:59+01:00")
                    (Date.posixFromIso "2026-03-29T03:00:00+02:00")
                    |> Expect.equal (Just 1000)
        , test "a zone with the change reads the moments on each side in local time" <|
            \_ ->
                let
                    -- Oslo in 2026: +01:00, then +02:00 from 2026-03-29T01:00Z
                    oslo =
                        Time.customZone 60 [ { start = 1774746000000 // 60000, offset = 120 } ]
                in
                [ "2026-03-29T00:30:00Z", "2026-03-29T03:30:00+02:00" ]
                    |> List.filterMap Date.posixFromIso
                    |> List.map (\posix -> ( Time.toHour oslo posix, Time.toMinute oslo posix ))
                    |> Expect.equal [ ( 1, 30 ), ( 3, 30 ) ]
        ]


fractionTests : Test
fractionTests =
    describe "fractions of a second"
        [ reads "1970-01-01T00:00:00.5Z" 500
        , reads "1970-01-01T00:00:00.25Z" 250
        , reads "1970-01-01T00:00:00.123Z" 123
        , reads "1970-01-01T00:00:00.000Z" 0
        , reads "1970-01-01T00:00:00.1239Z" 123
        , reads "1970-01-01T00:00:00.999999999Z" 999
        , reads "1970-01-01T01:00:00.5+01:00" 500
        , reads "1969-12-31T23:59:59.5Z" -500
        , refuses "1970-01-01T00:00:00.Z"
        , refuses "1970-01-01T00:00:00,5Z"
        , reads "1970-01-01T02:00:00.1234567+02:00" 123
        , reads "1970-01-01T00:00:00.123456+00:00" 123
        , reads "1969-12-31T19:00:00.9999999-05:00" 999
        , refuses "1970-01-01T00:00:00.5.5Z"
        , refuses "1970-01-01T00:00:00.-5Z"
        , refuses "1970-01-01T00:00.5Z"
        ]


calendarTests : Test
calendarTests =
    describe "days and boundary years"
        [ reads "2024-02-29T12:00:00Z" 1709208000000
        , refuses "2026-02-29T12:00:00Z"
        , refuses "2026-04-31T00:00:00Z"
        , refuses "2026-13-01T00:00:00Z"
        , reads "0001-01-01T00:00:00Z" -62135596800000
        , reads "9999-12-31T23:59:59.999Z" 253402300799999
        , refuses "0000-12-31T23:59:59Z"
        , refuses "10000-01-01T00:00:00Z"
        , refuses "-0001-01-01T00:00:00Z"
        , refuses "0001-01-01T00:00:00+01:00"
        , reads "0001-01-01T00:00:00-01:00" (-62135596800000 + 3600000)
        , refuses "9999-12-31T23:00:00-12:00"
        , reads "9999-12-31T23:00:00+12:00" (253402300799999 + 1 - 13 * 3600000)
        , refuses "+2026-10-20T14:05:00Z"
        ]


refusalTests : Test
refusalTests =
    describe "everything else"
        [ refuses ""
        , refuses "garbage"
        , refuses "2026-10-20"
        , refuses "2026-10-20T"
        , refuses "2026-10-20TZ"
        , refuses "2026-10-20T14:05:00"
        , refuses "2026-10-20T14:05"
        , reads "2026-10-20t14:05:00Z" moment
        , reads "2026-10-20T14:05:00z" moment
        , reads "2026-10-20 14:05:00Z" moment
        , reads "2026-10-20 14:05:00.123456+00:00" (moment + 123)
        , refuses "2026-10-20_14:05:00Z"
        , refuses "2026-10-20  14:05:00Z"
        , refuses "2026-10-20T24:00:00Z"
        , refuses "2026-10-20T24:00Z"
        , refuses "2026-10-20T23:60:00Z"
        , refuses "2026-10-20T23:59:60Z"
        , refuses "2026-10-20T14Z"
        , refuses "2026-10-20T14:5Z"
        , refuses "2026-10-20T14:05:0Z"
        , refuses "2026-10-20T1405Z"
        , refuses "2026-10-20T14:05:00:00Z"
        , refuses "2026-10-20T14:05:00ZZ"
        , refuses "2026-10-20T14:05:00+02:00Z"
        , refuses "2026-10-20T14:05:00Z+02:00"
        , refuses "2026-10-20T14:05:00UTC"
        , refuses "2026-10-20T-1:05:00Z"
        , refuses "2026-1-20T14:05:00Z"
        , refuses "2026-10-20TT14:05:00Z"
        , refuses "2026-10-20T14:05:00 Z"
        , refuses "2026-10-20T 14:05:00Z"
        ]


writingTests : Test
writingTests =
    let
        writes millis text =
            test ("writes " ++ String.fromInt millis) <|
                \_ ->
                    Date.posixToIso (Time.millisToPosix millis)
                        |> Expect.equal text
    in
    describe "writing"
        [ writes 0 "1970-01-01T00:00:00.000Z"
        , writes -1 "1969-12-31T23:59:59.999Z"
        , writes moment "2026-10-20T14:05:00.000Z"
        , writes (moment + 250) "2026-10-20T14:05:00.250Z"
        , writes 1709208000007 "2024-02-29T12:00:00.007Z"
        , writes -14182940000 "1969-07-20T20:17:40.000Z"
        , writes ((((24 + 1) * 3600 + 2 * 60 + 3) * 1000) + 999) "1970-01-02T01:02:03.999Z"
        , writes -62135596800000 "0001-01-01T00:00:00.000Z"
        , writes -62135596800001 "0001-01-01T00:00:00.000Z"
        , writes 253402300799999 "9999-12-31T23:59:59.999Z"
        , writes 253402300800000 "10000-01-01T00:00:00.000Z"
        ]


roundTripTests : Test
roundTripTests =
    describe "round trip"
        [ fuzz2 (Fuzz.intRange -719162 2932896) (Fuzz.intRange 0 86399999) "posixFromIso reads back what posixToIso writes, years 1 to 9999" <|
            \days ofDay ->
                let
                    posix =
                        Time.millisToPosix (days * 86400000 + ofDay)
                in
                Date.posixFromIso (Date.posixToIso posix)
                    |> Expect.equal (Just posix)
        , fuzz2 (Fuzz.intRange -719162 2932896) (Fuzz.intRange 0 86399998) "timestamps sort as text in the order of time" <|
            \days ofDay ->
                let
                    a =
                        days * 86400000 + ofDay

                    b =
                        a + 1
                in
                Basics.compare (Date.posixToIso (Time.millisToPosix a)) (Date.posixToIso (Time.millisToPosix b))
                    |> Expect.equal LT
        ]
