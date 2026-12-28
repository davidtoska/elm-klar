module TypedTextLeftTest exposing (suite)

{-| Text that a field reads when the user leaves it, when the field goes away under the user:
`TagInput.setLimits`, and a `Form` whose step changes from code.
-}

import Expect
import Html exposing (Html)
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale
import Klar.TagInput as TagInput
import Klar.TimePicker as TimePicker
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


type alias Fields =
    { due : Form.Field (Maybe Date), at : Form.Field (Maybe TimePicker.Time), tags : Form.Field (List String), note : Form.Field String }


type alias Values =
    { due : Maybe Date, at : Maybe TimePicker.Time, tags : List String, note : Maybe String }


form : Form.Form Int Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.step 1 (\_ -> "One")
        |> Spec.with (Spec.date "Due")
        |> Spec.with (Spec.time "At")
        |> Spec.with (Spec.tags "Tags")
        |> Spec.step 2 (\_ -> "Two")
        |> Spec.with (Spec.text "Note")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| Types in the field that this draws.
-}
type_ : (Form.View Form.Msg -> Html Form.Msg) -> String -> Form.State Int -> Form.State Int
type_ draw text state =
    Html.div [] [ draw (Form.bind Locale.nb identity form state) ]
        |> Query.fromHtml
        |> Query.find [ Selector.tag "input" ]
        |> Event.simulate (Event.input text)
        |> Event.toResult
        |> Result.map (\msg -> Form.update form msg state |> Tuple.first)
        |> Result.withDefault state


due : List (DatePicker.Attribute Form.Msg) -> Form.View Form.Msg -> Html Form.Msg
due attributes bound =
    Form.datePicker bound fields.due attributes


on : Int -> Int -> Int -> Date
on year month day =
    Date.fromParts year month day |> Maybe.withDefault (Date.fromPosix Time.utc (Time.millisToPosix 0))


next : Form.State Int -> Form.State Int
next =
    Form.goTo form 2 >> Tuple.first


suite : Test
suite =
    describe "Typed text of a field that goes away"
        [ describe "a step that code changes"
            [ test "a date is in the values" <|
                \_ ->
                    Form.init form
                        |> type_ (due []) "1.2.26"
                        |> next
                        |> Form.get fields.due
                        |> Expect.equal (Just (on 2026 2 1))
            , test "not before the step changes" <|
                \_ ->
                    Form.init form
                        |> type_ (due []) "1.2.26"
                        |> Form.get fields.due
                        |> Expect.equal Nothing
            , test "a date that is erased is gone" <|
                \_ ->
                    Form.init form
                        |> Form.set fields.due (Just (on 2026 1 5))
                        |> type_ (due []) ""
                        |> next
                        |> Form.get fields.due
                        |> Expect.equal Nothing
            , test "a time and a tag are in the values" <|
                \_ ->
                    let
                        after =
                            Form.init form
                                |> type_ (\bound -> Form.timePicker bound fields.at []) "930"
                                |> next
                                |> Form.goTo form 1
                                |> Tuple.first
                                |> type_ (\bound -> Form.tagInput bound fields.tags []) "new"
                                |> next
                    in
                    Expect.equal ( Just { hour = 9, minute = 30 }, [ "new" ] )
                        ( Form.get fields.at after, Form.get fields.tags after )
            , test "text that is no date holds the form on the step" <|
                \_ ->
                    Form.init form
                        |> type_ (due []) "abc"
                        |> next
                        |> Form.currentStep form
                        |> Expect.equal (Just 1)
            , test "the limits that only the view has count" <|
                \_ ->
                    Form.init form
                        |> type_ (due [ DatePicker.min (on 2026 3 1) ]) "1.2.26"
                        |> next
                        |> Form.currentStep form
                        |> Expect.equal (Just 1)
            , test "a value that the application puts in after the typing stays" <|
                \_ ->
                    Form.init form
                        |> type_ (due []) "1.2.26"
                        |> Form.set fields.due (Just (on 2027 1 1))
                        |> next
                        |> Form.get fields.due
                        |> Expect.equal (Just (on 2027 1 1))
            , test "the Next button that a key presses reads it too" <|
                \_ ->
                    Form.init form
                        |> type_ (due []) "1.2.26"
                        |> Form.advance form
                        |> .state
                        |> Form.get fields.due
                        |> Expect.equal (Just (on 2026 2 1))
            ]
        , describe "TagInput.setLimits"
            [ test "the text becomes tags" <|
                \_ -> typed "red, blue" |> TagInput.setLimits [] |> TagInput.values |> Expect.equal [ "old", "red", "blue" ]
            , test "refused text stays" <|
                \_ ->
                    let
                        after =
                            typed "OLD" |> TagInput.setLimits []
                    in
                    Expect.equal ( [ "old" ], "OLD" ) ( TagInput.values after, TagInput.draft after )
            , test "keepDraftOnBlur keeps it as text" <|
                \_ ->
                    let
                        after =
                            typed "red" |> TagInput.setLimits [ TagInput.keepDraftOnBlur ]
                    in
                    Expect.equal ( [ "old" ], "red" ) ( TagInput.values after, TagInput.draft after )
            ]
        ]


typed : String -> TagInput.State
typed text =
    let
        state =
            TagInput.init "tags" |> TagInput.setValues [ "old" ]
    in
    -- no comma of its own here: the whole text waits for the user to leave
    TagInput.view identity [ TagInput.delimiters [] ] state
        |> Query.fromHtml
        |> Query.find [ Selector.tag "input" ]
        |> Event.simulate (Event.input text)
        |> Event.toResult
        |> Result.map (\msg -> TagInput.update msg state |> Tuple.first)
        |> Result.withDefault state
