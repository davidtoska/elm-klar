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
        , test "the lines klar-go writes about the preferences and the saved views are Norwegian too" <|
            \_ ->
                List.map (Trail.detail Locale.nb) [ "Preferences changed", "Saved views changed: customers" ]
                    |> Expect.equal [ "Innstillingene er endret", "Lagrede visninger endret: customers" ]
        , test "their actions and entities have names, and the log can be filtered by the entities" <|
            \_ ->
                ( List.map (Trail.action Locale.nb) [ "preferences.update", "savedViews.update" ]
                , List.map (Trail.entity Locale.nb) [ "preferences", "savedViews" ]
                , List.all (\code -> List.member code Trail.entities) [ "preferences", "savedViews" ]
                )
                    |> Expect.equal ( [ "Endret", "Endret" ], [ "Innstillinger", "Lagrede visninger" ], True )
        , test "the drawer tells changed preferences in the words of the settings page, one not set before has no before" <|
            \_ ->
                [ { field = "locale", from = Just "en", to = Just "nb" }, { field = "mode", from = Just "", to = Just "dark" }, { field = "density", from = Just "compact", to = Just "odd" } ]
                    |> List.map (Trail.change Locale.nb "preferences")
                    |> Expect.equal
                        [ { label = "Språk", before = Just "Engelsk", after = Just "Norsk" }
                        , { label = "Utseende", before = Nothing, after = Just "Mørk" }
                        , { label = "Tetthet", before = Just "Kompakt", after = Just "odd" }
                        ]
        , test "a field of another object keeps its name and its values" <|
            \_ ->
                Trail.change Locale.nb "customer" { field = "locale", from = Just "en", to = Nothing }
                    |> Expect.equal { label = "locale", before = Just "en", after = Nothing }
        , test "in English only the amounts change" <|
            \_ ->
                Trail.detail Locale.en "INV-000001 credited by CN-000002: 1000.50" |> Expect.equal "INV-000001 credited by CN-000002: 1,000.50"
        ]
