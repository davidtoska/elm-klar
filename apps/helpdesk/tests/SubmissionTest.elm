module SubmissionTest exposing (suite)

import Api
import Dict
import Expect
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Page.Ticket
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
                    reply =
                        Page.Ticket.emptyReply

                    after =
                        Page.Ticket.replyAfterFailure { reply | body = "Hello", pending = True } (failure 422 [ ( "body", "Too short." ) ])
                in
                Expect.equal ( "Hello", False, Just "Too short." ) ( after.body, after.pending, Dict.get "body" after.errors )
        , test "a failed reply without a field message shows the server's message" <|
            \_ ->
                let
                    after =
                        Page.Ticket.replyAfterFailure Page.Ticket.emptyReply (failure 500 [])
                in
                Expect.equal (Just "The server said no.") (Dict.get "body" after.errors)
        ]
