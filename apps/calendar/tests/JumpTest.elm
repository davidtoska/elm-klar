module JumpTest exposing (suite)

import Expect
import Jump
import Klar.Date as Date
import Test exposing (Test, describe, test)


suite : Test
suite =
    let
        today =
            Date.fromIso "2026-12-14" |> Maybe.withDefault (Date.fromEpochDay 0)

        date text expected =
            test ("date " ++ text) <| \_ -> Expect.equal expected (Jump.toDate today text |> Maybe.map Date.toIso)

        week text expected =
            test ("week " ++ text) <| \_ -> Expect.equal expected (Jump.toWeek today text |> Maybe.map (\w -> ( w.week, w.year, Date.toIso w.monday )))
    in
    describe "Jump"
        [ date "2027-01-15" (Just "2027-01-15")
        , date "15.1" (Just "2026-01-15")
        , date "15.1.2027" (Just "2027-01-15")
        , date "15/1" (Just "2026-01-15")
        , date "31.2" Nothing
        , date "" Nothing
        , date "soon" Nothing
        , week "51" (Just ( 51, 2026, "2026-12-14" ))
        , week "53" (Just ( 53, 2026, "2026-12-28" ))
        , week "1 2027" (Just ( 1, 2027, "2027-01-04" ))
        , week "53 2027" Nothing
        , week "0" Nothing
        , week "" Nothing
        ]
