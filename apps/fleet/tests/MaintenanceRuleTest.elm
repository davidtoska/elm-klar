module MaintenanceRuleTest exposing (suite)

{-| The two rule texts the seed writes for calendar maintenance plans (plan 3): `Recurrence.fromRRule`
reads both, and `occurrences` gives the dates the seed computed by month arithmetic.
-}

import Expect
import Klar.Date as Date
import Klar.Recurrence as Recurrence
import Test exposing (Test, describe, test)


dates : String -> String -> Result String (List String)
dates startIso text =
    case Date.fromIso startIso of
        Nothing ->
            Err "bad start"

        Just start ->
            Recurrence.fromRRule { start = start } text
                |> Result.mapError (always "not read")
                |> Result.map (Recurrence.occurrences { start = start, from = start, limit = 3 } >> List.map Date.toIso)


suite : Test
suite =
    describe "calendar maintenance plans"
        [ test "FREQ=YEARLY: a tyre change every year on its date" <|
            \_ ->
                dates "2025-10-15" "FREQ=YEARLY"
                    |> Expect.equal (Ok [ "2025-10-15", "2026-10-15", "2027-10-15" ])
        , test "FREQ=YEARLY;INTERVAL=2: an inspection every second year" <|
            \_ ->
                dates "2024-03-05" "FREQ=YEARLY;INTERVAL=2"
                    |> Expect.equal (Ok [ "2024-03-05", "2026-03-05", "2028-03-05" ])
        ]
