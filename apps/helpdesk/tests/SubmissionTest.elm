module SubmissionTest exposing (suite)

import Api
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Remote as Remote
import Page.Ticket.Composer as Composer
import Test exposing (Test, describe, test)


{-| What a page gets when the server answers with this status and this body.
-}
problem : Int -> String -> Remote.Problem
problem status body =
    case KlarApi.read D.value (KlarApi.Answered status body) of
        Err failed ->
            failed

        Ok _ ->
            Remote.problem Remote.unknown


failure : Int -> List ( String, String ) -> Remote.Problem
failure status fields =
    E.object
        [ ( "code", E.string "refused" )
        , ( "message", E.string "The server said no." )
        , ( "fields", E.object (List.map (Tuple.mapSecond E.string) fields) )
        ]
        |> E.encode 0
        |> problem status


composer : Composer.State
composer =
    Composer.init (KlarApi.keys "t") 7


suite : Test
suite =
    describe "a refused write and the reply form"
        [ test "a 422 is the server's message per field" <|
            \_ ->
                case KlarApi.submissionError (failure 422 [ ( "body", "Too short." ) ]) of
                    Submission.Rejected [ one ] ->
                        Expect.equal ( "body", "Too short." ) ( one.field, one.message )

                    _ ->
                        Expect.fail "expected one rejected field"
        , test "a 422 with two fields keeps both" <|
            \_ ->
                case KlarApi.submissionError (failure 422 [ ( "subject", "Required." ), ( "body", "Required." ) ]) of
                    Submission.Rejected fields ->
                        Expect.equal 2 (List.length fields)

                    _ ->
                        Expect.fail "expected rejected fields"
        , test "a 500 fails the whole request" <|
            \_ ->
                case KlarApi.submissionError (failure 500 []) of
                    Submission.Failed _ ->
                        Expect.pass

                    _ ->
                        Expect.fail "expected Failed"
        , test "a 409 fails the whole request" <|
            \_ ->
                case KlarApi.submissionError (failure 409 []) of
                    Submission.Failed _ ->
                        Expect.pass

                    _ ->
                        Expect.fail "expected Failed"
        , test "a failed reply keeps the text and shows the field's message" <|
            \_ ->
                let
                    after =
                        Composer.afterFailure Locale.en (failure 422 [ ( "body", "Too short." ) ]) { composer | editor = MarkdownEditor.setValue "Hello" composer.editor, pending = True }
                in
                Expect.equal ( "Hello", False, Just "Too short." ) ( MarkdownEditor.value after.editor, after.pending, after.error )
        , test "a refused status shows why" <|
            \_ ->
                Composer.afterFailure Locale.en (failure 422 [ ( "status", "Choose a contact reason first." ) ]) composer
                    |> .error
                    |> Expect.equal (Just "Choose a contact reason first.")
        , test "a failed reply without a field message shows the server's message" <|
            \_ ->
                Composer.afterFailure Locale.en (failure 500 []) composer
                    |> .error
                    |> Expect.equal (Just "The server said no.")
        , test "a merged ticket is told in the server's sentence, not as the number of the other ticket" <|
            \_ ->
                problem 409 """{"code":"merged","message":"This ticket was merged into #9 and cannot be changed.","fields":{"mergedInto":"9"}}"""
                    |> Api.message Locale.en
                    |> Expect.equal "This ticket was merged into #9 and cannot be changed."
        , test "a 409 newActivity opens the review state with the new messages and a free key" <|
            \_ ->
                let
                    body =
                        """{"code":"newActivity","message":"New.","fields":{},"current":{"lastMessageId":9,"messages":[{"id":9,"authorKind":"customer","authorName":"Kari","internal":false,"body":"Still broken","createdAt":1000,"via":"email"}]}}"""

                    send force state =
                        KlarApi.write { method = "POST", url = "/api/tickets/7/messages", body = Just (E.object [ ( "force", E.bool force ) ]) } D.value state.keys

                    ( sentKeys, sent ) =
                        send False composer

                    ( keys, _ ) =
                        KlarApi.settle (sent.read (KlarApi.Answered 409 body)) sentKeys

                    after =
                        Composer.afterFailure Locale.en (problem 409 body) { composer | pending = True, keys = keys }

                    ( _, again ) =
                        -- anyway, or after Review: another body, so another write
                        send True after
                in
                Expect.equal ( False, True, Just ( 9, [ "Still broken" ] ) )
                    ( after.pending, again.headers /= sent.headers, Maybe.map (\r -> ( r.activity.lastMessageId, List.map .body r.activity.messages )) after.review )
        ]
