module TrailTest exposing (suite)

import Copy.Trail as Trail
import Expect
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Copy.Trail.detail"
        [ test "amounts and the fixed words of the log follow the language" <|
            \_ ->
                List.map (Trail.detail Locale.nb) [ "INV-000059: 1000.50 NOK", "INV-000001 credited by CN-000002: Feil 2.5", "3 lines, -12345.00" ]
                    |> List.map (String.replace "\u{00A0}" " ")
                    |> Expect.equal [ "INV-000059: 1 000,50 NOK", "INV-000001 kreditert med CN-000002: Feil 2.5", "3 linjer, −12 345,00" ]
        , test "ledger-f2-4: a detail that is the server's own words is Norwegian, a person's text is not touched" <|
            \_ ->
                List.map (Trail.detail Locale.nb)
                    [ "JE-000550 reversal", "INV-000012 level 2", "2026: 57 lines", "5 rows", "Sara Dahl signed in", "JE-000551 reversal of an old rent", "Buy 3 rows now" ]
                    |> Expect.equal
                        [ "JE-000550 reversering", "INV-000012 nivå 2", "2026: 57 linjer", "5 rader", "Sara Dahl logget inn", "JE-000551 reversal of an old rent", "Buy 3 rows now" ]
        , test "ledger-f3-4: a change of the settings is said in the words of the settings page" <|
            \_ ->
                List.map (Trail.detail Locale.nb) [ "Language: Norwegian, Appearance: Dark, Density: Normal", "Appearance: Follow the system", "header row 3", "Language: Klingon" ]
                    |> Expect.equal [ "Språk: Norsk, Utseende: Mørk, Tetthet: Normal", "Utseende: Følg systemet", "overskriftsrad 3", "Language: Klingon" ]
        , test "in English only the amounts change" <|
            \_ ->
                Trail.detail Locale.en "INV-000001 credited by CN-000002: 1000.50" |> Expect.equal "INV-000001 credited by CN-000002: 1,000.50"
        ]
