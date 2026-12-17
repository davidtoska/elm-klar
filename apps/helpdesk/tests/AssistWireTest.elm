module AssistWireTest exposing (suite)

import Api.Assist as Assist
import Expect
import Json.Decode as D
import Json.Encode as E
import Test exposing (Test, describe, test)


answerJson : String
answerJson =
    """{"revision":4,"hint":"Charged twice · Billing · high","items":[
      {"id":1,"revision":4,"kind":"queue","before":"Technical","after":"Billing","value":"1","rationale":"Matched 'charged twice'.","sources":[{"kind":"ticket","id":9,"title":"Refund","excerpt":"solved"},{"kind":"macro","id":3,"title":"Refund issued","excerpt":""}],"createdAt":1,"decidedBy":null,"approved":null,"reason":""},
      {"id":2,"revision":3,"kind":"priority","before":"normal","after":"high","value":"high","rationale":"r","sources":[],"createdAt":1,"decidedBy":"Ada","approved":false,"reason":"not urgent"}]}"""


suite : Test
suite =
    describe "The assistant's wire format"
        [ test "an answer keeps the ticket's version, the hint and each proposal's sources" <|
            \_ ->
                case D.decodeString Assist.answer answerJson of
                    Ok a ->
                        Expect.equal ( a.revision, a.hint, List.map (.sources >> List.length) a.items ) ( 4, "Charged twice · Billing · high", [ 2, 0 ] )

                    Err e ->
                        Expect.fail (D.errorToString e)
        , test "only proposals nobody has decided are pending" <|
            \_ ->
                D.decodeString Assist.answer answerJson
                    |> Result.map (Assist.pending >> List.map .id)
                    |> Expect.equal (Ok [ 1 ])
        , test "a rejection keeps who, the answer and the reason" <|
            \_ ->
                D.decodeString Assist.answer answerJson
                    |> Result.map (.items >> List.map (\s -> ( s.decidedBy, s.approved, s.reason )))
                    |> Expect.equal (Ok [ ( Nothing, Nothing, "" ), ( Just "Ada", Just False, "not urgent" ) ])
        , test "the decisions body names id, revision, approval and reason" <|
            \_ ->
                Assist.decisionsBody [ { id = 2, revision = 4, approved = False, reason = "no" } ]
                    |> E.encode 0
                    |> Expect.equal """{"decisions":[{"id":2,"revision":4,"approved":false,"reason":"no"}]}"""
        ]
