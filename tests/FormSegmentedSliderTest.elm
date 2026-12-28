module FormSegmentedSliderTest exposing (suite)

{-| `Form.segmented` (a `choice` field) and `Form.slider` (a `number` field): the
label, value, problems and the lock while saving are the field's.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Select as Select
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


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
    { priority : Form.Field (Maybe Priority)
    , discount : Form.Field (Maybe Float)
    }


type alias Values =
    { priority : Priority
    , discount : Float
    }


form : Form.Form () Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.choice priorityIds "Priority" |> Spec.required)
        |> Spec.with (Spec.number "Discount" |> Spec.required |> Spec.range 0 30 |> Spec.whole)
        |> Spec.build


f : Fields
f =
    Form.fields form


bound : Form.State () -> Form.View Form.Msg
bound state =
    Form.bind Locale.en identity form state


segments : Form.State () -> Html Form.Msg
segments state =
    Form.segmented (bound state)
        f.priority
        [ Select.option Normal "Normal", Select.option Urgent "Urgent" ]
        []


slider : Form.State () -> Html Form.Msg
slider state =
    Form.slider (bound state) f.discount []


run : Form.Msg -> Form.State () -> Form.State ()
run msg state =
    Form.update form msg state |> Tuple.first


pick : Int -> Form.State () -> Form.State ()
pick index state =
    case
        segments state
            |> Query.fromHtml
            |> Query.findAll [ Selector.attribute (Attr.type_ "radio") ]
            |> Query.index index
            |> Event.simulate (Event.custom "change" (Encode.object []))
            |> Event.toResult
    of
        Ok msg ->
            run msg state

        Err _ ->
            state


slide : String -> Form.State () -> Form.State ()
slide value state =
    case
        slider state
            |> Query.fromHtml
            |> Query.find [ Selector.attribute (Attr.type_ "range") ]
            |> Event.simulate (Event.custom "input" (Encode.object [ ( "target", Encode.object [ ( "value", Encode.string value ) ] ) ]))
            |> Event.toResult
    of
        Ok msg ->
            run msg state

        Err _ ->
            state


suite : Test
suite =
    describe "segmented and slider bindings"
        [ test "a segment the user picks is the field's value, and the form is dirty" <|
            \_ ->
                Form.init form
                    |> pick 1
                    |> (\state -> ( Form.get f.priority state, Form.isDirty state ))
                    |> Expect.equal ( Just Urgent, True )
        , test "the segments carry the field's label, and nothing is chosen at first" <|
            \_ ->
                segments (Form.init form)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Priority" ]
                        , Query.findAll [ Selector.attribute (Attr.checked True) ] >> Query.count (Expect.equal 0)
                        ]
        , test "a loaded value is the checked segment" <|
            \_ ->
                segments (Form.init form |> Form.set f.priority (Just Urgent))
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.attribute (Attr.checked True) ]
                    |> Query.count (Expect.equal 1)
        , test "a required choice shows its problem after a submit" <|
            \_ ->
                (Form.submit Locale.en form (Form.init form)).state
                    |> segments
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Required" ]
        , test "a slid value is the field's value" <|
            \_ ->
                Form.init form
                    |> slide "12"
                    |> Form.get f.discount
                    |> Expect.equal (Just 12)
        , test "the range and whole step of the declaration are the slider's" <|
            \_ ->
                slider (Form.init form)
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (Attr.type_ "range") ]
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.min "0") ]
                        , Query.has [ Selector.attribute (Attr.max "30") ]
                        , Query.has [ Selector.attribute (Attr.step "1") ]
                        ]
        , test "an empty slider stays empty" <|
            \_ ->
                Form.init form
                    |> Form.get f.discount
                    |> Expect.equal Nothing
        , test "both lock while the form is saving" <|
            \_ ->
                let
                    saving =
                        (Form.init form |> Form.set f.priority (Just Normal) |> Form.set f.discount (Just 5) |> Form.submit Locale.en form).state
                in
                Expect.all
                    [ \s -> segments s |> Query.fromHtml |> Query.findAll [ Selector.attribute (Attr.attribute "aria-readonly" "true") ] |> Query.count (Expect.atLeast 1)
                    , \s -> slider s |> Query.fromHtml |> Query.findAll [ Selector.attribute (Attr.attribute "aria-readonly" "true") ] |> Query.count (Expect.atLeast 1)
                    ]
                    saving
        ]
