module RolloutsTest exposing (suite)

import Api.Rollouts as Rollouts
import Copy.Rollouts as Texts
import Expect
import Json.Decode as Decode
import Klar.Locale as Locale
import Page.RolloutParts as Parts
import Test exposing (Test, describe, test)


json : String -> Int -> String
json status stage =
    """{"id":7,"flagKey":"fast-search-index","flagName":"Fast search index","env":"production","variation":"on","stages":[1,10,25,50,100],"stage":"""
        ++ String.fromInt stage
        ++ ""","percent":10,"stageStartedAt":1797152400000,"availableAt":null,"minSoakHours":24,"status":\""""
        ++ status
        ++ """","pausedByGuard":false,"createdAt":1797152400000,"endedAt":null,"version":3}"""


columnOf : String -> Int -> Maybe Int
columnOf status stage =
    Decode.decodeString Rollouts.rolloutDecoder (json status stage)
        |> Result.toMaybe
        |> Maybe.map Rollouts.column


focusAfter : String -> String -> Int -> Maybe String
focusAfter pressed status stage =
    Decode.decodeString Rollouts.rolloutDecoder (json status stage)
        |> Result.toMaybe
        |> Maybe.andThen (Parts.focusAfter pressed)


suite : Test
suite =
    describe "Api.Rollouts"
        [ test "a rollout decodes with its stage and version" <|
            \_ ->
                case Decode.decodeString Rollouts.rolloutDecoder (json "running" 1) of
                    Ok r ->
                        Expect.equal { stages = r.stages, stage = r.stage, version = r.version } { stages = [ 1, 10, 25, 50, 100 ], stage = 1, version = 3 }

                    Err e ->
                        Expect.fail (Decode.errorToString e)
        , test "a draft is in the first column, a running rollout in the column of its stage" <|
            \_ ->
                Expect.equal [ Just -1, Just 0, Just 4 ] [ columnOf "draft" -1, columnOf "running" 0, columnOf "running" 4 ]
        , test "a paused rollout keeps its column, an ended one is in the last" <|
            \_ ->
                Expect.equal [ Just 2, Just 5, Just 5 ] [ columnOf "paused" 2, columnOf "completed" 4, columnOf "rolledBack" 1 ]
        , test "the focus after a step stays on the button, or goes to the one for the way on (console-g2-2)" <|
            \_ ->
                [ focusAfter "advance" "paused" 1, focusAfter "complete" "paused" 4, focusAfter "pause" "paused" 1, focusAfter "resume" "running" 1, focusAfter "advance" "running" 0, focusAfter "advance" "running" 4 ]
                    |> Expect.equal (List.map (\name -> Just ("rollout-" ++ name)) [ "resume", "resume", "resume", "pause", "advance", "complete" ])
        , test "the focus after a step is left to the drawer when the rollout has ended" <|
            \_ ->
                [ focusAfter "advance" "rolledBack" 1, focusAfter "complete" "completed" 4, focusAfter "rollback" "rolledBack" 1 ]
                    |> Expect.equal [ Nothing, Nothing, Nothing ]
        , test "the columns are named in both languages" <|
            \_ ->
                Expect.equal
                    [ "Draft", "1 %", "100 %", "Ended" ]
                    (List.map (Texts.columnName Locale.default) [ -1, 0, 4, 5 ])
        ]
