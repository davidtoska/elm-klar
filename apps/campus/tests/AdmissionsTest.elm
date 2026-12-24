module AdmissionsTest exposing (suite)

import Api.Admissions as Data
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Locale as Locale
import Page.AdmissionsRanking as Ranking
import Page.AdmissionsSpec as Spec
import Test exposing (Test, describe, test)


card : Int -> String -> String
card id stage =
    """{"id":""" ++ String.fromInt id ++ ""","version":2,"number":"A-2027-0001","intakeYearId":3,"yearLevel":8,"firstName":"Aksel","lastName":"Brenna","dateOfBirth":null,"currentSchool":"","stage":\"""" ++ stage ++ """","position":0,"stageSince":"2026-12-01","daysInStage":13,"guardianName":"Tor","guardianEmail":"","guardianPhone":"","interviewAt":null,"score":null,"offerExpiresOn":null,"lapsed":false,"decisionNote":"","source":"web","siblingOf":null,"sibling":"","studentId":null,"documents":2}"""


board : String
board =
    """{"intakeYearId":3,"yearLevel":8,"places":8,"intakeVersion":1,"taken":5,"interviewLimit":12,"stages":[{"stage":"inquiry","total":1,"cards":[""" ++ card 1 "inquiry" ++ """]},{"stage":"applied","total":1,"cards":[""" ++ card 2 "applied" ++ """]},{"stage":"withdrawn","total":1,"cards":[""" ++ card 3 "withdrawn" ++ """]}]}"""


problems : String -> List String
problems target =
    case Decode.decodeString Data.boardDecoder board |> Result.map (.stages >> List.concatMap .cards >> List.head) of
        Ok (Just application) ->
            Spec.fillStage target application
                |> Form.toValues Locale.en Spec.stage
                |> Result.map (\_ -> [])
                |> Result.mapError (List.map .message)
                |> (\r ->
                        case r of
                            Ok none ->
                                none

                            Err list ->
                                list
                   )

        _ ->
            [ "the board did not decode" ]


suite : Test
suite =
    describe "Admissions"
        [ test "a move follows the stages; closing is open from every live stage and never from an end" <|
            \_ ->
                Expect.equal [ True, False, True, False, False, True, False ]
                    [ Data.legal "applied" "reviewing"
                    , Data.legal "applied" "offered"
                    , Data.legal "accepted" "withdrawn"
                    , Data.legal "withdrawn" "applied"
                    , Data.legal "enrolled" "withdrawn"
                    , Data.legal "declined" "reviewing"
                    , Data.legal "reviewing" "enrolled"
                    ]
        , test "the board decodes, and the ranking leaves out first inquiries and closed applications" <|
            \_ ->
                Decode.decodeString Data.boardDecoder board
                    |> Result.map (\b -> ( b.places - b.taken, List.map .id (Ranking.rows b) ))
                    |> Expect.equal (Ok ( 3, [ 2 ] ))
        , test "each stage asks only for its own fields" <|
            \_ ->
                -- applied: the date of birth (the name is known); interview: the time; offered: score and reason; waitlisted: nothing
                Expect.equal [ 1, 1, 2, 0 ] (List.map (problems >> List.length) [ "applied", "interview", "offered", "waitlisted" ])
        , test "a move without fields sends the stage and the place only" <|
            \_ ->
                Expect.equal """{"version":4,"stage":"accepted","position":1}"""
                    (Encode.encode 0 (Spec.encodeStage { version = 4, stage = "accepted", position = 1 } Nothing))
        ]
