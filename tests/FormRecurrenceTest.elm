module FormRecurrenceTest exposing (suite)

{-| `Form.recurrencePicker` for a `recurrence` field: the picker's rule is the
field's value, its state is kept in the form, and the label, the problems, the
dirty mark and the focus are the field's.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Form.Spec as Spec
import Klar.Locale as Locale exposing (Locale)
import Klar.Recurrence as Recurrence
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


type alias Fields =
    { reference : Form.Field String
    , repeat : Form.Field (Maybe Recurrence.Rule)
    }


type alias Values =
    { reference : Maybe String
    , repeat : Maybe Recurrence.Rule
    }


form : Form.Form () Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.text "Reference")
        |> Spec.with (Spec.recurrence "Repeat" |> Spec.hint (\_ -> "How often the order is delivered."))
        |> Spec.build


f : Fields
f =
    Form.fields form


type alias RequiredValues =
    { reference : Maybe String
    , repeat : Recurrence.Rule
    }


requiredForm : Form.Form () Fields RequiredValues
requiredForm =
    Spec.define "order" Fields RequiredValues
        |> Spec.with (Spec.text "Reference")
        |> Spec.with (Spec.recurrence "Repeat" |> Spec.required)
        |> Spec.build


{-| A Monday.
-}
monday : Date
monday =
    Date.fromEpochDay 20514


tuesday : Date
tuesday =
    Date.addDays 1 monday


fieldId : String
fieldId =
    "order-repeat"


viewWith : Locale -> Date -> Form.Form () Fields values -> Form.State () -> Html Form.Msg
viewWith locale start declared state =
    Form.recurrencePicker (Form.bind locale identity declared state) f.repeat start []


view : Form.State () -> Html Form.Msg
view =
    viewWith Locale.en monday form


{-| Sends an event to the one element that matches in the view with the start
date, and runs the message through `Form.update`. A state that makes no message
stays as it was, so a test of the result fails.
-}
sendWith : Date -> List Selector.Selector -> ( String, Encode.Value ) -> Form.State () -> Form.State ()
sendWith start selectors event state =
    viewWith Locale.en start form state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Form.update form msg state |> Tuple.first)
        |> Result.withDefault state


{-| A choice of frequency, as the position of the option: "Does not repeat",
daily, weekly, monthly, yearly.
-}
frequencyWith : Date -> Int -> Form.State () -> Form.State ()
frequencyWith start position =
    sendWith start
        [ Selector.tag "input"
        , Selector.attribute (Attr.name fieldId)
        , Selector.attribute (Attr.value (String.fromInt position))
        ]
        (Event.custom "change" (Encode.object []))


frequency : Int -> Form.State () -> Form.State ()
frequency =
    frequencyWith monday


weekly : Int
weekly =
    2


daily : Int
daily =
    1


typeInterval : String -> Form.State () -> Form.State ()
typeInterval =
    typeIntervalWith monday


typeIntervalWith : Date -> String -> Form.State () -> Form.State ()
typeIntervalWith start text =
    sendWith start [ Selector.id (fieldId ++ "-interval") ] (Event.input text)


{-| Focus on the interval and leave it again, in a view with the start date.
-}
tabThroughInterval : Date -> Form.State () -> Form.State ()
tabThroughInterval start =
    sendWith start [ Selector.id (fieldId ++ "-interval") ] Event.focus
        >> sendWith start [ Selector.id (fieldId ++ "-interval") ] Event.blur


{-| The checkbox of a weekday (1 is Monday): the first carries the id of the
group, the others the id with their position.
-}
weekdayBox : Int -> List Selector.Selector
weekdayBox weekday =
    if weekday == 1 then
        [ Selector.id (fieldId ++ "-weekdays") ]

    else
        [ Selector.id (fieldId ++ "-weekdays-" ++ String.fromInt (weekday - 1)) ]


isTicked : Int -> Bool -> Html Form.Msg -> Expect.Expectation
isTicked weekday on html =
    html |> Query.fromHtml |> Query.find (weekdayBox weekday) |> Query.has [ Selector.checked on ]


{-| Every Monday until a date.
-}
mondaysUntil : Date -> Maybe Recurrence.Rule
mondaysUntil end =
    Recurrence.rule (Recurrence.weekly Time.Mon []) [ Recurrence.ends (Recurrence.until end) ] |> Result.toMaybe


endBeforeStartText : String
endBeforeStartText =
    "The end date is before the start date."


type alias CheckedFields =
    { firstDelivery : Form.Field (Maybe Date)
    , repeat : Form.Field (Maybe Recurrence.Rule)
    }


type alias CheckedValues =
    { firstDelivery : Date
    , repeat : Maybe Recurrence.Rule
    }


{-| The check of an end before the start, as `Spec.recurrence` tells an
application to write it.
-}
checkedForm : Form.Form () CheckedFields CheckedValues
checkedForm =
    Spec.define "order" CheckedFields CheckedValues
        |> Spec.with (Spec.date "First delivery" |> Spec.required)
        |> Spec.with (Spec.recurrence "Repeat")
        |> Spec.checkFields
            (\locale fields state ->
                case ( Form.get fields.firstDelivery state, Form.get fields.repeat state |> Maybe.andThen Recurrence.endsOn ) of
                    ( Just first, Just end ) ->
                        if Date.compare end first == LT then
                            [ Form.problem fields.repeat (Locale.pick locale { nb = "Slutter før første levering", en = "Ends before the first delivery" }) ]

                        else
                            []

                    _ ->
                        []
            )
        |> Spec.build


weeklyOn : Time.Weekday -> Maybe Recurrence.Rule
weeklyOn day =
    Recurrence.rule (Recurrence.weekly day []) [] |> Result.toMaybe


{-| The last Friday of every second month, six times (a valid rule, so `Just`).
-}
sample : Maybe Recurrence.Rule
sample =
    Recurrence.rule (Recurrence.monthlyOnWeekday Recurrence.last Time.Fri)
        [ Recurrence.every 2, Recurrence.ends (Recurrence.after 6) ]
        |> Result.toMaybe


suite : Test
suite =
    describe "Form.recurrencePicker"
        [ describe "render"
            [ test "the label, the hint and the frequency are the field's" <|
                \_ ->
                    view (Form.init form)
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ Selector.text "Repeat" ]
                            , Query.has [ Selector.text "How often the order is delivered." ]
                            , Query.has [ Selector.text "Does not repeat" ]
                            , Query.has [ Selector.tag "fieldset", Selector.id (fieldId ++ "-fieldset") ]
                            ]
            , test "the focus of the form goes to the chosen frequency, a radio button" <|
                \_ ->
                    Form.init form
                        |> frequency weekly
                        |> view
                        |> Query.fromHtml
                        |> Query.find [ Selector.id (Form.domId f.repeat) ]
                        |> Query.has
                            [ Selector.tag "input"
                            , Selector.attribute (Attr.type_ "radio")
                            , Selector.attribute (Attr.name fieldId)
                            , Selector.checked True
                            , Selector.attribute (Attr.value (String.fromInt weekly))
                            ]
            , test "the focus of a field that does not repeat goes to its frequency too" <|
                \_ ->
                    view (Form.init form)
                        |> Query.fromHtml
                        |> Query.find [ Selector.id (Form.domId f.repeat) ]
                        |> Query.has [ Selector.tag "input", Selector.attribute (Attr.value "0") ]
            , test "the built-in text follows the language of the view" <|
                \_ ->
                    viewWith Locale.nb monday form (Form.init form)
                        |> Query.fromHtml
                        |> Query.has [ Selector.text "Gjentas ikke" ]
            , test "the five frequencies are drawn as radio buttons" <|
                \_ ->
                    view (Form.init form)
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.tag "input", Selector.attribute (Attr.type_ "radio"), Selector.attribute (Attr.name fieldId) ]
                        |> Query.count (Expect.equal 5)
            ]
        , describe "change"
            [ test "a chosen frequency is the field's value, and the form is dirty" <|
                \_ ->
                    Form.init form
                        |> frequency weekly
                        |> (\state -> ( Form.get f.repeat state, Form.isDirty state ))
                        |> Expect.equal ( weeklyOn Time.Mon, True )
            , test "the rule follows the start date of the view it was changed in" <|
                \_ ->
                    Form.init form
                        |> frequencyWith tuesday weekly
                        |> Form.get f.repeat
                        |> Expect.equal (weeklyOn Time.Tue)
            , test "a rule in the field is not changed, nor drawn changed, by a new start date" <|
                \_ ->
                    let
                        chosen =
                            Form.init form |> frequency weekly
                    in
                    Expect.all
                        [ \s -> Form.get f.repeat s |> Expect.equal (weeklyOn Time.Mon)
                        , \s -> viewWith Locale.en tuesday form s |> isTicked 1 True
                        , \s -> viewWith Locale.en tuesday form s |> isTicked 2 False
                        ]
                        chosen
            , test "after a new start date, the next change builds the rule on it" <|
                \_ ->
                    Form.init form
                        |> frequency weekly
                        |> typeIntervalWith tuesday "2"
                        |> Form.get f.repeat
                        |> Expect.equal (Recurrence.rule (Recurrence.weekly Time.Tue []) [ Recurrence.every 2 ] |> Result.toMaybe)
            , test "tabbing through the field after a new start date changes nothing" <|
                \_ ->
                    Form.init form
                        |> frequency weekly
                        |> Form.markClean
                        |> tabThroughInterval tuesday
                        |> (\s -> ( Form.get f.repeat s, Form.isDirty s ))
                        |> Expect.equal ( weeklyOn Time.Mon, False )
            , test "tabbing through the field keeps a problem from the server" <|
                \_ ->
                    Form.init form
                        |> frequency weekly
                        |> Form.markClean
                        |> Form.rejected [ Form.problem f.repeat "The depot is closed on Mondays" ] form
                        |> Tuple.first
                        |> tabThroughInterval tuesday
                        |> viewWith Locale.en tuesday form
                        |> Query.fromHtml
                        |> Query.has [ Selector.text "The depot is closed on Mondays" ]
            , test "the values carry the rule" <|
                \_ ->
                    Form.init form
                        |> frequency weekly
                        |> Form.toValues Locale.en form
                        |> Result.map .repeat
                        |> Expect.equal (Ok (weeklyOn Time.Mon))
            , test "it cannot be changed while the form saves" <|
                \_ ->
                    let
                        idle =
                            Form.init form

                        saving =
                            (Form.submit Locale.en form idle).state

                        -- the message of the editable field, sent to the saving form
                        chooseWeekly =
                            view idle
                                |> Query.fromHtml
                                |> Query.find [ Selector.tag "input", Selector.attribute (Attr.name fieldId), Selector.attribute (Attr.value (String.fromInt weekly)) ]
                                |> Event.simulate (Event.custom "change" (Encode.object []))
                                |> Event.toResult
                    in
                    case chooseWeekly of
                        Ok msg ->
                            Expect.all
                                [ \_ -> Form.update form msg idle |> Tuple.first |> Form.get f.repeat |> Expect.equal (weeklyOn Time.Mon)
                                , \_ -> Form.update form msg saving |> Tuple.first |> Form.get f.repeat |> Expect.equal Nothing
                                ]
                                ()

                        Err problem ->
                            Expect.fail problem
            ]
        , describe "an end before the start"
            [ test "a loaded rule that ends before the view's start is the value, and the field shows no problem the form does not have" <|
                \_ ->
                    let
                        loaded =
                            Form.init form |> Form.set f.repeat (mondaysUntil (Date.addDays -14 monday))
                    in
                    Expect.all
                        [ \s -> Form.get f.repeat s |> Expect.equal (mondaysUntil (Date.addDays -14 monday))
                        , \s -> Form.toValues Locale.en form s |> Result.map .repeat |> Expect.equal (Ok (mondaysUntil (Date.addDays -14 monday)))
                        , \s -> (Form.reveal form s |> Tuple.first |> view) |> Query.fromHtml |> Query.hasNot [ Selector.text endBeforeStartText ]
                        , \s -> (Form.reveal form s |> Tuple.first |> view) |> Query.fromHtml |> Query.hasNot [ Selector.class "klar-recurrence--invalid" ]
                        ]
                        loaded
            , test "set then get does not depend on what the field was built on before" <|
                \_ ->
                    Form.init form
                        |> frequencyWith (Date.addDays 30 monday) weekly
                        |> Form.set f.repeat (mondaysUntil monday)
                        |> Form.get f.repeat
                        |> Expect.equal (mondaysUntil monday)
            , test "an end date picked before the start is not the form's problem, and not drawn as one" <|
                \_ ->
                    let
                        typed =
                            Form.init form
                                |> Form.set f.repeat (mondaysUntil (Date.addDays 70 monday))
                                |> sendWith tuesday [ Selector.id (fieldId ++ "-until") ] (Event.input (Date.toIso monday))
                    in
                    Expect.all
                        [ \s -> Form.get f.repeat s |> Expect.equal (mondaysUntil monday)
                        , \s -> view (Form.reveal form s |> Tuple.first) |> Query.fromHtml |> Query.hasNot [ Selector.text endBeforeStartText ]
                        ]
                        typed
            , test "an early end date keeps the day of a monthly rule, and the field shows the form's problem only" <|
                \_ ->
                    let
                        twentieth =
                            Date.fromParts 2027 3 20 |> Maybe.withDefault monday

                        tenth =
                            Date.addDays -10 twentieth

                        typed =
                            Form.init form
                                |> frequencyWith twentieth 3
                                |> sendWith twentieth
                                    [ Selector.tag "input"
                                    , Selector.attribute (Attr.name (fieldId ++ "-end"))
                                    , Selector.attribute (Attr.value "2")
                                    ]
                                    (Event.custom "change" (Encode.object []))
                                |> sendWith twentieth [ Selector.id (fieldId ++ "-until") ] (Event.input (Date.toIso tenth))
                                |> Form.reveal form
                                |> Tuple.first

                        expected =
                            Recurrence.rule (Recurrence.monthlyOnDay 20) [ Recurrence.ends (Recurrence.until tenth) ] |> Result.toMaybe
                    in
                    Expect.all
                        [ \s -> Form.get f.repeat s |> Expect.equal expected
                        , \s -> Form.toValues Locale.en form s |> Result.map .repeat |> Expect.equal (Ok expected)
                        , \s ->
                            viewWith Locale.en twentieth form s
                                |> Query.fromHtml
                                |> Expect.all
                                    [ Query.hasNot [ Selector.text endBeforeStartText ]
                                    , Query.hasNot [ Selector.class "klar-recurrence--invalid" ]
                                    ]
                        ]
                        typed
            , test "the application's check puts the problem on the field" <|
                \_ ->
                    let
                        state =
                            Form.init checkedForm
                                |> Form.set (Form.fields checkedForm).firstDelivery (Just monday)
                                |> Form.set (Form.fields checkedForm).repeat (mondaysUntil (Date.addDays -14 monday))
                                |> Form.reveal checkedForm
                                |> Tuple.first
                    in
                    Expect.all
                        [ \s ->
                            Form.toValues Locale.en checkedForm s
                                |> Result.mapError (List.map .message)
                                |> Expect.equal (Err [ "Ends before the first delivery" ])
                        , \s ->
                            Form.recurrencePicker (Form.bind Locale.en identity checkedForm s) (Form.fields checkedForm).repeat monday []
                                |> Query.fromHtml
                                |> Expect.all
                                    [ Query.has [ Selector.text "Ends before the first delivery" ]
                                    , Query.hasNot [ Selector.text endBeforeStartText ]
                                    ]
                        ]
                        state
            ]
        , describe "validate"
            [ test "a required field that does not repeat is a problem after a submit, in the view's language" <|
                \_ ->
                    let
                        tried =
                            (Form.submit Locale.en requiredForm (Form.init requiredForm)).state
                    in
                    Expect.all
                        [ \s -> viewWith Locale.en monday requiredForm s |> Query.fromHtml |> Query.has [ Selector.text "Required" ]
                        , \s -> viewWith Locale.nb monday requiredForm s |> Query.fromHtml |> Query.has [ Selector.text "Må fylles ut" ]
                        , \s -> Form.toValues Locale.en requiredForm s |> Result.map (always ()) |> Expect.notEqual (Ok ())
                        ]
                        tried
            , test "a required field with a rule gives the rule" <|
                \_ ->
                    Form.init requiredForm
                        |> Form.set f.repeat sample
                        |> Form.toValues Locale.en requiredForm
                        |> Result.map (.repeat >> Just)
                        |> Expect.equal (Ok sample)
            , test "half a rule is no value, and its problem is the picker's own words" <|
                \_ ->
                    let
                        half =
                            Form.init form |> frequency daily |> typeInterval ""
                    in
                    Expect.all
                        [ \s -> Form.get f.repeat s |> Expect.equal Nothing
                        , \s ->
                            Form.toValues Locale.en form s
                                |> Result.mapError (List.map .message)
                                |> Expect.equal (Err [ "Enter how often it repeats: a whole number, 1 or more." ])
                        , \s ->
                            Form.toValues Locale.nb form s
                                |> Result.mapError (List.map .message)
                                |> Expect.equal (Err [ "Skriv inn hvor ofte det gjentas: et helt tall, 1 eller mer." ])
                        ]
                        half
            , test "the typed text stays when the rule is half filled in" <|
                \_ ->
                    Form.init form
                        |> frequency daily
                        |> typeInterval ""
                        |> typeInterval "3"
                        |> Form.get f.repeat
                        |> Expect.equal (Recurrence.rule Recurrence.daily [ Recurrence.every 3 ] |> Result.toMaybe)
            , test "a problem from the server shows on the field" <|
                \_ ->
                    Form.init form
                        |> Form.set f.repeat sample
                        |> Form.rejected [ Form.problem f.repeat "The depot is closed on Fridays" ] form
                        |> Tuple.first
                        |> view
                        |> Query.fromHtml
                        |> Query.has [ Selector.text "The depot is closed on Fridays" ]
            , test "the summary lists the problem with the field's label" <|
                \_ ->
                    let
                        tried =
                            (Form.submit Locale.en requiredForm (Form.init requiredForm)).state
                    in
                    Form.summary (Form.bind Locale.en identity requiredForm tried)
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ Selector.text "Repeat" ]
                            , Query.has [ Selector.text "Required" ]
                            ]
            , test "half a rule typed in a loaded rule shows no problem of the form until it is revealed" <|
                \_ ->
                    let
                        half =
                            Form.init form |> Form.set f.repeat sample |> Form.markClean |> typeInterval ""

                        message =
                            "Enter how often it repeats: a whole number, 1 or more."
                    in
                    Expect.all
                        [ \s -> view s |> Query.fromHtml |> Query.hasNot [ Selector.text message ]
                        , \s -> Form.summary (Form.bind Locale.en identity form s) |> Query.fromHtml |> Query.hasNot [ Selector.text message ]
                        , \s -> view (Form.reveal form s |> Tuple.first) |> Query.fromHtml |> Query.has [ Selector.text message ]
                        ]
                        half
            , test "after a frequency is chosen, half a rule shows its problem at once" <|
                \_ ->
                    Form.init form
                        |> frequency daily
                        |> typeInterval ""
                        |> view
                        |> Query.fromHtml
                        |> Query.has [ Selector.text "Enter how often it repeats: a whole number, 1 or more." ]
            ]
        , describe "reset"
            [ test "revert gives the field back as it was, and the form is clean" <|
                \_ ->
                    Form.init form
                        |> frequency weekly
                        |> Form.revert form
                        |> (\state -> ( Form.get f.repeat state, Form.isDirty state ))
                        |> Expect.equal ( Nothing, False )
            , test "revert draws the field as it was" <|
                \_ ->
                    Form.init form
                        |> frequency weekly
                        |> Form.revert form
                        |> view
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.id (fieldId ++ "-weekdays") ]
                        |> Query.count (Expect.equal 0)
            , test "markClean keeps the rule and makes it the clean value" <|
                \_ ->
                    Form.init form
                        |> frequency weekly
                        |> Form.markClean
                        |> (\state -> ( Form.get f.repeat state, Form.isDirty state ))
                        |> Expect.equal ( weeklyOn Time.Mon, False )
            , test "set Nothing makes the field not repeat" <|
                \_ ->
                    Form.init form
                        |> Form.set f.repeat sample
                        |> Form.set f.repeat Nothing
                        |> Form.get f.repeat
                        |> Expect.equal Nothing
            ]
        , describe "round trip"
            [ test "a loaded rule is the field's value" <|
                \_ ->
                    Form.init form
                        |> Form.set f.repeat sample
                        |> Form.get f.repeat
                        |> Expect.equal sample
            , test "a loaded rule is drawn, and its sentence says it" <|
                \_ ->
                    Form.init form
                        |> Form.set f.repeat sample
                        |> view
                        |> Query.fromHtml
                        |> Query.find [ Selector.id (fieldId ++ "-summary") ]
                        |> Query.has [ Selector.text (Maybe.map (Recurrence.describe Locale.en) sample |> Maybe.withDefault "?") ]
            , test "a loaded rule survives a change elsewhere in the field" <|
                \_ ->
                    Form.init form
                        |> Form.set f.repeat sample
                        |> typeInterval "2"
                        |> Form.get f.repeat
                        |> Expect.equal sample
            , test "a record survives the form" <|
                \_ ->
                    Check.roundTrip form
                        (\values state ->
                            state
                                |> Form.set f.reference (Maybe.withDefault "" values.reference)
                                |> Form.set f.repeat values.repeat
                        )
                        { reference = Just "PO-17", repeat = sample }
                        |> Expect.equal (Ok { reference = Just "PO-17", repeat = sample })
            , test "an RRULE from the server goes in and comes out the same" <|
                \_ ->
                    Recurrence.fromRRule { start = monday } "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH;COUNT=10"
                        |> Result.toMaybe
                        |> (\loaded -> Form.init form |> Form.set f.repeat loaded |> Form.get f.repeat)
                        |> Maybe.map Recurrence.toRRule
                        |> Expect.equal
                            (Recurrence.fromRRule { start = monday } "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH;COUNT=10"
                                |> Result.toMaybe
                                |> Maybe.map Recurrence.toRRule
                            )
            ]
        ]
