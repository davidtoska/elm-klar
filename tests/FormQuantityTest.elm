module FormQuantityTest exposing (suite)

{-| `Spec.quantity` with `Form.quantityInput`: the number is read in the language
it was typed in, the unit through the declaration's `Ids`, and the problems in the
summary are the control's own words.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale exposing (Locale)
import Klar.QuantityInput as QuantityInput
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type UnitId
    = Kilograms
    | Pounds
    | Tonnes


{-| Tonnes is written but not read back: a unit the declaration does not know.
-}
unitIds : Ids UnitId
unitIds =
    Ids.list
        (\id ->
            case id of
                Kilograms ->
                    "kg"

                Pounds ->
                    "lb"

                Tonnes ->
                    "t"
        )
        [ Kilograms, Pounds ]


units : List (QuantityInput.Unit UnitId)
units =
    [ QuantityInput.unit Kilograms "Kilograms" "kg"
    , QuantityInput.unit Pounds "Pounds" "lb"
    , QuantityInput.unit Tonnes "Tonnes" "t"
    ]


type alias Quantity =
    { amount : Float, unit : UnitId }


type alias Fields =
    { weight : Form.Field (Maybe Quantity)
    , volume : Form.Field (Maybe Quantity)
    }


type alias Values =
    { weight : Quantity
    , volume : Maybe Quantity
    }


form : Form.Form () Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.quantity unitIds "Weight" |> Spec.required)
        |> Spec.with (Spec.quantity unitIds "Volume")
        |> Spec.build


f : Fields
f =
    Form.fields form


weightField : Locale -> Form.State () -> Html Form.Msg
weightField locale state =
    Html.div [] [ Form.quantityInput (Form.bind locale identity form state) f.weight units [] ]


simulate : Locale -> String -> String -> Form.State () -> Form.State ()
simulate locale id text state =
    weightField locale state
        |> Query.fromHtml
        |> Query.find [ Selector.id id ]
        |> Event.simulate (Event.input text)
        |> Event.toResult
        |> Result.map (\msg -> Form.update form msg state |> Tuple.first)
        |> Result.withDefault state


typeAmount : Locale -> String -> Form.State () -> Form.State ()
typeAmount locale =
    simulate locale "order-weight"


pickUnit : Locale -> String -> Form.State () -> Form.State ()
pickUnit locale key =
    simulate locale "order-weight-unit" ("unit:" ++ key)


fireOn : Html Form.Msg -> String -> ( String, Encode.Value ) -> Form.State () -> Form.State ()
fireOn html id event state =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.id id ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Form.update form msg state |> Tuple.first)
        |> Result.withDefault state


leaveAmount : Locale -> Form.State () -> Form.State ()
leaveAmount locale state =
    fireOn (weightField locale state) "order-weight" Event.blur state


volumeField : Form.State () -> Html Form.Msg
volumeField state =
    Html.div [] [ Form.quantityInput (Form.bind Locale.en identity form state) f.volume units [] ]


messages : Locale -> Form.State () -> List String
messages locale state =
    case Form.toValues locale form state of
        Ok _ ->
            []

        Err found ->
            List.map .message found


suite : Test
suite =
    describe "quantity binding"
        [ test "set and get round-trip a quantity" <|
            \_ ->
                Form.init form
                    |> Form.set f.weight (Just { amount = 1.5, unit = Pounds })
                    |> Form.get f.weight
                    |> Expect.equal (Just { amount = 1.5, unit = Pounds })
        , test "the binding draws the number and the unit with the declaration's label" <|
            \_ ->
                weightField Locale.en (Form.init form)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Weight" ]
                        , Query.find [ Selector.id "order-weight" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-required" "true") ]
                        , Query.has [ Selector.id "order-weight-unit" ]
                        , Query.find [ Selector.id "order-weight-unit" ] >> Query.has [ Selector.text "Tonnes (t)" ]
                        ]
        , test "the focus goes to the number" <|
            \_ ->
                Form.domId f.weight |> Expect.equal "order-weight"
        , test "a typed amount and a picked unit are the value, in English" <|
            \_ ->
                Form.init form
                    |> typeAmount Locale.en "1.5"
                    |> pickUnit Locale.en "kg"
                    |> Form.toValues Locale.en form
                    |> Result.map .weight
                    |> Expect.equal (Ok { amount = 1.5, unit = Kilograms })
        , test "a decimal comma is read in Norwegian" <|
            \_ ->
                Form.init form
                    |> typeAmount Locale.nb "1,5"
                    |> pickUnit Locale.nb "lb"
                    |> Form.get f.weight
                    |> Expect.equal (Just { amount = 1.5, unit = Pounds })
        , test "the same text is read in the language it was typed in" <|
            \_ ->
                ( Form.init form |> typeAmount Locale.en "1,250" |> pickUnit Locale.en "kg" |> Form.get f.weight
                , Form.init form |> typeAmount Locale.nb "1,250" |> pickUnit Locale.nb "kg" |> Form.get f.weight
                )
                    |> Expect.equal ( Just { amount = 1250, unit = Kilograms }, Just { amount = 1.25, unit = Kilograms } )
        , test "a loaded amount is shown with the decimal separator of the language" <|
            \_ ->
                Form.init form
                    |> Form.set f.weight (Just { amount = 1.5, unit = Kilograms })
                    |> weightField Locale.nb
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "order-weight" ]
                    |> Query.has [ Selector.attribute (Attr.value "1,5") ]
        , test "a loaded amount typed again the same way is not a change" <|
            \_ ->
                Form.init form
                    |> Form.set f.weight (Just { amount = 1.5, unit = Kilograms })
                    |> Form.markClean
                    |> typeAmount Locale.nb "1,5"
                    |> Form.isDirty
                    |> Expect.equal False
        , test "a required quantity left empty is Required" <|
            \_ ->
                Form.init form
                    |> messages Locale.en
                    |> Expect.equal [ "Required" ]
        , test "an optional quantity left empty is Nothing" <|
            \_ ->
                Form.init form
                    |> Form.set f.weight (Just { amount = 2, unit = Kilograms })
                    |> Form.toValues Locale.en form
                    |> Result.map .volume
                    |> Expect.equal (Ok Nothing)
        , test "a number without a unit asks for the unit" <|
            \_ ->
                Form.init form
                    |> typeAmount Locale.en "12"
                    |> messages Locale.en
                    |> Expect.equal [ "Choose a unit" ]
        , test "a unit the declaration does not read is unavailable" <|
            \_ ->
                Form.init form
                    |> typeAmount Locale.en "12"
                    |> pickUnit Locale.en "t"
                    |> Expect.all
                        [ messages Locale.en >> Expect.equal [ "The selected unit is unavailable" ]
                        , Form.get f.weight >> Expect.equal Nothing
                        ]
        , test "text that is no number has the control's own words in the summary" <|
            \_ ->
                let
                    typed =
                        Form.init form |> typeAmount Locale.nb "abc" |> pickUnit Locale.nb "kg"
                in
                ( messages Locale.en typed, messages Locale.nb typed )
                    |> Expect.equal ( [ "Must be a number" ], [ "Må være et tall" ] )
        , test "an unfinished number says so in the summary" <|
            \_ ->
                Form.init form
                    |> typeAmount Locale.en "1."
                    |> pickUnit Locale.en "kg"
                    |> messages Locale.en
                    |> Expect.equal [ "Finish entering the number" ]
        , test "the summary after reveal lists the control's problem" <|
            \_ ->
                let
                    revealed =
                        Form.init form |> typeAmount Locale.en "12" |> Form.reveal form |> Tuple.first
                in
                Form.summary (Form.bind Locale.en identity form revealed)
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Choose a unit" ]
        , test "an optional quantity is drawn with its own ids" <|
            \_ ->
                Html.div [] [ Form.quantityInput (Form.bind Locale.en identity form (Form.init form)) f.volume units [] ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.id "order-volume" ]
        , test "a unit picked after a language switch does not re-read the typed text" <|
            \_ ->
                Form.init form
                    |> typeAmount Locale.en "1,250"
                    |> pickUnit Locale.nb "kg"
                    |> Form.get f.weight
                    |> Expect.equal (Just { amount = 1250, unit = Kilograms })
        , test "leaving the field after a language switch is no change" <|
            \_ ->
                Form.init form
                    |> Form.set f.weight (Just { amount = 1250, unit = Kilograms })
                    |> Form.markClean
                    |> typeAmount Locale.en "1,250"
                    |> leaveAmount Locale.nb
                    |> Expect.all
                        [ Form.isDirty >> Expect.equal False
                        , Form.get f.weight >> Expect.equal (Just { amount = 1250, unit = Kilograms })
                        ]
        , test "the field shows the form's problem, as the summary does" <|
            \_ ->
                Form.init form
                    |> leaveAmount Locale.en
                    |> weightField Locale.en
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Required" ]
                        , Query.hasNot [ Selector.text "Enter a quantity" ]
                        ]
        , test "a loaded unit missing from the drawn list is still the form's value" <|
            \_ ->
                let
                    loaded =
                        Form.init form |> Form.set f.weight (Just { amount = 3, unit = Pounds })
                in
                Expect.all
                    [ \state -> Form.toValues Locale.en form state |> Result.map .weight |> Expect.equal (Ok { amount = 3, unit = Pounds })
                    , \state ->
                        Html.div [] [ Form.quantityInput (Form.bind Locale.en identity form state) f.weight [ QuantityInput.unit Kilograms "Kilograms" "kg" ] [] ]
                            |> Query.fromHtml
                            |> Query.find [ Selector.id "order-weight-unit" ]
                            |> Query.has [ Selector.text "Unavailable unit" ]
                    ]
                    loaded
        , test "a unit problem leads to the unit select" <|
            \_ ->
                let
                    typed =
                        Form.init form |> typeAmount Locale.en "12"
                in
                Expect.all
                    [ \state -> Form.problems Locale.en form state |> List.map .field |> Expect.equal [ "order-weight-unit" ]
                    , \state -> weightField Locale.en state |> Query.fromHtml |> Query.has [ Selector.id "order-weight-unit" ]
                    ]
                    typed
        , test "a large loaded amount is written out, not as an exponent" <|
            \_ ->
                Form.init form
                    |> Form.set f.weight (Just { amount = 1.0e21, unit = Kilograms })
                    |> Expect.all
                        [ weightField Locale.en >> Query.fromHtml >> Query.find [ Selector.id "order-weight" ] >> Query.has [ Selector.attribute (Attr.value "1000000000000000000000") ]
                        , Form.get f.weight >> Expect.equal (Just { amount = 1.0e21, unit = Kilograms })
                        ]
        , test "a negative loaded amount is written with a plain minus" <|
            \_ ->
                Form.init form
                    |> Form.set f.weight (Just { amount = -2.5, unit = Kilograms })
                    |> weightField Locale.nb
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "order-weight" ]
                    |> Query.has [ Selector.attribute (Attr.value "-2,5") ]
        , test "an optional quantity with a unit and no amount is Nothing" <|
            \_ ->
                let
                    state =
                        Form.init form |> Form.set f.weight (Just { amount = 2, unit = Kilograms })
                in
                state
                    |> fireOn (volumeField state) "order-volume-unit" (Event.input "unit:kg")
                    |> Form.toValues Locale.en form
                    |> Result.map .volume
                    |> Expect.equal (Ok Nothing)
        ]
