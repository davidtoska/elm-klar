module Klar.InlineEdit exposing
    ( view, Attribute
    , State, Msg, init, update
    , value, isEditing, isSaving, isFailed, pending
    , saved, failed, setValue, edit
    , number, date, choice
    , ariaLabel, placeholder, emptyText
    , required, validate, maxLength, min, max
    , multiline, disabled
    , settings
    )

{-| Click-to-edit text, number, date or choice. In reading mode it looks like
text (with a pencil on hover); a click turns it into an input (a `<select>` for a
`choice`).

Touch and pen: a device without hover shows the pencil all the time, and a tap
on the text opens the editor; the keyboard reaches the pencil with focus.

Use when: a single value (a text, a quantity, a due date, a status) that is edited in place and saved at once, such as a customer name on a detail page.
Do not use when: the value is one field of a form that is saved with a button; use `Klar.TextInput`, `Klar.NumberInput`, `Klar.DatePicker` or `Klar.Select`.
Quick path: `init`, `update`, `view`, `pending`, `saved`, `failed`

**The value is text, for every kind.** A `number`, `date` or `choice` editor keeps
and hands back text in one fixed form, whatever the language it shows the value in
(a number with a `.` as `String.fromFloat` writes it, `"12.5"`; a date as ISO
`yyyy-mm-dd`, `"2026-12-15"`; an option's value), so one `State` type serves every
kind. Read it back once, where you send it
(`String.toFloat`, `Date.fromIso`), and send the server the value you parsed, not a
number formatted again; a confirm that changed nothing gives back the same text,
so it never adds float noise.

    import Klar.InlineEdit as InlineEdit
    import Klar.Locale as Locale
    import Klar.Validate as Validate

    type alias Model =
        { customerName : InlineEdit.State }

    init : Model
    init =
        { customerName = InlineEdit.init "customer-name" "Ada Lovelace" }

    -- update
    CustomerNameMsg inner ->
        let
            ( customerName, cmd ) =
                InlineEdit.update inner model.customerName

            startsSaving =
                InlineEdit.isSaving customerName
                    && not (InlineEdit.isSaving model.customerName)
        in
        ( { model | customerName = customerName }
        , Cmd.batch
            [ Cmd.map CustomerNameMsg cmd
            , case ( startsSaving, InlineEdit.pending customerName ) of
                ( True, Just text ) ->
                    saveCustomerName text

                _ ->
                    Cmd.none
            ]
        )

    CustomerNameSaved (Ok _) ->
        ( { model | customerName = InlineEdit.saved model.customerName }, Cmd.none )

    CustomerNameSaved (Err problem) ->
        -- problem : Klar.Remote.Problem
        ( { model | customerName = InlineEdit.failed problem model.customerName }, Cmd.none )

    -- view
    InlineEdit.view CustomerNameMsg
        [ InlineEdit.ariaLabel "Customer name"
        , InlineEdit.validate (Validate.run Locale.en Validate.required)
        ]
        model.customerName

The first `String` given to `init` is the DOM id of the input that is shown while
editing, so there is no `id` attribute; the second is the text to show.

**Keyboard.** Enter saves, Escape cancels, leaving the field saves, and the text
is a button: Tab reaches it and Space or Enter starts editing. After Enter or
Escape the focus is back on the text; after leaving the field with Tab or a click
it stays where the user put it. A `multiline` text
is edited in a text area, where Enter starts a new line and Ctrl+Enter (Cmd+Enter on
a Mac) saves. The Enter or
Escape that ends an IME composition (Japanese, Chinese, Korean input) only picks
the characters. Escape is handled here and its default is prevented, so a
surrounding dialog that respects `defaultPrevented` stays open. Switching to
another window (Alt+Tab) does not count as leaving the field: the editor stays
open with the text, and nothing is saved.

**Saving.** When the user confirms a changed text, `isSaving` turns `True`: that
is the application's cue to send the new text (`pending`) to the backend. The
text keeps showing the new value with a spinner, and screen readers hear "Saving
..." and then "Saved". When the backend answers, call `saved` (the value is now
`pending`) or `failed` with a [Klar.Remote](Klar-Remote) `Problem`: the text is
then shown with the problem, a "Try again" button (which makes `isSaving` `True`
again; left out when `Remote.isRetryable` says the problem would fail the same
way, such as a validation problem, or a conflict until you call `setValue` with the
saved text, see `failed`) and a "Cancel" button (which
goes back to the old value). A click on the text opens the editor again with the
refused text and the problem under it, so the user can correct it. Leaving it
unchanged brings the failure back and sends nothing; Enter on it sends it again
only when "Try again" would. Confirming the saved text unchanged saves nothing. An answer that comes when no save is on its
way (a late one, after a `setValue` or a "Cancel") changes nothing.

**Validation.** `validate` is checked when the user confirms; a message keeps
the input open and is shown under it.

**The application's own changes.** `setValue` replaces the saved text. While the
user is editing, or a save is on its way, it never touches what they typed or
the save: the editor stays open with their text, and "Cancel" goes back to the
new value. This is the rule of every Klar input: what the user types wins.

The text being typed lives in the `State` and nowhere else. When a page goes away for a
while and comes back (the user signs in again after a lost session), keep the `State` in
your model and draw it again; a new one from `init` has lost the text.

**In a table.** A cell of [Klar.Table](Klar-Table) cuts what is wider than its column.
Give the column `Table.wrap` when `InlineEdit.view` stands in a `Table.cell`, or the
message of a refused text and its buttons are cut off at the edge of the column.

**No field wrapper.** Unlike most inputs, this one is not built on the field
wrapper ([Klar.Field](Klar-Field)), so it has no visible label, hint, required
marker or `error` attribute. `ariaLabel` is the name screen readers hear, and the
message of `validate` is shown under the input.

The built-in texts (the buttons, "Click to add", "Saving ...") follow `settings`.

**Numbers, dates and choices.** The kind of value is an attribute of the view
(`number`, `date`, `choice`); the state is the same for every kind and holds the
value as text in one fixed form, so `init`, `value`, `pending` and `setValue`
are the only way in and out:

  - text: the text itself.
  - `number`: `"1234.5"`, written with `String.fromFloat` and read with
    `String.toFloat`; shown as `1,234.5` (en) or `1 234,5` (nb).
  - `date`: `"2026-12-24"`, written with `Date.toIso` and read with
    `Date.fromIso` ([Klar.Date](Klar-Date)); shown as `24 December 2026` (en) or
    `24. desember 2026` (nb), and edited as `2026-12-24` (en) or `24.12.2026` (nb).
  - `choice`: the value of the chosen `Select.Option` (`Select.optionValue`);
    shown as its label.

The empty text `""` is "no value" for every kind, and an empty field is saved as
`""` unless it is `required`. The user types a number and a date in the language
of `settings` (`1 234,5`, `24.12.2026`; also `+3` for in three days when the
settings know the time, `Settings.withNow`); a text that is not one keeps the
editor open with "Must be a number" or "Invalid date", and so does a number
outside `min` and `max`. A value the user did not touch is confirmed as it is
stored, never as it was shown: opening the editor and pressing Enter saves
nothing.

    -- model
    { quantity = InlineEdit.init "order-quantity" (String.fromFloat 12)
    , dueDate = InlineEdit.init "order-due" (Date.toIso due)
    , status = InlineEdit.init "order-status" "open"
    }

    -- update: the quantity is required, so its pending value is always a number
    case ( startsSaving, InlineEdit.pending quantity |> Maybe.andThen String.toFloat ) of
        ( True, Just amount ) ->
            saveQuantity amount

        _ ->
            Cmd.none

    -- update: the due date can be cleared, so "" has a branch of its own
    case ( startsSaving, InlineEdit.pending dueDate ) of
        ( True, Just "" ) ->
            clearDueDate

        ( True, Just iso ) ->
            case Date.fromIso iso of
                Just day ->
                    saveDueDate day

                Nothing ->
                    -- not for a date the user confirmed: it is always ISO
                    Cmd.none

        _ ->
            Cmd.none

    -- view
    InlineEdit.view QuantityMsg
        [ InlineEdit.ariaLabel "Quantity"
        , InlineEdit.number
        , InlineEdit.required
        , InlineEdit.min 1
        , InlineEdit.settings settings
        ]
        model.quantity

    InlineEdit.view DueDateMsg
        [ InlineEdit.ariaLabel "Due date", InlineEdit.date, InlineEdit.settings settings ]
        model.dueDate

    InlineEdit.view StatusMsg
        [ InlineEdit.ariaLabel "Status"
        , InlineEdit.choice
            [ Select.option "open" "Open"
            , Select.option "shipped" "Shipped"
            ]
        ]
        model.status


# View

@docs view, Attribute


# State

@docs State, Msg, init, update


# Reading the state

@docs value, isEditing, isSaving, isFailed, pending


# Saving and changing it from the application

@docs saved, failed, setValue, edit


# Kinds of value

@docs number, date, choice


# Name and texts

@docs ariaLabel, placeholder, emptyText


# Rules

@docs required, validate, maxLength, min, max


# Behavior

@docs multiline, disabled


# Language

@docs settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode
import Klar.Button as Button
import Klar.Calendar.Parse as Parse
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Composition as Composition
import Klar.Internal.Event as Event
import Klar.Internal.Number as Number
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.Remote as Remote exposing (Problem)
import Klar.Select as Select
import Klar.Select.Option as Option
import Klar.Settings as Settings exposing (Settings)



-- STATE


{-| The state of an inline edit: the saved text, the text being edited, and
where the user is in the cycle of reading, editing, saving and failing. Make one
with `init`, keep it in your model and give it to `view` and `update`.
-}
type State
    = State Fields


type alias Fields =
    { id : String
    , value : String
    , draft : String

    -- the draft is what the user typed; until then it is the stored form of the
    -- value, and the editor shows it written for the kind and the language
    , typed : Bool
    , mode : Mode
    , error : Maybe String
    , pending : Maybe String
    , problem : Maybe Problem

    -- opened from a failure: the refused text, until the user types
    , refused : Maybe String

    -- `setValue` was called since the last save was sent: the application has the saved
    -- record, so what met a conflict can be sent again
    , reread : Bool

    -- the last save went well: "Saved" for screen readers, until editing starts again
    , justSaved : Bool
    }


type Mode
    = Reading
    | Editing
    | Saving
    | Failed


{-| Starts in reading mode with the given value. The first `String` is the DOM id
of the input shown while editing; it must be unique on the page. The second is
the value: the text, or for a `number`, `date` or `choice` its stored form
(`String.fromFloat`, `Date.toIso`, the option's `value`; `""` for none).

    InlineEdit.init "customer-name" "Ada Lovelace"

    InlineEdit.init "order-quantity" (String.fromFloat 12)

-}
init : String -> String -> State
init id initial =
    State
        { id = id
        , value = initial
        , draft = initial
        , typed = False
        , mode = Reading
        , error = Nothing
        , pending = Nothing
        , problem = Nothing
        , refused = Nothing
        , reread = False
        , justSaved = False
        }


{-| The saved text: the one the field started with, or the last one confirmed
with `saved` or put there with `setValue`. While the user is editing, or a save
is on its way, it is still the old text; see `pending`. For a `number`, `date`
or `choice` it is the stored form (`"1234.5"`, `"2026-12-24"`, `"shipped"`); `""`
is no value, and anything else is what `String.toFloat` or `Date.fromIso` read.
-}
value : State -> String
value (State state) =
    state.value


{-| Replaces the saved text (for a `number`, `date` or `choice`: its stored form,
such as `String.fromFloat 40` or `Date.toIso due`), for example after the record
was loaded again. In
reading mode the new text is shown at once. While the user is editing, the text
they typed stays in the editor and only the saved text changes: "Cancel" and
Escape go back to the new one. (When they have not changed anything yet, the
editor shows the new text too, so an Enter does not save the old one over it.)
While a save is on its way or has failed, the save goes on: `saved` still makes
`pending` the value, and "Cancel" goes back to the new text. After a conflict it also
says that you have the record as it is now, so "Try again" is offered (see `failed`).
-}
setValue : String -> State -> State
setValue text (State state) =
    case state.mode of
        Reading ->
            State { state | value = text, draft = text, typed = False, error = Nothing }

        Editing ->
            if state.refused == Just text then
                -- the refused text is the saved one now: nothing is left to refuse
                State { state | value = text, problem = Nothing, refused = Nothing }

            else if state.refused /= Nothing then
                -- the refused text, opened again, is what the user typed
                State { state | value = text, reread = True }

            else if not state.typed || state.draft == state.value then
                State { state | value = text, draft = text, typed = False }

            else
                State { state | value = text }

        Saving ->
            State { state | value = text, reread = True }

        Failed ->
            State { state | value = text, reread = True }


{-| Opens the editor from the application, as a click on the text does: for a
keyboard shortcut such as F2 on the row, or an "Edit" item in a menu. The `Cmd`
moves the focus into the input, so pass it on with `Cmd.map`. It does nothing
while the editor is open or a save is on its way. Do not call it for a field
that is `disabled`: its editor would open inert.

    EditNameClicked ->
        let
            ( customerName, cmd ) =
                InlineEdit.edit model.customerName
        in
        ( { model | customerName = customerName }, Cmd.map CustomerNameMsg cmd )

-}
edit : State -> ( State, Cmd Msg )
edit state =
    update StartEdit state


{-| `True` while the input is open for editing.

An editor that is taken off the page while the user is in it (a dialog that your code closes)
stays open with its text, and confirms it when it is drawn again; nothing is saved before that.

-}
isEditing : State -> Bool
isEditing (State state) =
    state.mode == Editing


{-| `True` from the moment a changed text is confirmed until `saved` or
`failed` is called, and again after the user chooses "Try again". Start the
save when this turns `True`: compare it before and after `update`.
-}
isSaving : State -> Bool
isSaving (State state) =
    state.mode == Saving


{-| `True` after `failed` until the user chooses "Try again" or "Cancel", or
clicks the text to correct it. The text is shown with the problem and the
buttons.
-}
isFailed : State -> Bool
isFailed (State state) =
    state.mode == Failed


{-| The text waiting to be saved: the confirmed text while `isSaving`, and after
a failure until the user cancels or opens the editor again. Otherwise `Nothing`.
For a `number`, `date` or `choice` it is the stored form: `Just "1234.5"`,
`Just "2026-12-24"`, `Just "shipped"`, or `Just ""` when the user emptied a field
that is not `required`, so give `""` a branch of its own (clear the value on the
backend, or call `failed`): a save that never answers stays "Saving ..." for good.
-}
pending : State -> Maybe String
pending (State state) =
    state.pending


{-| The save went well: the pending text (the stored form, for a `number`, `date`
or `choice`) is now the value, and the field is back
in reading mode. Call it when the backend answers. It does nothing when no save
is on its way, so a late answer cannot close an editor the user opened since.
-}
saved : State -> State
saved (State state) =
    if state.mode == Saving then
        let
            text =
                Maybe.withDefault state.value state.pending
        in
        State
            { state
                | value = text
                , draft = text
                , typed = False
                , mode = Reading
                , error = Nothing
                , pending = Nothing
                , problem = Nothing
                , justSaved = True
            }

    else
        State state


{-| The save failed. The text is shown with "Could not save." and the `title` of
the problem, followed by its `detail` when you gave one with `Remote.withDetail`
(the server's message for this field), a "Try again" button (which makes
`isSaving` `True` again, but only when `Remote.isRetryable` allows it: not for a
conflict or a validation problem, which would fail the same way) and a "Cancel"
button that goes back to the old value. A click on the text opens the editor
with the refused text and the message under it. The `Problem` is from
[Klar.Remote](Klar-Remote); make one from your own error with `Remote.problem`.
It does nothing when no save is on its way, like `saved`.

    InlineEdit.failed (Remote.problem Remote.network) model.customerName

A refusal that names the field:

    InlineEdit.failed
        (Remote.problem Remote.validation |> Remote.withDetail "This domain is blocked.")
        model.website
    -- "Could not save. The request was rejected: This domain is blocked."

After a conflict (`Remote.conflict`) the same text can be sent again once you have the
record as it is now. Keep its new version for the next save and give the field its saved
text with `setValue`, also when that text is the old one: the user then has "Try again",
which saves their text over it, and "Cancel", which takes the saved one.

    -- current : the record in the answer of the server
    { model
        | version = current.version
        , title =
            model.title
                |> InlineEdit.failed (Remote.problem Remote.conflict |> Remote.withDetail ("It is now " ++ current.title))
                |> InlineEdit.setValue current.title
    }

-}
failed : Problem -> State -> State
failed problem (State state) =
    if state.mode == Saving then
        State { state | mode = Failed, problem = Just problem }

    else
        State state



-- UPDATE


{-| What the user confirmed: the text as it is in the input, the value it stands
for in its stored form (the trimmed text, a number written with `String.fromFloat`,
an ISO date, an option's value), and the message of `validate` or of the kind for
it, worked out in the view where the rules and the language are known. No
function travels in a message.
-}
type alias Confirmation =
    { text : String
    , value : String
    , problem : Maybe String
    }


{-| The messages an inline edit sends: starting to edit, typing, confirming,
cancelling and the two buttons after a failure. `view` wraps them with the
function you give it; hand them to `update` when they come back.
-}
type Msg
    = StartEdit
    | Typed String
    | Confirm Confirmation
    | Leave Confirmation
    | Cancel
    | Retry
    | Discard
    | Noop


{-| Moves the field on after one of its messages. The `Cmd` moves the keyboard
focus (into the input when editing starts, back to the text when it ends), so
pass it on with `Cmd.map`. Compare `isSaving` before and after to find out when
to start a save.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    case msg of
        StartEdit ->
            case state.mode of
                Reading ->
                    ( State { state | mode = Editing, draft = state.value, typed = False, error = Nothing, justSaved = False }
                    , Internal.focus state.id Noop
                    )

                Failed ->
                    -- correct the refused text: it comes back with the problem under it
                    ( State
                        { state
                            | mode = Editing
                            , draft = Maybe.withDefault state.value state.pending
                            , typed = False
                            , pending = Nothing
                            , refused = state.pending
                            , error = Nothing
                            , justSaved = False
                        }
                    , Internal.focus state.id Noop
                    )

                _ ->
                    ( State state, Cmd.none )

        Typed text ->
            if state.mode == Editing then
                ( State { state | draft = text, typed = True, error = Nothing, problem = Nothing, refused = Nothing }, Cmd.none )

            else
                ( State state, Cmd.none )

        Confirm confirmed ->
            confirm True confirmed state

        Leave confirmed ->
            confirm False confirmed state

        Cancel ->
            if state.mode == Editing then
                ( State
                    { state
                        | mode = Reading
                        , draft = state.value
                        , typed = False
                        , error = Nothing
                        , pending = Nothing
                        , problem = Nothing
                        , refused = Nothing
                    }
                , Internal.focus (displayId state.id) Noop
                )

            else
                ( State state, Cmd.none )

        Retry ->
            case ( state.mode, state.pending ) of
                ( Failed, Just _ ) ->
                    -- the retry button goes away: keep focus on the text
                    ( State { state | mode = Saving, problem = Nothing, reread = False }
                    , Internal.focus (displayId state.id) Noop
                    )

                ( Failed, Nothing ) ->
                    -- nothing to send again
                    ( State { state | mode = Reading, draft = state.value, typed = False, problem = Nothing }
                    , Internal.focus (displayId state.id) Noop
                    )

                _ ->
                    ( State state, Cmd.none )

        Discard ->
            if state.mode == Failed then
                ( State { state | mode = Reading, draft = state.value, typed = False, pending = Nothing, problem = Nothing }
                , Internal.focus (displayId state.id) Noop
                )

            else
                ( State state, Cmd.none )

        Noop ->
            ( State state, Cmd.none )


{-| Confirms the text of the editor. Enter and the save button (`refocus`) give the
focus back to the text, as the editor goes away under it; leaving the field (Tab, a
click elsewhere) does not, so the focus stays where the user put it. A refused text
that was opened only to read the problem, and not changed, is not sent again: the
failure comes back as it was. An Enter on it sends it again only when "Try again" would
(`canRetry`).
-}
confirm : Bool -> Confirmation -> Fields -> ( State, Cmd Msg )
confirm refocus confirmed state =
    let
        candidate =
            confirmed.value

        focusBack =
            if refocus then
                Internal.focus (displayId state.id) Noop

            else
                Cmd.none

        unchangedFailure =
            case ( state.problem, state.refused ) of
                ( Just problem, Just text ) ->
                    if text == candidate then
                        Just problem

                    else
                        Nothing

                _ ->
                    Nothing

        sending =
            State
                { state
                    | mode = Saving
                    , draft = candidate
                    , typed = False
                    , pending = Just candidate
                    , error = Nothing
                    , problem = Nothing
                    , refused = Nothing
                    , reread = False
                }
    in
    if state.mode /= Editing then
        ( State state, Cmd.none )

    else
        case ( confirmed.problem, unchangedFailure ) of
            ( Just problem, _ ) ->
                ( State { state | draft = confirmed.text, typed = True, error = Just problem }, Cmd.none )

            ( Nothing, Just problem ) ->
                if refocus && canRetry state problem then
                    ( sending, focusBack )

                else
                    ( State { state | mode = Failed, pending = state.refused, refused = Nothing, error = Nothing }
                    , focusBack
                    )

            ( Nothing, Nothing ) ->
                if candidate == state.value then
                    ( State
                        { state
                            | mode = Reading
                            , draft = state.value
                            , typed = False
                            , error = Nothing
                            , pending = Nothing
                            , problem = Nothing
                            , refused = Nothing
                        }
                    , focusBack
                    )

                else
                    ( sending, focusBack )


{-| Whether the same text can go through the next time: the problem can go away by itself,
or it was a conflict and the application has the saved record since (`setValue`).
-}
canRetry : Fields -> Problem -> Bool
canRetry state problem =
    Remote.isRetryable problem || (Remote.kind problem == Remote.conflict && state.reread)


displayId : String -> String
displayId id =
    id ++ "-display"



-- ATTRIBUTES


{-| A setting of an inline edit. Make them with the functions below and pass a
list to `view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config -> Config)


type alias Config =
    { ariaLabel : Maybe String
    , placeholder : String
    , emptyText : Maybe String
    , maxLength : Maybe Int
    , validate : String -> Maybe String
    , multiline : Bool
    , disabled : Bool
    , locale : Locale
    , today : Maybe Date
    , kind : Kind
    , min : Maybe Float
    , max : Maybe Float
    , required : Bool
    }


{-| What the value is: the stored form and the editor follow from it.
-}
type Kind
    = Text
    | Number
    | Day
    | Choice (List (Select.Option String))


isText : Kind -> Bool
isText kind =
    case kind of
        Text ->
            True

        _ ->
            False


isNumber : Kind -> Bool
isNumber kind =
    case kind of
        Number ->
            True

        _ ->
            False


isDay : Kind -> Bool
isDay kind =
    case kind of
        Day ->
            True

        _ ->
            False


configure : List (Attribute msg) -> Config
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { ariaLabel = Nothing
        , placeholder = ""
        , emptyText = Nothing
        , maxLength = Nothing
        , validate = \_ -> Nothing
        , multiline = False
        , disabled = False
        , locale = Locale.default
        , today = Nothing
        , kind = Text
        , min = Nothing
        , max = Nothing
        , required = False
        }
        attributes


{-| The value is a number, such as a quantity or a price. The user types it in
the language of `settings` (`1,234.5` or `1234.5` in English, `1 234,5` in
Norwegian; the rules of [Klar.NumberInput](Klar-NumberInput)), and it is shown
the same way, with at most 10 decimals (the stored value keeps all of them, and
is not changed when the user confirms it untouched). The phone keyboard is the
numeric one only when `min` is zero or more, since it has no minus key. The state holds it as `String.fromFloat` writes it, so read it with
`String.toFloat`; an empty field is `""`. A text that is not a number keeps the
editor open with "Must be a number". Default: a text.

    InlineEdit.view QuantityMsg
        [ InlineEdit.ariaLabel "Quantity", InlineEdit.number, InlineEdit.min 1 ]
        model.quantity

-}
number : Attribute msg
number =
    Attribute (\config -> { config | kind = Number })


{-| The value is a calendar date ([Klar.Date](Klar-Date)), such as a due date.
It is shown long (`24 December 2026`, `24. desember 2026`) and edited as text
(`2026-12-24` in English, `24.12.2026` in Norwegian); the editor reads what the
date fields of Klar read (`24/12/2026`, `241226`, `+3` for in three days when
`settings` know today). The state holds it as `Date.toIso` writes it, so read it
with `Date.fromIso`; an empty field is `""`. A text that is not a date keeps the
editor open with "Invalid date". There is no calendar popup: for one, use
[Klar.DatePicker](Klar-DatePicker) in a form. Default: a text.
-}
date : Attribute msg
date =
    Attribute (\config -> { config | kind = Day })


{-| The value is one of these options ([Klar.Select](Klar-Select) options, the
same ones `Select`, `MultiSelect` and a form's choice fields take), such as the
status of an order. The state holds the option's value (`Select.optionValue`)
and people see its label (`Select.optionLabel`): the label is shown in reading
mode and the editor is a native `<select>` (the arrow keys and type-ahead of the
platform pick an option, Enter saves, Escape cancels). A disabled option
(`Select.disabledOption`) is a disabled `<option>`: it is shown when it is the
value, but cannot be picked. The description, group, icon and color of an option
are not shown. The values are text: an application with an id type of its own
makes them text with `Select.mapOption`.

A value that is none of the options (`""` before the first choice, or
`"archived"` from an older list) is shown as it is, or as `emptyText` when it is
empty, and the select starts on an extra first option with that value as its
text (empty for `""`), so nothing is picked for the user. That option goes away
once another is saved: to let people clear a choice, give an option of your own
with the value `""`, as below. Default: a text.

    InlineEdit.choice
        [ Select.option "" "No status"
        , Select.option "open" "Open"
        , Select.option "shipped" "Shipped"
        ]

-}
choice : List (Select.Option String) -> Attribute msg
choice options =
    Attribute (\config -> { config | kind = Choice options })


{-| An empty value is refused: confirming `""` keeps the editor open with
"Required" ("Må fylles ut"), for every kind, and the input is `aria-required`.
With it, `pending` of a `number` or a `date` is always one that `String.toFloat`
or `Date.fromIso` reads. Default: an empty value is accepted and saved as `""`.

    InlineEdit.view QuantityMsg
        [ InlineEdit.ariaLabel "Quantity", InlineEdit.number, InlineEdit.required ]
        model.quantity

-}
required : Attribute msg
required =
    Attribute (\config -> { config | required = True })


{-| The smallest `number` accepted; a smaller one keeps the editor open with
"Must be at least ...". Nothing is moved into range for the user. An empty field
is not checked against it: add `required` for that. Default: none. Only for a
`number`.
-}
min : Float -> Attribute msg
min bound =
    Attribute (\config -> { config | min = Just bound })


{-| The largest `number` accepted; a larger one keeps the editor open with "Must
be at most ...". An empty field is not checked against it. Default: none. Only
for a `number`.
-}
max : Float -> Attribute msg
max bound =
    Attribute (\config -> { config | max = Just bound })


{-| What the text is about, such as `"Customer name"`, for screen readers only:
it is the accessible name of the input, and part of the name of the text button
("Edit Customer name: Ada Lovelace", in the case it was given). Give every inline
edit one; the visible label, when there is one, is yours (a `DescriptionList`
term, a heading).
-}
ariaLabel : String -> Attribute msg
ariaLabel text =
    Attribute (\config -> { config | ariaLabel = Just text })


{-| Text shown inside the input while editing, when the input is empty. Default:
none.
-}
placeholder : String -> Attribute msg
placeholder text =
    Attribute (\config -> { config | placeholder = text })


{-| Shown in gray in reading mode when the text is empty. Default "Click to add"
(see `settings`).

    InlineEdit.emptyText "No reference"

-}
emptyText : String -> Attribute msg
emptyText text =
    Attribute (\config -> { config | emptyText = Just text })


{-| Limits the text to this many characters (the HTML `maxlength` of the input).
There is no counter. Default: no limit. Only for a text.
-}
maxLength : Int -> Attribute msg
maxLength n =
    Attribute (\config -> { config | maxLength = Just n })


{-| Checked when the user confirms, with the text trimmed (for a `number`,
`date` or `choice`: the stored form, `""` when empty, after the value was read).
Return `Just message`
to keep the input open and show the message under it (it goes away when the user
types again), or `Nothing` to go on and save. Default: every text is accepted.

    InlineEdit.validate
        (Validate.run Locale.en
            (Validate.all [ Validate.required, Validate.maxLength 60 ])
        )

-}
validate : (String -> Maybe String) -> Attribute msg
validate check =
    Attribute (\config -> { config | validate = check })


{-| The text has several lines, such as a note or a description. The editor is a
text area: Enter starts a new line, Ctrl+Enter (Cmd+Enter on a Mac) saves, Escape
cancels and leaving the field saves, as in a single line. In reading mode the line
breaks are kept. Default: a single line. Only for a text: a `number`, `date` or
`choice` ignores it.

    InlineEdit.view NoteMsg
        [ InlineEdit.ariaLabel "Delivery note", InlineEdit.multiline ]
        model.deliveryNote

-}
multiline : Attribute msg
multiline =
    Attribute (\config -> { config | multiline = True })


{-| While `True` the text cannot be edited: no pencil, and a click does nothing.
It stays the same button, marked `aria-disabled` and out of the Tab order, so a
field that becomes disabled while it has the focus keeps it. Default `False`.

If the field becomes disabled while the input is open, the input stays on the
screen with the text typed so far, but it is inert. It is read-only, it is no
longer handled (leaving it, Enter, Escape and the two buttons do nothing), so
nothing is saved and nothing is cancelled. Editing goes on where it stopped when
the field is enabled again. The "Try again" and "Cancel" buttons after a failed
save are inactive as well while it is disabled.

-}
disabled : Bool -> Attribute msg
disabled flag =
    Attribute (\config -> { config | disabled = flag })


{-| The settings of the application (`Klar.Settings`), which give the language of the built-in text: "Click to add", the accessible name "Edit
...", the "Save" and "Cancel" buttons, "Saving ...", "Saved", "Could not save."
and "Try again". Default `Locale.default`, which is English. Texts you pass in
yourself are shown as they are. The language also says how a `number` and a
`date` are written and read, and today (when the settings know the time) lets a
`date` be typed as `+3` or `-7`.
-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | locale = Settings.locale given, today = Settings.today given })



-- VIEW


{-| The text, which turns into an input when the user clicks it. The first
argument wraps the field's own messages in one of yours, and the state comes
last.

    InlineEdit.view CustomerNameMsg
        [ InlineEdit.ariaLabel "Customer name"
        , InlineEdit.emptyText "No name yet"
        ]
        model.customerName

-}
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
view toMsg attributes (State state) =
    let
        config =
            configure attributes
    in
    Html.div
        [ Internal.cls
            [ "klar-inline-edit"
            , case state.mode of
                Reading ->
                    ""

                Editing ->
                    "klar-inline-edit--editing"

                Saving ->
                    "klar-inline-edit--saving"

                Failed ->
                    "klar-inline-edit--failed"
            ]
        ]
        -- The live region is the first child in every mode, so it is never made
        -- again and what it says is announced.
        (viewAnnouncement config state
            :: (case state.mode of
                    Reading ->
                        [ viewDisplay toMsg config state state.value ]

                    Editing ->
                        viewEditor toMsg config state

                    Saving ->
                        [ viewDisplay toMsg config state (Maybe.withDefault state.value state.pending)
                        , Html.span
                            [ Internal.cls [ "klar-inline-edit__saving" ]
                            , Attr.attribute "aria-hidden" "true"
                            ]
                            [ Html.span [ Internal.cls [ "klar-spinner", "klar-spinner--sm" ] ] []
                            , Html.text (savingText config.locale)
                            ]
                        ]

                    Failed ->
                        viewFailure toMsg config state
               )
        )


{-| "Saving ..." while a save is on its way and "Saved" after it, for screen
readers, the failure when the save did not work, and while editing the message
under the input (`required`, "Must be a number", `validate`): one region that is
drawn in every mode, so the messages shown elsewhere are not regions of their own.
The same message twice in a row (a second Enter) is not announced again, because
the region's text does not change; the input keeps it in `aria-describedby`.
-}
viewAnnouncement : Config -> Fields -> Html msg
viewAnnouncement config state =
    Html.span
        [ Internal.cls [ "klar-sr-only" ]
        , Attr.attribute "role" "status"
        ]
        [ Html.text
            (case state.mode of
                Saving ->
                    savingText config.locale

                Reading ->
                    if state.justSaved then
                        Locale.pick config.locale { nb = "Lagret", en = "Saved" }

                    else
                        ""

                Failed ->
                    failureMessage config state

                Editing ->
                    -- the message of `validate` or of the kind ("Must be a
                    -- number"), announced as it appears under the input
                    Maybe.withDefault "" state.error
            )
        ]


savingText : Locale -> String
savingText lang =
    Locale.pick lang { nb = "Lagrer ...", en = "Saving ..." }


{-| The text as a button that starts editing. While saving it stays (inactive)
in the same place, so keyboard focus is not lost when the input closes: Enter in
the input moves focus here, and it stays here through `saved` and `failed`.
After a failed save a click opens the editor again. While disabled it is the
same button, inactive and out of the Tab order, so it keeps the focus it has.
-}
viewDisplay : (Msg -> msg) -> Config -> Fields -> String -> Html msg
viewDisplay toMsg config state stored =
    let
        text =
            displayText config stored

        active =
            not config.disabled && (state.mode == Reading || state.mode == Failed)

        accessibleName =
            Locale.pick config.locale { nb = "Rediger", en = "Edit" }
                ++ (case config.ariaLabel of
                        Just name ->
                            " " ++ name

                        Nothing ->
                            ""
                   )
                ++ ": "
                ++ (if text == "" then
                        emptyLabel config

                    else
                        text
                   )
    in
    Html.button
        [ Internal.cls
            [ "klar-inline-edit__display"
            , if config.disabled then
                "klar-inline-edit__display--disabled"

              else if active then
                ""

              else
                "klar-inline-edit__display--busy"
            ]
        , Attr.type_ "button"
        , Attr.id (displayId state.id)
        , Attr.attribute "aria-label" accessibleName
        , if active then
            Events.onClick (toMsg StartEdit)

          else
            Attr.attribute "aria-disabled" "true"
        , Internal.attrIf config.disabled (Attr.tabindex -1)
        ]
        [ staticText config text
        , Internal.viewIf active
            (Html.span [ Internal.cls [ "klar-inline-edit__pencil" ], Attr.attribute "aria-hidden" "true" ]
                [ Icon.view Icon.edit ]
            )
        ]


staticText : Config -> String -> Html msg
staticText config text =
    if text == "" then
        Html.span [ Internal.cls [ "klar-inline-edit__text", "klar-inline-edit__text--empty" ] ]
            [ Html.text (emptyLabel config) ]

    else
        Html.span
            [ Internal.cls
                [ "klar-inline-edit__text"
                , if config.multiline then
                    "klar-inline-edit__text--multiline"

                  else
                    ""
                ]
            ]
            [ Html.text text ]


{-| A stored value as people read it: a number and a date in the language, an
option by its label. A value that cannot be read for its kind is shown as it is.
-}
displayText : Config -> String -> String
displayText config stored =
    case config.kind of
        Text ->
            stored

        Number ->
            String.toFloat stored
                |> Maybe.map (formatNumber config.locale)
                |> Maybe.withDefault stored

        Day ->
            Date.fromIso stored
                |> Maybe.map (Format.dateLong config.locale)
                |> Maybe.withDefault stored

        Choice options ->
            options
                |> List.filter (\option -> Option.value option == stored)
                |> List.head
                |> Maybe.map Option.label
                |> Maybe.withDefault stored


{-| A stored value as the editor starts with it: a number and a date written so
that they are read back the same in the language.
-}
editText : Config -> String -> String
editText config stored =
    case config.kind of
        Number ->
            String.toFloat stored
                |> Maybe.map (formatNumber config.locale)
                |> Maybe.withDefault stored

        Day ->
            Date.fromIso stored
                |> Maybe.map (Format.date config.locale)
                |> Maybe.withDefault stored

        _ ->
            stored


formatNumber : Locale -> Float -> String
formatNumber lang n =
    Format.decimalUpTo lang 10 n


{-| The text in the editor: what the user typed, or the value written for them.
-}
draftText : Config -> Fields -> String
draftText config state =
    if state.typed then
        state.draft

    else
        editText config state.draft


emptyLabel : Config -> String
emptyLabel config =
    config.emptyText
        |> Maybe.withDefault (Locale.pick config.locale { nb = "Klikk for å legge til", en = "Click to add" })


{-| What the user confirms, with the message of `required`, of the kind or of
`validate` for it. A text the user has not touched (the editor still shows the
stored value as it was written for them) confirms the stored value itself, never
the value read back from what was shown: `0.30000000000000004` shown as `0.3`,
`"12.50"` shown as `12.5`, or a stored text that does not read as its kind, would
otherwise be saved changed although the user changed nothing.
-}
confirmation : Config -> Fields -> String -> Confirmation
confirmation config state text =
    let
        trimmed =
            String.trim text

        checked stored =
            if config.required && String.trim stored == "" then
                { text = text, value = stored, problem = Just (Locale.pick config.locale { nb = "Må fylles ut", en = "Required" }) }

            else
                { text = text, value = stored, problem = config.validate stored }

        refused message =
            { text = text, value = trimmed, problem = Just message }
    in
    if not state.typed && text == editText config state.draft then
        checked state.draft

    else
        case config.kind of
            Text ->
                checked trimmed

            Choice _ ->
                checked text

            Number ->
                if trimmed == "" then
                    checked ""

                else
                    case Number.read config.locale trimmed of
                        Err failure ->
                            refused
                                (Number.failureText config.locale failure
                                    |> Maybe.withDefault (Locale.pick config.locale { nb = "Må være et tall", en = "Must be a number" })
                                )

                        Ok n ->
                            case rangeProblem config n of
                                Just message ->
                                    refused message

                                Nothing ->
                                    checked (String.fromFloat n)

            Day ->
                case
                    Parse.date
                        { locale = config.locale
                        , today = config.today
                        , min = Nothing
                        , max = Nothing
                        , isDisabled = \_ -> False
                        }
                        text
                of
                    Err problem ->
                        refused (Parse.message config.locale problem)

                    Ok Nothing ->
                        checked ""

                    Ok (Just day) ->
                        checked (Date.toIso day)


{-| A number outside `min` and `max`, in the words of `Klar.NumberInput`.
-}
rangeProblem : Config -> Float -> Maybe String
rangeProblem config n =
    let
        show bound =
            formatNumber config.locale bound
    in
    case ( config.min, config.max ) of
        ( Just low, _ ) ->
            if n < low then
                Just (Locale.pick config.locale { nb = "Må være minst " ++ show low, en = "Must be at least " ++ show low })

            else
                rangeProblem { config | min = Nothing } n

        ( Nothing, Just high ) ->
            if n > high then
                Just (Locale.pick config.locale { nb = "Må være høyst " ++ show high, en = "Must be at most " ++ show high })

            else
                Nothing

        ( Nothing, Nothing ) ->
            Nothing


viewEditor : (Msg -> msg) -> Config -> Fields -> List (Html msg)
viewEditor toMsg config state =
    let
        errorId =
            state.id ++ "-error"

        saveLabel =
            Locale.pick config.locale { nb = "Lagre", en = "Save" }

        cancelLabel =
            Locale.pick config.locale { nb = "Avbryt", en = "Cancel" }

        -- the message of `validate`, or else the problem of the save that failed
        -- (the editor was opened again to correct the refused text)
        message =
            case state.error of
                Just text ->
                    Just text

                Nothing ->
                    Maybe.map (\problem -> couldNotSave config.locale ++ failureText config.locale problem) state.problem

        -- An editor that is already open when the field becomes disabled is
        -- inert: the input is read-only, not disabled (a disabled input that has
        -- the focus drops it to the page), and nothing is handled any more, so
        -- leaving it, Enter, Escape and the buttons save and cancel nothing. The
        -- text typed so far stays, and editing goes on when it is enabled again.
        active =
            not config.disabled

        editorText =
            draftText config state

        textKind =
            isText config.kind

        isChoice =
            case config.kind of
                Choice _ ->
                    True

                _ ->
                    False
    in
    [ Html.div
        [ Internal.cls
            [ "klar-input"
            , "klar-input--sm"
            , "klar-inline-edit__box"
            , if message /= Nothing then
                "klar-input--invalid"

              else
                ""
            , if config.disabled then
                "klar-input--disabled"

              else
                ""
            , if textKind && config.multiline then
                "klar-inline-edit__box--multiline"

              else
                ""
            ]
        ]
        [ (case config.kind of
            Choice options ->
                \attributes _ -> Html.select attributes (viewOptions options editorText)

            Text ->
                if config.multiline then
                    Html.textarea

                else
                    Html.input

            _ ->
                Html.input
          )
            [ Internal.cls
                [ "klar-input__control"
                , case config.kind of
                    Choice _ ->
                        "klar-inline-edit__select"

                    Text ->
                        if config.multiline then
                            "klar-inline-edit__textarea"

                        else
                            ""

                    _ ->
                        ""
                ]
            , if textKind && config.multiline then
                Attr.rows 3

              else
                Internal.attrIf (not isChoice) (Attr.type_ "text")
            , -- The numeric keypad of an iPhone has no minus key: only a number
              -- that cannot be negative gets it.
              Internal.attrIf (isNumber config.kind && Maybe.withDefault False (Maybe.map (\low -> low >= 0) config.min))
                (Attr.attribute "inputmode" "decimal")
            , Internal.attrIf config.required (Attr.attribute "aria-required" "true")
            , Attr.id state.id
            , Attr.value editorText
            , if isDay config.kind && config.placeholder == "" then
                Attr.placeholder (Locale.pick config.locale { nb = "dd.mm.åååå", en = "yyyy-mm-dd" })

              else
                Internal.attrIf (not isChoice) (Attr.placeholder config.placeholder)
            , Internal.attrIf textKind (Internal.attrMaybe Attr.maxlength config.maxLength)
            , Internal.attrMaybe (Attr.attribute "aria-label") config.ariaLabel
            , Internal.attrIf (message /= Nothing) (Attr.attribute "aria-invalid" "true")
            , Internal.attrIf (message /= Nothing) (Attr.attribute "aria-describedby" errorId)
            , Internal.attrIf config.disabled (Attr.attribute "aria-disabled" "true")
            , Internal.attrIf (not isChoice) (Attr.readonly config.disabled)

            -- `readonly` means nothing to a select (and `disabled` would drop its
            -- focus), so an inert select refuses the mouse and every key but Tab:
            -- what it shows stays what the state holds.
            , Internal.attrIf (isChoice && config.disabled) (Internal.onMouseDownPrevent (toMsg Noop))
            , Internal.attrIf (isChoice && config.disabled)
                (Event.preventDefaultOn "keydown"
                    (Decode.field "key" Decode.string
                        |> Decode.andThen
                            (\pressed ->
                                if pressed == "Tab" then
                                    Decode.fail "Tab moves on"

                                else
                                    Decode.succeed ( toMsg Noop, True )
                            )
                    )
                )
            , Attr.attribute "autocomplete" "off"
            , Internal.attrIf active (Events.onInput (\text -> toMsg (Typed text)))
            , Internal.attrIf active (Event.onBlur (blurDecoder toMsg config state))
            , Internal.attrIf active (Event.preventDefaultOn "keydown" (keyDecoder toMsg config state))
            ]
            []
        , Html.button
            [ Internal.cls [ "klar-inline-edit__action", "klar-inline-edit__action--save" ]
            , Attr.type_ "button"
            , Attr.tabindex -1
            , Attr.attribute "aria-label" saveLabel
            , Attr.title saveLabel
            , Attr.disabled config.disabled
            , Internal.onMouseDownPrevent (toMsg Noop)
            , Internal.attrIf active (Events.onClick (toMsg (Confirm (confirmation config state editorText))))
            ]
            [ Icon.view Icon.check ]
        , Html.button
            [ Internal.cls [ "klar-inline-edit__action" ]
            , Attr.type_ "button"
            , Attr.tabindex -1
            , Attr.attribute "aria-label" cancelLabel
            , Attr.title cancelLabel
            , Attr.disabled config.disabled
            , Internal.onMouseDownPrevent (toMsg Noop)
            , Internal.attrIf active (Events.onClick (toMsg Cancel))
            ]
            [ Icon.view Icon.close ]
        , Internal.viewIf (active && state.error == Nothing)
            (Focus.watch ((==) state.id) (toMsg (Leave (confirmation config state editorText))))
        ]
    , case message of
        Just text ->
            Html.p
                [ Internal.cls [ "klar-field__error", "klar-inline-edit__error" ]
                , Attr.id errorId
                ]
                [ Html.text text ]

        Nothing ->
            Html.text ""
    ]


viewFailure : (Msg -> msg) -> Config -> Fields -> List (Html msg)
viewFailure toMsg config state =
    let
        -- A validation problem fails the same way again, and so does a conflict until the
        -- application has the saved record.
        retryable =
            state.problem |> Maybe.map (canRetry state) |> Maybe.withDefault True
    in
    [ viewDisplay toMsg config state (Maybe.withDefault state.value state.pending)
    , Html.div
        [ Internal.cls [ "klar-inline-edit__failure" ] ]
        [ Html.span [ Internal.cls [ "klar-inline-edit__failure-icon" ] ] [ Icon.view Icon.errorCircle ]
        , Html.span [ Internal.cls [ "klar-inline-edit__failure-text" ] ]
            [ Html.text (failureMessage config state) ]
        , if retryable then
            Button.view [ Button.small, Button.disabled config.disabled, Button.onClick (toMsg Retry) ]
                (Locale.pick config.locale { nb = "Prøv igjen", en = "Try again" })

          else
            Html.text ""
        , Button.view [ Button.small, Button.ghost, Button.disabled config.disabled, Button.onClick (toMsg Discard) ]
            (Locale.pick config.locale { nb = "Avbryt", en = "Cancel" })
        ]
    ]


failureMessage : Config -> Fields -> String
failureMessage config state =
    couldNotSave config.locale
        ++ (state.problem |> Maybe.map (failureText config.locale) |> Maybe.withDefault "")


couldNotSave : Locale -> String
couldNotSave lang =
    Locale.pick lang { nb = "Kunne ikke lagre. ", en = "Could not save. " }


{-| The title of the problem, and its detail after a colon when the application
gave one of its own (`Remote.withDetail`), such as the server's message for this
field. The ready-made detail of a kind is left out: it would only repeat the title.
-}
failureText : Locale -> Problem -> String
failureText lang problem =
    let
        own =
            Remote.detail lang problem

        standard =
            Remote.detail lang (Remote.problem (Remote.kind problem))
    in
    case own of
        Just text ->
            if own /= standard && String.trim text /= "" then
                Remote.title lang problem ++ ": " ++ text

            else
                Remote.title lang problem

        Nothing ->
            Remote.title lang problem


{-| Enter confirms and Escape cancels; both are handled here, so their default is
prevented (no form is submitted, and a dialog around the field that respects
`defaultPrevented` stays open). In a `multiline` text a plain Enter is a new line,
and Ctrl+Enter or Cmd+Enter confirms. The text comes from the input itself, so an
Enter pressed before the next frame confirms what is in it. The key that ends an IME
composition is left to the input method.
-}
keyDecoder : (Msg -> msg) -> Config -> Fields -> Decode.Decoder ( msg, Bool )
keyDecoder toMsg config state =
    Composition.unlessComposing
        (Decode.map2 Tuple.pair Internal.keyEvent (textDecoder config state)
            |> Decode.andThen
                (\( event, text ) ->
                    let
                        command =
                            event.ctrl || event.meta
                    in
                    case event.key of
                        "Enter" ->
                            if event.alt || command /= (config.multiline && isText config.kind) then
                                -- a new line in a text area, or a key of the browser
                                Decode.fail "not for the field"

                            else
                                Decode.succeed ( toMsg (Confirm (confirmation config state text)), True )

                        "Escape" ->
                            if event.alt || command then
                                Decode.fail "modifier"

                            else
                                Decode.succeed ( toMsg Cancel, True )

                        _ ->
                            Decode.fail "unhandled key"
                )
        )


{-| Leaving the field confirms it, and the focus stays where the user put it (the
next control after a Tab, the input they clicked). When the whole window loses the
focus (the user switches to another one), the input is still the focused element of
its page, and nothing happens: the user comes back to the open editor.
-}
blurDecoder : (Msg -> msg) -> Config -> Fields -> Decode.Decoder msg
blurDecoder toMsg config state =
    Decode.map2 Tuple.pair
        (textDecoder config state)
        (Decode.oneOf
            [ Decode.at [ "target", "ownerDocument", "activeElement", "id" ] Decode.string
            , Decode.succeed ""
            ]
        )
        |> Decode.andThen
            (\( text, focused ) ->
                if focused == state.id then
                    Decode.fail "the window was left"

                else
                    Decode.succeed (toMsg (Leave (confirmation config state text)))
            )


{-| The text in the input, read from the input itself; the text of the last
render when the event has none.
-}
textDecoder : Config -> Fields -> Decode.Decoder String
textDecoder config state =
    Decode.oneOf [ Decode.at [ "target", "value" ] Decode.string, Decode.succeed (draftText config state) ]


{-| The options of a `choice` editor, with an empty first option when the text
is none of them, so the select does not show (and save) a choice nobody made.
-}
viewOptions : List (Select.Option String) -> String -> List (Html msg)
viewOptions options current =
    let
        known =
            List.any (\option -> Option.value option == current) options
    in
    (if known then
        []

     else
        [ Html.option [ Attr.value current, Attr.selected True ] [ Html.text current ] ]
    )
        ++ List.map
            (\option ->
                Html.option
                    [ Attr.value (Option.value option)
                    , Attr.selected (Option.value option == current)
                    , Internal.attrIf (Option.isDisabled option) (Attr.disabled True)
                    ]
                    [ Html.text (Option.label option) ]
            )
            options
