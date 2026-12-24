module ImportTest exposing (suite)

import Api.Import as Import
import Dict
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Date as Date
import Test exposing (Test, describe, test)


answer : String
answer =
    """{"id":3,"projectKey":"WEB","fileName":"plan.csv","columns":[{"name":"Title","sample":"One"}],"mapping":{"title":0},
"statuses":[{"key":"todo","name":"To do"}],"people":[{"id":4,"name":"Mia Dahl"}],"problemRows":1,
"rows":[{"line":2,"title":"One","type":"bug","priority":"","status":"","estimate":3,"assigneeId":4,"labels":"ui","startDate":"","dueDate":"2026-12-20",
"unread":{"priority":"Blocker"},"problems":{"priority":"There is no priority \\"Blocker\\"."},"sameAs":""}]}"""


suite : Test
suite =
    describe "Api.Import"
        [ test "a value the server could not read is no value, and its text is kept" <|
            \_ ->
                D.decodeString Import.previewDecoder answer
                    |> Result.map (\p -> List.map (\r -> ( r.kind, r.priority, Dict.get "priority" r.unread )) p.rows)
                    |> Expect.equal (Ok [ ( Just "bug", Nothing, Just "Blocker" ) ])
        , test "dates are read as dates, and an empty one as none" <|
            \_ ->
                D.decodeString Import.previewDecoder answer
                    |> Result.map (\p -> List.map (\r -> ( r.startDate, Maybe.map Date.toIso r.dueDate )) p.rows)
                    |> Expect.equal (Ok [ ( Nothing, Just "2026-12-20" ) ])
        , test "the mapping is sent as column numbers by field" <|
            \_ ->
                Import.mappingBody (Dict.fromList [ ( "title", 0 ), ( "type", 2 ) ])
                    |> E.encode 0
                    |> Expect.equal "{\"mapping\":{\"title\":0,\"type\":2}}"
        ]
