# Klar.Form.Dialog

A form presented inside a `Modal` or `Drawer` with built-in unsaved-changes confirmation, submission ticketing, and stale-response protection.

Import: `import Klar.Form.Dialog as Dialog` | Group: Forms

Types: `Msg`, `State`, `Ticket`, `Outcome`, `Surface`, `Attribute`

## Signatures

```elm
-- State
type State step  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
type Ticket  -- opaque: no constructors are exposed
type Surface = ModalSurface | DrawerSurface
type Outcome values = Stay | Submit Ticket values | Closed
init : String -> Form.Form step fields values -> State step
initDrawer : String -> Form.Form step fields values -> State step
open : String -> Form.State step -> State step -> ( State step, Cmd Msg )
close : State step -> ( State step, Cmd Msg )
reset : Form.Form step fields values -> State step -> State step
isOpen : State step -> Bool
isDirty : State step -> Bool
isBusy : State step -> Bool
formState : State step -> Form.State step

-- Updating and rendering
update :
    Settings.Settings
    -> Form.Form step fields values
    -> Msg
    -> State step
    -> ( State step, Cmd Msg, Outcome values )
finish :
    Ticket
    -> Result Form.Submission.Error String
    -> Form.Form step fields values
    -> State step
    -> ( State step, Cmd Msg )
view :
    (Msg -> msg)
    -> List Attribute
    -> Form.Form step fields values
    -> (Form.View Form.Msg -> List (Html Form.Msg))
    -> State step
    -> List (Overlay.Overlay msg)

-- Attributes
type Attribute  -- opaque: no constructors are exposed
size : Theme.Size -> Attribute
drawerSize : Theme.Size -> Attribute
title : String -> Attribute
intro : String -> Attribute
submitLabel : String -> Attribute
cancelLabel : String -> Attribute
discardTitle : String -> Attribute
discardMessage : String -> Attribute
settings : Settings.Settings -> Attribute
```

## Documentation

A form presented inside a `Modal` or `Drawer` with built-in unsaved-changes
confirmation, submission ticketing, and stale-response protection.

Use when: a user creates or edits a record in a dialog or drawer and submits it to a
server while protecting against accidental closes and out-of-order answers.
Do not use when: the form is a full page (use `Klar.Form` with `Klar.Form.Layout`) or a
simple yes/no question (use `Klar.ConfirmDialog`).
Quick path: `init`, `open`, `update`, `finish`, `view`

## State

### `State`

```elm
type State step  -- opaque: no constructors are exposed
```

Internal state of the form dialog (no functions stored).

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

Internal messages for the dialog, form, and unsaved-changes confirmation.

### `Ticket`

```elm
type Ticket  -- opaque: no constructors are exposed
```

Identifies a single submission attempt and the dialog visit it belongs to. Stale
tickets (from an earlier open or reset) are ignored by `finish`.

### `Surface`

```elm
type Surface = ModalSurface | DrawerSurface
```

Where the form is rendered: a centered `Modal` or a side `Drawer`.

### `Outcome`

```elm
type Outcome values = Stay | Submit Ticket values | Closed
```

What the caller should do after `update`.

### `init`

```elm
init : String -> Form.Form step fields values -> State step
```

Creates a form dialog backed by a `Klar.Modal`.

### `initDrawer`

```elm
initDrawer : String -> Form.Form step fields values -> State step
```

Creates a form dialog backed by a `Klar.Drawer`.

### `open`

```elm
open : String -> Form.State step -> State step -> ( State step, Cmd Msg )
```

Opens the dialog with the given opener element id and initial form state. Increments
the visit counter so any in-flight response from a previous visit is ignored.

### `close`

```elm
close : State step -> ( State step, Cmd Msg )
```

Closes the dialog immediately (and closes any open discard confirmation).

### `reset`

```elm
reset : Form.Form step fields values -> State step -> State step
```

Resets the dialog to a closed, clean state and advances the visit counter so late
responses are ignored.

### `isOpen`

```elm
isOpen : State step -> Bool
```

Reports whether the modal or drawer is currently open.

### `isDirty`

```elm
isDirty : State step -> Bool
```

Reports whether the dialog is open and its form has unsaved changes.

### `isBusy`

```elm
isBusy : State step -> Bool
```

Reports whether a submission request is currently in flight.

### `formState`

```elm
formState : State step -> Form.State step
```

Returns the underlying `Form.State`.

## Updating and rendering

### `update`

```elm
update :
    Settings.Settings
    -> Form.Form step fields values
    -> Msg
    -> State step
    -> ( State step, Cmd Msg, Outcome values )
```

Handles internal dialog, form, and confirmation messages. Returns `Submit ticket
values` when the form validates and is ready to send, or `Closed` after closing.

### `finish`

```elm
finish :
    Ticket
    -> Result Form.Submission.Error String
    -> Form.Form step fields values
    -> State step
    -> ( State step, Cmd Msg )
```

Settles a submission reply matching `ticket`. Stale tickets (from an earlier visit or
already finished submission) are silently ignored. On `Ok _`, the dialog closes.

### `view`

```elm
view :
    (Msg -> msg)
    -> List Attribute
    -> Form.Form step fields values
    -> (Form.View Form.Msg -> List (Html Form.Msg))
    -> State step
    -> List (Overlay.Overlay msg)
```

Renders the dialog (or drawer) overlay together with its unsaved-changes confirmation
overlay. Pass the returned list into `Overlay.host` / `AppShell.overlays`.

## Attributes

### `Attribute`

```elm
type Attribute  -- opaque: no constructors are exposed
```

Configuration for `view`.

### `size`

```elm
size : Theme.Size -> Attribute
```

Sets the width of the `Modal` surface.

### `drawerSize`

```elm
drawerSize : Theme.Size -> Attribute
```

Sets the width of the `Drawer` surface.

### `title`

```elm
title : String -> Attribute
```

Sets the dialog or drawer title.

### `intro`

```elm
intro : String -> Attribute
```

Optional introductory sentence displayed above the form fields.

### `submitLabel`

```elm
submitLabel : String -> Attribute
```

Overrides the primary submit button label (default: "Save" / "Lagre").

### `cancelLabel`

```elm
cancelLabel : String -> Attribute
```

Overrides the cancel button label (default: "Cancel" / "Avbryt").

### `discardTitle`

```elm
discardTitle : String -> Attribute
```

Overrides the unsaved-changes confirmation title.

### `discardMessage`

```elm
discardMessage : String -> Attribute
```

Overrides the unsaved-changes confirmation message.

### `settings`

```elm
settings : Settings.Settings -> Attribute
```

Supplies the application `Settings`.
