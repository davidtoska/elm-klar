module Klar.Form.Types exposing (..)

{-| The types the form model shares between its declaration, its state and its
views: what a field holds (`Raw`, `Slot`), what the form knows about a field
(`Def`, `RowsPlan`) and the state record (`Data`). It is not exposed: `Klar.Form.Core`
imports it, and the public modules reach these types through `Klar.Form.Core`.
-}

import Dict exposing (Dict)
import Klar.Autocomplete as Autocomplete
import Klar.Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DateRangePicker as DateRangePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.FileDrop as FileDrop
import Klar.Form.Submission as Submission
import Klar.Internal.Quantity as Quantity
import Klar.Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.MaskedInput as MaskedInput
import Klar.Money exposing (Currency, Money)
import Klar.MoneyInput as MoneyInput
import Klar.MultiSelect as MultiSelect
import Klar.NumberInput as NumberInput
import Klar.PasswordInput as PasswordInput
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Rule as Rule
import Klar.RuleBuilder as RuleBuilder
import Klar.Select as Select
import Klar.TagInput as TagInput
import Klar.TimePicker as TimePicker
import Klar.Transfer as Transfer
import Klar.TreeSelect as TreeSelect
import Set exposing (Set)


{-| A condition on a field, declared with `shownWhen` or `requiredWhen`: the
field it is about and whether it holds for the data now.
-}
type alias Condition =
    { key : String
    , kind : ConditionKind
    , holds : Data -> Bool
    }


type ConditionKind
    = ShownWhen
    | RequiredWhen


type alias Data =
    { slots : Dict String Slot
    , baseline : Dict String Raw

    -- the currency of each money field when the baseline was taken (`Form.setCurrency`
    -- lives in the slot, not in the raw value, so `revert` gives it back from here)
    , baseCurrencies : Dict String Currency
    , touched : Set String

    -- the field the user is typing in: a step that changes under it is leaving it
    , typing : Maybe Typing
    , server : Dict String String
    , unplaced : List { label : String, message : String }
    , asked : Dict String Asked
    , outside : List Outside
    , current : Int
    , attempted : Set Int

    -- the tried steps whose problems the summary lists: a try adds a step, and it
    -- leaves when its problems are all gone, so a later blur never brings the summary back
    , listing : Set Int
    , submission : Submission.State
    , submitted : Maybe (Dict String Raw)
    , rowNotes : Dict String RowNote
    , labels : Labels
    }


{-| The field that the user is typing in. `left` is for a control that reads its text when the
user leaves it: what the field held with the text, and what it holds if the user leaves it now
(only the view has the attributes that say so).
-}
type alias Typing =
    { key : String
    , left : Maybe { now : Slot, then_ : Slot }
    }


{-| The labels given with `setOption` and `setOptions`: by field key, the label of
each value key. A control that is drawn for the field after another one held it
(a transfer after a multi select, an autocomplete after a select) reads them, so a
saved value keeps its name. The label of an option picked in a select is
recorded too (`Core.rememberChosen`, read by `chosenOption` after `revert`). Labels
of values picked in the other controls are not: they do not expose their chosen
options, so a transfer can use the store
only when it holds every chosen value (see `Slots.asTransfer`). A label stays
after its value is taken out: it is still that value's name.
-}
type alias Labels =
    Dict String (Dict String String)


{-| The last change to the rows of a group, for its status line: the position (from

1.  of the row that was added, removed or moved to.

-}
type RowNote
    = RowAdded Int
    | RowRemoved Int
    | RowMoved Int


{-| A question the application asks the server about one field (`Form.awaiting`,
`Form.answered`), with the value it was for (text trimmed, as `Spec.text` saves
it). It counts only while the field holds that value, so an answer that comes
after the user typed on is never shown for the new text.
-}
type Asked
    = Awaiting Raw
    | Refused Raw String


type alias Outside =
    { field : String
    , label : String
    , message : String
    , step : Maybe Int
    }


type alias Found =
    { field : String
    , target : String
    , label : String
    , message : String
    }


{-| What the control of a field needs from the declaration: the limits and decimals
of a number, the earliest and latest date, the lowest and highest amount, the
currency of an amount and the mask of an identifier. The limits of dates and
amounts are checked by `limitProblems`, from these values.
-}
type alias Limits =
    { min : Maybe Float
    , max : Maybe Float
    , decimals : Maybe Int
    , earliest : Maybe Date
    , latest : Maybe Date
    , lowest : Maybe Money
    , highest : Maybe Money
    , currency : Maybe Currency
    , mask : Maybe MaskedInput.Mask
    }


{-| The value of a field as the form compares and stores it.

`RUnreadable` is text that is no value. A masked field's text that is no
identifier is `RMaskedText` instead, which carries the text: it is unreadable in
the same way, but a revert puts the text back and an edit to another such text
counts as a change.

-}
type Raw
    = RText String
      -- a password: never trimmed; blank when it is only spaces, as a text is
    | RSecret String
    | RKey (Maybe String)
    | RKeys (List String)
    | RNumber (Maybe Float)
    | RUnreadable
    | RBool Bool
    | RTags (List String)
    | RFiles (List FileDrop.FileInfo) Bool
    | RRule Rule.Rule
    | RRows (List Int)
    | RDate (Maybe Date)
    | RPeriod (Maybe ( Date, Date ))
    | RTime (Maybe Int)
    | RDateTime (Maybe ( Date, Int ))
    | RMoney (Maybe Money)
    | RMasked (Maybe String)
    | RMaskedText String
    | RQuantity (Maybe Float) (Maybe String)
    | RRecurrence (Maybe Recurrence.Rule)


type Slot
    = SText String
    | SSelect (Select.State String)
    | SMulti (MultiSelect.State String)
    | SNumber NumberInput.State
    | STags TagInput.State
    | SFiles FileDrop.State
    | SRule RuleBuilder.State
    | SToggle Bool
    | SRows { order : List Int, next : Int }
    | SDate DatePicker.State
    | SPeriod DateRangePicker.State
    | STime TimePicker.State
    | SDateTime DateTimePicker.State
    | SMoney MoneyInput.State
    | SMasked MaskedInput.State
    | SMarkdown MarkdownEditor.State
    | SPassword PasswordInput.State
    | SQuantity QuantitySlot
    | SAutocomplete { key : String, state : Autocomplete.State String }
    | STree (TreeSelect.State TreeSelect.Single String)
    | STrees (TreeSelect.State TreeSelect.Multiple String)
    | STransfer (Transfer.State String)
      -- the start date in it is the one the rule was last built with (see `Slots.placeholderStart`)
    | SRecurrence RecurrencePicker.State


{-| A quantity and the language its text was last typed in. `Nothing`: the text
was written by the form from a number (`set`, `revert`), as `writtenAmount`
writes it, and is shown in the language of the view until the user types.
-}
type alias QuantitySlot =
    { state : Quantity.State, locale : Maybe Locale }


{-| What the form knows about one field without knowing its types. `label` is
the text of the kind (`Spec.text "Name"`), from which the key comes; `shown` is
the label in a language (`Spec.label`, else always `label`). The view and the
problems put `shown locale` in `label` (`localized`) before they read it. In the
same way `help` is the declared hint in a language, and `hint` the text a view
draws: `Nothing` until `Bind.bind` fills it.
`seen` is the label for the control: `shown`, with the row of a field in a row as a
context that is not seen (`Field.Config.inContext`).
`empty` is the kind's empty value (it decides the slot's kind, and a hidden
field reads as it); `start` is the value a new field starts with
(`Spec.initial`, else the empty value).
-}
type alias Def =
    { key : String
    , serverKey : String
    , label : String
    , shown : Locale -> String
    , seen : Locale -> String
    , help : Maybe (Locale -> String)
    , hint : Maybe String
    , required : Bool
    , empty : Raw
    , start : Raw
    , limits : Limits
    , step : Int
    , rows : Maybe RowsPlan
    }


{-| A repeating group: the name of one row in a language (`item`) and what one row
is, as a function of the prefix of the row's DOM ids. `serverFrom` is the number a server path gives the first row
(0, or 1 after `Spec.serverRowsFromOne`); it is read only by the server paths.
-}
type RowsPlan
    = RowsPlan
        { item : Locale -> String
        , minimum : Int
        , maximum : Maybe Int
        , serverFrom : Int
        , defsAt : String -> List Def
        , conditionsAt : String -> List Condition
        , liveAt : String -> Locale -> Data -> List Found
        }
