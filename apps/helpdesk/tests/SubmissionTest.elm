module SubmissionTest exposing (suite)

import Api
import Dict
import Expect
import Json.Decode as D
import Klar.Form.Submission as Submission
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Remote as Remote
import Page.Ticket.Composer as Composer
import Test exposing (Test, describe, test)


failure : Int -> List ( String, String ) -> Api.Failure
failure status fields =
    let
        base =
            Api.error Remote.unauthorized "The server said no."
    in
    { base | status = status, fields = Dict.fromList fields }


suite : Test
suite =
    describe "Api.toSubmission and the reply form"
        [ test "a 422 is the server's message per field" <|
            \_ ->
                case Api.toSubmission (failure 422 [ ( "body", "Too short." ) ]) of
                    Submission.Rejected [ one ] ->
                        Expect.equal ( "body", "Too short." ) ( one.field, one.message )

                    _ ->
                        Expect.fail "expected one rejected field"
        , test "a 422 with two fields keeps both" <|
            \_ ->
                case Api.toSubmission (failure 422 [ ( "subject", "Required." ), ( "body", "Required." ) ]) of
                    Submission.Rejected fields ->
                        Expect.equal 2 (List.length fields)

                    _ ->
                        Expect.fail "expected rejected fields"
        , test "a 500 fails the whole request" <|
            \_ ->
                case Api.toSubmission (failure 500 []) of
                    Submission.Failed _ ->
                        Expect.pass

                    _ ->
                        Expect.fail "expected Failed"
        , test "a 409 fails the whole request" <|
            \_ ->
                case Api.toSubmission (failure 409 [ ( "body", "x" ) ]) of
                    Submission.Failed _ ->
                        Expect.pass

                    _ ->
                        Expect.fail "expected Failed"
        , test "a failed reply keeps the text and shows the field's message" <|
            \_ ->
                let
                    start =
                        Composer.init 7

                    after =
                        Composer.afterFailure (failure 422 [ ( "body", "Too short." ) ]) { start | editor = MarkdownEditor.setValue "Hello" start.editor, pending = True }
                in
                Expect.equal ( "Hello", False, Just "Too short." ) ( MarkdownEditor.value after.editor, after.pending, after.error )
        , test "a refused status shows why" <|
            \_ ->
                Composer.afterFailure (failure 422 [ ( "status", "Choose a contact reason first." ) ]) (Composer.init 7)
                    |> .error
                    |> Expect.equal (Just "Choose a contact reason first.")
        , test "a failed reply without a field message shows the server's message" <|
            \_ ->
                Composer.afterFailure (failure 500 []) (Composer.init 7)
                    |> .error
                    |> Expect.equal (Just "The server said no.")
        , test "a 409 newActivity opens the review state with the new messages and a free key" <|
            \_ ->
                let
                    body =
                        """{"code":"newActivity","message":"New.","fields":{},"current":{"lastMessageId":9,"messages":[{"id":9,"authorKind":"customer","authorName":"Kari","internal":false,"body":"Still broken","createdAt":1000,"via":"email"}]}}"""

                    base =
                        failure 409 []

                    withBody =
                        { base
                            | code = "newActivity"
                            , problem = D.decodeString D.value body |> Result.toMaybe |> Maybe.map (\v -> Remote.withBody v base.problem) |> Maybe.withDefault base.problem
                        }

                    start =
                        Composer.init 7

                    after =
                        Composer.afterFailure withBody { start | pending = True, key = Just "k" }
                in
                Expect.equal ( False, Nothing, Just ( 9, [ "Still broken" ] ) )
                    ( after.pending, after.key, Maybe.map (\r -> ( r.activity.lastMessageId, List.map .body r.activity.messages )) after.review )
        ]
