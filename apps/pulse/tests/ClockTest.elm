module ClockTest exposing (suite)

import Clock
import Expect
import Test exposing (Test, describe, test)
import Time


suite : Test
suite =
    describe "Clock"
        [ test "the offset is the server's time minus the browser's" <|
            \_ -> Expect.equal -3600000 (Clock.offset (Time.millisToPosix 1000000) (Time.millisToPosix 4600000))
        , test "shifting the browser's time by the offset gives the server's time" <|
            \_ ->
                let
                    server =
                        Time.millisToPosix 1800000000000

                    browser =
                        Time.millisToPosix 1700000000000
                in
                Expect.equal 1800000005000 (Time.posixToMillis (Clock.shifted (Clock.offset server browser) (Time.millisToPosix 1700000005000)))
        , test "a zone follows the list: one hour, two hours, one hour again" <|
            \_ ->
                let
                    zone =
                        Clock.zone [ { at = 0, minutes = 60 }, { at = 1000 * 60 * 1000, minutes = 120 }, { at = 2000 * 60 * 1000, minutes = 60 } ]

                    hourAt minutes =
                        Time.toHour zone (Time.millisToPosix (minutes * 60000))
                in
                Expect.equal [ 1, 3, 18 ] [ hourAt 10, hourAt 1500, hourAt 2500 ]
        , test "no steps is UTC" <|
            \_ -> Expect.equal 0 (Time.toHour (Clock.zone []) (Time.millisToPosix 0))
        ]
