module FormAfterSaveTest exposing (suite)

{-| What a form shows after its save was answered: a password form that is
emptied after `Ok` has no "Required" and still says "Saved", and a conflict
(409) goes once the application has merged, while a network failure stays.
-}

import Expect
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Select as Select
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Fields =
    { current : Form.Field String
    , new : Form.Field String
    }


type alias Values =
    { current : String
    , new : String
    }


form : Form.Form () Fields Values
form =
    Spec.define "change-password" Fields Values
        |> Spec.with (Spec.password "Current password" |> Spec.required)
        |> Spec.with (Spec.password "New password" |> Spec.required)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


send : Form.Msg -> Form.State () -> Form.State ()
send msg state =
    Tuple.first (Form.update form msg state)


{-| Both passwords typed and left, as a user does before Save.
-}
filled : Form.State ()
filled =
    Form.init form
        |> send (Form.edit fields.current "correct horse")
        |> send (Form.left fields.current)
        |> send (Form.edit fields.new "battery staple")
        |> send (Form.left fields.new)


finished : Result Submission.Error String -> Form.State () -> Form.State ()
finished result state =
    let
        attempt =
            Form.submit Locale.en form state
    in
    case attempt.request of
        Just request ->
            Form.finish request.ticket result form attempt.state |> Tuple.first

        Nothing ->
            state


emptied : Form.State () -> Form.State ()
emptied =
    Form.set fields.current "" >> Form.set fields.new "" >> Form.markClean


problemsAt : Form.State () -> List (Maybe String)
problemsAt state =
    let
        v =
            Form.bind Locale.en identity form state
    in
    [ Form.problemText v fields.current, Form.problemText v fields.new ]


status : Form.State () -> FormLayout.Status
status =
    Form.submission >> Submission.status


failedWith : Remote.Kind -> Form.State ()
failedWith kind =
    finished (Err (Submission.Failed (Remote.problem kind))) filled


type alias OrderFields =
    { customer : Form.Field (Maybe String)
    , tags : Form.Field (List String)
    , lines : Form.Field (Form.Rows LineFields)
    }


type alias OrderValues =
    { customer : Maybe String
    , tags : List String
    , lines : List String
    }


type alias LineFields =
    { text : Form.Field String }


lineForm : Form.Form () LineFields String
lineForm =
    Spec.define "line" LineFields identity
        |> Spec.with (Spec.text "Text" |> Spec.required)
        |> Spec.build


orderForm : Form.Form () OrderFields OrderValues
orderForm =
    Spec.define "order" OrderFields OrderValues
        |> Spec.with (Spec.choice textIds "Customer")
        |> Spec.with (Spec.choices textIds "Tags")
        |> Spec.with (Spec.rows { label = "Lines", item = \_ -> "Line" } lineForm)
        |> Spec.build


orderFields : OrderFields
orderFields =
    Form.fields orderForm


textIds : Ids String
textIds =
    Ids.make { toKey = identity, fromKey = Just }


orderInConflict : Form.State ()
orderInConflict =
    let
        attempt =
            Form.submit Locale.en orderForm (Form.init orderForm)
    in
    case attempt.request of
        Just request ->
            Form.finish request.ticket (Err (Submission.Failed (Remote.problem Remote.conflict))) orderForm attempt.state |> Tuple.first

        Nothing ->
            attempt.state


suite : Test
suite =
    describe "A form after its save"
        [ describe "a password form"
            [ test "emptied after Ok it shows no problem, keeps the success text and is clean" <|
                \_ ->
                    filled
                        |> finished (Ok "Saved.")
                        |> emptied
                        |> Expect.all
                            [ problemsAt >> Expect.equal [ Nothing, Nothing ]
                            , status >> Expect.equal (FormLayout.Succeeded "Saved.")
                            , Form.isDirty >> Expect.equal False
                            , Form.bind Locale.en identity form >> Form.summary >> Query.fromHtml >> Query.hasNot [ Selector.text "Required" ]
                            ]
            , test "a field the user is in again after the save shows its problem" <|
                \_ ->
                    filled
                        |> finished (Ok "Saved.")
                        |> emptied
                        |> send (Form.left fields.new)
                        |> problemsAt
                        |> Expect.equal [ Nothing, Just "Required" ]
            , test "a value put in while the save was on its way keeps its mark" <|
                \_ ->
                    let
                        attempt =
                            Form.submit Locale.en form filled
                    in
                    case attempt.request of
                        Just request ->
                            attempt.state
                                |> Form.set fields.new ""
                                |> Form.finish request.ticket (Ok "Saved.") form
                                |> Tuple.first
                                |> problemsAt
                                |> Expect.equal [ Nothing, Just "Required" ]

                        Nothing ->
                            Expect.fail "the form was not sent"
            , test "a failed save keeps what was touched" <|
                \_ ->
                    failedWith Remote.network
                        |> Form.set fields.new ""
                        |> problemsAt
                        |> Expect.equal [ Nothing, Just "Required" ]
            , test "revert takes the success text away" <|
                \_ ->
                    filled
                        |> finished (Ok "Saved.")
                        |> Form.revert form
                        |> status
                        |> Expect.equal FormLayout.Idle
            ]
        , describe "a conflict"
            [ test "stays until the application merges" <|
                \_ ->
                    failedWith Remote.conflict
                        |> send (Form.edit fields.new "another one")
                        |> status
                        |> Expect.equal (FormLayout.Failed (Remote.problem Remote.conflict))
            , test "goes when a value is put in" <|
                \_ ->
                    failedWith Remote.conflict
                        |> Form.set fields.new "merged"
                        |> status
                        |> Expect.equal FormLayout.Idle
            , test "goes when the form is marked clean" <|
                \_ ->
                    failedWith Remote.conflict
                        |> Form.markClean
                        |> status
                        |> Expect.equal FormLayout.Idle
            , test "a network failure stays, with its retry" <|
                \_ ->
                    failedWith Remote.network
                        |> Form.set fields.new "merged"
                        |> Form.markClean
                        |> status
                        |> Expect.equal (FormLayout.Failed (Remote.problem Remote.network))
            , test "goes with setOption, setOptions and fillRows" <|
                \_ ->
                    [ Form.setOption orderFields.customer (Select.option "c-1" "Contoso")
                    , Form.setOptions orderFields.tags [ Select.option "t-1" "Urgent" ]
                    , Form.fillRows orderFields.lines (\text row -> Form.set row.text text) [ "One" ]
                    ]
                        |> List.map (\merge -> status (merge orderInConflict))
                        |> Expect.equal [ FormLayout.Idle, FormLayout.Idle, FormLayout.Idle ]
            ]
        ]
