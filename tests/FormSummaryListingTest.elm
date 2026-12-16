module FormSummaryListingTest exposing (suite)

{-| Tests of when the error summary lists the problems of a step: after a try,
until the step has no problems left, and then not before the next try. Every
path that changes the values or the problems settles this the same way, not
only `update`: `outside`, `set` and `answered` too, so a field the user leaves
later with a problem shows it under the field only, and the summary does not
come back above the fields on a blur.
-}

import Expect
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale
import Klar.Validate as Validate
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Fields =
    { name : Form.Field String
    , code : Form.Field String
    }


type alias Values =
    { name : String
    , code : Maybe String
    }


form : Form.Form () Fields Values
form =
    Spec.define "listing" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.with (Spec.text "Code" |> Spec.rules [ Validate.maxLength 3 ])
        |> Spec.build


f : Fields
f =
    Form.fields form


bound : Form.State () -> Form.View Form.Msg
bound state =
    Form.bind Locale.en identity form state


fire : (Form.View Form.Msg -> Html Form.Msg) -> ( String, Encode.Value ) -> Form.State () -> Form.State ()
fire draw event state =
    draw (bound state)
        |> Query.fromHtml
        |> Query.find [ Selector.tag "input" ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Form.update form msg state |> Tuple.first)
        |> Result.withDefault state


{-| The user types a code that is too long and leaves the field.
-}
breakCode : Form.State () -> Form.State ()
breakCode =
    fire (\v -> Form.textInput v f.code []) (Event.input "ABCDE")
        >> fire (\v -> Form.textInput v f.code []) Event.blur


submitted : Form.State () -> Form.State ()
submitted state =
    (Form.submit Locale.en form state).state


summaryOf : Form.State () -> Query.Single Form.Msg
summaryOf state =
    Form.summary (bound state) |> Query.fromHtml


rule : Form.Problem ()
rule =
    { field = "price-rule-1", label = "Price rule 1", message = "Add a condition.", step = Nothing }


{-| Submitted while only the rule builder (an `outside` problem) is wrong.
-}
triedWithRule : Form.State ()
triedWithRule =
    Form.init form
        |> Form.set f.name "Acme"
        |> Form.outside form [ rule ]
        |> submitted


{-| Submitted with an empty name.
-}
triedWithoutName : Form.State ()
triedWithoutName =
    Form.init form |> submitted


suite : Test
suite =
    describe "the summary's listing"
        [ test "an outside problem shows in the summary after a try" <|
            \_ -> summaryOf triedWithRule |> Query.has [ Selector.text "Add a condition." ]
        , test "a step fixed with outside leaves the summary, so a later blur does not bring it back" <|
            \_ ->
                triedWithRule
                    |> Form.outside form []
                    |> breakCode
                    |> summaryOf
                    |> Query.hasNot [ Selector.text "Code" ]
        , test "a step fixed with set leaves the summary, so a later blur does not bring it back" <|
            \_ ->
                triedWithoutName
                    |> Form.set f.name "Acme"
                    |> breakCode
                    |> summaryOf
                    |> Query.hasNot [ Selector.text "Code" ]
        , test "a step fixed with answered leaves the summary, so a later blur does not bring it back" <|
            \_ ->
                Form.init form
                    |> Form.set f.name "Acme"
                    |> Form.awaiting f.name
                    |> Form.answered f.name "Acme" (Err "Taken.")
                    |> submitted
                    |> Form.answered f.name "Acme" (Ok ())
                    |> breakCode
                    |> summaryOf
                    |> Query.hasNot [ Selector.text "Code" ]
        , test "the problem still shows under its field" <|
            \_ ->
                let
                    state =
                        triedWithRule |> Form.outside form [] |> breakCode
                in
                Form.textInput (bound state) f.code []
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Must be at most 3 characters" ]
        , test "while the summary is showing, a new problem on its step joins it" <|
            \_ ->
                triedWithoutName
                    |> breakCode
                    |> summaryOf
                    |> Expect.all
                        [ Query.has [ Selector.text "Name" ]
                        , Query.has [ Selector.text "Code" ]
                        ]
        , test "the next try lists the step again" <|
            \_ ->
                triedWithRule
                    |> Form.outside form []
                    |> breakCode
                    |> submitted
                    |> summaryOf
                    |> Query.has [ Selector.text "Code" ]
        ]
