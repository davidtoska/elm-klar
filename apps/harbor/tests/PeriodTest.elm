module PeriodTest exposing (suite)

import Expect
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Period
import Test exposing (Test, describe, test)


november : Maybe ( Date.Date, Date.Date )
november =
    Maybe.map2 Tuple.pair (Date.fromIso "2026-11-01") (Date.fromIso "2026-11-30")


empty : DateRangePicker.State
empty =
    DateRangePicker.init "period"


half : DateRangePicker.State
half =
    DateRangePicker.setText { from = "2026-11-01", to = "" } empty


suite : Test
suite =
    describe "Period"
        [ test "an answer that comes while half a period is typed leaves it" <|
            \_ ->
                Period.settle Nothing half |> DateRangePicker.text |> Expect.equal { from = "2026-11-01", to = "" }
        , test "half a period does not ask, a whole one and a cleared one do" <|
            \_ ->
                ( Period.changed empty half
                , Period.changed half (DateRangePicker.setValue november half)
                , Period.changed (DateRangePicker.setValue november empty) empty
                )
                    |> Expect.equal ( Nothing, Just november, Just Nothing )
        , test "the address fills an untouched picker" <|
            \_ ->
                Period.settle november empty |> DateRangePicker.value |> Expect.equal november
        ]
