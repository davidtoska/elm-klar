module FormAwaitingTest exposing (suite)

import Expect
import Html
import Html.Attributes as Attr
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Fields =
    { userName : Form.Field String, email : Form.Field String }


type alias Values =
    { userName : String, email : String }


form : Form.Form () Fields Values
form =
    Spec.define "account" Fields Values
        |> Spec.with (Spec.text "User name" |> Spec.required |> Spec.hint (\_ -> "Letters and digits."))
        |> Spec.with (Spec.text "Email" |> Spec.required)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


filled : String -> Form.State ()
filled name =
    Form.init form |> Form.set fields.userName name |> Form.set fields.email "orders@aurora.example" |> Form.markClean


{-| Types into the user name as the user does, through the control's own message.
-}
typeName : String -> Form.State () -> Form.State ()
typeName text state =
    case
        Form.textInput (Form.bind Locale.en identity form state) fields.userName []
            |> Query.fromHtml
            |> Query.find [ Selector.tag "input" ]
            |> Event.simulate (Event.input text)
            |> Event.toResult
    of
        Ok msg ->
            Form.update form msg state |> Tuple.first

        Err _ ->
            state


nameField : Locale.Locale -> Form.State () -> Query.Single Form.Msg
nameField locale state =
    Form.textInput (Form.bind locale identity form state) fields.userName [] |> Query.fromHtml


problemOf : Form.State () -> Maybe String
problemOf state =
    Form.problemText (Form.bind Locale.en identity form state) fields.userName


stillAwaiting : String
stillAwaiting =
    "Still being checked. Try again in a moment."



-- A FORM WITH ROWS


type alias Contact =
    { code : Form.Field String }


type alias ContactValues =
    { code : String }


contactForm : Form.Form () Contact ContactValues
contactForm =
    Spec.define "contact" Contact ContactValues
        |> Spec.with (Spec.text "Code" |> Spec.required)
        |> Spec.build


type alias Group =
    { contacts : Form.Field (Form.Rows Contact) }


type alias GroupValues =
    { contacts : List ContactValues }


groupForm : Form.Form () Group GroupValues
groupForm =
    Spec.define "group" Group GroupValues
        |> Spec.with (Spec.rows { label = "Contacts", item = \_ -> "Contact" } contactForm)
        |> Spec.build


group : Group
group =
    Form.fields groupForm



-- A FORM WITH STEPS


type Step
    = Account
    | Review


type alias StepFields =
    { userName : Form.Field String }


type alias StepValues =
    { userName : String }


stepForm : Form.Form Step StepFields StepValues
stepForm =
    Spec.define "steps" StepFields StepValues
        |> Spec.step Account (\_ -> "Account")
        |> Spec.with (Spec.text "User name" |> Spec.required)
        |> Spec.step Review (\_ -> "Review")
        |> Spec.build


stepFields : StepFields
stepFields =
    Form.fields stepForm



-- A NUMBER


type alias NumberFields =
    { amount : Form.Field (Maybe Float) }


type alias NumberValues =
    { amount : Maybe Float }


numberForm : Form.Form () NumberFields NumberValues
numberForm =
    Spec.define "limit" NumberFields NumberValues
        |> Spec.with (Spec.number "Amount")
        |> Spec.build


numberFields : NumberFields
numberFields =
    Form.fields numberForm


suite : Test
suite =
    describe "Form.awaiting and Form.answered"
        [ test "an open question says Checking in the field's hint, in both languages" <|
            \_ ->
                let
                    state =
                        filled "aurora" |> Form.awaiting fields.userName
                in
                Expect.all
                    [ \_ -> nameField Locale.en state |> Query.has [ Selector.text "Checking ..." ]
                    , \_ -> nameField Locale.nb state |> Query.has [ Selector.text "Kontrollerer ..." ]
                    , \_ -> nameField Locale.en state |> Query.hasNot [ Selector.text "Letters and digits." ]
                    , \_ -> Expect.equal Nothing (problemOf state)
                    ]
                    ()
        , test "an open question makes the form invalid and Save is refused" <|
            \_ ->
                let
                    attempt =
                        Form.submit Locale.en form (filled "aurora" |> Form.awaiting fields.userName)
                in
                Expect.all
                    [ \_ -> Expect.equal Nothing attempt.request
                    , \_ ->
                        Form.summary (Form.bind Locale.en identity form attempt.state)
                            |> Query.fromHtml
                            |> Query.has [ Selector.text stillAwaiting ]
                    , \_ -> Expect.equal Nothing (problemOf attempt.state)
                    ]
                    ()
        , test "the summary line goes when the answer is Ok, and Save sends" <|
            \_ ->
                let
                    refused =
                        Form.submit Locale.en form (filled "aurora" |> Form.awaiting fields.userName)

                    state =
                        Form.answered fields.userName "aurora" (Ok ()) refused.state
                in
                Expect.all
                    [ \_ -> Form.summary (Form.bind Locale.en identity form state) |> Query.fromHtml |> Query.hasNot [ Selector.text stillAwaiting ]
                    , \_ -> Expect.notEqual Nothing (Form.submit Locale.en form state).request
                    ]
                    ()
        , test "an accepted answer leaves the field without a problem and the hint comes back" <|
            \_ ->
                let
                    state =
                        filled "aurora" |> Form.awaiting fields.userName |> Form.answered fields.userName "aurora" (Ok ())
                in
                Expect.all
                    [ \_ -> Expect.equal Nothing (problemOf state)
                    , \_ -> nameField Locale.en state |> Query.has [ Selector.text "Letters and digits." ]
                    , \_ -> Expect.equal [] (Form.problems Locale.en form state)
                    ]
                    ()
        , test "a refusal is the field's problem at once and stops Save" <|
            \_ ->
                let
                    state =
                        filled "aurora" |> Form.awaiting fields.userName |> Form.answered fields.userName "aurora" (Err "This user name is taken.")
                in
                Expect.all
                    [ \_ -> Expect.equal (Just "This user name is taken.") (problemOf state)
                    , \_ -> Expect.equal Nothing (Form.submit Locale.en form state).request
                    ]
                    ()
        , test "an answer about an older value is dropped" <|
            \_ ->
                let
                    state =
                        filled "auro"
                            |> Form.awaiting fields.userName
                            |> typeName "aurora"
                            |> Form.awaiting fields.userName
                            |> Form.answered fields.userName "auro" (Err "This user name is taken.")
                in
                Expect.all
                    [ \_ -> Expect.equal Nothing (problemOf state)
                    , \_ -> nameField Locale.en state |> Query.has [ Selector.text "Checking ..." ]
                    ]
                    ()
        , test "an edit ends the question and its refusal" <|
            \_ ->
                let
                    edited =
                        filled "aurora"
                            |> Form.awaiting fields.userName
                            |> Form.answered fields.userName "aurora" (Err "This user name is taken.")
                            |> typeName "aurora2"
                in
                Expect.all
                    [ \_ -> Expect.equal Nothing (problemOf edited)
                    , \_ -> nameField Locale.en edited |> Query.hasNot [ Selector.text "Checking ..." ]
                    , \_ -> Expect.notEqual Nothing (Form.submit Locale.en form edited).request
                    ]
                    ()
        , test "text is compared trimmed, as the form saves it" <|
            \_ ->
                let
                    answeredTrimmed =
                        filled "alice "
                            |> Form.awaiting fields.userName
                            |> Form.answered fields.userName "alice" (Err "This user name is taken.")

                    spaceTyped =
                        filled "alice" |> Form.awaiting fields.userName |> typeName "alice "
                in
                Expect.all
                    [ \_ -> Expect.equal (Just "This user name is taken.") (problemOf answeredTrimmed)
                    , \_ -> nameField Locale.en spaceTyped |> Query.has [ Selector.text "Checking ..." ]
                    ]
                    ()
        , test "a value replaced with set has no open question" <|
            \_ ->
                let
                    state =
                        filled "aurora" |> Form.awaiting fields.userName |> Form.set fields.userName "boreal"
                in
                Expect.all
                    [ \_ -> nameField Locale.en state |> Query.hasNot [ Selector.text "Checking ..." ]
                    , \_ -> Expect.notEqual Nothing (Form.submit Locale.en form state).request
                    ]
                    ()
        , test "set away and back: the answer that came meanwhile settles the question" <|
            \_ ->
                let
                    away =
                        filled "bob" |> Form.awaiting fields.userName |> Form.set fields.userName "alice"

                    back =
                        away |> Form.answered fields.userName "bob" (Ok ()) |> Form.set fields.userName "bob"

                    backRefused =
                        away |> Form.answered fields.userName "bob" (Err "This user name is taken.") |> Form.set fields.userName "bob"
                in
                Expect.all
                    [ \_ -> nameField Locale.en back |> Query.hasNot [ Selector.text "Checking ..." ]
                    , \_ -> Expect.notEqual Nothing (Form.submit Locale.en form back).request
                    , \_ -> Expect.equal (Just "This user name is taken.") (problemOf backRefused)
                    ]
                    ()
        , test "the form's status line is always there and says what is asked and refused" <|
            \_ ->
                let
                    statusOf locale state =
                        Form.summary (Form.bind locale identity form state)
                            |> Query.fromHtml
                            |> Query.find [ Selector.id "account--asked" ]

                    asked =
                        filled "aurora" |> Form.awaiting fields.userName
                in
                Expect.all
                    [ \_ -> statusOf Locale.en (filled "aurora") |> Query.has [ Selector.class "klar-sr-only", Selector.attribute (Attr.attribute "role" "status") ]
                    , \_ -> statusOf Locale.en asked |> Query.has [ Selector.text "Checking User name ..." ]
                    , \_ -> statusOf Locale.nb asked |> Query.has [ Selector.text "Kontrollerer User name ..." ]
                    , \_ ->
                        statusOf Locale.en (Form.answered fields.userName "aurora" (Err "This user name is taken.") asked)
                            |> Query.has [ Selector.text "User name: This user name is taken." ]
                    , \_ ->
                        statusOf Locale.en (Form.answered fields.userName "aurora" (Ok ()) asked)
                            |> Query.hasNot [ Selector.text "User name" ]
                    ]
                    ()
        , test "revert forgets every question" <|
            \_ ->
                filled "aurora"
                    |> Form.awaiting fields.userName
                    |> Form.revert form
                    |> Form.problems Locale.en form
                    |> Expect.equal []
        , test "a field in a row: removing the row takes its question with it" <|
            \_ ->
                let
                    loaded =
                        Form.init groupForm
                            |> Form.fillRows group.contacts (\code row -> Form.set row.code code) [ "a1", "b2" ]

                    asked =
                        case Form.rowFields group.contacts loaded of
                            first :: _ ->
                                Form.awaiting first.code loaded

                            [] ->
                                loaded

                    removed =
                        case
                            Html.div [] [ Form.removeRow (Form.bind Locale.en identity groupForm asked) group.contacts 0 [] ]
                                |> Query.fromHtml
                                |> Query.find [ Selector.tag "button" ]
                                |> Event.simulate Event.click
                                |> Event.toResult
                        of
                            Ok msg ->
                                Form.update groupForm msg asked |> Tuple.first

                            Err _ ->
                                asked
                in
                Expect.all
                    [ \_ -> Expect.equal Nothing (Form.toValues Locale.en groupForm asked |> Result.toMaybe)
                    , \_ -> Expect.equal (Ok { contacts = [ { code = "b2" } ] }) (Form.toValues Locale.en groupForm removed)
                    ]
                    ()
        , test "a form with steps does not advance while a question is open" <|
            \_ ->
                let
                    next =
                        Form.init stepForm
                            |> Form.set stepFields.userName "aurora"
                            |> Form.awaiting stepFields.userName
                            |> Form.advance stepForm
                in
                Expect.all
                    [ \_ -> Expect.equal (Just Account) (Form.currentStep stepForm next.state)
                    , \_ -> Expect.equal Nothing next.submit
                    , \_ -> Form.summary (Form.bind Locale.en identity stepForm next.state) |> Query.fromHtml |> Query.has [ Selector.text stillAwaiting ]
                    ]
                    ()
        , test "a number typed with a decimal comma is answered by its value" <|
            \_ ->
                let
                    typed =
                        case
                            Form.numberInput (Form.bind Locale.nb identity numberForm (Form.init numberForm)) numberFields.amount []
                                |> Query.fromHtml
                                |> Query.find [ Selector.tag "input" ]
                                |> Event.simulate (Event.input "1,5")
                                |> Event.toResult
                        of
                            Ok msg ->
                                Form.update numberForm msg (Form.init numberForm) |> Tuple.first

                            Err _ ->
                                Form.init numberForm

                    state =
                        typed
                            |> Form.awaiting numberFields.amount
                            |> Form.answered numberFields.amount (Just 1.5) (Err "Above the limit.")
                in
                Expect.all
                    [ \_ -> Expect.equal (Just 1.5) (Form.get numberFields.amount typed)
                    , \_ -> Expect.equal (Just "Above the limit.") (Form.problemText (Form.bind Locale.nb identity numberForm state) numberFields.amount)
                    ]
                    ()
        ]
