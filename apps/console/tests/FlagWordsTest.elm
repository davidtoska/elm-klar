module FlagWordsTest exposing (suite)

import Copy.Change as Change
import Copy.Flags as FlagTexts
import Copy.Members as Members
import Copy.Overview as Overview
import Expect
import Flag.Fields as Fields
import Flag.Words as Words
import Json.Decode as Decode
import Klar.Diff as Diff
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule
import Test exposing (Test, describe, test)


words : Locale -> { locale : Locale, fields : List (Rule.Field ()), variations : List { key : String, name : String } }
words locale =
    { locale = locale, fields = Fields.fields locale, variations = [ { key = "on", name = "On" }, { key = "off", name = "Off" } ] }


split : Int -> { variation : Maybe String, rollout : List { variation : String, weight : Int } }
split on =
    { variation = Nothing, rollout = [ { variation = "on", weight = on }, { variation = "off", weight = 100 - on } ] }


only : String -> { variation : Maybe String, rollout : List { variation : String, weight : Int } }
only key =
    { variation = Just key, rollout = [] }


base : Words.Snapshot
base =
    { enabled = True, offVariation = "off", fallthrough = split 25, rules = [] }


norway : Words.Rule
norway =
    { id = 1, name = "Norway first", rule = Rule.is "country" "NO", serve = only "on" }


sweden : Words.Rule
sweden =
    { id = 2, name = "Sweden", rule = Rule.is "country" "SE", serve = only "off" }


changed : Diff.Diff -> List ( String, Maybe String, Maybe String )
changed diff =
    List.map (\hunk -> ( Diff.hunkKey hunk, Diff.hunkBefore hunk, Diff.hunkAfter hunk )) (Diff.hunks diff)


suite : Test
suite =
    describe "what a reader sees instead of codes and bare numbers"
        [ describe "two versions of a flag"
            [ test "a share is a sentence, not a path" <|
                \_ ->
                    changed (Words.diff (words Locale.en) (Just base) { base | fallthrough = split 50 })
                        |> List.map (\( _, before, after ) -> ( before, after ))
                        |> Expect.equal [ ( Just "On 25 %, Off 75 %", Just "On 50 %, Off 50 %" ) ]
            , test "a new rule is its name, its conditions in words and what it gives" <|
                \_ ->
                    changed (Words.diff (words Locale.en) (Just base) { base | rules = [ norway ] })
                        |> List.map (\( _, before, after ) -> ( before, after ))
                        |> Expect.equal
                            [ ( Nothing, Just "Norway first" )
                            , ( Nothing, Just (Rule.describe Locale.en (Fields.fields Locale.en) norway.rule) )
                            , ( Nothing, Just "On" )
                            ]
            , test "an unnamed rule without conditions is for every tenant, also in Norwegian" <|
                \_ ->
                    changed (Words.diff (words Locale.nb) (Just base) { base | rules = [ { norway | id = 0, name = "", rule = Rule.allOf [] } ] })
                        |> List.map (\( _, _, after ) -> after)
                        |> Expect.equal [ Just "Alle kunder", Just "On" ]
            , test "rules that change places are one line" <|
                \_ ->
                    changed (Words.diff (words Locale.en) (Just { base | rules = [ norway, sweden ] }) { base | rules = [ sweden, norway ] })
                        |> List.map (\( _, before, after ) -> ( before, after ))
                        |> Expect.equal [ ( Just "Norway first, Sweden", Just "Sweden, Norway first" ) ]
            , test "a stored version is read as an environment" <|
                \_ ->
                    let
                        stored on =
                            Decode.decodeString Decode.value ("""{"enabled":true,"offVariation":"off","fallthrough":{"rollout":[{"variation":"on","weight":""" ++ String.fromInt on ++ """}]},"rules":[]}""")
                    in
                    Result.map2 (\before after -> changed (Words.encodedDiff (words Locale.en) (Just before) after) |> List.map (\( _, old, new ) -> ( old, new ))) (stored 10) (stored 20)
                        |> Expect.equal (Ok [ ( Just "On 10 %", Just "On 20 %" ) ])
            ]
        , describe "numbers in sentences are written like the numbers beside them"
            [ test "the dashboard" <| \_ -> Expect.equal "of 1,200 tenants in all" (Overview.tileActiveCaption Locale.en 1200)
            , test "the dashboard in Norwegian" <| \_ -> Expect.equal "av 1\u{00A0}200 kunder totalt" (Overview.tileActiveCaption Locale.nb 1200)
            , test "the exposure of a flag" <| \_ -> Expect.equal "On: 121 of 1,200 tenants" (FlagTexts.exposureLine Locale.en "On" 121 1200)
            ]
        , describe "the history of a subscription"
            [ test "the end, the dropped change and the resumption" <|
                \_ ->
                    List.map (\kind -> Change.changeLine Locale.en { kind = kind, fromPlan = "Scale", toPlan = "Starter", fromSeats = 37, toSeats = 37, fromInterval = "month", toInterval = "month" }) [ "cancel", "cancelChange", "resume", "scheduled", "applied" ]
                        |> Expect.equal [ "Cancelled at the end of the period", "Scheduled change cancelled: Plan from Scale to Starter", "Resumed", "Scheduled: Plan from Scale to Starter", "Plan from Scale to Starter" ]
            , test "the question names the change that is dropped" <|
                \_ ->
                    [ Just "Starter", Nothing ]
                        |> List.map (\pending -> Change.endQuestion Locale.en { date = "2027-01-08", pending = pending } |> .consequences |> List.filter (String.contains "Starter") |> List.length)
                        |> Expect.equal [ 1, 0 ]
            ]
        , test "the question before several members are deactivated says how many" <|
            \_ ->
                [ 1, 3 ]
                    |> List.map (Members.bulkDeactivateQuestion Locale.en >> .question)
                    |> Expect.equal [ "Deactivate 1 member?", "Deactivate 3 members?" ]
        ]
