module Klar.Form.Slots exposing (..)

{-| What a field holds while it is edited: a new slot for a declaration, the
value of a slot (`rawOf`) and a value put back into one (`putRaw`), the limits a
control gets from the declaration, and what a slot or a value says on its own
(`controlProblem`, `limitProblem`, `isBlank`). It is not exposed: it only knows the
types of `Klar.Form.Types`, and `Klar.Form.Core` imports it.
-}

import Dict exposing (Dict)
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DateRangePicker as DateRangePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.FileDrop as FileDrop
import Klar.Form.Text exposing (latestProblem, rowPrefix, writtenAmount)
import Klar.Form.Types exposing (..)
import Klar.Format as Format
import Klar.Internal.Quantity as Quantity
import Klar.Locale as Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.MaskedInput as MaskedInput
import Klar.Money as Money exposing (Money)
import Klar.MoneyInput as MoneyInput
import Klar.MultiSelect as MultiSelect
import Klar.NumberInput as NumberInput
import Klar.Rule as Rule
import Klar.RuleBuilder as RuleBuilder
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TagInput as TagInput
import Klar.TimePicker as TimePicker



-- SLOTS


newSlot : Def -> Slot
newSlot def =
    case def.initial of
        RText value ->
            SText value

        RKey _ ->
            SSelect (Select.init def.key)

        RKeys _ ->
            SMulti (MultiSelect.init def.key)

        RNumber _ ->
            SNumber (NumberInput.init def.key |> NumberInput.setLimits (numberLimits def.limits))

        RUnreadable ->
            SNumber (NumberInput.init def.key)

        RBool value ->
            SToggle value

        RTags _ ->
            STags (TagInput.init def.key)

        RFiles _ _ ->
            SFiles (FileDrop.init def.key)

        RRule _ ->
            SRule (RuleBuilder.init def.key)

        RRows _ ->
            SRows { order = [], next = 1 }

        RDate _ ->
            SDate (DatePicker.init def.key)

        RPeriod _ ->
            SPeriod (DateRangePicker.init def.key)

        RTime _ ->
            STime (TimePicker.init def.key)

        RDateTime _ ->
            SDateTime (DateTimePicker.init def.key)

        RMoney _ ->
            SMoney
                (MoneyInput.init def.key (Maybe.withDefault Money.nok def.limits.currency)
                    |> MoneyInput.setLimits (moneyLimits def.limits)
                )

        RMasked _ ->
            SMasked (MaskedInput.init def.key (Maybe.withDefault MaskedInput.phone def.limits.mask))

        RQuantity _ _ ->
            SQuantity { state = Quantity.init def.key, locale = Nothing }


{-| The slots of a list of fields, with the empty rows a group starts with.
-}
seed : List Def -> Dict String Slot
seed defs =
    List.foldl (\def all -> Dict.union (seedOne def) all) Dict.empty defs


seedOne : Def -> Dict String Slot
seedOne def =
    case def.rows of
        Nothing ->
            Dict.singleton def.key (newSlot def)

        Just (RowsPlan plan) ->
            let
                ids =
                    List.range 1 plan.minimum
            in
            seed (List.concatMap (\id -> plan.defsAt (rowPrefix def.key id)) ids)
                |> Dict.insert def.key (SRows { order = ids, next = plan.minimum + 1 })


numberLimits : Limits -> List (NumberInput.Attribute msg)
numberLimits limits =
    List.filterMap identity
        [ Maybe.map NumberInput.min limits.min
        , Maybe.map NumberInput.max limits.max
        ]


dateLimits : Limits -> List (DatePicker.Attribute msg)
dateLimits limits =
    List.filterMap identity
        [ Maybe.map DatePicker.min limits.earliest
        , Maybe.map DatePicker.max limits.latest
        ]


{-| The limits of an amount as the field's own attributes, so that the field
says what the form says: a negative amount is allowed when the lowest amount is
below zero.
-}
moneyLimits : Limits -> List (MoneyInput.Attribute msg)
moneyLimits limits =
    List.filterMap identity
        [ Maybe.map MoneyInput.min limits.lowest
        , Maybe.map MoneyInput.max limits.highest
        , if Maybe.map Money.isNegative limits.lowest |> Maybe.withDefault False then
            Just MoneyInput.allowNegative

          else
            Nothing
        ]


{-| The value without what is only on the screen: a refused file is listed but
is not part of the value, so adding one does not make the form dirty.
-}
stable : Raw -> Raw
stable raw =
    case raw of
        RFiles value _ ->
            RFiles value False

        _ ->
            raw


rawOf : Slot -> Raw
rawOf slot =
    case slot of
        SText value ->
            RText value

        SMarkdown state ->
            RText (MarkdownEditor.value state)

        SSelect state ->
            RKey (Select.value state)

        SMulti state ->
            RKeys (MultiSelect.values state)

        SNumber state ->
            -- limits off: `isValid` then only asks whether the text is a number
            if NumberInput.isValid (NumberInput.setLimits [] state) then
                RNumber (NumberInput.value state)

            else
                RUnreadable

        STags state ->
            RTags (TagInput.values state)

        SFiles state ->
            RFiles (FileDrop.values state) (FileDrop.hasProblems state)

        SRule state ->
            RRule (RuleBuilder.rule state)

        SToggle value ->
            RBool value

        SRows group ->
            RRows group.order

        SDate state ->
            if not (DatePicker.isValid state) then
                RUnreadable

            else
                RDate (DatePicker.value state)

        STime state ->
            if not (TimePicker.isValid state) then
                RUnreadable

            else
                RTime (Maybe.map TimePicker.toMinutes (TimePicker.value state))

        SDateTime state ->
            if not (DateTimePicker.isValid state) then
                RUnreadable

            else
                RDateTime (Maybe.map (\moment -> ( moment.date, TimePicker.toMinutes moment.time )) (DateTimePicker.value state))

        SPeriod state ->
            if not (DateRangePicker.isValid state) then
                RUnreadable

            else
                RPeriod (DateRangePicker.value state)

        SMoney state ->
            -- every sign allowed and no limits: `isValid` then only asks whether the text is an amount
            if MoneyInput.isValid (MoneyInput.setLimits [ MoneyInput.allowNegative ] state) then
                RMoney (MoneyInput.value state)

            else
                RUnreadable

        SMasked state ->
            if MaskedInput.isValid state then
                RMasked (MaskedInput.value state)

            else
                RUnreadable

        SQuantity held ->
            -- read in the language it was typed in; text the form wrote is `String.fromFloat`'s
            case Quantity.amount (Maybe.withDefault Locale.en held.locale) held.state of
                Ok amount ->
                    RQuantity amount (Quantity.unitKey held.state)

                Err _ ->
                    RUnreadable


putRaw : Raw -> Slot -> Slot
putRaw raw slot =
    case ( raw, slot ) of
        ( RText value, SText _ ) ->
            SText value

        ( RText value, SMarkdown state ) ->
            SMarkdown (MarkdownEditor.setValue value state)

        ( RKey key, SSelect state ) ->
            SSelect (Select.setValue key state)

        ( RKeys keys, SMulti state ) ->
            SMulti (MultiSelect.setValues keys state)

        ( RNumber value, SNumber state ) ->
            SNumber (NumberInput.setValue value state)

        ( RTags value, STags state ) ->
            STags (TagInput.setValues value state)

        ( RFiles value _, SFiles state ) ->
            SFiles (FileDrop.setValues value state)

        ( RRule value, SRule state ) ->
            SRule (RuleBuilder.setRule value state)

        ( RBool value, SToggle _ ) ->
            SToggle value

        ( RDate value, SDate state ) ->
            SDate (DatePicker.setValue value state)

        ( RPeriod value, SPeriod state ) ->
            SPeriod (DateRangePicker.setValue value state)

        ( RTime value, STime state ) ->
            STime (TimePicker.setValue (Maybe.map TimePicker.fromMinutes value) state)

        ( RDateTime value, SDateTime state ) ->
            SDateTime (DateTimePicker.setValue (Maybe.map (\( day, minutes ) -> { date = day, time = TimePicker.fromMinutes minutes }) value) state)

        ( RMoney value, SMoney state ) ->
            SMoney (MoneyInput.setValue value state)

        ( RMasked value, SMasked state ) ->
            SMasked (MaskedInput.setValue value state)

        ( RQuantity amount key, SQuantity held ) ->
            SQuantity
                { state = held.state |> Quantity.setText (Maybe.map writtenAmount amount |> Maybe.withDefault "") |> Quantity.setUnitKey key
                , locale = Nothing
                }

        _ ->
            slot


{-| The state a quantity is shown and edited with in a language: text the form
wrote from a number gets the language's decimal separator; typed text is kept
exactly as it was typed.
-}
shownQuantity : Locale -> QuantitySlot -> Quantity.State
shownQuantity locale slot =
    case slot.locale of
        Nothing ->
            Quantity.setText (String.replace "." (Locale.decimalSeparator locale) (Quantity.rawText slot.state)) slot.state

        Just _ ->
            slot.state


lookup : String -> Data -> Maybe Raw
lookup key data =
    Dict.get key data.slots |> Maybe.map rawOf


rowIds : String -> Data -> List Int
rowIds key data =
    case Dict.get key data.slots of
        Just (SRows group) ->
            group.order

        _ ->
            []



-- PROBLEMS OF ONE SLOT


{-| What a control that holds text that is no value says about it, in its own words.
-}
controlProblem : Locale -> Slot -> Maybe String
controlProblem locale slot =
    case slot of
        SNumber state ->
            NumberInput.problem [ NumberInput.settings (Settings.default |> Settings.withLocale locale) ] state

        SDate state ->
            DatePicker.problem [ DatePicker.settings (Settings.withLocale locale Settings.default) ] state

        SPeriod state ->
            DateRangePicker.problem [ DateRangePicker.settings (Settings.withLocale locale Settings.default) ] state

        SMoney state ->
            MoneyInput.problem [ MoneyInput.settings (Settings.default |> Settings.withLocale locale), MoneyInput.allowNegative ] state

        SMasked state ->
            MaskedInput.problem [ MaskedInput.settings (Settings.default |> Settings.withLocale locale) ] (MaskedInput.touch state)

        SQuantity held ->
            case Quantity.amountIn { reading = Maybe.withDefault Locale.en held.locale, words = locale } held.state of
                Err message ->
                    Just message

                Ok _ ->
                    Nothing

        _ ->
            Nothing


{-| The problem of a date or an amount outside the limits of its field, or of a
negative amount where none is allowed. The limits are data in the declaration,
so one check serves every kind that has them.
-}
limitProblem : Locale -> Limits -> Raw -> Maybe String
limitProblem locale limits raw =
    case raw of
        RDate (Just day) ->
            case ( limits.earliest, limits.latest ) of
                ( Just earliest, _ ) ->
                    if Date.compare day earliest == LT then
                        Just
                            (Locale.pick locale
                                { nb = "Datoen kan ikke være før " ++ Format.date locale earliest
                                , en = "The date cannot be before " ++ Format.date locale earliest
                                }
                            )

                    else
                        latestProblem locale limits.latest day

                ( Nothing, latest ) ->
                    latestProblem locale latest day

        RMoney (Just amount) ->
            moneyProblem locale limits amount

        _ ->
            Nothing


moneyProblem : Locale -> Limits -> Money -> Maybe String
moneyProblem locale limits amount =
    let
        sameCurrency bound =
            if Money.currencyOf bound == Money.currencyOf amount then
                Just bound

            else
                Nothing

        low =
            Maybe.andThen sameCurrency limits.lowest

        high =
            Maybe.andThen sameCurrency limits.highest

        negativeAllowed =
            Maybe.map Money.isNegative limits.lowest |> Maybe.withDefault False

        below =
            Maybe.map (\bound -> Money.compare amount bound == LT) low |> Maybe.withDefault False

        above =
            Maybe.map (\bound -> Money.compare amount bound == GT) high |> Maybe.withDefault False

        shown bound =
            Money.toAmountString locale bound ++ "\u{00A0}" ++ Money.currencyCode (Money.currencyOf bound)
    in
    if Money.isNegative amount && not negativeAllowed then
        Just (Locale.pick locale { nb = "Beløpet kan ikke være negativt", en = "Must not be negative" })

    else if below || above then
        case ( low, high ) of
            ( Just lowBound, Just highBound ) ->
                Just
                    (Locale.pick locale
                        { nb = "Må være mellom " ++ Money.toAmountString locale lowBound ++ " og " ++ shown highBound
                        , en = "Must be between " ++ Money.toAmountString locale lowBound ++ " and " ++ shown highBound
                        }
                    )

            ( Just lowBound, Nothing ) ->
                Just (Locale.pick locale { nb = "Må være minst " ++ shown lowBound, en = "Must be at least " ++ shown lowBound })

            ( Nothing, Just highBound ) ->
                Just (Locale.pick locale { nb = "Må være maksimalt " ++ shown highBound, en = "Must be at most " ++ shown highBound })

            ( Nothing, Nothing ) ->
                Nothing

    else
        Nothing


isBlankIn : Data -> Def -> Bool
isBlankIn data def =
    case lookup def.key data of
        Just raw ->
            isBlank raw

        Nothing ->
            True


isBlank : Raw -> Bool
isBlank raw =
    case raw of
        RText value ->
            String.trim value == ""

        RKey value ->
            value == Nothing

        RKeys values ->
            List.isEmpty values

        RNumber value ->
            value == Nothing

        RUnreadable ->
            False

        RBool value ->
            not value

        RTags values ->
            List.isEmpty values

        RFiles values _ ->
            List.isEmpty values

        RRule value ->
            Rule.isEmpty value

        RRows ids ->
            List.isEmpty ids

        RDate value ->
            value == Nothing

        RPeriod value ->
            value == Nothing

        RTime value ->
            value == Nothing

        RDateTime value ->
            value == Nothing

        RMoney value ->
            value == Nothing

        RMasked value ->
            value == Nothing

        RQuantity amount _ ->
            amount == Nothing
