module ProjectDraftTest exposing (suite)

import Expect
import Json.Encode as E
import Klar.Form as Form
import Page.ProjectSettings.General as General
import Test exposing (Test, describe, test)


typed : Form.State ()
typed =
    Form.init General.form
        |> Form.set General.fields.name "Typed before the session ended"
        |> Form.set General.fields.description "Half a sentence"
        |> Form.set General.fields.lead (Just 7)
        |> Form.set General.fields.visibility (Just "private")


suite : Test
suite =
    describe "The project form's draft over a lost session"
        [ test "what was typed comes back over the server's values" <|
            \_ ->
                let
                    back =
                        General.applyDraft (General.draftOf typed) (Form.init General.form |> Form.set General.fields.name "Server name")
                in
                Expect.equal
                    [ Form.get General.fields.name back
                    , Form.get General.fields.description back
                    , Form.get General.fields.lead back |> Maybe.map String.fromInt |> Maybe.withDefault ""
                    , Form.get General.fields.visibility back |> Maybe.withDefault ""
                    ]
                    [ "Typed before the session ended", "Half a sentence", "7", "private" ]
        , test "a draft that does not decode leaves the form as it is" <|
            \_ ->
                let
                    back =
                        General.applyDraft (E.string "not an object") (Form.init General.form |> Form.set General.fields.name "Server name")
                in
                Expect.equal (Form.get General.fields.name back) "Server name"
        ]
