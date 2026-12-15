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
id : String -> Attribute event msg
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
            tr en nb =
                Locale.pick locale { en = en, nb = nb }
        in
        { states = [ { id = "draft", label = tr "Draft" "Utkast", terminal = False }, { id = "ready", label = tr "Ready" "Klar", terminal = True } ]
        , transitions = [ { from = "draft", to = "ready", event = Approve, label = tr "Approve" "Godkjenn" } ]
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

A named state. Terminal states do not offer events.

### `Transition`

```elm
type alias Transition id event = { from : id, to : id, event : event, label : String }
```

An arrow between states. `event` is what `onTransition` sends and what
`transition` and `notAllowed` match (with `==`, so a value of your own type
without functions); `label` is the text of its button, in the person's language.
The button reads `<label> → <label of the target state>`, which is also its
accessible name.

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

### `id`

```elm
id : String -> Attribute event msg
```

The DOM id of the machine, unique on the page. The reasons of `notAllowed`
build their ids from it (`<id>-reason-<n>`, which `aria-describedby` points at).
Without it the machine has no id and the reason ids are built from the label of
the current state, which is unique unless two machines on one page are in the
same state: give each machine its own `id` when a page shows the same machine twice.
