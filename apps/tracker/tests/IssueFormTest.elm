module IssueFormTest exposing (suite)

import Api
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Check as Check
import Page.IssueForm.Spec as Spec exposing (Values)
import Test exposing (Test, describe, test)


{-| A different value in every field, so two swapped fields show.
-}
sample : Values
sample =
    { project = 3
    , issueType = "bug"
    , title = "Checkout fails on the second step"
    , description = Just "Steps to reproduce"
    , status = Just "in_progress"
    , priority = "high"
    , estimate = Just 8
    , assignee = Just 5
    , sprint = Just 11
    , release = Just 7
    , parent = Just 42
    , startDate = Date.fromParts 2026 12 1
    , dueDate = Date.fromParts 2026 12 18
    , labels = [ "frontend", "urgent" ]
    }


{-| The issue as somebody else has left it meanwhile.
-}
newest : String
newest =
    """{"id":9,"key":"WEB-9","projectId":3,"projectKey":"WEB","type":"bug","title":"By Ivar","status":"todo","statusName":"To do","statusCategory":"todo","priority":"urgent","estimate":0,"assigneeName":"","sprintName":"","parentKey":"","labels":[],"dueDate":"","version":5,"updatedAt":1797415200000,"assigneeId":null,"sprintId":null,"parentId":null,"estimated":false,"archived":false,"description":"By Ivar","reporterName":"","createdAt":1797415200000,"startDate":"","children":[],"commentCount":0,"workflow":[],"workflowMode":"free","transitions":[],"watchers":[],"blocked":false,"resolution":"","descriptionLinked":"","reporterId":1,"links":[],"untriaged":false}"""


suite : Test
suite =
    describe "the issue form"
        [ test "a record survives the form" <|
            \_ ->
                Check.roundTrip Spec.form Spec.fromValues sample
                    |> Expect.equal (Ok sample)
        , test "a draft gives every field back" <|
            \_ ->
                Form.init Spec.form
                    |> Spec.fromValues sample
                    |> Spec.draftOf
                    |> (\draft -> Spec.decodeDraft draft (Form.init Spec.form))
                    |> Spec.draftOf
                    |> E.encode 0
                    |> Expect.equal (E.encode 0 (Spec.draftOf (Spec.fromValues sample (Form.init Spec.form))))
        , test "a draft that is not one leaves the form alone" <|
            \_ ->
                Spec.decodeDraft (E.string "nonsense") (Form.init Spec.form)
                    |> Spec.draftOf
                    |> E.encode 0
                    |> Expect.equal (E.encode 0 (Spec.draftOf (Form.init Spec.form)))
        , test "the draft of an edit comes back with the version and the values it started from" <|
            \_ ->
                let
                    filled values =
                        Spec.fromValues values (Form.init Spec.form)

                    typed =
                        filled { sample | title = "By Mia" }

                    kept =
                        Spec.keep (Just { version = 3, form = filled sample }) typed
                in
                case D.decodeString Api.issueDetailDecoder newest of
                    Ok detail ->
                        let
                            ( base, back ) =
                                Spec.restore kept detail (Spec.fill detail (Form.init Spec.form))
                        in
                        ( base.version, Form.get Spec.fields.title base.form, E.encode 0 (Spec.draftOf back) )
                            |> Expect.equal ( 3, sample.title, E.encode 0 (Spec.draftOf typed) )

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "a customer's request sends only the text" <|
            \_ ->
                Spec.encode { full = False, version = Nothing } sample
                    |> E.encode 0
                    |> Expect.equal "{\"projectId\":3,\"type\":\"bug\",\"title\":\"Checkout fails on the second step\",\"description\":\"Steps to reproduce\"}"
        , test "an edit sends the version, a create does not" <|
            \_ ->
                ( E.encode 0 (Spec.encode { full = True, version = Just 4 } sample) |> String.contains "\"version\":4"
                , E.encode 0 (Spec.encode { full = True, version = Nothing } sample) |> String.contains "\"version\""
                )
                    |> Expect.equal ( True, False )
        ]
