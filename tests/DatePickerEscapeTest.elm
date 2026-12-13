module DatePickerEscapeTest exposing (suite)

{-| `Escape` in the text field of a date, period or time picker undoes the
typing, as in the best date pickers: the field goes back to what it showed
before the user started typing, and `value` to what it was then. With nothing
to undo the key is left alone, so an enclosing modal can take it.

A test draws the view, sends the event to the element that handles it, and
gives the message to `update`.

-}

import Expect
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DateRangePicker as DateRangePicker
import Klar.Settings as Settings exposing (Settings)
import Klar.TimePicker as TimePicker
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)
import Time


suite : Test
suite =
    describe "Escape in the field undoes the typing"
        [ datePicker
        , rangePicker
        , timePicker
        ]


date : Int -> Int -> Int -> Date
date year month day =
    Date.fromParts year month day |> Maybe.withDefault (Date.fromEpochDay 0)


today : Date
today =
    date 2026 10 20


settings : Settings
settings =
    Settings.default
        |> Settings.withZone Time.utc
        |> Settings.withNow (Date.toPosix Time.utc today)


escape : ( String, Encode.Value )
escape =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string "Escape" )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


blur : String -> ( String, Encode.Value )
blur text =
    Event.custom "blur"
        (Encode.object
            [ ( "target", Encode.object [ ( "value", Encode.string text ) ] )
            , ( "relatedTarget", Encode.null )
            ]
        )



-- DATE PICKER


dateAttributes : List (DatePicker.Attribute DatePicker.Msg)
dateAttributes =
    [ DatePicker.settings settings, DatePicker.label "Due date" ]


{-| The state after the event on the element that `selector` finds, or the
state unchanged when nothing there handles it.
-}
dateSend : List Selector -> ( String, Encode.Value ) -> DatePicker.State -> Result String DatePicker.State
dateSend selector event state =
    DatePicker.view identity dateAttributes state
        |> Query.fromHtml
        |> Query.find selector
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (DatePicker.update msg state))


dateInput : List Selector
dateInput =
    [ Selector.id "due" ]


dateBox : List Selector
dateBox =
    [ Selector.class "klar-datepicker__box" ]


chosen : DatePicker.State
chosen =
    DatePicker.init "due" |> DatePicker.setValue (Just today)


datePicker : Test
datePicker =
    describe "DatePicker"
        [ test "half-typed text is dropped and the date is shown again" <|
            \_ ->
                dateSend dateInput (Event.input "2026-11") chosen
                    |> Result.andThen (dateSend dateBox escape)
                    |> Result.map (\s -> ( DatePicker.value s, DatePicker.text s ))
                    |> Expect.equal (Ok ( Just today, "" ))
        , test "a complete typed date, already taken by value, goes back to the date before" <|
            \_ ->
                dateSend dateInput (Event.input "2026-11-03") chosen
                    |> Result.andThen
                        (\typed ->
                            if DatePicker.value typed /= Just (date 2026 11 3) then
                                Err "the typed date was not taken"

                            else
                                dateSend dateBox escape typed
                        )
                    |> Result.map DatePicker.value
                    |> Expect.equal (Ok (Just today))
        , test "text that could not be read is undone, with its message" <|
            \_ ->
                dateSend dateInput (Event.input "garbage") chosen
                    |> Result.andThen (dateSend dateInput (blur "garbage"))
                    |> Result.andThen
                        (\left ->
                            if DatePicker.isValid left then
                                Err "garbage was valid"

                            else
                                dateSend dateBox escape left
                        )
                    |> Result.map (\s -> ( DatePicker.value s, DatePicker.isValid s, DatePicker.text s ))
                    |> Expect.equal (Ok ( Just today, True, "" ))
        , test "with nothing typed, Escape is left to an enclosing modal" <|
            \_ ->
                dateSend dateBox escape chosen
                    |> Expect.err
        , test "once the text is taken on leaving the field, there is nothing to undo" <|
            \_ ->
                dateSend dateInput (Event.input "2026-11-03") chosen
                    |> Result.andThen (dateSend dateInput (blur "2026-11-03"))
                    |> Result.andThen (dateSend dateBox escape)
                    |> Expect.err
        , test "an empty field typed into goes back to empty" <|
            \_ ->
                dateSend dateInput (Event.input "2026-11-03") (DatePicker.init "due")
                    |> Result.andThen (dateSend dateBox escape)
                    |> Result.map (\s -> ( DatePicker.value s, DatePicker.text s ))
                    |> Expect.equal (Ok ( Nothing, "" ))
        , test "the field turned read-only after typing has no undo" <|
            \_ ->
                case dateSend dateInput (Event.input "2026-11") chosen of
                    Ok typed ->
                        DatePicker.view identity (DatePicker.readOnly True :: dateAttributes) typed
                            |> Query.fromHtml
                            |> Query.find dateBox
                            |> Event.simulate escape
                            |> Event.toResult
                            |> Expect.err

                    Err reason ->
                        Expect.fail reason
        , test "setText is the application's text, not typing to undo" <|
            \_ ->
                dateSend dateBox escape (DatePicker.setText "2026-11" chosen)
                    |> Expect.err
        ]



-- DATE RANGE PICKER


rangeAttributes : List (DateRangePicker.Attribute DateRangePicker.Msg)
rangeAttributes =
    [ DateRangePicker.settings settings, DateRangePicker.label "Report period" ]


rangeSend : List Selector -> ( String, Encode.Value ) -> DateRangePicker.State -> Result String DateRangePicker.State
rangeSend selector event state =
    DateRangePicker.view identity rangeAttributes state
        |> Query.fromHtml
        |> Query.find selector
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (DateRangePicker.update msg state))


rangeBox : List Selector
rangeBox =
    [ Selector.class "klar-daterange__box" ]


period : DateRangePicker.State
period =
    DateRangePicker.init "period" |> DateRangePicker.setValue (Just ( date 2026 10 1, date 2026 10 31 ))


rangePicker : Test
rangePicker =
    describe "DateRangePicker"
        [ test "typing in both fields is undone, and the period is the one before" <|
            \_ ->
                rangeSend [ Selector.id "period-from" ] (Event.input "2026-10-25") period
                    |> Result.andThen (rangeSend [ Selector.id "period-to" ] (Event.input "2026-10-20"))
                    |> Result.andThen
                        (\typed ->
                            if DateRangePicker.isValid typed then
                                Err "the from date after the to date was valid"

                            else
                                rangeSend rangeBox escape typed
                        )
                    |> Result.map (\s -> ( DateRangePicker.value s, DateRangePicker.isValid s ))
                    |> Expect.equal (Ok ( Just ( date 2026 10 1, date 2026 10 31 ), True ))
        , test "with nothing typed, Escape is left alone" <|
            \_ ->
                rangeSend rangeBox escape period
                    |> Expect.err
        ]



-- TIME PICKER


timeSend : List Selector -> ( String, Encode.Value ) -> TimePicker.State -> Result String TimePicker.State
timeSend selector event state =
    TimePicker.view identity [ TimePicker.label "Cut-off" ] state
        |> Query.fromHtml
        |> Query.find selector
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (TimePicker.update msg state))


timeBox : List Selector
timeBox =
    [ Selector.class "klar-timepicker__box" ]


cutoff : TimePicker.State
cutoff =
    TimePicker.init "cutoff" |> TimePicker.setValue (Just { hour = 16, minute = 0 })


timePicker : Test
timePicker =
    describe "TimePicker"
        [ test "a typed time is undone, and the time is the one before" <|
            \_ ->
                timeSend [ Selector.id "cutoff" ] (Event.input "09:30") cutoff
                    |> Result.andThen
                        (\typed ->
                            if TimePicker.value typed /= Just { hour = 9, minute = 30 } then
                                Err "the typed time was not taken"

                            else
                                timeSend timeBox escape typed
                        )
                    |> Result.map (\s -> ( TimePicker.value s, TimePicker.text s ))
                    |> Expect.equal (Ok ( Just { hour = 16, minute = 0 }, "" ))
        , test "with nothing typed, Escape is left alone" <|
            \_ ->
                timeSend timeBox escape cutoff
                    |> Expect.err
        , test "while the list is open, Escape closes it first and the typing stays" <|
            \_ ->
                TimePicker.open [] cutoff
                    |> Tuple.first
                    |> timeSend [ Selector.id "cutoff" ] (Event.input "09:3")
                    |> Result.andThen (timeSend [ Selector.id "cutoff" ] escape)
                    |> Result.map (\s -> ( TimePicker.isOpen s, TimePicker.text s ))
                    |> Expect.equal (Ok ( False, "09:3" ))
        ]
