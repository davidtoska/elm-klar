module Ui.TypedField exposing (Control, Msg, date, dateTime, init, money, quantity, update, view)

{-| The typed control of one server-described action field: `MoneyInput` for money,
`DatePicker` for a date, `DateTimePicker` for an instant, `NumberInput` for an integer, a
quantity or a percentage. The control keeps what the person typed; the wire value the
command sends stays the string the server has always read: integer minor units for money,
`YYYY-MM-DD` for a date, RFC 3339 in UTC for an instant, whole numbers for quantities and
basis points for a percentage. The encoders are tested in `tests/TypedFieldTest.elm`.
-}

import Api.Records exposing (Field)
import Html exposing (Html)
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.Locale as Locale
import Klar.Money as Money exposing (Money)
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.Settings as Settings exposing (Settings)
import Time


type Control
    = MoneyField MoneyInput.State
    | DateField DatePicker.State
    | DateTimeField DateTimePicker.State
    | NumberField NumberKind NumberInput.State


{-| A quantity is whole units of the record's product: one fixed unit is a `NumberInput` with
no decimals, a minimum of 0 and the unit as `suffixText` (the documented recipe since run 39;
`QuantityInput` is for a choice of units).
-}
type NumberKind
    = Whole
    | Units
    | Percent


type Msg
    = MoneyMsg MoneyInput.Msg
    | DateMsg DatePicker.Msg
    | DateTimeMsg DateTimePicker.Msg
    | NumberMsg NumberInput.Msg



-- WIRE ENCODING


{-| Money as integer minor units; no amount is the empty string.
-}
money : Maybe Money -> String
money amount =
    amount |> Maybe.map (Money.toMinor >> String.fromInt) |> Maybe.withDefault ""


{-| A calendar date as `YYYY-MM-DD`.
-}
date : Maybe Date.Date -> String
date day =
    day |> Maybe.map Date.toIso |> Maybe.withDefault ""


{-| A whole quantity; a fraction is rounded to the nearest whole unit.
-}
quantity : Maybe Float -> String
quantity amount =
    amount |> Maybe.map (round >> String.fromInt) |> Maybe.withDefault ""


{-| A local date and time in the organisation's zone as an RFC 3339 instant in UTC.
-}
dateTime : Time.Zone -> Maybe DateTimePicker.DateTime -> String
dateTime zone moment =
    moment |> Maybe.map (DateTimePicker.toPosix zone >> Date.posixToIso) |> Maybe.withDefault ""


percent : Maybe Float -> String
percent amount =
    amount |> Maybe.map (\p -> String.fromInt (round (p * 100))) |> Maybe.withDefault ""



-- STATE


currencyOf : Field -> Money.Currency
currencyOf field =
    Money.currency field.currency |> Maybe.withDefault Money.nok


{-| The control for a typed field, holding the wire value it starts from; `Nothing` for the
types drawn as text, text area or select.
-}
init : Time.Zone -> Field -> String -> Maybe Control
init zone field wire =
    let
        id =
            "field-" ++ field.key

        number kind fromWire =
            Just (NumberField kind (NumberInput.init id |> NumberInput.setValue (String.toInt wire |> Maybe.map fromWire)))
    in
    case field.type_ of
        "money" ->
            let
                currency =
                    currencyOf field
            in
            Just (MoneyField (MoneyInput.init id currency |> MoneyInput.setValue (String.toInt wire |> Maybe.andThen (Money.fromMinor currency))))

        "date" ->
            Just (DateField (DatePicker.init id |> DatePicker.setValue (Date.fromIso wire)))

        "dateTime" ->
            Just (DateTimeField (DateTimePicker.init id |> DateTimePicker.setValue (Date.posixFromIso wire |> Maybe.map (DateTimePicker.fromPosix zone))))

        "integer" ->
            number Whole toFloat

        "quantity" ->
            number Units toFloat

        "percentBp" ->
            number Percent (\bp -> toFloat bp / 100)

        _ ->
            Nothing


{-| The next control state, its command, and the wire value to send.
-}
update : Time.Zone -> Msg -> Control -> ( Control, Cmd Msg, String )
update zone msg control =
    case ( msg, control ) of
        ( MoneyMsg inner, MoneyField state ) ->
            let
                ( next, cmd ) =
                    MoneyInput.update inner state
            in
            ( MoneyField next, Cmd.map MoneyMsg cmd, money (MoneyInput.value next) )

        ( DateMsg inner, DateField state ) ->
            let
                ( next, cmd ) =
                    DatePicker.update inner state
            in
            ( DateField next, Cmd.map DateMsg cmd, date (DatePicker.value next) )

        ( DateTimeMsg inner, DateTimeField state ) ->
            let
                ( next, cmd ) =
                    DateTimePicker.update inner state
            in
            ( DateTimeField next, Cmd.map DateTimeMsg cmd, dateTime zone (DateTimePicker.value next) )

        ( NumberMsg inner, NumberField kind state ) ->
            let
                ( next, cmd ) =
                    NumberInput.update inner state

                -- Text that is not a number is sent as typed (NumberInput.text), so the server says
                -- "Enter a whole number" instead of "required".
                wire =
                    case ( NumberInput.value next, NumberInput.text next ) of
                        ( Nothing, typed ) ->
                            String.trim typed

                        ( value, _ ) ->
                            if kind == Percent then
                                percent value

                            else
                                quantity value
            in
            ( NumberField kind next, Cmd.map NumberMsg cmd, wire )

        _ ->
            ( control, Cmd.none, "" )



-- VIEW


{-| The control with the field's label and hint and the server's problem for its key.
-}
view : Settings -> Field -> Maybe String -> (Msg -> msg) -> Control -> Html msg
view settings field problem toMsg control =
    case control of
        MoneyField state ->
            MoneyInput.view (MoneyMsg >> toMsg) (List.filterMap identity [ Just (MoneyInput.label field.label), Just (MoneyInput.hint field.hint), Just (MoneyInput.errorMaybe problem), Just (MoneyInput.settings settings), requiredIf field MoneyInput.required ]) state

        DateField state ->
            DatePicker.view (DateMsg >> toMsg) (List.filterMap identity [ Just (DatePicker.label field.label), Just (DatePicker.hint field.hint), Just (DatePicker.errorMaybe problem), Just (DatePicker.settings settings), requiredIf field DatePicker.required ]) state

        DateTimeField state ->
            DateTimePicker.view (DateTimeMsg >> toMsg) (List.filterMap identity [ Just (DateTimePicker.label field.label), Just (DateTimePicker.hint field.hint), Just (DateTimePicker.errorMaybe problem), Just (DateTimePicker.settings settings), requiredIf field DateTimePicker.required ]) state

        NumberField kind state ->
            let
                extra =
                    case kind of
                        Whole ->
                            [ NumberInput.decimals 0 ]

                        Units ->
                            [ NumberInput.decimals 0, NumberInput.min 0, NumberInput.suffixText (pick settings "units" "stk") ]

                        Percent ->
                            [ NumberInput.decimals 2, NumberInput.min 0, NumberInput.max 100, NumberInput.suffixText "%" ]
            in
            NumberInput.view (NumberMsg >> toMsg) (List.filterMap identity [ Just (NumberInput.label field.label), Just (NumberInput.hint field.hint), Just (NumberInput.errorMaybe problem), Just (NumberInput.settings settings), requiredIf field NumberInput.required ] ++ extra) state


pick : Settings -> String -> String -> String
pick settings en nb =
    if Settings.locale settings == Locale.nb then
        nb

    else
        en


requiredIf : Field -> a -> Maybe a
requiredIf field attribute =
    if field.required then
        Just attribute

    else
        Nothing
