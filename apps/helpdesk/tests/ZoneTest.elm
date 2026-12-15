module ZoneTest exposing (suite)

import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)
import Time
import Zone


{-| Oslo in 2026: summer time from 2026-03-29 01:00 UTC to 2026-10-25 01:00 UTC.
-}
zone : Time.Zone
zone =
    Zone.custom 60
        [ { startMinutes = 29881500, offset = 60 }
        , { startMinutes = 29579100, offset = 120 }
        ]


at : Int -> Time.Posix
at seconds =
    Time.millisToPosix (seconds * 1000)


hourAndMinute : Int -> ( Int, Int )
hourAndMinute seconds =
    ( Time.toHour zone (at seconds), Time.toMinute zone (at seconds) )


suite : Test
suite =
    describe "Zone"
        [ test "winter before the spring change is UTC+1" <|
            \_ -> hourAndMinute (1774746000 - 60) |> Expect.equal ( 1, 59 )
        , test "the minute of the spring change already has the new offset" <|
            \_ -> hourAndMinute 1774746000 |> Expect.equal ( 3, 0 )
        , test "summer is UTC+2" <|
            \_ -> hourAndMinute (1774746000 + 100 * 86400) |> Expect.equal ( 3, 0 )
        , test "the minute before the autumn change is still summer time" <|
            \_ -> hourAndMinute (1792890000 - 60) |> Expect.equal ( 2, 59 )
        , test "the minute of the autumn change already has the old offset" <|
            \_ -> hourAndMinute 1792890000 |> Expect.equal ( 2, 0 )
        , test "the decoder reads the session's zone" <|
            \_ ->
                D.decodeString Zone.decoder """{"name":"Europe/Oslo","defaultOffset":60,"eras":[{"startMinutes":29881500,"offset":60},{"startMinutes":29579100,"offset":120}]}"""
                    |> Result.map (\z -> Time.toHour z (at 1774746000))
                    |> Expect.equal (Ok 3)
        ]
