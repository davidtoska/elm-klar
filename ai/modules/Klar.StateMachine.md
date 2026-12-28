# Klar.StateMachine

A small state machine diagram with enabled event buttons and explicit returns.

Import: `import Klar.StateMachine as Machine` | Group: Processes and state

Types: `Attribute`, `State`, `Machine`, `Transition`

## Signatures

```elm
type alias Machine id event =
    { states : List (State id)
    , transitions : List (Transition id event)
    , current : id
    }
type alias State id = { id : id, label : String, terminal : Bool }
type alias Transition id event = { from : id, to : id, event : event, label : String }
type Attribute event msg  -- opaque: no constructors are exposed
transition : event -> Machine id event -> Maybe (Machine id event)
view : List (Attribute event msg) -> Machine id event -> Html msg
settings : Settings.Settings -> Attribute event msg
onTransition : (event -> msg) -> Attribute event msg
notAllowed : event -> String -> Attribute event msg
noCurrent : Attribute event msg
id : String -> Attribute event msg
eventId : String -> event -> Machine id event -> String
```

## Documentation

A small state machine diagram with enabled event buttons and explicit returns.

Use when: inspecting a step's lifecycle or letting a person trigger valid state events.
Do not use when: modelling a multi-step process; use `Klar.Workflow`.

Events are values of the application's own type, kept apart from the text on
their buttons: `onTransition` sends the `event` of a transition, never its
`label`, so the labels (like the state labels) are built in the person's
language while the events stay the same. Events are compared with `==`: use a
custom type of your own (it need not be `comparable`, but must not hold
functions). The model keeps only the current state id; build the machine from
it with the labels in the language of the settings:

    import Klar.Locale as Locale exposing (Locale)
    import Klar.StateMachine as Machine

    type Event
        = Approve

    lifecycle : Locale -> String -> Machine.Machine String Event
    lifecycle locale current =
        let
            tr nb en =
                Locale.pick locale { nb = nb, en = en }
        in
        { states = [ { id = "draft", label = tr "Utkast" "Draft", terminal = False }, { id = "ready", label = tr "Klar" "Ready", terminal = True } ]
        , transitions = [ { from = "draft", to = "ready", event = Approve, label = tr "Godkjenn" "Approve" } ]
        , current = current
        }

    -- update: apply the event, then store and save the new state id
    SendEvent event ->
        case Machine.transition event (lifecycle (Settings.locale model.settings) model.status) of
            Just next ->
                ( { model | status = next.current }, saveStatus next.current )

            Nothing ->
                ( model, Cmd.none )

    -- view
    Machine.view [ Machine.settings model.settings, Machine.onTransition SendEvent ]
        (lifecycle (Settings.locale model.settings) model.status)

The host owns state and persistence. `transition` only accepts events from the
current nonterminal state with exactly one matching transition to a known state;
it ignores the labels.

`Machine`, `State` and `Transition` are a closed vocabulary that the application reads
and writes, for example to store the machine with your own encoder. Adding a field is a
major release.

A diagram with no current state (an editor, a template preview): add `noCurrent`.

Read-only: leave out `onTransition`. Every event button is then drawn disabled and
nothing is sent. To block single events with a reason while the rest stay usable,
add `notAllowed event reason` (the event is the one in the `Transition`).

    -- the whole machine read-only
    Machine.view [ Machine.settings model.settings ] (lifecycle (Settings.locale model.settings) model.status)

    -- one event blocked, with the reason shown and announced
    Machine.view
        [ Machine.settings model.settings
        , Machine.onTransition SendEvent
        , Machine.notAllowed Approve "Needs an approver"
        ]
        (lifecycle (Settings.locale model.settings) model.status)

**The label is a verb.** A button shows the label, an arrow and the name of the target
state: `label = "Approve"` to the state "Ready" gives "Approve → Ready". Name the
action, never the target state ("Ready" gives "Ready → Ready"). A long text wraps
inside the box of its state.

**An event that asks first** opens a [Klar.ConfirmDialog](Klar.ConfirmDialog.md) with the
pressed button as its opener. The button's DOM id comes from two functions here: give
the machine an `id`, and pass `Machine.eventId "order-lifecycle" Cancel machine` to
`ConfirmDialog.open`. The whole wiring is at `eventId`.

### `Machine`

```elm
type alias Machine id event =
    { states : List (State id)
    , transitions : List (Transition id event)
    , current : id
    }
```

Application-owned states, transitions and the current state identifier.
`id` is the type of the state ids and `event` the type of the events, both the
application's own.

### `State`

```elm
type alias State id = { id : id, label : String, terminal : Bool }
```

A named state. Terminal states do not offer events. Each state id is listed
once; a repeated one draws its events only under its first entry.

### `Transition`

```elm
type alias Transition id event = { from : id, to : id, event : event, label : String }
```

An arrow between states. `event` is what `onTransition` sends and what
`transition` and `notAllowed` match (with `==`, so a value of your own type
without functions); `label` is the text of its button, in the person's language.

Write the label as a verb, what the person does: the button shows
`<label> → <label of the target state>`, so "Approve" to the state "Ready" is drawn
"Approve → Ready", while the name of the state as label repeats it ("Ready → Ready").

    { from = "draft", to = "ready", event = Approve, label = "Approve" }

The accessible name of the button
spells the arrow as a word in the language of the settings (`<label> to <target>`,
`<label> til <target>`), so a screen reader does not say "right arrow". The DOM id
of the button, the opener of a dialog that the event opens, is `eventId`.

States are told apart with `==`, so a state id (and an event) must be a value of
your own type without functions; two ids that compare equal are the same state.

### `Attribute`

```elm
type Attribute event msg  -- opaque: no constructors are exposed
```

Language and event callback settings.

### `transition`

```elm
transition : event -> Machine id event -> Maybe (Machine id event)
```

Return the new machine for a valid, unambiguous event, otherwise `Nothing`.

### `view`

```elm
view : List (Attribute event msg) -> Machine id event -> Html msg
```

Draw the states in a wrapping strip, outgoing arrows, enabled events and
the reasons of events that are not allowed.
State names, arrow destinations and current/terminal markers are visible text.

### `settings`

```elm
settings : Settings.Settings -> Attribute event msg
```

The settings of the application (`Klar.Settings`): the language of the built-in text and numbers, English by default.

### `onTransition`

```elm
onTransition : (event -> msg) -> Attribute event msg
```

Receive the event of an enabled transition (its `event`, never its label).
The host validates and applies it, for example with `transition`.

### `notAllowed`

```elm
notAllowed : event -> String -> Attribute event msg
```

Mark the transition with this event as not allowed right now, with a
short reason that is drawn under the button. The button looks disabled and
stays focusable (`aria-disabled="true"`, never the `disabled` attribute), the
reason is its `aria-describedby`, and pressing it (mouse, Enter or Space) sends
no message. Several calls mark several events; the last reason for an event
wins. It only affects an event that would otherwise be enabled (from the
current state, with `onTransition` set), so the current-state rules are
unchanged. An event that matches no transition of the current state is
ignored. With two machines on one page, give each its own `id`.

    Machine.view
        [ Machine.settings model.settings
        , Machine.onTransition SendEvent
        , Machine.notAllowed Approve "Needs an approver"
        ]
        (lifecycle (Settings.locale model.settings) model.status)

### `noCurrent`

```elm
noCurrent : Attribute event msg
```

Draws the whole machine with no state as the current one, for a workflow
editor or a preview of a template. The `current` of the `Machine` is ignored
(give any state id, such as the first): no state is marked "Current state" or
`aria-current`, the "Current state: ..." line (a live region) is empty, and every event button is
drawn disabled, so `onTransition` and `notAllowed` have nothing to act on and there
is no event to pass to `eventId`. Terminal
states are still marked. By default the `current` state is marked.

    Machine.view [ Machine.settings model.settings, Machine.noCurrent ]
        (lifecycle (Settings.locale model.settings) "draft")

### `id`

```elm
id : String -> Attribute event msg
```

The DOM id of the machine, unique on the page. With it the machine can take
focus (`tabindex` -1, for `Klar.focus`) and every event button has an id of its
own (`eventId`). The reasons of `notAllowed` build their ids from it
(`<id>-reason-<n>`, which `aria-describedby` points at); `n` is the place of the
transition in `transitions`, as in `<id>-event-<n>`.
Without it the machine and its event buttons have no id and the reason ids are built from the label of
the current state, which is unique unless two machines on one page are in the
same state: give each machine its own `id` when a page shows the same machine twice.

### `eventId`

```elm
eventId : String -> event -> Machine id event -> String
```

The DOM id of the button of this event in the current state, for the machine
with this `id` (the same `String` as `Machine.id`; without that attribute the
buttons have no id). It is `""` when the event is not enabled in the current state
(no transition with it, a terminal state, or two transitions with it: the rules of
`transition`), which `Modal.open` and `ConfirmDialog.open` read as "no opener". The
id follows the place of the transition in `transitions` (`<id>-event-<n>`), not its
label, so it stays the same when the language changes. Build `transitions` in a
fixed order: to block an event for now, use `notAllowed`, not a list that leaves the
transition out, or the ids move to other buttons.

Give it to `ConfirmDialog.open` when an event asks first: when the person cancels,
focus goes back to the button they pressed. After a confirmed event the machine is
in the next state, where that button is disabled (unless the event leads back to
the same state) and cannot take focus back: send focus to the machine itself with
`Klar.focus`, which is a sound place in both cases.

    import Klar
    import Klar.ConfirmDialog as ConfirmDialog
    import Klar.Settings as Settings
    import Klar.StateMachine as Machine

    type Event
        = Cancel

    -- model:   confirm : ConfirmDialog.State   (ConfirmDialog.init "cancel-dialog")
    --          pending : Maybe Event

    SendEvent Cancel ->
        let
            ( dialog, cmd ) =
                ConfirmDialog.open
                    (Machine.eventId "order-lifecycle" Cancel (lifecycle (Settings.locale model.settings) model.status))
                    model.confirm
        in
        ( { model | confirm = dialog, pending = Just Cancel }, Cmd.map ConfirmMsg cmd )

    -- onConfirm: setBusy and save the pending event; the answer is Saved

    Saved (Ok next) ->
        let
            ( dialog, cmd ) =
                ConfirmDialog.close model.confirm
        in
        ( { model | confirm = dialog, pending = Nothing, status = next }
        , Cmd.batch [ Cmd.map ConfirmMsg cmd, Klar.focus "order-lifecycle" NoOp ]
        )

    -- view
    Machine.view
        [ Machine.id "order-lifecycle"
        , Machine.settings model.settings
        , Machine.onTransition SendEvent
        ]
        (lifecycle (Settings.locale model.settings) model.status)
