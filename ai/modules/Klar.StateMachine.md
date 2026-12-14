# Klar.StateMachine

A small state machine diagram with enabled event buttons and explicit returns.

Import: `import Klar.StateMachine as Machine` | Group: Processes and state

Types: `Attribute`, `State`, `Machine`, `Transition`

## Signatures

```elm
type alias Machine id =
    { states : List (State id)
    , transitions : List (Transition id)
    , current : id
    }
type alias State id = { id : id, label : String, terminal : Bool }
type alias Transition id = { from : id, to : id, event : String }
type Attribute msg  -- opaque: no constructors are exposed
transition : String -> Machine id -> Maybe (Machine id)
view : List (Attribute msg) -> Machine id -> Html msg
settings : Settings.Settings -> Attribute msg
onTransition : (String -> msg) -> Attribute msg
notAllowed : String -> String -> Attribute msg
id : String -> Attribute msg
```

## Documentation

A small state machine diagram with enabled event buttons and explicit returns.

Use when: inspecting a step's lifecycle or letting a person trigger valid state events.
Do not use when: modelling a multi-step process; use `Klar.Workflow`.

    import Klar.StateMachine as Machine

    lifecycle =
        { states = [ { id = "draft", label = "Draft", terminal = False }, { id = "ready", label = "Ready", terminal = True } ]
        , transitions = [ { from = "draft", to = "ready", event = "Approve" } ]
        , current = "draft"
        }

    Machine.view [ Machine.onTransition SendEvent ] lifecycle

The host owns state and persistence. `transition` only accepts events from the
current nonterminal state with exactly one matching transition to a known state.

`Machine`, `State` and `Transition` are a closed vocabulary that the application reads
and writes, for example to store the machine with your own encoder. Adding a field is a
major release.

Read-only: leave out `onTransition`. Every event button is then drawn disabled and
nothing is sent. To block single events with a reason while the rest stay usable,
add `notAllowed event reason` (the event name is the one in the `Transition`).

    -- the whole machine read-only
    Machine.view [] lifecycle

    -- one event blocked, with the reason shown and announced
    Machine.view
        [ Machine.onTransition SendEvent
        , Machine.notAllowed "Approve" "Needs an approver"
        ]
        lifecycle

### `Machine`

```elm
type alias Machine id =
    { states : List (State id)
    , transitions : List (Transition id)
    , current : id
    }
```

Application-owned states, transitions and the current state identifier.

### `State`

```elm
type alias State id = { id : id, label : String, terminal : Bool }
```

A named state. Terminal states do not offer events.

### `Transition`

```elm
type alias Transition id = { from : id, to : id, event : String }
```

An event-labelled arrow between states.

### `Attribute`

```elm
type Attribute msg  -- opaque: no constructors are exposed
```

Language and event callback settings.

### `transition`

```elm
transition : String -> Machine id -> Maybe (Machine id)
```

Return the new machine for a valid, unambiguous event, otherwise `Nothing`.

### `view`

```elm
view : List (Attribute msg) -> Machine id -> Html msg
```

Draw the states in a wrapping strip, outgoing arrows, enabled events and
the reasons of events that are not allowed.
State names, arrow destinations and current/terminal markers are visible text.

### `settings`

```elm
settings : Settings.Settings -> Attribute msg
```

The settings of the application (`Klar.Settings`): the language of the built-in text and numbers, English by default.

### `onTransition`

```elm
onTransition : (String -> msg) -> Attribute msg
```

Receive an enabled event name. The host validates and applies it.

### `notAllowed`

```elm
notAllowed : String -> String -> Attribute msg
```

Mark the transition with this event name as not allowed right now, with a
short reason that is drawn under the button. The button looks disabled and
stays focusable (`aria-disabled="true"`, never the `disabled` attribute), the
reason is its `aria-describedby`, and pressing it (mouse, Enter or Space) sends
no message. Several calls mark several events; the last reason for an event
wins. It only affects an event that would otherwise be enabled (from the
current state, with `onTransition` set), so the current-state rules are
unchanged. An event name that matches no transition of the current state is
ignored. With two machines on one page, give each its own `id`.

    Machine.view
        [ Machine.onTransition SendEvent
        , Machine.notAllowed "Approve" "Needs an approver"
        ]
        lifecycle

### `id`

```elm
id : String -> Attribute msg
```

The DOM id of the machine, unique on the page. The reasons of `notAllowed`
build their ids from it (`<id>-reason-<n>`, which `aria-describedby` points at).
Without it the machine has no id and the reason ids are built from the label of
the current state, which is unique unless two machines on one page are in the
same state: give each machine its own `id` when a page shows the same machine twice.
