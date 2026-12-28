module Klar.Form.Update exposing (..)

{-| The message branches of the form's `update`, one function per message,
grouped by the kind of control. Internal: `Klar.Form.Core.updateReady` picks the
function; these take the state's `Data` and a function that wraps the control's
own message, so this module does not need the form's `Msg` type.
-}

import Dict
import Klar.Autocomplete as Autocomplete
import Klar.Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DateRangePicker as DateRangePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.FileDrop as FileDrop
import Klar.Form.Slots exposing (..)
import Klar.Form.Submission as Submission
import Klar.Form.Types exposing (..)
import Klar.Internal.Quantity as Quantity
import Klar.Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.MaskedInput as MaskedInput
import Klar.MoneyInput as MoneyInput
import Klar.MultiSelect as MultiSelect
import Klar.NumberInput as NumberInput
import Klar.PasswordInput as PasswordInput
import Klar.QuantityInput as QuantityInput
import Klar.RecurrencePicker as RecurrencePicker
import Klar.RuleBuilder as RuleBuilder
import Klar.Select as Select
import Klar.TagInput as TagInput
import Klar.TimePicker as TimePicker
import Klar.Transfer as Transfer
import Klar.TreeSelect as TreeSelect
import Set



-- SHARED


{-| Runs one message on the slot of a field. The function gets the slot and
answers the new slot, whether the field is touched at once, and the command; a
slot of another kind (or a missing one) answers `Nothing` and nothing changes.
-}
withSlot : String -> (Slot -> Maybe ( Slot, Bool, Cmd msg )) -> Data -> ( Data, Cmd msg )
withSlot key change data =
    case Dict.get key data.slots of
        Just old ->
            case change old of
                Just ( new, touchNow, cmd ) ->
                    ( moved key old new data |> touchIf touchNow key, cmd )

                Nothing ->
                    ( data, Cmd.none )

        Nothing ->
            ( data, Cmd.none )


{-| Puts the new slot in place. When the value changed, the field is touched
and its server problem is dropped (also when the old value is typed again: the
server said no to a value the user has since changed). In a row, the server
problems of every field of that row go with it (`sameRow`): the server judged the
row as a whole (a value for the row's kind), so a change of the row's kind
answers its problem about the value. A question to the server
(`awaiting`) goes only when the value it was about changed: a trailing space does
not change the text the form saves.
-}
moved : String -> Slot -> Slot -> Data -> Data
moved key before after data =
    let
        next =
            { data | slots = Dict.insert key after data.slots }

        asked =
            if askedKey (rawOf before) == askedKey (rawOf after) then
                next.asked

            else
                Dict.remove key next.asked
    in
    if stable (rawOf before) /= stable (rawOf after) then
        let
            answers =
                sameRow key next
        in
        { next
            | touched = touchedBy after key next.touched
            , server = Dict.filter (\k _ -> not (answers k)) next.server
            , asked = asked
            , submission =
                Submission.problems next.submission
                    |> List.map .field
                    |> List.filter answers
                    |> List.foldl Submission.edited (Submission.edited key next.submission)
        }

    else
        next


{-| Whether a server problem of this key is answered by an edit of `key`: the
key itself, or any field of the innermost row `key` is in (`group-3-` for
`group-3-kind`; a field of a row inside a row answers only its own inner row).
A field of the form's own level answers only itself.
-}
sameRow : String -> Data -> String -> Bool
sameRow key data =
    let
        longer prefix best =
            if String.startsWith prefix key && String.length prefix > String.length best then
                prefix

            else
                best

        row =
            Dict.foldl
                (\group slot best ->
                    case slot of
                        SRows rows ->
                            List.foldl (\id -> longer (group ++ "-" ++ String.fromInt id ++ "-")) best rows.order

                        _ ->
                            best
                )
                ""
                data.slots
    in
    if row == "" then
        \other -> other == key

    else
        \other -> other == key || String.startsWith row other


{-| The value a question to the server is about: the value the form will save,
so a text is trimmed as `Spec.text` trims it ("alice " is asked as "alice").
-}
askedKey : Raw -> Raw
askedKey raw =
    case stable raw of
        RText typed ->
            RText (String.trim typed)

        other ->
            other


{-| Which edits show the field's problems at once. A choice, a switch, a picked
date, a tag or a file is a whole answer, so its problem shows when it is given.
A text, a number, an amount and an identifier are typed a character at a time:
"a" is not an email address yet, so their problems wait until the user leaves
the field (`Left`, or the control's own `isTouched`), and from then on they
follow every keystroke. A rule builder is never "left": half a condition is how
a rule is made, so its problems show once the step has been tried, as the
problems of something the form does not draw itself do.
-}
touchedBy : Slot -> String -> Set.Set String -> Set.Set String
touchedBy slot key touched =
    case slot of
        SRule _ ->
            touched

        SText _ ->
            touched

        SMarkdown _ ->
            touched

        SPassword _ ->
            touched

        SNumber _ ->
            touched

        SMoney _ ->
            touched

        SMasked _ ->
            touched

        SQuantity _ ->
            touched

        SAutocomplete _ ->
            touched

        SRecurrence _ ->
            touched

        _ ->
            Set.insert key touched


{-| The slot of a field and that slot read as the state of a control: the
control's own state, or one made from the value another control left.
-}
slotAs : (Slot -> Maybe a) -> String -> Data -> Maybe ( Slot, a )
slotAs read key data =
    Dict.get key data.slots
        |> Maybe.andThen (\slot -> Maybe.map (Tuple.pair slot) (read slot))


touch : String -> Data -> Data
touch key data =
    { data | touched = Set.insert key data.touched }


touchIf : Bool -> String -> Data -> Data
touchIf condition key data =
    if condition then
        touch key data

    else
        data


markdownFrom : String -> String -> MarkdownEditor.State
markdownFrom key value =
    MarkdownEditor.setValue value (MarkdownEditor.init key)



-- TEXT AND NUMBERS


typedValue : String -> String -> Data -> ( Data, Cmd msg )
typedValue key value =
    withSlot key
        (\slot ->
            case slot of
                SText _ ->
                    Just ( SText value, False, Cmd.none )

                SMarkdown editor ->
                    Just ( SMarkdown (MarkdownEditor.setValue value editor), False, Cmd.none )

                _ ->
                    Nothing
        )


{-| A text field is drawn by a Markdown editor once it sends a message: from
then on the slot keeps the editor (its undo history, tab and selection).
-}
markdown : (MarkdownEditor.Msg -> msg) -> String -> MarkdownEditor.Msg -> Data -> ( Data, Cmd msg )
markdown wrap key inner =
    let
        edit before =
            let
                ( after, cmd ) =
                    MarkdownEditor.update inner before
            in
            Just ( SMarkdown after, False, Cmd.map wrap cmd )
    in
    withSlot key
        (\slot ->
            case slot of
                SText value ->
                    edit (markdownFrom key value)

                SMarkdown before ->
                    edit before

                _ ->
                    Nothing
        )


{-| The slot keeps the password and whether it is shown.
-}
password : (PasswordInput.Msg -> msg) -> String -> PasswordInput.Msg -> Data -> ( Data, Cmd msg )
password wrap key inner =
    withSlot key
        (\slot ->
            case slot of
                SPassword before ->
                    let
                        ( after, cmd ) =
                            PasswordInput.update inner before
                    in
                    Just ( SPassword after, False, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )


number : (NumberInput.Msg -> msg) -> String -> NumberInput.Msg -> Data -> ( Data, Cmd msg )
number wrap key inner =
    withSlot key
        (\slot ->
            case slot of
                SNumber before ->
                    let
                        ( after, cmd ) =
                            NumberInput.update inner before
                    in
                    Just ( SNumber after, NumberInput.isTouched after, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )


{-| A slider is a whole answer: its problem shows at once.
-}
slid : String -> Float -> Data -> ( Data, Cmd msg )
slid key value =
    withSlot key
        (\slot ->
            case slot of
                SNumber before ->
                    Just ( SNumber (NumberInput.setValue (Just value) before), True, Cmd.none )

                _ ->
                    Nothing
        )


money : (MoneyInput.Msg -> msg) -> String -> MoneyInput.Msg -> Data -> ( Data, Cmd msg )
money wrap key inner =
    withSlot key
        (\slot ->
            case slot of
                SMoney before ->
                    let
                        ( after, cmd ) =
                            MoneyInput.update inner before
                    in
                    Just ( SMoney after, MoneyInput.isTouched after, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )


masked : (MaskedInput.Msg -> msg) -> String -> MaskedInput.Msg -> Data -> ( Data, Cmd msg )
masked wrap key inner =
    withSlot key
        (\slot ->
            case slot of
                SMasked before ->
                    let
                        ( after, cmd ) =
                            MaskedInput.update inner before
                    in
                    Just ( SMasked after, MaskedInput.isTouched after, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )


quantity : String -> Locale -> QuantityInput.Msg -> Data -> ( Data, Cmd msg )
quantity key locale inner =
    withSlot key
        (\slot ->
            case slot of
                SQuantity before ->
                    let
                        shown =
                            shownQuantity locale before

                        ( after, _ ) =
                            QuantityInput.update inner shown

                        -- The text is read in the language it was typed in: a unit
                        -- pick or a blur after a language switch leaves it as it was.
                        typedIn =
                            if before.locale == Nothing || Quantity.rawText after /= Quantity.rawText shown then
                                Just locale

                            else
                                before.locale
                    in
                    Just ( SQuantity { state = after, locale = typedIn }, Quantity.isTouched after, Cmd.none )

                _ ->
                    Nothing
        )



-- CHOICES


select : (Select.Msg String -> msg) -> String -> Select.Msg String -> Data -> ( Data, Cmd msg )
select wrap key inner =
    withSlot key
        (\slot ->
            asSelect key slot
                |> Maybe.map
                    (\before ->
                        let
                            ( after, cmd ) =
                                Select.update inner before
                        in
                        ( SSelect after
                        , Select.isOpen before && not (Select.isOpen after)
                        , Cmd.map wrap cmd
                        )
                    )
        )


picked : String -> String -> Data -> ( Data, Cmd msg )
picked key value =
    withSlot key
        (\slot ->
            asSelect key slot
                |> Maybe.map (\before -> ( SSelect (Select.setValue (Just value) before), False, Cmd.none ))
        )


multi : (MultiSelect.Msg String -> msg) -> Labels -> String -> MultiSelect.Msg String -> Data -> ( Data, Cmd msg )
multi wrap labels key inner =
    withSlot key
        (\slot ->
            asMulti labels key slot
                |> Maybe.map
                    (\before ->
                        let
                            ( after, cmd ) =
                                MultiSelect.update inner before
                        in
                        ( SMulti after
                        , MultiSelect.isOpen before && not (MultiSelect.isOpen after)
                        , Cmd.map wrap cmd
                        )
                    )
        )


autocomplete : (Autocomplete.Msg String -> msg) -> String -> String -> Autocomplete.Msg String -> Data -> ( Data, Cmd msg )
autocomplete wrap key label inner =
    withSlot key
        (\old ->
            asAutocomplete key label old
                |> Maybe.andThen
                    (\before ->
                        let
                            ( after, cmd ) =
                                Autocomplete.update inner before

                            next =
                                SAutocomplete { key = key, state = after }

                            changed =
                                stable (rawOf old) /= stable (rawOf next)

                            -- typed text shows its problem when the list closes; a picked
                            -- suggestion or an emptied field is a whole answer
                            settledNow =
                                (Autocomplete.isOpen before && not (Autocomplete.isOpen after))
                                    || (changed && rawOf next /= RUnreadable)

                            isOwn =
                                case old of
                                    SAutocomplete _ ->
                                        True

                                    _ ->
                                        False
                        in
                        -- a late message (a timer of a field since reverted or set) changes nothing
                        if isOwn || changed || Autocomplete.isOpen after then
                            Just ( next, settledNow, Cmd.map wrap cmd )

                        else
                            Nothing
                    )
        )


{-| As a select: leaving the popup shows the field's problem.
-}
tree : (TreeSelect.Msg String -> msg) -> String -> TreeSelect.Msg String -> Data -> ( Data, Cmd msg )
tree wrap key inner =
    withSlot key
        (\slot ->
            case ( asTree key slot, asTrees key slot ) of
                ( Just before, _ ) ->
                    let
                        ( after, cmd ) =
                            TreeSelect.update inner before
                    in
                    Just ( STree after, TreeSelect.isOpen before && not (TreeSelect.isOpen after), Cmd.map wrap cmd )

                ( Nothing, Just before ) ->
                    let
                        ( after, cmd ) =
                            TreeSelect.update inner before
                    in
                    Just ( STrees after, TreeSelect.isOpen before && not (TreeSelect.isOpen after), Cmd.map wrap cmd )

                ( Nothing, Nothing ) ->
                    Nothing
        )


transfer : (Transfer.Msg String -> msg) -> Labels -> String -> Transfer.Msg String -> Data -> ( Data, Cmd msg )
transfer wrap labels key inner =
    withSlot key
        (\slot ->
            asTransfer labels key slot
                |> Maybe.map
                    (\before ->
                        let
                            ( after, cmd ) =
                                Transfer.update inner before
                        in
                        ( STransfer after, False, Cmd.map wrap cmd )
                    )
        )


toggled : String -> Bool -> Data -> ( Data, Cmd msg )
toggled key value =
    withSlot key
        (\slot ->
            case slot of
                SToggle _ ->
                    Just ( SToggle value, False, Cmd.none )

                _ ->
                    Nothing
        )


edited : String -> Raw -> Data -> ( Data, Cmd msg )
edited key raw =
    withSlot key (\old -> Just ( putRaw raw old, False, Cmd.none ))


tags : (TagInput.Msg -> msg) -> String -> TagInput.Msg -> Data -> ( Data, Cmd msg )
tags wrap key inner =
    withSlot key
        (\slot ->
            case slot of
                STags before ->
                    let
                        ( after, cmd ) =
                            TagInput.update inner before
                    in
                    Just ( STags after, TagInput.isTouched after, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )


files : (FileDrop.Msg -> msg) -> String -> FileDrop.Msg -> Data -> ( Data, Cmd msg )
files wrap key inner =
    withSlot key
        (\slot ->
            case slot of
                SFiles before ->
                    let
                        ( after, cmd ) =
                            FileDrop.update inner before
                    in
                    Just ( SFiles after, FileDrop.isTouched after, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )


rule : (RuleBuilder.Msg -> msg) -> String -> RuleBuilder.Msg -> Data -> ( Data, Cmd msg )
rule wrap key inner =
    withSlot key
        (\slot ->
            case slot of
                SRule before ->
                    let
                        ( after, cmd ) =
                            RuleBuilder.update inner before
                    in
                    Just ( SRule after, False, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )



-- DATES AND TIMES


date : (DatePicker.Msg -> msg) -> String -> DatePicker.Msg -> Data -> ( Data, Cmd msg )
date wrap key inner =
    withSlot key
        (\slot ->
            case slot of
                SDate before ->
                    let
                        ( after, cmd ) =
                            DatePicker.update inner before
                    in
                    Just ( SDate after, False, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )


time : (TimePicker.Msg -> msg) -> String -> TimePicker.Msg -> Data -> ( Data, Cmd msg )
time wrap key inner =
    withSlot key
        (\slot ->
            case slot of
                STime before ->
                    let
                        ( after, cmd ) =
                            TimePicker.update inner before
                    in
                    Just ( STime after, False, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )


dateTime : (DateTimePicker.Msg -> msg) -> String -> DateTimePicker.Msg -> Data -> ( Data, Cmd msg )
dateTime wrap key inner =
    withSlot key
        (\slot ->
            case slot of
                SDateTime before ->
                    let
                        ( after, cmd ) =
                            DateTimePicker.update inner before
                    in
                    Just ( SDateTime after, False, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )


period : (DateRangePicker.Msg -> msg) -> String -> DateRangePicker.Msg -> Data -> ( Data, Cmd msg )
period wrap key inner =
    withSlot key
        (\slot ->
            case slot of
                SPeriod before ->
                    let
                        ( after, cmd ) =
                            DateRangePicker.update inner before
                    in
                    Just ( SPeriod after, False, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )


recurrence : (RecurrencePicker.Msg -> msg) -> String -> Date -> RecurrencePicker.Msg -> Data -> ( Data, Cmd msg )
recurrence wrap key start inner =
    withSlot key
        (\old ->
            case old of
                SRecurrence before ->
                    let
                        ( kept, keptCmd ) =
                            RecurrencePicker.update inner before

                        -- a message that changes the rule or its problem builds it on the start of
                        -- the view; a focus or a blur leaves the start alone
                        ( after, cmd ) =
                            if sameRule kept before then
                                ( kept, keptCmd )

                            else
                                RecurrencePicker.update inner (onStart start before)

                        next =
                            SRecurrence after

                        -- a chosen frequency or a finished rule is a whole answer; half a
                        -- rule is how one is typed, and the picker says what is missing itself
                        wholeAnswer =
                            stable (rawOf old) /= stable (rawOf next) && rawOf next /= RUnreadable
                    in
                    Just ( next, wholeAnswer, Cmd.map wrap cmd )

                _ ->
                    Nothing
        )
