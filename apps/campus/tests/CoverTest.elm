module CoverTest exposing (suite)

import Api.Cover as Cover
import Expect
import Json.Decode as Decode
import Test exposing (Test, describe, test)


answer : String
answer =
    """{"date":"2026-12-14","uncovered":1,
        "absent":[{"id":1,"version":1,"staffId":4,"name":"Ingrid Solberg","from":"2026-12-14","to":"2026-12-14","reason":"illness","note":"","lessons":2}],
        "lessons":[{"lessonId":9,"version":3,"section":"Spanish 11-1","period":1,"length":1,"startsMin":495,"endsMin":540,"room":"C201",
          "teacherId":4,"teacher":"Ingrid Solberg","substituteId":0,"substitute":"","covered":false,
          "free":[{"id":7,"name":"Hanna Johansen","sameDepartment":1,"load":18,"max":24},{"id":8,"name":"Jonas Berg","sameDepartment":false,"load":7,"max":24}]}]}"""


suite : Test
suite =
    describe "Api.Cover"
        [ test "the day's answer keeps the order of the free teachers and reads 0/1 as a flag" <|
            \_ ->
                Decode.decodeString Cover.answerDecoder answer
                    |> Result.map (\a -> List.concatMap (\l -> List.map (\f -> ( f.name, f.sameDepartment )) l.free) a.lessons)
                    |> Expect.equal (Ok [ ( "Hanna Johansen", True ), ( "Jonas Berg", False ) ])
        , test "an uncovered lesson is not covered" <|
            \_ ->
                Decode.decodeString Cover.answerDecoder answer
                    |> Result.map (\a -> List.map .covered a.lessons)
                    |> Expect.equal (Ok [ False ])
        ]
