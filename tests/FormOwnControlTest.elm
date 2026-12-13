module FormOwnControlTest exposing (suite)

{-| `Form.edit`, `Form.left` and `Form.problemText`: a control the application
draws itself behaves like the form's own control of that kind.
-}

import Expect
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


type Priority
    = Normal
    | Urgent


priorityIds : Ids Priority
priorityIds =
    Ids.make
        { toKey =
            \priority ->
                case priority of
                    Normal ->
                        "normal"

                    Urgent ->
                        "urgent"
        , fromKey =
            \key ->
                case key of
                    "normal" ->
                        Just Normal

                    "urgent" ->
                        Just Urgent

                    _ ->
                        Nothing
        }


type alias Fields =
    { code : Form.Field String
    , priority : Form.Field (Maybe Priority)
    }


type alias Values =
    { code : String
    , priority : Priority
    }


form : Form.Form () Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.text "Code" |> Spec.required)
        |> Spec.with (Spec.choice priorityIds "Priority" |> Spec.required)
        |> Spec.build


f : Fields
f =
    Form.fields form


run : Form.Msg -> Form.State () -> Form.State ()
run msg state =
    Form.update form msg state |> Tuple.first


shown : Form.Field c -> Form.State () -> Maybe String
shown field state =
    Form.problemText (Form.bind Locale.en identity form state) field


suite : Test
suite =
    describe "a control the application draws itself"
        [ test "edit puts the value in the field and makes the form dirty" <|
            \_ ->
                Form.init form
                    |> run (Form.edit f.code "A-17")
                    |> (\state -> ( Form.get f.code state, Form.isDirty state ))
                    |> Expect.equal ( "A-17", True )
        , test "an edit back to the saved value is clean again" <|
            \_ ->
                Form.init form
                    |> run (Form.edit f.code "A-17")
                    |> run (Form.edit f.code "")
                    |> Form.isDirty
                    |> Expect.equal False
        , test "a text's problem waits until the field is left" <|
            \_ ->
                Form.init form
                    |> run (Form.edit f.code "A")
                    |> run (Form.edit f.code "")
                    |> shown f.code
                    |> Expect.equal Nothing
        , test "left shows the problem of a text, and changes no value" <|
            \_ ->
                Form.init form
                    |> run (Form.left f.code)
                    |> (\state -> ( shown f.code state, Form.get f.code state, Form.isDirty state ))
                    |> Expect.equal ( Just "Required", "", False )
        , test "a choice is a whole answer: its problem follows the edit at once" <|
            \_ ->
                Form.init form
                    |> run (Form.edit f.priority (Just Urgent))
                    |> run (Form.edit f.priority Nothing)
                    |> shown f.priority
                    |> Expect.equal (Just "Required")
        , test "problemText is the text the summary lists" <|
            \_ ->
                let
                    state =
                        Form.init form |> run (Form.left f.code)
                in
                Form.problems Locale.en form state
                    |> List.map .message
                    |> List.head
                    |> Expect.equal (shown f.code state)
        , test "an edit removes the server's problem for the field" <|
            \_ ->
                Form.init form
                    |> Form.set f.code "A-17"
                    |> Form.set f.priority (Just Normal)
                    |> Form.rejected [ Form.problem f.code "Code is taken" ] form
                    |> Tuple.first
                    |> (\state ->
                            ( shown f.code state
                            , run (Form.edit f.code "A-18") state |> shown f.code
                            )
                       )
                    |> Expect.equal ( Just "Code is taken", Nothing )
        , test "set loads without touching: no problem shows" <|
            \_ ->
                Form.init form
                    |> Form.set f.priority Nothing
                    |> shown f.priority
                    |> Expect.equal Nothing
        ]
