module FormLocaleLabelsTest exposing (suite)

{-| `Spec.label`: one declaration with labels in each language, whose language
can change while the form is open; and server keys with a row path
(`lines.2.debit`) in `Form.rejected` and `Form.finish`.
-}

import Expect
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Locale as Locale exposing (Locale)
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias SplitFields =
    { amount : Form.Field (Maybe Float) }


type alias Split =
    { amount : Maybe Float }


splitForm : Form.Form () SplitFields Split
splitForm =
    Spec.define "split" SplitFields Split
        |> Spec.with (Spec.number "Amount")
        |> Spec.build


type alias LineFields =
    { account : Form.Field String
    , debit : Form.Field (Maybe Float)
    , amount : Form.Field (Maybe Float)
    , splits : Form.Field (Form.Rows SplitFields)
    }


type alias Line =
    { account : String
    , debit : Float
    , amount : Maybe Float
    , splits : List Split
    }


lineForm : Form.Form () LineFields Line
lineForm =
    Spec.define "line" LineFields Line
        |> Spec.with (Spec.text "Account" |> Spec.label (\locale -> Locale.pick locale { en = "Account", nb = "Konto" }) |> Spec.required)
        |> Spec.with (Spec.number "Debit" |> Spec.label (\locale -> Locale.pick locale { en = "Debit", nb = "Debet" }) |> Spec.required)
        |> Spec.with (Spec.number "Amount")
        |> Spec.with (Spec.rows { label = "Splits", item = \_ -> "Split" } splitForm)
        |> Spec.build


type alias Fields =
    { name : Form.Field String
    , email : Form.Field String
    , amount : Form.Field (Maybe Float)
    , lines : Form.Field (Form.Rows LineFields)
    }


type alias Values =
    { name : String
    , email : Maybe String
    , amount : Maybe Float
    , lines : List Line
    }


form : Form.Form () Fields Values
form =
    Spec.define "voucher" Fields Values
        |> Spec.with
            (Spec.text "Name"
                |> Spec.label (\locale -> Locale.pick locale { en = "Customer name", nb = "Kundenavn" })
                |> Spec.required
            )
        |> Spec.with (Spec.text "Email" |> Spec.label (\locale -> Locale.pick locale { en = "Email", nb = "E-post" }))
        |> Spec.with (Spec.number "Amount")
        |> Spec.with (Spec.rows { label = "Lines", item = \_ -> "Line" } lineForm)
        |> Spec.build


f : Fields
f =
    Form.fields form


bound : Locale -> Form.State () -> Form.View Form.Msg
bound locale state =
    Form.bind locale identity form state


withLines : Form.State ()
withLines =
    Form.init form
        |> Form.set f.name "Acme"
        |> Form.fillRows f.lines
            (\( account, debit ) row -> Form.set row.account account >> Form.set row.debit (Just debit) >> Form.fillRows row.splits (\a split -> Form.set split.amount (Just a)) [ 1, 2 ])
            [ ( "1920", 10 ), ( "3000", 20 ), ( "2400", 30 ) ]


oneLine : Form.State ()
oneLine =
    Form.init form
        |> Form.set f.name "Acme"
        |> Form.fillRows f.lines (\debit row -> Form.set row.account "1920" >> Form.set row.debit (Just debit)) [ 10 ]


debitIds : Form.State () -> List String
debitIds state =
    Form.rowFields f.lines state |> List.map (\row -> Form.domId row.debit)


rejectedAt : List String -> Form.State () -> List String
rejectedAt keys state =
    Form.rejected (List.map (\key -> { field = key, label = "", message = "No", step = Nothing }) keys) form state
        |> Tuple.first
        |> Form.problems Locale.en form
        |> List.map .field


summaryHas : String -> Locale -> Form.State () -> Expect.Expectation
summaryHas text locale state =
    Form.summary (bound locale state) |> Query.fromHtml |> Query.has [ Selector.text text ]



-- ORDER OF MODIFIERS, AND A FORM WITHOUT LABELS


type alias CodeFields =
    { first : Form.Field String, second : Form.Field String }


type alias Codes =
    { first : String, second : String }


codeForm : Form.Form () CodeFields Codes
codeForm =
    Spec.define "codes" CodeFields Codes
        |> Spec.with
            (Spec.text "First"
                |> Spec.label (\locale -> Locale.pick locale { en = "First code", nb = "Første kode" })
                |> Spec.required
                |> Spec.withMessage (\locale -> Locale.pick locale { en = "Enter a code", nb = "Oppgi en kode" })
            )
        |> Spec.with
            (Spec.text "Second"
                |> Spec.required
                |> Spec.withMessage (\_ -> "Enter the second code")
                |> Spec.label (\locale -> Locale.pick locale { en = "Second code", nb = "Andre kode" })
            )
        |> Spec.build


plainForm : Form.Form () CodeFields Codes
plainForm =
    Spec.define "codes" CodeFields Codes
        |> Spec.with (Spec.text "First" |> Spec.required)
        |> Spec.with (Spec.text "Second" |> Spec.required)
        |> Spec.build



-- STEPS


type Step
    = Customer
    | Review


type alias StepFields =
    { name : Form.Field String }


type alias StepValues =
    { name : String }


steppedFormReal : Form.Form Step StepFields StepValues
steppedFormReal =
    Spec.define "stepped" StepFields StepValues
        |> Spec.step Customer (\_ -> "Customer")
        |> Spec.with (Spec.text "Name" |> Spec.label (\locale -> Locale.pick locale { en = "Customer name", nb = "Kundenavn" }) |> Spec.required)
        |> Spec.step Review (\_ -> "Review")
        |> Spec.build


suite : Test
suite =
    describe "Form labels in each language"
        [ describe "labels"
            [ test "the control shows the label of the view's language" <|
                \_ ->
                    Expect.all
                        [ \state -> Form.textInput (bound Locale.en state) f.name [] |> Query.fromHtml |> Query.has [ Selector.text "Customer name" ]
                        , \state -> Form.textInput (bound Locale.nb state) f.name [] |> Query.fromHtml |> Query.has [ Selector.text "Kundenavn" ]
                        , \state -> Form.textInput (bound Locale.nb state) f.name [] |> Query.fromHtml |> Query.hasNot [ Selector.text "Customer name" ]
                        ]
                        (Form.init form)
            , test "the key comes from the kind's text, not from the label" <|
                \_ ->
                    Expect.equal [ "voucher-name", "voucher-email" ] [ Form.domId f.name, Form.domId f.email ]
            , test "switching the language keeps the values" <|
                \_ ->
                    let
                        state =
                            Form.init form |> Form.set f.name "Acme" |> Form.set f.email "orders@acme.example"
                    in
                    Expect.equal
                        (Form.toValues Locale.en form state |> Result.toMaybe)
                        (Form.toValues Locale.nb form state |> Result.toMaybe)
            , test "the problems keep their field and message and change their label" <|
                \_ ->
                    let
                        state =
                            Form.init form |> Form.set f.email "x"

                        of_ locale =
                            Form.problems locale form state |> List.map (\p -> ( p.field, p.label ))
                    in
                    Expect.all
                        [ \_ -> Expect.equal [ ( "voucher-name", "Customer name" ) ] (of_ Locale.en)
                        , \_ -> Expect.equal [ ( "voucher-name", "Kundenavn" ) ] (of_ Locale.nb)
                        ]
                        ()
            , test "the summary names the field in the language (its line and its button)" <|
                \_ ->
                    let
                        revealed =
                            Form.reveal form (Form.init form) |> Tuple.first
                    in
                    Expect.all
                        [ summaryHas "Kundenavn: Må fylles ut" Locale.nb
                        , summaryHas "Customer name: Required" Locale.en
                        ]
                        revealed
            , test "a server problem stays when the language changes, under the new label" <|
                \_ ->
                    let
                        rejected =
                            Form.rejected [ Form.problem f.email "Already registered" ] form (Form.init form |> Form.set f.name "Acme" |> Form.set f.email "a@b.example")
                                |> Tuple.first
                    in
                    Expect.all
                        [ summaryHas "E-post: Already registered" Locale.nb
                        , summaryHas "Email: Already registered" Locale.en
                        , \state -> Form.problems Locale.nb form state |> List.map .label |> Expect.equal [ "E-post" ]
                        ]
                        rejected
            , test "a problem given to outside is named by the field's label in the language" <|
                \_ ->
                    Form.outside form [ Form.problem f.name "Taken" ] (Form.init form |> Form.set f.name "Acme")
                        |> Form.problems Locale.nb form
                        |> List.map .label
                        |> Expect.equal [ "Kundenavn" ]
            , test "the status line of a question to the server names the field in the language" <|
                \_ ->
                    Form.init form
                        |> Form.set f.name "Acme"
                        |> Form.awaiting f.name
                        |> summaryHas "Kontrollerer Kundenavn" Locale.nb
            , test "a field in a row has the row's label with the field label in the language" <|
                \_ ->
                    Form.init form
                        |> Form.set f.name "Acme"
                        |> Form.fillRows f.lines (\account row -> Form.set row.account account) [ "1920" ]
                        |> Form.problems Locale.nb form
                        |> List.map .label
                        |> Expect.equal [ "Line 1, Debet" ]
            , test "a rejected save from the review step lists the problem under the label in the language, on its step" <|
                \_ ->
                    Form.init steppedFormReal
                        |> Form.set (Form.fields steppedFormReal).name "Acme"
                        |> Form.goTo steppedFormReal Review
                        |> Tuple.first
                        |> Form.rejected [ Form.problem (Form.fields steppedFormReal).name "Taken" ] steppedFormReal
                        |> Tuple.first
                        |> (\state -> Form.summary (Form.bind Locale.nb identity steppedFormReal state))
                        |> Query.fromHtml
                        |> Query.has [ Selector.text "Kundenavn: Taken" ]
            , test "label before required and withMessage, or after them, gives the same" <|
                \_ ->
                    Form.problems Locale.nb codeForm (Form.init codeForm)
                        |> List.map (\p -> ( p.label, p.message ))
                        |> Expect.equal [ ( "Første kode", "Oppgi en kode" ), ( "Andre kode", "Enter the second code" ) ]
            , test "a form without label shows the kinds' texts in every language" <|
                \_ ->
                    Expect.all
                        [ \_ -> Form.problems Locale.nb plainForm (Form.init plainForm) |> List.map .label |> Expect.equal [ "First", "Second" ]
                        , \_ -> Form.problems Locale.en plainForm (Form.init plainForm) |> List.map .label |> Expect.equal [ "First", "Second" ]
                        , \_ -> Expect.equal [ Form.domId (Form.fields codeForm).first ] [ Form.domId (Form.fields plainForm).first ]
                        ]
                        ()
            ]
        , describe "server keys"
            [ test "a row path goes to that row's field, under the row's label" <|
                \_ ->
                    Form.rejected [ { field = "lines.2.debit", label = "", message = "Must be positive", step = Nothing } ] form withLines
                        |> Tuple.first
                        |> Form.problems Locale.en form
                        |> List.map (\p -> ( p.field, p.label, p.message ))
                        |> Expect.equal [ ( debitIds withLines |> List.drop 2 |> List.head |> Maybe.withDefault "?", "Line 3, Debit", "Must be positive" ) ]
            , test "a path into a group inside a row" <|
                \_ ->
                    let
                        expected =
                            Form.rowFields f.lines withLines
                                |> List.head
                                |> Maybe.map (\row -> Form.rowFields row.splits withLines |> List.map (\split -> Form.domId split.amount))
                                |> Maybe.withDefault []
                                |> List.drop 1
                    in
                    rejectedAt [ "lines.0.splits.1.amount" ] withLines |> Expect.equal expected
            , test "past the last row, a negative or padded position, or an unknown field is not placed" <|
                \_ ->
                    rejectedAt [ "lines.3.debit", "lines.-1.debit", "lines.+1.debit", "lines.01.debit", "lines.0.credit", "lines.0.splits.2.amount" ] withLines
                        |> Expect.equal []
            , test "a bare key never reaches a field in a row, also with one row" <|
                \_ ->
                    Expect.all
                        [ \_ -> rejectedAt [ "debit" ] oneLine |> Expect.equal []
                        , \_ -> rejectedAt [ "debit" ] withLines |> Expect.equal []
                        ]
                        ()
            , test "a key that a top-level field and a row field share names the top-level one" <|
                \_ ->
                    Expect.all
                        [ \_ -> rejectedAt [ "amount" ] withLines |> Expect.equal [ Form.domId f.amount ]
                        , \_ ->
                            rejectedAt [ "lines.1.amount" ] withLines
                                |> Expect.equal (Form.rowFields f.lines withLines |> List.drop 1 |> List.take 1 |> List.map (\row -> Form.domId row.amount))
                        ]
                        ()
            , test "a top-level server key and a domId work in rejected" <|
                \_ ->
                    rejectedAt [ "email", Form.domId f.name ] withLines
                        |> Expect.equal [ "voucher-name", "voucher-email" ]
            , test "finish places a row path from a 422" <|
                \_ ->
                    let
                        attempt =
                            Form.submit Locale.en form withLines
                    in
                    case attempt.request of
                        Just request ->
                            Form.finish request.ticket (Err (Submission.Rejected [ { field = "lines.0.debit", message = "Closed period" } ])) form attempt.state
                                |> Tuple.first
                                |> Form.problems Locale.en form
                                |> List.map .field
                                |> Expect.equal (List.take 1 (debitIds withLines))

                        Nothing ->
                            Expect.fail "Expected one validated request"
            ]
        ]
