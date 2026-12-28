module FormLocaleTextsTest exposing (suite)

{-| The declaration's hints, step labels and row names follow the language of
the view, and a handle or a state from another declaration says so on the page
instead of drawing nothing.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale exposing (Locale)
import Support.PickingDrive as Drive
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type Step
    = Order
    | Lines
    | Review


type alias LineFields =
    { text : Form.Field String }


type alias Fields =
    { reference : Form.Field String
    , lines : Form.Field (Form.Rows LineFields)
    }


type alias Values =
    { reference : String
    , lines : List String
    }


both : String -> String -> Locale -> String
both en nb locale =
    Locale.pick locale { en = en, nb = nb }


lineForm : Form.Form () LineFields String
lineForm =
    Spec.define "line" LineFields identity
        |> Spec.with (Spec.text "Text" |> Spec.label (both "Text" "Tekst") |> Spec.required)
        |> Spec.build


form : Form.Form Step Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.step Order (both "Order" "Ordre")
        |> Spec.with
            (Spec.text "Reference"
                |> Spec.label (both "Reference" "Referanse")
                |> Spec.hint (both "Your own number." "Ditt eget nummer.")
                |> Spec.required
                |> Spec.withMessage (both "Enter one" "Oppgi en")
            )
        |> Spec.step Lines (both "Lines" "Linjer")
        |> Spec.with
            (Spec.rows { label = "Lines", item = both "Line" "Linje" } lineForm
                |> Spec.label (both "Lines" "Linjer")
                |> Spec.atLeast 1
            )
        |> Spec.step Review (both "Review" "Kontroll")
        |> Spec.build


f : Fields
f =
    Form.fields form


{-| The mistake: a declaration made for each language, whose names follow it.
-}
formIn : Locale -> Form.Form () Fields Values
formIn locale =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.text (both "Reference" "Referanse" locale) |> Spec.required)
        |> Spec.with (Spec.rows { label = both "Lines" "Linjer" locale, item = both "Line" "Linje" } lineForm |> Spec.atLeast 1)
        |> Spec.build


bound : Locale -> Form.State Step -> Form.View Form.Msg
bound locale state =
    Form.bind locale identity form state


has : String -> Html msg -> Expect.Expectation
has text html =
    html |> wrapped |> Query.has [ Selector.text text ]


wrapped : Html msg -> Query.Single msg
wrapped html =
    Html.div [] [ html ] |> Query.fromHtml


hasLabel : String -> Html msg -> Expect.Expectation
hasLabel text html =
    html |> wrapped |> Query.has [ Selector.attribute (Attr.attribute "aria-label" text) ]


press : List Selector -> Html Form.Msg -> Form.State Step -> Form.State Step
press at html state =
    Drive.fire at Event.click html
        |> Maybe.map (\msg -> Form.update form msg state |> Tuple.first)
        |> Maybe.withDefault state


suite : Test
suite =
    describe "The other texts of a form declaration"
        [ test "a hint follows the language, also before withMessage" <|
            \_ ->
                Expect.all
                    [ \state -> Form.textInput (bound Locale.en state) f.reference [] |> has "Your own number."
                    , \state -> Form.textInput (bound Locale.nb state) f.reference [] |> has "Ditt eget nummer."
                    ]
                    (Form.init form)
        , test "the stepper follows the language" <|
            \_ ->
                Expect.all
                    [ \state -> Form.stepper (bound Locale.en state) [] |> has "Lines"
                    , \state -> Form.stepper (bound Locale.nb state) [] |> has "Linjer"
                    , \state -> Form.stepper (bound Locale.nb state) [] |> has "Kontroll"
                    ]
                    (Form.init form)
        , test "the review list names the step, the row and the field in the language" <|
            \_ ->
                Expect.all
                    [ \state -> Form.problems Locale.nb form state |> List.map .label |> Expect.equal [ "Referanse", "Linje 1, Tekst" ]
                    , \state -> Form.problems Locale.en form state |> List.map .label |> Expect.equal [ "Reference", "Line 1, Text" ]
                    , \state -> Form.summary (bound Locale.nb state) |> has "Linje 1, Tekst (Linjer): Må fylles ut"
                    , \state -> Form.summary (bound Locale.en state) |> has "Line 1, Text (Lines): Required"
                    ]
                    (goReview (Form.init form))
        , test "the row buttons and the status line follow the language" <|
            \_ ->
                let
                    state =
                        Form.init form

                    added =
                        press [ Selector.tag "button" ] (Form.addRow (bound Locale.nb state) f.lines [] "Ny linje") state
                in
                Expect.all
                    [ \s -> Form.removeRow (bound Locale.nb s) f.lines 1 [] |> hasLabel "Fjern linje 2"
                    , \s -> Form.removeRow (bound Locale.en s) f.lines 1 [] |> hasLabel "Remove line 2"
                    , \s -> Form.moveRowUp (bound Locale.nb s) f.lines 1 [] |> hasLabel "Flytt linje 2 opp"
                    , \s -> Form.addRow (bound Locale.nb s) f.lines [] "Ny linje" |> has "Linje 2 er lagt til. Antall: 2."
                    , \s -> Form.addRow (bound Locale.en s) f.lines [] "New line" |> has "Line 2 added. Rows: 2."
                    ]
                    added
        , describe "a state from another declaration"
            [ test "a field says that the form does not know it, not that its kind is wrong" <|
                \_ ->
                    let
                        v =
                            Form.bind Locale.nb identity (formIn Locale.nb) (Form.init (formIn Locale.en))
                    in
                    Form.textInput v (Form.fields (formIn Locale.nb)).reference []
                        |> Expect.all
                            [ has "Feltet «Referanse» (order-referanse) finnes ikke i dette skjemaet eller tilstanden dets."
                            , wrapped >> Query.hasNot [ Selector.text "ikke deklarert som" ]
                            , wrapped >> Query.has [ Selector.attribute (Attr.attribute "role" "alert"), Selector.id "order-referanse" ]
                            ]
            , test "a group of rows says so where its add button is" <|
                \_ ->
                    let
                        old =
                            Form.init (formIn Locale.en)

                        rows =
                            (Form.fields (formIn Locale.nb)).lines
                    in
                    Expect.all
                        [ \_ -> Form.rowFields rows old |> List.length |> Expect.equal 0
                        , \_ -> Form.addRow (Form.bind Locale.nb identity (formIn Locale.nb) old) rows [] "Ny linje" |> has "Feltet «Linjer» (order-linjer) finnes ikke"

                        -- the form and the state agree, the handle is the odd one
                        , \_ -> Form.addRow (Form.bind Locale.en identity (formIn Locale.en) old) rows [] "New line" |> has "The field \"Linjer\" (order-linjer) is not in this form or its state."
                        ]
                        ()
            , test "the summary names the fields the state does not have, with no try of the form" <|
                \_ ->
                    Form.summary (Form.bind Locale.en identity (formIn Locale.nb) (Form.init (formIn Locale.en)))
                        |> has "The state of this form does not have order-referanse, order-linjer."
            , test "a form and its own state say nothing" <|
                \_ ->
                    Form.summary (Form.bind Locale.nb identity form (Form.init form))
                        |> wrapped
                        |> Query.hasNot [ Selector.class "klar-field__error" ]
            , test "a field and a group that are not shown stay out of the page" <|
                \_ ->
                    let
                        hiding =
                            Spec.define "order" Fields Values
                                |> Spec.with (Spec.text "Reference" |> Spec.required)
                                |> Spec.with (Spec.rows { label = "Lines", item = both "Line" "Linje" } lineForm)
                                |> Spec.shownWhen (\_ _ -> False) .lines
                                |> Spec.build

                        v =
                            Form.bind Locale.en identity hiding (Form.init hiding)
                    in
                    Html.div [] [ Form.summary v, Form.addRow v (Form.fields hiding).lines [] "New line" ]
                        |> Query.fromHtml
                        |> Query.hasNot [ Selector.class "klar-field__error" ]
            ]
        ]


goReview : Form.State Step -> Form.State Step
goReview state =
    -- the last step is reached only without problems: fill, go, and empty again
    state
        |> Form.set f.reference "A-1"
        |> Form.fillRows f.lines (\text row -> Form.set row.text text) [ "One" ]
        |> Form.goTo form Review
        |> Tuple.first
        |> Form.set f.reference ""
        |> Form.fillRows f.lines (\text row -> Form.set row.text text) [ "" ]
