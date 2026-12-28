module FormTimeTest exposing (suite)

{-| `Spec.time` with `Form.timePicker` and `Spec.dateTime` with
`Form.dateTimePicker`: the value, the dirty test, the problems and the focus target
are the field's.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date
import Klar.DateTimePicker as DateTimePicker
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale
import Klar.TimePicker as TimePicker
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Fields =
    { pickup : Form.Field (Maybe TimePicker.Time)
    , deliverAt : Form.Field (Maybe DateTimePicker.DateTime)
    }


type alias Values =
    { pickup : TimePicker.Time
    , deliverAt : Maybe DateTimePicker.DateTime
    }


form : Form.Form () Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.time "Pickup time" |> Spec.required)
        |> Spec.with (Spec.dateTime "Deliver at")
        |> Spec.build


f : Fields
f =
    Form.fields form


bound : Form.State () -> Form.View Form.Msg
bound state =
    Form.bind Locale.en identity form state


timeField : Form.State () -> Html Form.Msg
timeField state =
    Html.div [] [ Form.timePicker (bound state) f.pickup [] ]


typeTime : String -> Form.State () -> Form.State ()
typeTime text state =
    timeField state
        |> Query.fromHtml
        |> Query.find [ Selector.id "order-pickup-time" ]
        |> Event.simulate (Event.input text)
        |> Event.toResult
        |> Result.map (\msg -> Form.update form msg state |> Tuple.first)
        |> Result.withDefault state


moment : Maybe DateTimePicker.DateTime
moment =
    Date.fromParts 2026 12 24
        |> Maybe.map (\day -> { date = day, time = TimePicker.fromMinutes (9 * 60 + 30) })


suite : Test
suite =
    describe "time and date-time bindings"
        [ test "set and get round-trip a time" <|
            \_ ->
                Form.init form
                    |> Form.set f.pickup (Just (TimePicker.fromMinutes 600))
                    |> Form.get f.pickup
                    |> Maybe.map TimePicker.toMinutes
                    |> Expect.equal (Just 600)
        , test "set and get round-trip a date and time" <|
            \_ ->
                Form.init form
                    |> Form.set f.deliverAt moment
                    |> Form.get f.deliverAt
                    |> Expect.equal moment
        , test "a loaded value is clean, a changed one dirty, and revert puts it back" <|
            \_ ->
                let
                    loaded =
                        Form.init form |> Form.set f.deliverAt moment |> Form.markClean

                    changed =
                        Form.set f.deliverAt Nothing loaded
                in
                ( Form.isDirty loaded, Form.isDirty changed, Form.revert form changed |> Form.get f.deliverAt )
                    |> Expect.equal ( False, True, moment )
        , test "a typed time is the field's value" <|
            \_ ->
                Form.init form
                    |> typeTime "14:30"
                    |> Form.get f.pickup
                    |> Maybe.map TimePicker.toMinutes
                    |> Expect.equal (Just (14 * 60 + 30))
        , test "text that is no time is the field's problem, also in the summary" <|
            \_ ->
                Form.init form
                    |> typeTime "25:99"
                    |> Form.toValues Locale.en form
                    |> Result.mapError (List.map .message)
                    |> Result.map (\_ -> ())
                    |> Expect.equal (Err [ "Invalid time" ])
        , test "the time field carries the label and the required mark of the declaration" <|
            \_ ->
                timeField (Form.init form)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Pickup time" ]
                        , Query.find [ Selector.id "order-pickup-time" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-required" "true") ]
                        ]
        , test "the focus of a date and time goes to its date" <|
            \_ ->
                Form.domId f.deliverAt |> Expect.equal "order-deliver-at-date"
        , test "the date-time field draws both inputs" <|
            \_ ->
                Html.div [] [ Form.dateTimePicker (bound (Form.init form)) f.deliverAt [] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.id "order-deliver-at-date" ]
                        , Query.has [ Selector.id "order-deliver-at-time" ]
                        ]
        , test "both lock while saving" <|
            \_ ->
                let
                    saving =
                        (Form.init form |> Form.set f.pickup (Just (TimePicker.fromMinutes 600)) |> Form.submit Locale.en form).state
                in
                Html.div [] [ Form.timePicker (bound saving) f.pickup [], Form.dateTimePicker (bound saving) f.deliverAt [] ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.attribute (Attr.readonly True) ]
                    |> Query.count (Expect.atLeast 3)
        ]
