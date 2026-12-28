module TimePickerProblemTest exposing (suite)

{-| `TimePicker.problem` and `DateTimePicker.problem`: the built-in message of a
field that could not be read, for an error summary of the application's own.
-}

import Expect
import Klar.DatePicker as DatePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.TimePicker as TimePicker
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "problem of the time pickers"
        [ timePicker
        , dateTimePicker
        ]


timePicker : Test
timePicker =
    let
        limits : List (TimePicker.Attribute msg)
        limits =
            [ TimePicker.min { hour = 8, minute = 0 }
            , TimePicker.max { hour = 16, minute = 0 }
            ]

        read : String -> TimePicker.State
        read typed =
            TimePicker.init "cutoff"
                |> TimePicker.setText typed
                |> TimePicker.setLimits limits
    in
    describe "TimePicker.problem"
        [ test "Nothing for an empty field" <|
            \_ ->
                TimePicker.init "cutoff"
                    |> TimePicker.problem limits
                    |> Expect.equal Nothing
        , test "Nothing for a valid time" <|
            \_ ->
                read "14:30"
                    |> TimePicker.problem limits
                    |> Expect.equal Nothing
        , test "Nothing while the text has not been tried yet" <|
            \_ ->
                TimePicker.init "cutoff"
                    |> TimePicker.setText "garbage"
                    |> TimePicker.problem limits
                    |> Expect.equal Nothing
        , test "the message for unreadable text" <|
            \_ ->
                read "garbage"
                    |> TimePicker.problem limits
                    |> Expect.equal (Just "Invalid time")
        , test "the message for a time before min names the bound" <|
            \_ ->
                read "07:00"
                    |> TimePicker.problem limits
                    |> Expect.equal (Just "The time cannot be before 08:00")
        , test "agrees with isValid" <|
            \_ ->
                List.map (\typed -> ( TimePicker.isValid (read typed), TimePicker.problem limits (read typed) == Nothing ))
                    [ "14:30", "garbage", "07:00", "17:00" ]
                    |> List.all (\( valid, none ) -> valid == none)
                    |> Expect.equal True
        , test "in the language of settings" <|
            \_ ->
                read "garbage"
                    |> TimePicker.problem (TimePicker.settings (Settings.withLocale Locale.nb Settings.default) :: limits)
                    |> Expect.equal (Just "Ugyldig klokkeslett")
        , test "your own error is not part of it" <|
            \_ ->
                read "14:30"
                    |> TimePicker.problem (TimePicker.error "Choose a cut-off" :: limits)
                    |> Expect.equal Nothing
        ]


dateTimePicker : Test
dateTimePicker =
    let
        limits : List (DateTimePicker.Attribute msg)
        limits =
            [ DateTimePicker.minTime { hour = 8, minute = 0 }
            , DateTimePicker.maxTime { hour = 16, minute = 0 }
            ]

        read : { date : String, time : String } -> DateTimePicker.State
        read texts =
            DateTimePicker.init "pickup"
                |> DateTimePicker.setText texts
                |> DateTimePicker.setLimits limits

        dateMessage : Maybe String
        dateMessage =
            DatePicker.init "x"
                |> DatePicker.setText "garbage"
                |> DatePicker.setLimits []
                |> DatePicker.problem []
    in
    describe "DateTimePicker.problem"
        [ test "Nothing when both parts are empty" <|
            \_ ->
                DateTimePicker.init "pickup"
                    |> DateTimePicker.problem limits
                    |> Expect.equal Nothing
        , test "Nothing when both parts are valid" <|
            \_ ->
                read { date = "20.10.2026", time = "14:30" }
                    |> DateTimePicker.problem limits
                    |> Expect.equal Nothing
        , test "the time's message when only the time is wrong" <|
            \_ ->
                read { date = "20.10.2026", time = "07:00" }
                    |> DateTimePicker.problem limits
                    |> Expect.equal (Just "The time cannot be before 08:00")
        , test "the date's message when only the date is wrong" <|
            \_ ->
                Expect.all
                    [ \found -> Expect.notEqual Nothing found
                    , \found -> Expect.equal dateMessage found
                    ]
                    (read { date = "garbage", time = "14:30" } |> DateTimePicker.problem limits)
        , test "the date's message first when both are wrong" <|
            \_ ->
                read { date = "garbage", time = "garbage" }
                    |> DateTimePicker.problem limits
                    |> Expect.equal dateMessage
        , test "in the language of settings" <|
            \_ ->
                read { date = "20.10.2026", time = "garbage" }
                    |> DateTimePicker.problem (DateTimePicker.settings (Settings.withLocale Locale.nb Settings.default) :: limits)
                    |> Expect.equal (Just "Ugyldig klokkeslett")
        , test "agrees with isValid" <|
            \_ ->
                List.map (\texts -> ( DateTimePicker.isValid (read texts), DateTimePicker.problem limits (read texts) == Nothing ))
                    [ { date = "20.10.2026", time = "14:30" }
                    , { date = "garbage", time = "14:30" }
                    , { date = "20.10.2026", time = "17:00" }
                    , { date = "", time = "" }
                    ]
                    |> List.all (\( valid, none ) -> valid == none)
                    |> Expect.equal True
        ]
