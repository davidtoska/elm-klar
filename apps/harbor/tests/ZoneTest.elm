module ZoneTest exposing (suite)

import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)
import Time
import Zone


{-| UTC minutes since the epoch at a day of 2027 and an hour. The day counts from 1 for
1 January; the epoch day of 1 January 2027 is 20819.
-}
at : Int -> Int -> Int
at dayOfYear hour =
    (20819 + dayOfYear - 1) * 1440 + hour * 60


{-| Oslo as the server answers it: +01:00 (60) before 28 March 2027 (day 87), +02:00 from
01:00 UTC that day and +01:00 again from 01:00 UTC on 31 October (day 304); newest first.
-}
oslo : Zone.Data
oslo =
    { name = "Europe/Oslo"
    , default = 60
    , eras = [ { start = at 304 1, offset = 60 }, { start = at 87 1, offset = 120 } ]
    }


hourAt : Int -> Int -> Int
hourAt dayOfYear minuteOfDay =
    Time.toHour (Zone.toZone oslo) (Time.millisToPosix ((at dayOfYear 0 + minuteOfDay) * 60000))


suite : Test
suite =
    describe "Zone"
        [ test "the spring change: 00:59 UTC is 01:59, 01:00 UTC is 03:00 in Oslo (28 March 2027)" <|
            \_ ->
                Expect.equal ( 1, 3 ) ( hourAt 87 59, hourAt 87 60 )
        , test "the autumn change: 00:59 UTC is 02:59, 01:00 UTC is 02:00 in Oslo (31 October 2027)" <|
            \_ ->
                Expect.equal ( 2, 2 ) ( hourAt 304 59, hourAt 304 60 )
        , test "the session answer decodes into the data" <|
            \_ ->
                D.decodeString Zone.decoder """{"name":"Europe/Oslo","offset":60,"default":60,"offsets":[{"start":6000,"offset":60},{"start":3000,"offset":120}]}"""
                    |> Expect.equal (Ok { name = "Europe/Oslo", default = 60, eras = [ { start = 6000, offset = 60 }, { start = 3000, offset = 120 } ] })
        ]
