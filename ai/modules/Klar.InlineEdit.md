# Klar.InlineEdit

Click-to-edit text, number, date or choice.

Import: `import Klar.InlineEdit as InlineEdit` | Group: Inputs

Types: `Msg`, `State`, `Attribute`

## Signatures

```elm
-- View
type Attribute msg  -- opaque: no constructors are exposed
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg

-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> String -> State
update : Msg -> State -> ( State, Cmd Msg )

-- Reading the state
value : State -> String
isEditing : State -> Bool
isSaving : State -> Bool
isFailed : State -> Bool
pending : State -> Maybe String

-- Saving and changing it from the application
saved : State -> State
failed : Remote.Problem -> State -> State
setValue : String -> State -> State
edit : State -> ( State, Cmd Msg )

-- Kinds of value
number : Attribute msg
date : Attribute msg
choice : List (Select.Option String) -> Attribute msg

-- Name and texts
ariaLabel : String -> Attribute msg
placeholder : String -> Attribute msg
emptyText : String -> Attribute msg

-- Rules
required : Attribute msg
validate : (String -> Maybe String) -> Attribute msg
maxLength : Int -> Attribute msg
min : Float -> Attribute msg
max : Float -> Attribute msg

-- Behavior
multiline : Attribute msg
disabled : Bool -> Attribute msg

-- Language
settings : Settings.Settings -> Attribute msg
```

## Documentation

Click-to-edit text, number, date or choice. In reading mode it looks like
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
`pending`) or `failed` with a [Klar.Remote](Klar.Remote.md) `Problem`: the text is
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

**In a table.** A cell of [Klar.Table](Klar.Table.md) cuts what is wider than its column.
Give the column `Table.wrap` when `InlineEdit.view` stands in a `Table.cell`, or the
message of a refused text and its buttons are cut off at the edge of the column.

**No field wrapper.** Unlike most inputs, this one is not built on the field
wrapper ([Klar.Field](Klar.Field.md)), so it has no visible label, hint, required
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
    `Date.fromIso` ([Klar.Date](Klar.Date.md)); shown as `24 December 2026` (en) or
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

## View

### `Attribute`

```elm
type Attribute msg  -- opaque: no constructors are exposed
```

A setting of an inline edit. Make them with the functions below and pass a
list to `view`; later attributes win over earlier ones.

### `view`

```elm
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
```

The text, which turns into an input when the user clicks it. The first
argument wraps the field's own messages in one of yours, and the state comes
last.

    InlineEdit.view CustomerNameMsg
        [ InlineEdit.ariaLabel "Customer name"
        , InlineEdit.emptyText "No name yet"
        ]
        model.customerName

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

The state of an inline edit: the saved text, the text being edited, and
where the user is in the cycle of reading, editing, saving and failing. Make one
with `init`, keep it in your model and give it to `view` and `update`.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

The messages an inline edit sends: starting to edit, typing, confirming,
cancelling and the two buttons after a failure. `view` wraps them with the
function you give it; hand them to `update` when they come back.

### `init`

```elm
init : String -> String -> State
```

Starts in reading mode with the given value. The first `String` is the DOM id
of the input shown while editing; it must be unique on the page. The second is
the value: the text, or for a `number`, `date` or `choice` its stored form
(`String.fromFloat`, `Date.toIso`, the option's `value`; `""` for none).

    InlineEdit.init "customer-name" "Ada Lovelace"

    InlineEdit.init "order-quantity" (String.fromFloat 12)

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Moves the field on after one of its messages. The `Cmd` moves the keyboard
focus (into the input when editing starts, back to the text when it ends), so
pass it on with `Cmd.map`. Compare `isSaving` before and after to find out when
to start a save.

## Reading the state

### `value`

```elm
value : State -> String
```

The saved text: the one the field started with, or the last one confirmed
with `saved` or put there with `setValue`. While the user is editing, or a save
is on its way, it is still the old text; see `pending`. For a `number`, `date`
or `choice` it is the stored form (`"1234.5"`, `"2026-12-24"`, `"shipped"`); `""`
is no value, and anything else is what `String.toFloat` or `Date.fromIso` read.

### `isEditing`

```elm
isEditing : State -> Bool
```

`True` while the input is open for editing.

An editor that is taken off the page while the user is in it (a dialog that your code closes)
stays open with its text, and confirms it when it is drawn again; nothing is saved before that.

### `isSaving`

```elm
isSaving : State -> Bool
```

`True` from the moment a changed text is confirmed until `saved` or
`failed` is called, and again after the user chooses "Try again". Start the
save when this turns `True`: compare it before and after `update`.

### `isFailed`

```elm
isFailed : State -> Bool
```

`True` after `failed` until the user chooses "Try again" or "Cancel", or
clicks the text to correct it. The text is shown with the problem and the
buttons.

### `pending`

```elm
pending : State -> Maybe String
```

The text waiting to be saved: the confirmed text while `isSaving`, and after
a failure until the user cancels or opens the editor again. Otherwise `Nothing`.
For a `number`, `date` or `choice` it is the stored form: `Just "1234.5"`,
`Just "2026-12-24"`, `Just "shipped"`, or `Just ""` when the user emptied a field
that is not `required`, so give `""` a branch of its own (clear the value on the
backend, or call `failed`): a save that never answers stays "Saving ..." for good.

## Saving and changing it from the application

### `saved`

```elm
saved : State -> State
```

The save went well: the pending text (the stored form, for a `number`, `date`
or `choice`) is now the value, and the field is back
in reading mode. Call it when the backend answers. It does nothing when no save
is on its way, so a late answer cannot close an editor the user opened since.

### `failed`

```elm
failed : Remote.Problem -> State -> State
```

The save failed. The text is shown with "Could not save." and the `title` of
the problem, followed by its `detail` when you gave one with `Remote.withDetail`
(the server's message for this field), a "Try again" button (which makes
`isSaving` `True` again, but only when `Remote.isRetryable` allows it: not for a
conflict or a validation problem, which would fail the same way) and a "Cancel"
button that goes back to the old value. A click on the text opens the editor
with the refused text and the message under it. The `Problem` is from
[Klar.Remote](Klar.Remote.md); make one from your own error with `Remote.problem`.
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

### `setValue`

```elm
setValue : String -> State -> State
```

Replaces the saved text (for a `number`, `date` or `choice`: its stored form,
such as `String.fromFloat 40` or `Date.toIso due`), for example after the record
was loaded again. In
reading mode the new text is shown at once. While the user is editing, the text
they typed stays in the editor and only the saved text changes: "Cancel" and
Escape go back to the new one. (When they have not changed anything yet, the
editor shows the new text too, so an Enter does not save the old one over it.)
While a save is on its way or has failed, the save goes on: `saved` still makes
`pending` the value, and "Cancel" goes back to the new text. After a conflict it also
says that you have the record as it is now, so "Try again" is offered (see `failed`).

### `edit`

```elm
edit : State -> ( State, Cmd Msg )
```

Opens the editor from the application, as a click on the text does: for a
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

## Kinds of value

### `number`

```elm
number : Attribute msg
```

The value is a number, such as a quantity or a price. The user types it in
the language of `settings` (`1,234.5` or `1234.5` in English, `1 234,5` in
Norwegian; the rules of [Klar.NumberInput](Klar.NumberInput.md)), and it is shown
the same way, with at most 10 decimals (the stored value keeps all of them, and
is not changed when the user confirms it untouched). The phone keyboard is the
numeric one only when `min` is zero or more, since it has no minus key. The state holds it as `String.fromFloat` writes it, so read it with
`String.toFloat`; an empty field is `""`. A text that is not a number keeps the
editor open with "Must be a number". Default: a text.

    InlineEdit.view QuantityMsg
        [ InlineEdit.ariaLabel "Quantity", InlineEdit.number, InlineEdit.min 1 ]
        model.quantity

### `date`

```elm
date : Attribute msg
```

The value is a calendar date ([Klar.Date](Klar.Date.md)), such as a due date.
It is shown long (`24 December 2026`, `24. desember 2026`) and edited as text
(`2026-12-24` in English, `24.12.2026` in Norwegian); the editor reads what the
date fields of Klar read (`24/12/2026`, `241226`, `+3` for in three days when
`settings` know today). The state holds it as `Date.toIso` writes it, so read it
with `Date.fromIso`; an empty field is `""`. A text that is not a date keeps the
editor open with "Invalid date". There is no calendar popup: for one, use
[Klar.DatePicker](Klar.DatePicker.md) in a form. Default: a text.

### `choice`

```elm
choice : List (Select.Option String) -> Attribute msg
```

The value is one of these options ([Klar.Select](Klar.Select.md) options, the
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

## Name and texts

### `ariaLabel`

```elm
ariaLabel : String -> Attribute msg
```

What the text is about, such as `"Customer name"`, for screen readers only:
it is the accessible name of the input, and part of the name of the text button
("Edit Customer name: Ada Lovelace", in the case it was given). Give every inline
edit one; the visible label, when there is one, is yours (a `DescriptionList`
term, a heading).

### `placeholder`

```elm
placeholder : String -> Attribute msg
```

Text shown inside the input while editing, when the input is empty. Default:
none.

### `emptyText`

```elm
emptyText : String -> Attribute msg
```

Shown in gray in reading mode when the text is empty. Default "Click to add"
(see `settings`).

    InlineEdit.emptyText "No reference"

## Rules

### `required`

```elm
required : Attribute msg
```

An empty value is refused: confirming `""` keeps the editor open with
"Required" ("Må fylles ut"), for every kind, and the input is `aria-required`.
With it, `pending` of a `number` or a `date` is always one that `String.toFloat`
or `Date.fromIso` reads. Default: an empty value is accepted and saved as `""`.

    InlineEdit.view QuantityMsg
        [ InlineEdit.ariaLabel "Quantity", InlineEdit.number, InlineEdit.required ]
        model.quantity

### `validate`

```elm
validate : (String -> Maybe String) -> Attribute msg
```

Checked when the user confirms, with the text trimmed (for a `number`,
`date` or `choice`: the stored form, `""` when empty, after the value was read).
Return `Just message`
to keep the input open and show the message under it (it goes away when the user
types again), or `Nothing` to go on and save. Default: every text is accepted.

    InlineEdit.validate
        (Validate.run Locale.en
            (Validate.all [ Validate.required, Validate.maxLength 60 ])
        )

### `maxLength`

```elm
maxLength : Int -> Attribute msg
```

Limits the text to this many characters (the HTML `maxlength` of the input).
There is no counter. Default: no limit. Only for a text.

### `min`

```elm
min : Float -> Attribute msg
```

The smallest `number` accepted; a smaller one keeps the editor open with
"Must be at least ...". Nothing is moved into range for the user. An empty field
is not checked against it: add `required` for that. Default: none. Only for a
`number`.

### `max`

```elm
max : Float -> Attribute msg
```

The largest `number` accepted; a larger one keeps the editor open with "Must
be at most ...". An empty field is not checked against it. Default: none. Only
for a `number`.

## Behavior

### `multiline`

```elm
multiline : Attribute msg
```

The text has several lines, such as a note or a description. The editor is a
text area: Enter starts a new line, Ctrl+Enter (Cmd+Enter on a Mac) saves, Escape
cancels and leaving the field saves, as in a single line. In reading mode the line
breaks are kept. Default: a single line. Only for a text: a `number`, `date` or
`choice` ignores it.

    InlineEdit.view NoteMsg
        [ InlineEdit.ariaLabel "Delivery note", InlineEdit.multiline ]
        model.deliveryNote

### `disabled`

```elm
disabled : Bool -> Attribute msg
```

While `True` the text cannot be edited: no pencil, and a click does nothing.
It stays the same button, marked `aria-disabled` and out of the Tab order, so a
field that becomes disabled while it has the focus keeps it. Default `False`.

If the field becomes disabled while the input is open, the input stays on the
screen with the text typed so far, but it is inert. It is read-only, it is no
longer handled (leaving it, Enter, Escape and the two buttons do nothing), so
nothing is saved and nothing is cancelled. Editing goes on where it stopped when
the field is enabled again. The "Try again" and "Cancel" buttons after a failed
save are inactive as well while it is disabled.

## Language

### `settings`

```elm
settings : Settings.Settings -> Attribute msg
```

The settings of the application (`Klar.Settings`), which give the language of the built-in text: "Click to add", the accessible name "Edit
...", the "Save" and "Cancel" buttons, "Saving ...", "Saved", "Could not save."
and "Try again". Default `Locale.default`, which is English. Texts you pass in
yourself are shown as they are. The language also says how a `number` and a
`date` are written and read, and today (when the settings know the time) lets a
`date` be typed as `+3` or `-7`.
