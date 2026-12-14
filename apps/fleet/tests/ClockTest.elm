module ClockTest exposing (suite)

import Clock
import Expect
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Clock"
        [ test "minutes after midnight are written hh:mm" <|
            \_ -> Expect.equal [ "00:00", "07:30", "13:05", "23:59" ] (List.map Clock.minutes [ 0, 450, 785, 1439 ])
        , test "a window is two times with an en dash" <|
            \_ -> Expect.equal "07:30 – 09:30" (Clock.window 450 570)
        , test "a late window ends before midnight" <|
            \_ -> Expect.equal "22:00 – 23:30" (Clock.window 1320 1410)
        ]
