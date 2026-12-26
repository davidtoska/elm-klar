module PlanWriteTest exposing (suite)

import Api.PlanWrite as PlanWrite
import Dict
import Expect
import Klar.Locale as Locale
import Page.PlanEdit.Comparison as Comparison
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "PlanWrite"
        [ test "an amount in minor units" <|
            \_ -> Expect.equal (Just 9950) (PlanWrite.parseDecimal Locale.en 2 "99.50")
        , test "a comma works" <|
            \_ -> Expect.equal [ Just 9905, Just 9905 ] [ PlanWrite.parseDecimal Locale.en 2 " 99,05 ", PlanWrite.parseDecimal Locale.nb 2 " 99,05 " ]
        , test "a whole number" <|
            \_ -> Expect.equal (Just 4900) (PlanWrite.parseDecimal Locale.en 2 "49")
        , test "too many decimals" <|
            \_ -> Expect.equal Nothing (PlanWrite.parseDecimal Locale.en 2 "1.234")
        , test "a unit price in millionths" <|
            \_ -> Expect.equal [ Just 400, Just 400, Just 1 ] [ PlanWrite.parseDecimal Locale.en 6 "0.0004", PlanWrite.parseDecimal Locale.nb 6 "0,0004", PlanWrite.parseDecimal Locale.nb 6 "0,000001" ]
        , test "words and negatives" <|
            \_ ->
                Expect.equal [ Nothing, Nothing, Nothing ]
                    [ PlanWrite.parseDecimal Locale.en 2 "abc", PlanWrite.parseDecimal Locale.en 2 "-5", PlanWrite.parseDecimal Locale.en 0 "" ]
        , test "tiers with a word in them are not sent" <|
            \_ ->
                Expect.equal [ True, False ]
                    [ PlanWrite.readTiers Locale.en (Dict.singleton "api_calls/NOK" [ { upTo = "1000", unit = "0.0004" }, { upTo = "", unit = "0" } ]) /= Nothing
                    , PlanWrite.readTiers Locale.en (Dict.singleton "api_calls/NOK" [ { upTo = "many", unit = "0" } ]) /= Nothing
                    ]
        , test "console-g1-4: the limits that are wrong are named, in their order" <|
            \_ ->
                let
                    bad locale =
                        PlanWrite.badLimits locale PlanWrite.metrics

                    texts api events storage =
                        Dict.fromList [ ( "api_calls", api ), ( "events_delivered", events ), ( "storage_gb", storage ) ]
                in
                Expect.equal [ [], [ "events_delivered" ], [ "api_calls", "storage_gb" ], [ "storage_gb" ] ]
                    [ bad Locale.en (texts "1,000,000" "0" "50")
                    , bad Locale.en (texts "1" "-5" "50")
                    , bad Locale.nb (texts "" "2" "12,5")
                    , bad Locale.en (texts "1" "2" "1000000000001")
                    ]
        , test "console-f3-8: tiers are written as the reader writes numbers, and read back as they were" <|
            \_ ->
                Expect.all
                    [ \_ -> Expect.equal (Just [ { upTo = "10\u{00A0}000\u{00A0}000", unit = "0,0004" }, { upTo = "", unit = "0,000001" } ]) (Dict.get "api_calls/NOK" (PlanWrite.tierTexts Locale.nb tiers))
                    , \_ -> Expect.equal (Just [ { upTo = "10,000,000", unit = "0.0004" }, { upTo = "", unit = "0.000001" } ]) (Dict.get "api_calls/NOK" (PlanWrite.tierTexts Locale.en tiers))
                    , \_ -> Expect.equal [ Just tiers, Just tiers ] (List.map (\locale -> PlanWrite.readTiers locale (PlanWrite.tierTexts locale tiers)) [ Locale.nb, Locale.en ])
                    ]
                    ()
        , test "console-f3-8: a change of language writes the numbers again and leaves other text alone" <|
            \_ ->
                Expect.equal [ "0,0005", "abc" ]
                    [ PlanWrite.rewrite Locale.en Locale.nb 6 PlanWrite.unitText "0.0005", PlanWrite.rewrite Locale.en Locale.nb 6 PlanWrite.unitText "abc" ]
        , test "console-f3-4: the tiers of a version are one line of the comparison" <|
            \_ ->
                Expect.equal [ "opp til 10\u{00A0}000\u{00A0}000: 0,0004; over: 0,000001", "" ]
                    [ Comparison.tiersText Locale.nb "api_calls" "NOK" tiers, Comparison.tiersText Locale.nb "api_calls" "SEK" tiers ]
        ]


tiers : List { metric : String, currency : String, upTo : Maybe Int, unitMicro : Int }
tiers =
    [ { metric = "api_calls", currency = "NOK", upTo = Just 10000000, unitMicro = 400 }
    , { metric = "api_calls", currency = "NOK", upTo = Nothing, unitMicro = 1 }
    ]
