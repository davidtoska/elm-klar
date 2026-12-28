module FormMarkdownTest exposing (suite)

{-| `Form.markdownEditor`: a `text` field drawn by a Markdown editor, whose state
the form keeps, so the value, the dirty test, the required rule, server problems,
`revert` and the lock while saving are the field's.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale
import Klar.MarkdownEditor as MarkdownEditor
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Fields =
    { title : Form.Field String
    , body : Form.Field String
    }


type alias Values =
    { title : Maybe String
    , body : String
    }


form : Form.Form () Fields Values
form =
    Spec.define "article" Fields Values
        |> Spec.with (Spec.text "Title")
        |> Spec.with (Spec.text "Body" |> Spec.required)
        |> Spec.build


f : Fields
f =
    Form.fields form


saved : Form.State ()
saved =
    Form.init form
        |> Form.set f.title "Packing orders"
        |> Form.set f.body "# Steps"
        |> Form.markClean


editor : Form.State () -> Html Form.Msg
editor state =
    Form.markdownEditor (Form.bind Locale.en identity form state) f.body [ MarkdownEditor.rows 6 ]


{-| Types the text into the editor's text area and runs the form's update on the
message that comes back.
-}
typeBody : String -> Form.State () -> Form.State ()
typeBody text state =
    editor state
        |> Query.fromHtml
        |> Query.find [ Selector.tag "textarea" ]
        |> Event.simulate
            (Event.custom "input"
                (Encode.object
                    [ ( "target"
                      , Encode.object
                            [ ( "value", Encode.string text )
                            , ( "selectionStart", Encode.int (String.length text) )
                            , ( "selectionEnd", Encode.int (String.length text) )
                            ]
                      )
                    ]
                )
            )
        |> Event.toResult
        |> Result.map (\msg -> Form.update form msg state |> Tuple.first)
        |> Result.withDefault state


suite : Test
suite =
    describe "Form.markdownEditor"
        [ test "draws the editor with the field's text, label and id" <|
            \_ ->
                editor saved
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.tag "textarea" ] >> Query.has [ Selector.id (Form.domId f.body), Selector.attribute (Attr.value "# Steps") ]
                        , Query.has [ Selector.text "Body" ]
                        ]
        , test "typing changes the field's value and makes the form dirty" <|
            \_ ->
                let
                    typed =
                        typeBody "# Steps\n\n- Pick" saved
                in
                Expect.equal ( "# Steps\n\n- Pick", True ) ( Form.get f.body typed, Form.isDirty typed )
        , test "typing twice keeps going from the editor's own state" <|
            \_ ->
                Expect.equal "abc" (Form.get f.body (saved |> typeBody "ab" |> typeBody "abc"))
        , test "set puts a new text into the editor" <|
            \_ ->
                saved
                    |> typeBody "draft"
                    |> Form.set f.body "from the server"
                    |> editor
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "textarea" ]
                    |> Query.has [ Selector.attribute (Attr.value "from the server") ]
        , test "revert puts the saved text back" <|
            \_ ->
                let
                    reverted =
                        saved |> typeBody "changed" |> Form.revert form
                in
                Expect.equal ( "# Steps", False ) ( Form.get f.body reverted, Form.isDirty reverted )
        , test "the required rule applies to the text typed in the editor" <|
            \_ ->
                typeBody "" saved
                    |> Form.toValues Locale.en form
                    |> Result.map .body
                    |> Expect.err
        , test "the text area of the editor is the field's text area for textArea too" <|
            \_ ->
                typeBody "shared" saved
                    |> (\state -> Form.textArea (Form.bind Locale.en identity form state) f.body [])
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "textarea" ]
                    |> Query.has [ Selector.attribute (Attr.value "shared") ]
        ]
