module FormServerRowsTest exposing (suite)

{-| A server problem of a field in a row goes when any field of that row is
edited (`rejected` and `finish`); a stepped form saves through `submit` and
`finish` after `advance`, also after a refusal that no field shown owns; `addRow`
keeps the group's DOM id.
-}

import Expect
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as Layout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias RuleFields =
    { kind : Form.Field String, value : Form.Field String }


type alias Rule =
    { kind : String, value : String }


ruleForm : Form.Form () RuleFields Rule
ruleForm =
    Spec.define "rule" RuleFields Rule
        |> Spec.with (Spec.text "Kind" |> Spec.required)
        |> Spec.with (Spec.text "Value" |> Spec.required)
        |> Spec.build


type alias Fields =
    { name : Form.Field String, rules : Form.Field (Form.Rows RuleFields) }


type alias Values =
    { name : String, rules : List Rule }


form : Form.Form () Fields Values
form =
    Spec.define "automation" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.with (Spec.rows { label = "Rules", item = \_ -> "Rule" } ruleForm)
        |> Spec.build


f : Fields
f =
    Form.fields form


filled : Form.State ()
filled =
    Form.init form
        |> Form.set f.name "Escalate"
        |> Form.fillRows f.rules
            (\rule row state -> state |> Form.set row.kind rule.kind |> Form.set row.value rule.value)
            [ { kind = "priority", value = "urgent" }, { kind = "queue", value = "billing" } ]


rows : Form.State () -> List RuleFields
rows state =
    Form.rowFields f.rules state


editKindOfFirstRow : Form.State () -> Form.State ()
editKindOfFirstRow state =
    case rows state of
        first :: _ ->
            Form.update form (Form.edit first.kind "tag") state |> Tuple.first

        [] ->
            state


standing : Form.State () -> List String
standing state =
    Form.problems Locale.en form state |> List.map .message


serverProblems : List { field : String, label : String, message : String, step : Maybe () }
serverProblems =
    [ { field = "rules.0.value", label = "", message = "Not a priority.", step = Nothing }
    , { field = "rules.1.value", label = "", message = "No such queue.", step = Nothing }
    , { field = "name", label = "", message = "Name taken.", step = Nothing }
    ]


type Step
    = Basics
    | Review


type alias StepFields =
    { title : Form.Field String }


type alias StepValues =
    { title : String }


wizard : Form.Form Step StepFields StepValues
wizard =
    Spec.define "wizard" StepFields StepValues
        |> Spec.step Basics (\_ -> "Basics")
        |> Spec.with (Spec.text "Title" |> Spec.required)
        |> Spec.step Review (\_ -> "Review")
        |> Spec.build


type SupplierStep
    = Company
    | Lines
    | Check


type alias SupplierFields =
    { name : Form.Field String, foreign : Form.Field Bool, vat : Form.Field String }


type alias SupplierValues =
    { name : String, foreign : Bool, vat : Maybe String }


{-| A step the page draws itself (`Lines`) and a review step.
-}
supplier : Form.Form SupplierStep SupplierFields SupplierValues
supplier =
    Spec.define "supplier" SupplierFields SupplierValues
        |> Spec.step Company (\_ -> "Company")
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.with (Spec.toggle "Foreign")
        |> Spec.with (Spec.text "VAT")
        |> Spec.shownWhen (\h state -> Form.get h.foreign state) .vat
        |> Spec.step Lines (\_ -> "Lines")
        |> Spec.step Check (\_ -> "Check")
        |> Spec.build


sf : SupplierFields
sf =
    Form.fields supplier


{-| The Next and Save button, wired as in the documentation of `Form.advance`.
-}
press : Form.State SupplierStep -> { state : Form.State SupplierStep, ticket : Maybe Submission.Ticket }
press state =
    let
        next =
            Form.advance supplier state
    in
    case next.submit of
        Nothing ->
            { state = next.state, ticket = Nothing }

        Just _ ->
            let
                attempt =
                    Form.submit Locale.en supplier next.state
            in
            { state = attempt.state, ticket = Maybe.map .ticket attempt.request }


{-| Filled in, sent from the last step and refused with a problem on this server key.
-}
refusedOn : String -> Form.State SupplierStep
refusedOn key =
    let
        sent =
            Form.init supplier
                |> Form.set sf.name "Acme"
                |> Form.set sf.foreign True
                |> Form.set sf.vat "NO1"
                |> (press >> .state >> press >> .state >> press)
    in
    case sent.ticket of
        Just ticket ->
            Form.finish ticket (Err (Submission.Rejected [ { field = key, message = "Refused." } ])) supplier sent.state |> Tuple.first

        Nothing ->
            sent.state


messages : Form.State SupplierStep -> List String
messages state =
    Form.problems Locale.en supplier state |> List.map .message


goBack : Form.State SupplierStep -> Form.State SupplierStep
goBack state =
    Form.back supplier state |> Tuple.first


where_ : { a | state : Form.State SupplierStep } -> ( Maybe SupplierStep, Layout.Status )
where_ pressed =
    ( Form.currentStep supplier pressed.state, Submission.status (Form.submission pressed.state) )


suite : Test
suite =
    describe "Server problems in rows, stepped saves, the add button's id"
        [ test "editing a row's kind clears the server problem of that row's value (rejected)" <|
            \_ ->
                let
                    after =
                        Form.rejected serverProblems form filled |> Tuple.first |> editKindOfFirstRow
                in
                Expect.equal [ "Name taken.", "No such queue." ] (List.sort (standing after))
        , test "before the edit all three server problems stand" <|
            \_ ->
                Form.rejected serverProblems form filled
                    |> Tuple.first
                    |> standing
                    |> List.sort
                    |> Expect.equal [ "Name taken.", "No such queue.", "Not a priority." ]
        , test "editing a top-level field clears only its own server problem" <|
            \_ ->
                Form.rejected serverProblems form filled
                    |> Tuple.first
                    |> Form.update form (Form.edit f.name "Escalate now")
                    |> Tuple.first
                    |> standing
                    |> List.sort
                    |> Expect.equal [ "No such queue.", "Not a priority." ]
        , test "editing a row's kind clears the problem finish gave for that row's value" <|
            \_ ->
                let
                    attempt =
                        Form.submit Locale.en form filled
                in
                case attempt.request of
                    Just request ->
                        Form.finish request.ticket
                            (Err (Submission.Rejected [ { field = "rules.0.value", message = "Not a priority." }, { field = "rules.1.value", message = "No such queue." } ]))
                            form
                            attempt.state
                            |> Tuple.first
                            |> editKindOfFirstRow
                            |> standing
                            |> Expect.equal [ "No such queue." ]

                    Nothing ->
                        Expect.fail "Expected a request"
        , test "a stepped form saves with submit after advance, and finish moves to the step of a 422" <|
            \_ ->
                let
                    wf =
                        Form.fields wizard

                    onReview =
                        (Form.advance wizard (Form.init wizard |> Form.set wf.title "Quarterly")).state

                    next =
                        Form.advance wizard onReview
                in
                case Maybe.map (\_ -> Form.submit Locale.en wizard next.state) next.submit of
                    Just attempt ->
                        case attempt.request of
                            Just request ->
                                let
                                    rejected =
                                        Form.finish request.ticket (Err (Submission.Rejected [ { field = "title", message = "Title taken." } ])) wizard attempt.state |> Tuple.first
                                in
                                Expect.all
                                    [ \_ -> Expect.equal (Just Review) (Form.currentStep wizard onReview)
                                    , \_ -> Expect.equal Layout.Submitting (Submission.status (Form.submission attempt.state))
                                    , \_ -> Expect.equal Nothing (Form.submit Locale.en wizard attempt.state).request
                                    , \_ -> Expect.equal { title = "Quarterly" } request.values
                                    , \_ -> Expect.equal (Just Basics) (Form.currentStep wizard rejected)
                                    , \_ -> Expect.equal [ "Title taken." ] (Form.problems Locale.en wizard rejected |> List.map .message)
                                    , \_ -> Expect.equal Layout.Idle (Submission.status (Form.submission rejected))
                                    ]
                                    ()

                            Nothing ->
                                Expect.fail "Expected a request from submit"

                    Nothing ->
                        Expect.fail "Expected advance on the last step to give the values"
        , describe "a refusal that no field shown owns does not hold the next save back" <|
            List.concatMap
                (\key ->
                    [ test ("the refusal is shown, and Save sends again: " ++ key) <|
                        \_ ->
                            ( messages (refusedOn key), where_ (press (refusedOn key)) )
                                |> Expect.equal ( [ "Refused." ], ( Just Check, Layout.Submitting ) )
                    , test ("Back twice and Next to the end sends again: " ++ key) <|
                        \_ ->
                            refusedOn key
                                |> (goBack >> goBack >> press >> .state >> press >> .state >> press)
                                |> where_
                                |> Expect.equal ( Just Check, Layout.Submitting )
                    , test ("goTo passes the steps on the way: " ++ key) <|
                        \_ ->
                            refusedOn key
                                |> (goBack >> goBack >> Form.goTo supplier Check >> Tuple.first)
                                |> Form.currentStep supplier
                                |> Expect.equal (Just Check)
                    , test ("it stays in sight until that save: " ++ key) <|
                        \_ ->
                            refusedOn key |> (goBack >> press >> .state) |> messages |> Expect.equal [ "Refused." ]
                    , test ("Save with another problem goes to that problem: " ++ key) <|
                        \_ ->
                            refusedOn key
                                |> Form.outside supplier [ { step = Just Lines, field = "lines", label = "Lines", message = "Add a line." } ]
                                |> press
                                |> (\pressed -> ( messages pressed.state, pressed.ticket ))
                                |> Expect.equal ( [ "Add a line." ], Nothing )
                    ]
                )
                [ "price_lines", "" ]
                ++ [ test "nor does one on a field that is no longer shown" <|
                        \_ ->
                            refusedOn "vat"
                                |> Form.set sf.foreign False
                                |> (press >> .state >> press >> .state >> press)
                                |> where_
                                |> Expect.equal ( Just Check, Layout.Submitting )
                   , test "one on a field that is shown holds its step until the field is edited" <|
                        \_ ->
                            ( refusedOn "vat" |> press |> where_
                            , refusedOn "vat"
                                |> Form.update supplier (Form.edit sf.vat "NO2")
                                |> Tuple.first
                                |> (press >> .state >> press >> .state >> press)
                                |> where_
                            )
                                |> Expect.equal ( ( Just Company, Layout.Idle ), ( Just Check, Layout.Submitting ) )
                   ]
        , test "addRow keeps the group's DOM id over a Button.id" <|
            \_ ->
                Form.addRow (Form.bind Locale.en identity form filled) f.rules [ Button.id "my-add" ] "Add rule"
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button" ]
                    |> Query.has [ Selector.attribute (Attr.id (Form.domId f.rules)) ]
        ]
