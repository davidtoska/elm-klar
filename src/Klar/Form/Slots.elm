module Klar.Form.Slots exposing (..)

{-| What a field holds while it is edited: a new slot for a declaration, the
value of a slot (`rawOf`) and a value put back into one (`putRaw`), the limits a
control gets from the declaration, and what a slot or a value says on its own
(`controlProblem`, `limitProblem`, `isBlank`). It is not exposed: it only knows the
types of `Klar.Form.Types`, and `Klar.Form.Core` imports it.
-}

import Dict exposing (Dict)
import Klar.Autocomplete as Autocomplete
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DateRangePicker as DateRangePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.FileDrop as FileDrop
import Klar.Form.Text exposing (latestProblem, rowPrefix, writtenAmount)
import Klar.Form.Types exposing (..)
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal.Quantity as Quantity
import Klar.Locale as Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.MaskedInput as MaskedInput
import Klar.Money as Money exposing (Currency, Money)
import Klar.MoneyInput as MoneyInput
import Klar.MultiSelect as MultiSelect
import Klar.NumberInput as NumberInput
import Klar.PasswordInput as PasswordInput
import Klar.RecurrencePicker as RecurrencePicker
import Klar.RecurrencePicker.Internal as PickerState
import Klar.Rule as Rule
import Klar.RuleBuilder as RuleBuilder
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TagInput as TagInput
import Klar.TimePicker as TimePicker
import Klar.Transfer as Transfer
import Klar.TreeSelect as TreeSelect



-- SLOTS


newSlot : Def -> Slot
newSlot def =
    case def.empty of
        RText value ->
            SText value

        RSecret value ->
            SPassword (PasswordInput.setValue value (PasswordInput.init def.key))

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
            let
                currency =
                    Maybe.withDefault Money.nok def.limits.currency
            in
            SMoney
                (MoneyInput.init def.key currency
                    |> MoneyInput.setLimits (moneyLimits currency def.limits)
                )

        RMasked _ ->
            SMasked (MaskedInput.init def.key (Maybe.withDefault MaskedInput.phone def.limits.mask))

        RMaskedText _ ->
            SMasked (MaskedInput.init def.key (Maybe.withDefault MaskedInput.phone def.limits.mask))

        RQuantity _ _ ->
            SQuantity { state = Quantity.init def.key, locale = Nothing }

        RRecurrence _ ->
            SRecurrence (RecurrencePicker.init def.key placeholderStart |> PickerState.withoutStartCheck)



-- THE START DATE OF A REPEAT FIELD
-- The picker needs a start date, which only the view has (`Form.recurrencePicker`
-- gives it, and each message carries it). The slot keeps the start its rule was
-- last built with; the value and the problems are read from the slot alone, so
-- `Form.set` then `Form.get` never depends on what was drawn before.
--
-- Two invariants hold for every slot:
--   1. the picker does not check that the end date is after the start
--      (`withoutStartCheck`): the form does not know where the series starts, and
--      that check is the application's (`Spec.checkFields`). So no start, the
--      view's or the placeholder, ever makes a problem;
--   2. a slot made by `newSlot` or `putRaw` holds a rule that does not depend on
--      the start (it does not repeat, or `setValue` put every day of it in), so
--      the view may draw it with any start.
-- The start is taken from the view only by a message that changes the rule or its
-- problem (`Core`); a focus or a blur changes nothing.


{-| The start of a repeat field that no change has given a start yet. Nothing
reads it while the field does not repeat or holds a rule from `setValue`.
-}
placeholderStart : Date.Date
placeholderStart =
    Date.fromEpochDay -719162


{-| The picker's state on the view's start.
-}
onStart : Date.Date -> RecurrencePicker.State -> RecurrencePicker.State
onStart =
    RecurrencePicker.setStart


{-| Whether two states of the picker hold the same rule with the same problem.
-}
sameRule : RecurrencePicker.State -> RecurrencePicker.State -> Bool
sameRule a b =
    RecurrencePicker.value a == RecurrencePicker.value b && RecurrencePicker.problem a == RecurrencePicker.problem b


{-| The slots of a list of fields, with the empty rows a group starts with.
-}
seed : List Def -> Dict String Slot
seed defs =
    List.foldl (\def all -> Dict.union (seedOne def) all) Dict.empty defs


seedOne : Def -> Dict String Slot
seedOne def =
    case def.rows of
        Nothing ->
            Dict.singleton def.key (putRaw def.start (newSlot def))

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
below zero. Only the limits in the field's currency now (`currency`) are given:
after `Form.setCurrency` a limit in the declared currency does not apply, as in
`moneyProblem`, and `MoneyInput` would take it for a limit in the wrong currency.
-}
moneyLimits : Currency -> Limits -> List (MoneyInput.Attribute msg)
moneyLimits currency limits =
    let
        inCurrency bound =
            if Money.currencyOf bound == currency then
                Just bound

            else
                Nothing
    in
    List.filterMap identity
        [ Maybe.map MoneyInput.min (Maybe.andThen inCurrency limits.lowest)
        , Maybe.map MoneyInput.max (Maybe.andThen inCurrency limits.highest)
        , if Maybe.map Money.isNegative limits.lowest |> Maybe.withDefault False then
            Just MoneyInput.allowNegative

          else
            Nothing
        ]


{-| A money field moved to another currency, with the limits of the declaration
that are in that currency (given first, so the text is read again without a
limit of the old currency).
-}
moneyIn : Currency -> Limits -> MoneyInput.State -> MoneyInput.State
moneyIn currency limits state =
    state
        |> MoneyInput.setLimits (moneyLimits currency limits)
        |> MoneyInput.setCurrency currency


{-| The currency of every money field, for `Data.baseCurrencies`.
-}
currenciesOf : Dict String Slot -> Dict String Currency
currenciesOf slots =
    Dict.foldl
        (\key slot all ->
            case slot of
                SMoney state ->
                    Dict.insert key (MoneyInput.currencyOf state) all

                _ ->
                    all
        )
        Dict.empty
        slots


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

        SPassword state ->
            RSecret (PasswordInput.value state)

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
                -- the text itself, so a revert puts it back and another such text is a change
                RMaskedText (MaskedInput.text state)

        SQuantity held ->
            -- read in the language it was typed in; text the form wrote is `String.fromFloat`'s
            case Quantity.amount (Maybe.withDefault Locale.en held.locale) held.state of
                Ok amount ->
                    RQuantity amount (Quantity.unitKey held.state)

                Err _ ->
                    RUnreadable

        SAutocomplete held ->
            -- typed text that is no suggestion is no value: it stays, with a problem (rule 7)
            case Autocomplete.picked held.state of
                Just key ->
                    RKey (Just key)

                Nothing ->
                    if String.trim (Autocomplete.text held.state) == "" then
                        RKey Nothing

                    else
                        RUnreadable

        STree state ->
            RKey (TreeSelect.value state)

        STrees state ->
            RKeys (TreeSelect.values state)

        STransfer state ->
            RKeys (Transfer.values state)

        SRecurrence state ->
            -- half a rule (an empty interval, "after" with no number) is no value: it stays, with a problem (rule 7)
            if RecurrencePicker.isValid state then
                RRecurrence (RecurrencePicker.value state)

            else
                RUnreadable



-- TEXT THAT WAITS UNTIL THE USER LEAVES THE FIELD


{-| The value of a slot and the text in its control that is not read yet. Two slots with the same
answer hold the same work of the user.
-}
unread : Slot -> ( Raw, List String )
unread slot =
    ( rawOf slot
    , case slot of
        SDate state ->
            [ DatePicker.text state ]

        STime state ->
            [ TimePicker.text state ]

        SDateTime state ->
            [ (DateTimePicker.text state).date, (DateTimePicker.text state).time ]

        SPeriod state ->
            [ (DateRangePicker.text state).from, (DateRangePicker.text state).to ]

        STags state ->
            [ TagInput.draft state ]

        _ ->
            []
    )



-- CONTROLS THAT TAKE OVER A SLOT
-- A `choice` starts as a select slot and `choices` as a multi select slot. Every
-- control of a choice reads any choice slot through its value (`asSelect`,
-- `asTree`, `asAutocomplete` ...), and its own message puts its own state in the
-- slot, made from the value, as a Markdown editor takes over a text. The slot
-- belongs to the control that sent the last message, so one field can be drawn by
-- two controls (a select on narrow screens, an autocomplete on wide ones).


keyIds : Ids String
keyIds =
    Ids.make { toKey = identity, fromKey = Just }


{-| The key of a choice slot, whichever control holds it (`Nothing` inside for
an empty choice or text that is no suggestion); `Nothing` for any other slot.
-}
choiceKey : Slot -> Maybe (Maybe String)
choiceKey slot =
    case slot of
        SSelect state ->
            Just (Select.value state)

        SAutocomplete held ->
            Just (Autocomplete.picked held.state)

        STree state ->
            Just (TreeSelect.value state)

        _ ->
            Nothing


{-| The keys of a slot of several choices, whichever control holds it.
-}
choiceKeys : Slot -> Maybe (List String)
choiceKeys slot =
    case slot of
        SMulti state ->
            Just (MultiSelect.values state)

        STrees state ->
            Just (TreeSelect.values state)

        STransfer state ->
            Just (Transfer.values state)

        _ ->
            Nothing


asSelect : String -> Slot -> Maybe (Select.State String)
asSelect key slot =
    case slot of
        SSelect state ->
            Just state

        _ ->
            Maybe.map (\value -> Select.setValue value (Select.init key)) (choiceKey slot)


{-| The label given with `setOption` or `setOptions` for a value of a field.
-}
knownLabel : Labels -> String -> String -> Maybe String
knownLabel labels key value =
    Dict.get key labels |> Maybe.andThen (Dict.get value)


{-| The options of the values whose labels the form knows.
-}
knownOptions : Labels -> String -> List String -> List (Select.Option String)
knownOptions labels key values =
    List.filterMap (\value -> Maybe.map (Select.option value) (knownLabel labels key value)) values


{-| A multi select made from another control keeps the labels the form knows:
`setValues` keeps the chips `setOptions` named and looks the others up in the
options.
-}
asMulti : Labels -> String -> Slot -> Maybe (MultiSelect.State String)
asMulti labels key slot =
    case slot of
        SMulti state ->
            Just state

        _ ->
            Maybe.map
                (\values ->
                    MultiSelect.init key
                        |> MultiSelect.setOptions (knownOptions labels key values)
                        |> MultiSelect.setValues values
                )
                (choiceKeys slot)


asTree : String -> Slot -> Maybe (TreeSelect.State TreeSelect.Single String)
asTree key slot =
    case slot of
        STree state ->
            Just state

        _ ->
            Maybe.map (treeFrom key) (choiceKey slot)


asTrees : String -> Slot -> Maybe (TreeSelect.State TreeSelect.Multiple String)
asTrees key slot =
    case slot of
        STrees state ->
            Just state

        _ ->
            Maybe.map (treesFrom key) (choiceKeys slot)


{-| A transfer made from another control names its chosen rows by the labels the
form knows when it knows them all (`Transfer.setOptions`); otherwise by the
labels of the items it is drawn with (`Transfer.setValues`), as a transfer
cannot be given labels for only some of its values.
-}
asTransfer : Labels -> String -> Slot -> Maybe (Transfer.State String)
asTransfer labels key slot =
    case slot of
        STransfer state ->
            Just state

        _ ->
            Maybe.map
                (\values ->
                    let
                        known =
                            knownOptions labels key values
                    in
                    if not (List.isEmpty values) && List.length known == List.length values then
                        Transfer.setOptions keyIds known (Transfer.init key)

                    else
                        transferFrom key values
                )
                (choiceKeys slot)


{-| The label is what the field shows for the value: the option's, or the text
for an unknown value that the view gives.
-}
asAutocomplete : String -> String -> Slot -> Maybe (Autocomplete.State String)
asAutocomplete key label slot =
    case slot of
        SAutocomplete held ->
            Just held.state

        _ ->
            Maybe.map (\value -> autocompleteFrom key value label) (choiceKey slot)


autocompleteFrom : String -> Maybe String -> String -> Autocomplete.State String
autocompleteFrom key value label =
    case value of
        Just chosen ->
            Autocomplete.setOption (Select.option chosen label) (Autocomplete.init key)

        Nothing ->
            Autocomplete.init key


treeFrom : String -> Maybe String -> TreeSelect.State TreeSelect.Single String
treeFrom key value =
    TreeSelect.setValue keyIds value (TreeSelect.init key TreeSelect.single)


treesFrom : String -> List String -> TreeSelect.State TreeSelect.Multiple String
treesFrom key values =
    TreeSelect.setValues keyIds values (TreeSelect.init key TreeSelect.multiple)


transferFrom : String -> List String -> Transfer.State String
transferFrom key values =
    Transfer.setValues keyIds values (Transfer.init key)


putRaw : Raw -> Slot -> Slot
putRaw raw slot =
    case ( raw, slot ) of
        ( RText value, SText _ ) ->
            SText value

        ( RText value, SMarkdown state ) ->
            SMarkdown (MarkdownEditor.setValue value state)

        ( RSecret value, SPassword state ) ->
            SPassword (PasswordInput.setValue value state)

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

        ( RMaskedText text, SMasked state ) ->
            -- `setValue` keeps text that is no identifier, with its problem (rule 7)
            SMasked (MaskedInput.setValue (Just text) state)

        ( RQuantity amount key, SQuantity held ) ->
            SQuantity
                { state = held.state |> Quantity.setText (Maybe.map writtenAmount amount |> Maybe.withDefault "") |> Quantity.setUnitKey key
                , locale = Nothing
                }

        ( RKey key, SAutocomplete held ) ->
            case key of
                Nothing ->
                    SAutocomplete { held | state = Autocomplete.clear held.state }

                Just _ ->
                    if key == Autocomplete.picked held.state then
                        slot

                    else
                        -- the label is not known here: the view finds it among the options again
                        SSelect (Select.setValue key (Select.init held.key))

        ( RKey key, STree state ) ->
            STree (TreeSelect.setValue keyIds key state)

        ( RKeys chosen, STrees state ) ->
            STrees (TreeSelect.setValues keyIds chosen state)

        ( RKeys chosen, STransfer state ) ->
            STransfer (Transfer.setValues keyIds chosen state)

        ( RRecurrence value, SRecurrence state ) ->
            -- the whole rule is in the inputs, whatever the start (invariant 2)
            SRecurrence (RecurrencePicker.setValue value state)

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

        SRecurrence state ->
            Maybe.map (RecurrencePicker.problemText locale) (RecurrencePicker.problem state)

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

        SAutocomplete _ ->
            if rawOf slot == RUnreadable then
                Just (Locale.pick locale { nb = "Velg et av forslagene", en = "Choose one of the suggestions" })

            else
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

        RSecret value ->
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

        RMaskedText _ ->
            False

        RQuantity amount _ ->
            amount == Nothing

        RRecurrence value ->
            value == Nothing
