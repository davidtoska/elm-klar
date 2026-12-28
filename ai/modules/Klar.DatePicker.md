# Klar.DatePicker

A date field: type the date or pick it in a calendar.

Import: `import Klar.DatePicker as DatePicker` | Group: Date and time

Types: `Msg`, `State`, `Attribute`

## Signatures

```elm
-- View
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg

-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State
update : Msg -> State -> ( State, Cmd Msg )

-- The date
value : State -> Maybe Date.Date
isValid : State -> Bool
problem : List (Attribute msg) -> State -> Maybe String
text : State -> String
isEditing : State -> Bool
setValue : Maybe Date.Date -> State -> State
clear : State -> State
setText : String -> State -> State
setLimits : List (Attribute msg) -> State -> State

-- The calendar popup
isOpen : State -> Bool
open : List (Attribute msg) -> State -> ( State, Cmd Msg )
close : State -> ( State, Cmd Msg )
visibleMonth : State -> { year : Int, month : Int }

-- Limits and today
type alias Attribute msg = DatePicker.Setup.Attribute msg
settings : Settings.Settings -> Attribute msg
min : Date.Date -> Attribute msg
max : Date.Date -> Attribute msg
disabledWhen : (Date.Date -> Bool) -> Attribute msg

-- Calendar
markers : List Calendar.Marker -> Attribute msg
weekNumbers : Attribute msg
alignEnd : Attribute msg

-- Label, hint and error
label : String -> Attribute msg
labelHidden : Attribute msg
hint : String -> Attribute msg
error : String -> Attribute msg
errorMaybe : Maybe String -> Attribute msg
required : Attribute msg
optionalText : String -> Attribute msg

-- Look and behavior
placeholder : String -> Attribute msg
size : Theme.Size -> Attribute msg
disabled : Bool -> Attribute msg
readOnly : Bool -> Attribute msg
clearable : Attribute msg
name : String -> Attribute msg
```

## Documentation

A date field: type the date or pick it in a calendar.

Use when: the user enters one date in a form (a due date, a delivery date).
Do not use when: the user chooses a period (as `Klar.DateRangePicker`), a date with a time of day (as `Klar.DateTimePicker`) or the calendar should always be visible (as `Klar.Calendar`).
Quick path: `init`, `update`, `view`, `value`

See also [Klar.DateRangePicker](Klar.DateRangePicker.md),
[Klar.DateTimePicker](Klar.DateTimePicker.md) and [Klar.Calendar](Klar.Calendar.md).

    import Klar.DatePicker as DatePicker
    import Klar.Settings as Settings exposing (Settings)

    -- model
    { dueDate : DatePicker.State }   -- DatePicker.init "due-date"

    -- msg
    DueDateMsg DatePicker.Msg

    -- the limits of the field, in one place: view and setLimits use the same list
    dueDateLimits : Settings -> List (DatePicker.Attribute msg)
    dueDateLimits settings =
        List.filterMap identity
            [ Just (DatePicker.settings settings)
            , Maybe.map DatePicker.min (Settings.today settings)
            ]

    -- update
    DueDateMsg m ->
        let
            ( dueDate, cmd ) =
                DatePicker.update m model.dueDate
        in
        ( { model | dueDate = dueDate }, Cmd.map DueDateMsg cmd )

    Submitted ->
        let
            dueDate =
                DatePicker.setLimits (dueDateLimits model.settings) model.dueDate
        in
        if DatePicker.isValid dueDate then
            save (DatePicker.value dueDate) { model | dueDate = dueDate }

        else
            ( { model | dueDate = dueDate }, Cmd.none )

    -- view
    DatePicker.view DueDateMsg
        (dueDateLimits model.settings
            ++ [ DatePicker.label "Due date", DatePicker.clearable ]
        )
        model.dueDate

    -- read
    DatePicker.value model.dueDate   -- Maybe Date

Here `model.settings` is the [Klar.Settings](Klar.Settings.md) of the application.
The library never reads the clock: the application reads the time with `Time.now`
and gives it to the settings with `Settings.withNow` (and the zone with
`Settings.withZone`). Every real field needs `settings`: until the settings know
the day, the "Today" button and the short forms (`t`, `+3`, `20.10`) are missing.

The state holds the chosen date, and there are no out-messages: compare
`DatePicker.value` before and after `update` to react to a change. The date is
accepted when the user leaves the field, presses `Enter`, types a complete
date, or picks a day. Until then `value` keeps the last accepted date. When the
text cannot be read, `value` is `Nothing`, `isValid` is `False`, and the field
shows a message such as "Invalid date" or "The date cannot be before
2026-01-01". That message replaces an `error` of your own for as long as it
lasts. A form should call `setLimits` when it is submitted, because the user may
never have left the field.

Typed dates are read leniently. With the default English locale the field shows
`2026-10-20`, and with the Norwegian locale (`Locale.nb`) `20.10.2026`; both forms are
understood whatever the locale, and so are `20/10/2026` (slash dates are day
first, never month first), `20.10.26` (a two-digit year), `20102026` or
`20261020` (digits only), `20.10` (this year), `t` or `today`, and `+3` or `-7`
(days from today). The Norwegian shortcuts `i dag` and `idag` also mean today,
and work in every locale. A two-digit year counts as 20xx up to ten years after
the current year and as 19xx beyond that, unless only the other century fits
`min` and `max`: in a field with `max` set to today, a year that would lie in the
future counts as 19xx, so `01.01.30` is 1930 in 2026.

The application gives the field `settings` (for the marker in the calendar, the
"Today" button and the short forms above) and, when needed, `min`, `max` and
`disabledWhen`.

Keyboard: `ArrowDown` or `Alt+ArrowDown` in the field opens the calendar. So
does `Enter`, unless the user has just typed something that was not taken yet:
then `Enter` takes the text as the date. `Escape` in the field, after the user
has typed in it, undoes the typing: the field shows what it showed before and
`value` is the date it had then (once the text has been taken by leaving the
field or `Enter`, there is nothing left to undo, and `Escape` goes on to an
enclosing [Klar.Modal](Klar.Modal.md)). In the calendar the arrow keys,
`PageUp`, `PageDown`, `Home` and `End` move, `Enter` picks, and `Escape` closes
the calendar and returns to the field (inside the month and year choosers it
goes back one step first). `Tab` out of the calendar closes it. The keys of the
calendar are described in [Klar.Calendar](Klar.Calendar.md).

The calendar is a `role="dialog"` popup. Where the browser supports CSS anchor
positioning, it is never clipped by a table, card or modal body and opens above
the field when there is no room below. Other browsers draw it just below the
field with plain positioning: a parent that scrolls or hides its overflow can
clip it there, and it does not move above the field. It closes on a press
outside it. `Escape` closes only the calendar, not an enclosing
[Klar.Modal](Klar.Modal.md). The built-in text (placeholder, button labels, error
messages, month and weekday names) comes from the language of `settings`; the default is English.

## View

### `view`

```elm
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
```

The field: a text input with a calendar button, and the calendar popup while
it is open. The first argument wraps the picker's messages in one of yours.

    DatePicker.view DueDateMsg
        [ DatePicker.label "Due date", DatePicker.settings model.settings ]
        model.dueDate

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

The state of one date field: the accepted date, any text that is still
being typed, whether the calendar is open, and the calendar itself. Make it with
`init`, keep it in your model, and read it with `value`, `text` and `isValid`.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

The messages of a date field. Wrap them in one constructor of your own `Msg`,
give that constructor to `view`, and pass what comes back to `update`.

A message holds plain data only (the view reads the text with the field's
rules and sends what it found), so messages can be compared with `==`, logged
and kept in the history of the Elm debugger.

### `init`

```elm
init : String -> State
```

An empty field. The `String` is the DOM id of the text input and must be
unique on the page; the calendar button and the popup get ids derived from it
(`<id>-button` and `<id>-popup`).

    DatePicker.init "due-date"

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Handles a message of the field: typing, keys, the calendar button, the
calendar and the clear button. Returns the new state and the command that moves
the browser focus. Map the command with the constructor of your own `Msg`.

    DueDateMsg m ->
        let
            ( dueDate, cmd ) =
                DatePicker.update m model.dueDate
        in
        ( { model | dueDate = dueDate }, Cmd.map DueDateMsg cmd )

## The date

### `value`

```elm
value : State -> Maybe Date.Date
```

The accepted date, or `Nothing` when the field is empty or its text could not
be read. While the user is typing it keeps the previous value until the text is
complete or confirmed (see the module documentation).

A field that is taken off the page while the user is in it (a dialog that your code closes, a
field that is hidden) does not hear that the user left it: the date is not read until it is drawn again. Call `setLimits` before
you read `value` there, as on submit.

### `isValid`

```elm
isValid : State -> Bool
```

`False` when the last attempt to read the field failed: the text is not a
date, the date is outside `min` and `max`, or the day is excluded by
`disabledWhen`. The field then shows the matching message. An empty field is
valid; whether a date is required is for the application to say.

Text is only tried when it is complete (a day, a month and a four-digit year,
such as `1.2.2026`, `20.10.2026` or `2026-10-20`), when the user leaves the
field or presses `Enter`, and when you call `setLimits`, so call `setLimits`
first when you check this on submit.

### `problem`

```elm
problem : List (Attribute msg) -> State -> Maybe String
```

The message the field shows under itself while `isValid` is `False`, in the
language of the attributes ("Invalid date", "The earliest date is 01.03.2026"), or
`Nothing` when the date is valid. Your own `error` is not part of it. For an error
summary of your own:

    DatePicker.problem dueAttributes model.dueDate

### `text`

```elm
text : State -> String
```

The text in the field that has not been replaced by the formatted date yet:
text the user is still typing, or text that could not be read. Together with
`value` it tells an empty field from garbage: `value == Nothing && text /= ""`
means there is text that is not a date (yet). Use `isValid` to ask whether the
text was tried and rejected.

### `isEditing`

```elm
isEditing : State -> Bool
```

`True` while the user is in the middle of a date: the calendar is open, or the field
holds text that has not been read as a date (also a field just emptied, which `text` cannot
tell from an untouched one). `setValue` then throws that work away. A date that was accepted
and that `setLimits` refused later is nobody's typing: it stays in the field with its
message, and `isEditing` is `False` until the user changes it. A page that puts a date in by
itself (from the address, or with an answer that comes on a timer) asks first, as for
[DateRangePicker.isEditing](Klar.DateRangePicker.md#isediting):

    asOf =
        if DatePicker.isEditing model.asOf then
            model.asOf

        else
            DatePicker.setValue (Just report.asOf) model.asOf

### `setValue`

```elm
setValue : Maybe Date.Date -> State -> State
```

Sets the date, or empties the field with `Nothing`. The field shows the
date formatted for the locale; text that was being typed is dropped, unless the
date is the one that text already gave (an answer to it from your server, say): then
the text stays until the user leaves the field or presses `Enter`. The date is
not checked against `min`, `max` or `disabledWhen` until `setLimits` is called.

    DatePicker.setValue (Just invoice.dueDate) model.dueDate

### `clear`

```elm
clear : State -> State
```

Empties the field. The same as `setValue Nothing`.

### `setText`

```elm
setText : String -> State -> State
```

Fills the field with text as if the user had typed it. The text is read when
the user leaves the field or presses `Enter`, or when you call `setLimits`; until
then `value` keeps its old date.

    DatePicker.setText "2026-10-20" model.dueDate

### `setLimits`

```elm
setLimits : List (Attribute msg) -> State -> State
```

Reads the field again with the limits of these attributes, as if the user
had left it: pending text that can be read becomes the date and is shown
formatted, and text that cannot sets the problem that `isValid` reports. A date
that was accepted before (or set with `setValue`) and that the limits no longer
allow keeps its text in the field, with the message, and `value` becomes
`Nothing`; it is never moved into the limits. Pass the same attributes as to
`view`, because the `settings`, the limits and the locale decide what is valid.

Use it when a form is submitted, since the user may never have left the field,
and after the limits change (a `min` that follows another field).

    DatePicker.setLimits (dueDateLimits model.settings) model.dueDate

## The calendar popup

### `isOpen`

```elm
isOpen : State -> Bool
```

`True` while the calendar popup is open. A field that is `disabled` or
`readOnly` never draws it.

### `open`

```elm
open : List (Attribute msg) -> State -> ( State, Cmd Msg )
```

Opens the calendar and moves the focus into it, after reading any pending
text. It opens on the chosen date, or else on the day today of the `settings`, kept
inside `min` and `max`. Pass the same attributes as to `view`: the limits come
from them. A field that is `disabled` or `readOnly` stays closed. A field that is
scrolled away is brought into view first, with its calendar; a field in view scrolls
nothing.

### `close`

```elm
close : State -> ( State, Cmd Msg )
```

Closes the calendar and gives the focus back to the field. Does nothing when
the calendar is already closed.

### `visibleMonth`

```elm
visibleMonth : State -> { year : Int, month : Int }
```

The first month the calendar shows, as `{ year, month }` (January is 1).
For an application that loads marks (deliveries, public holidays) one month at a
time: compare it before and after `update` and fetch when it changes. Only
meaningful once the calendar has been opened; before that it is a placeholder.

## Limits and today

### `Attribute`

```elm
type alias Attribute msg = DatePicker.Setup.Attribute msg
```

A setting of a date field. Make them with the functions below and pass a
list to `view`, `setLimits` or `open`; later attributes win over earlier ones.

### `settings`

```elm
settings : Settings.Settings -> Attribute msg
```

The settings of the application (`Klar.Settings`): the language of the built-in text and of the date format (English without it, see
[Klar.Locale](Klar.Locale.md)); the picker marks the day today
from them (`Settings.today`, the day of `Settings.withNow` in `Settings.withZone`),
powers the "Today" button (which picks today and closes the calendar), completes the
short forms `20.10`, `t`, `+3` and `-7`, and decides how a two-digit year is read. Until
the application has given the time, no day is marked as today.

Without a known today there is no "Today" button, the short forms are not understood, and an
empty field opens its calendar on January 2000 (or on the nearest month inside
`min` and `max`).

    DatePicker.settings model.settings

### `min`

```elm
min : Date.Date -> Attribute msg
```

The earliest date that can be chosen or typed. A typed date before it shows
"The date cannot be before" followed by the limit, and the calendar disables the
earlier days. Default: no limit.

### `max`

```elm
max : Date.Date -> Attribute msg
```

The latest date that can be chosen or typed. A typed date after it shows
"The date cannot be after" followed by the limit, and the calendar disables the
later days. Default: no limit.

### `disabledWhen`

```elm
disabledWhen : (Date.Date -> Bool) -> Attribute msg
```

Dates that cannot be used, such as weekends or public holidays. The
calendar shows them disabled, and a typed one shows "The date is not available".
Default: every date is allowed.

    DatePicker.disabledWhen (\day -> Date.weekday day >= 6)

## Calendar

### `markers`

```elm
markers : List Calendar.Marker -> Attribute msg
```

Marks on days in the calendar, such as deliveries or deadlines. Make them
with `Calendar.dot` and `Calendar.count` from [Klar.Calendar](Klar.Calendar.md).
Default: none.

### `weekNumbers`

```elm
weekNumbers : Attribute msg
```

Shows ISO 8601 week numbers in the calendar. Default: off.

### `alignEnd`

```elm
alignEnd : Attribute msg
```

Aligns the right edge of the calendar popup with the right edge of the
field, instead of the left edges. Use it for a field near the right side of the
page, so that the popup does not run out of the window.

## Label, hint and error

### `label`

```elm
label : String -> Attribute msg
```

The label above the field, tied to the text input. Give every field a label,
or hide it with `labelHidden`: it is the name that screen readers announce.

### `labelHidden`

```elm
labelHidden : Attribute msg
```

Keeps the label for screen readers but does not show it, for a field in a
toolbar or a table row. Needs `label`.

### `hint`

```elm
hint : String -> Attribute msg
```

A short help text below the field. It is linked to the input with
`aria-describedby`, so screen readers read it together with the field.

### `error`

```elm
error : String -> Attribute msg
```

An error message from your application, shown below the field and read
with it by screen readers: a required date that is missing, or a date that conflicts
with another field. While the picker has a complaint of its own about the typed
text ("Invalid date"), that message is shown instead.

    DatePicker.error "Choose a due date"

### `errorMaybe`

```elm
errorMaybe : Maybe String -> Attribute msg
```

Like `error`, but takes a `Maybe`: `Nothing` means no error. Convenient when
the message lives in a `Maybe` in your model.

    DatePicker.errorMaybe model.dueDateError

### `required`

```elm
required : Attribute msg
```

Marks the field as required: an asterisk after the label, and
`aria-required` on the input. The picker does not enforce it; when the date is
missing, test `value` for `Nothing` yourself and pass an `error`.

### `optionalText`

```elm
optionalText : String -> Attribute msg
```

Text shown after the label of a field that is not `required`, such as
"(optional)". Default: none.

## Look and behavior

### `placeholder`

```elm
placeholder : String -> Attribute msg
```

The text shown in the empty field. Default: the format hint of the locale,
`yyyy-mm-dd` in English.

### `size`

```elm
size : Theme.Size -> Attribute msg
```

The size of the field, a `Size` from [Klar.Theme](Klar.Theme.md).
Default: `Medium`.

### `disabled`

```elm
disabled : Bool -> Attribute msg
```

Disables the field and its calendar button: the text cannot be focused or
changed and the calendar cannot be opened. Takes a `Bool` so that it can come
straight from your model, for example while a form is saving. Default: `False`.

### `readOnly`

```elm
readOnly : Bool -> Attribute msg
```

The date can be seen, selected and copied but not changed, and the calendar
does not open. Unlike `disabled`, the field can still be focused. Default:
`False`.

### `clearable`

```elm
clearable : Attribute msg
```

Shows a small × button in the field while it has text; it empties the field
and puts the focus back in it. The button is not in the tab order, and its
accessible name is "Clear field". Default: no button.

### `name`

```elm
name : String -> Attribute msg
```

The `name` attribute of the text input, for a plain HTML `form`. The value
that is sent is the text in the field, formatted for the locale. Default: none.
