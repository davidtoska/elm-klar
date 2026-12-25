module HoursTest exposing (suite)

import Expect
import Hours
import Klar.Locale as Locale
import Klar.Theme as Theme
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Hours"
        [ test "minutes read as hours and minutes" <|
            \_ ->
                List.map (Hours.clock Locale.en) [ 0, 45, 60, 2250, 2251, -5 ]
                    |> Expect.equal [ "0 min", "45 min", "1 h", "37 h 30 min", "37 h 31 min", "0 min" ]
        , test "and with t for the hours in Norwegian (fleet-f2-6)" <|
            \_ ->
                List.map (Hours.clock Locale.nb) [ 45, 60, 2250 ]
                    |> Expect.equal [ "45 min", "1 t", "37 t 30 min" ]
        , test "a week at half the contract is fine" <|
            \_ ->
                Hours.week 2250 1125
                    |> Expect.equal { percent = 50, tone = Theme.Success, over = False }
        , test "the contract exactly is a warning, past it over" <|
            \_ ->
                ( Hours.week 2250 2250, Hours.week 2250 2400 )
                    |> Expect.equal
                        ( { percent = 100, tone = Theme.Warning, over = False }
                        , { percent = 107, tone = Theme.Danger, over = True }
                        )
        , test "the driving limit of 56 hours" <|
            \_ ->
                Hours.week 3360 3000
                    |> .percent
                    |> Expect.equal 89
        , test "a contract of no hours is never over" <|
            \_ ->
                Hours.week 0 500
                    |> Expect.equal { percent = 0, tone = Theme.Success, over = False }
        ]
