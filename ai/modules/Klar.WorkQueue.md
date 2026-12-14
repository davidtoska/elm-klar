# Klar.WorkQueue

A keyboard-driven work list beside a detail pane, for processing one record at a time without losing the surrounding queue.

Import: `import Klar.WorkQueue as WorkQueue` | Group: Tables and lists

Types: `Msg`, `State`, `Attribute`

## Signatures

```elm
view :
    (Msg -> msg)
    -> List (Attribute record id msg)
    -> { label : String, items : Remote.Remote (List record), ids : Ids.Ids id, id : record -> id, title : record -> String, summary : record -> String, detail : record -> Html msg }
    -> State
    -> Html msg

-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State
update : Msg -> State -> ( State, Cmd Msg )
selected : Ids.Ids id -> State -> Maybe id
setSelected : Ids.Ids id -> Maybe id -> State -> State
query : State -> String

-- Attributes
type Attribute record id msg  -- opaque: no constructors are exposed
meta : (record -> List { text : String, tone : Maybe Theme.Tone }) -> Attribute record id msg
onKey :
    List { keys : Shortcut.Keys, label : String, onPress : id -> msg }
    -> Attribute record id msg
searchable : Attribute record id msg
onLoadMore : msg -> Attribute record id msg
onRetry : msg -> Attribute record id msg
settings : Settings.Settings -> Attribute record id msg
```

## Documentation

A keyboard-driven work list beside a detail pane, for processing one record
at a time without losing the surrounding queue.

Use when: a person works through cases, approvals or incoming orders one by one.
Do not use when: the main task is comparing rows and columns; use `Klar.Table`.
Quick path: `init`, `update`, `view`, `selected`

    import Klar.WorkQueue as WorkQueue

    -- model: { queue : WorkQueue.State } -- WorkQueue.init "orders-queue"
    -- update:
    QueueMsg inner ->
        let
            ( queue, cmd ) =
                WorkQueue.update inner model.queue
        in
        ( { model | queue = queue }, Cmd.map QueueMsg cmd )

    -- view:
    WorkQueue.view QueueMsg [ WorkQueue.searchable ]
        { label = "Orders to review", items = model.orders
        , ids = orderIds, id = .id, title = .number, summary = .customer
        , detail = viewOrder
        }
        model.queue

Read `selected orderIds queue` before and after update to fetch extra detail when
selection changes. Actions such as approve and reject belong in `detail`, so they
retain the application's business rules and busy/error states. The queue never
approves anything on a navigation key.

Each row can end with the short facts the person scans the queue for (an SLA state,
a severity, an amount, an age) with `meta`, and the selected row can take the
application's own keys (Enter opens, `a` assigns) with `onKey`:

    import Klar.Shortcut as Shortcut
    import Klar.Theme exposing (Tone(..))

    WorkQueue.view QueueMsg
        [ WorkQueue.meta
            (\order ->
                [ { text = order.sla, tone = Just (slaTone order) }
                , { text = order.total, tone = Nothing }
                ]
            )
        , WorkQueue.onKey
            [ { keys = Shortcut.enter, label = "Open", onPress = OpenOrder }
            , { keys = Shortcut.char 'a', label = "Assign to me", onPress = AssignOrder }
            ]
        ]
        { label = "Orders to review", items = model.orders
        , ids = orderIds, id = .id, title = .number, summary = .customer
        , detail = viewOrder
        }
        model.queue

Arrow keys, j/k, Home and End move selection and focus inside the list. Tab leaves
the list for the detail pane. Search matches loaded titles, summaries and `meta` texts,
preserves their order and does not erase the selection. A selected record missing
after a refresh is reported, never silently replaced with another record. The detail
pane is keyed by id, so native form state cannot leak between records. All remote
states, including retained empty data, are drawn. This queue renders the loaded page;
use paging for very large queues, or `Klar.Table` with virtual rows.

### `view`

```elm
view :
    (Msg -> msg)
    -> List (Attribute record id msg)
    -> { label : String, items : Remote.Remote (List record), ids : Ids.Ids id, id : record -> id, title : record -> String, summary : record -> String, detail : record -> Html msg }
    -> State
    -> Html msg
```

Draws a named queue of uniquely identified records and the selected record's
detail. The stable region id from `init` is also a focus target for retry handlers.

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

Queue-local selection and search text; no application records are kept here.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

Internal queue interactions. Route them through `update`.

### `init`

```elm
init : String -> State
```

Creates an unselected queue. The string is a DOM id unique on the page.

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Applies selection and search changes and moves focus on keyboard navigation.

### `selected`

```elm
selected : Ids.Ids id -> State -> Maybe id
```

The selected application id, or `Nothing` before selection or for an unknown key.
It may refer to a record outside the loaded page; the view reports that separately.

### `setSelected`

```elm
setSelected : Ids.Ids id -> Maybe id -> State -> State
```

Sets or clears selection without moving focus. Search is preserved.

### `query`

```elm
query : State -> String
```

Current search text. Initially empty; search is local to the loaded page.

## Attributes

### `Attribute`

```elm
type Attribute record id msg  -- opaque: no constructors are exposed
```

Queue settings; later attributes of a kind win. No meta, no keys of the
application's own, no search and no load-more action by default. `record` and `id` are
the application's types, as in `view`.

### `meta`

```elm
meta : (record -> List { text : String, tone : Maybe Theme.Tone }) -> Attribute record id msg
```

Short facts at the end of every row, the ones the person scans the queue for:
an SLA state, a severity, an amount, an age. A fact with a tone is drawn as
[`Badge.status`](Klar.Badge.md#status) (a coloured dot and the text), one without as small
gray text with tabular digits, like [`ListItem.meta`](Klar.ListItem.md#meta).

    WorkQueue.meta
        (\order ->
            [ { text = "Overdue", tone = Just Danger }
            , { text = order.age, tone = Nothing }
            ]
        )

The facts are text, never controls: the row is one button, and actions belong in
`detail`. The row is named by its title alone; the summary and the facts are its
description (`aria-describedby`), so a screen reader says the title first and each
fact once. The colour is not announced, so put the meaning in the text ("Overdue").
Search also matches the facts. An empty list draws nothing.

### `onKey`

```elm
onKey :
    List { keys : Shortcut.Keys, label : String, onPress : id -> msg }
    -> Attribute record id msg
```

Keys of the application on the selected row, each with a short label and the
message for the selected record's id: Enter opens, `a` assigns.

    WorkQueue.onKey
        [ { keys = Shortcut.enter, label = "Open", onPress = OpenOrder }
        , { keys = Shortcut.char 'a', label = "Assign to me", onPress = AssignOrder }
        , { keys = Shortcut.mod Shortcut.enter, label = "Approve", onPress = ApproveOrder }
        ]

The keys are matched as [`Klar.Shortcut`](Klar.Shortcut.md) matches them: letters
whatever Caps Lock says, `shift` for capitals and named keys, `mod` for Ctrl or Cmd,
and with Ctrl, Alt or Cmd held a letter by the place of its key, so `mod (char 'k')`
fires on a Russian layout too.

They work while the selected row has focus, and only there: on another row Enter
selects that row as before, so a key never acts on a record whose detail is not on
screen. While the selected row is in the list they are named, with their labels,
under the list and in the row's `aria-keyshortcuts`; while no row is selected, or
search hides the selected one, they are not listed and do nothing.

Reserved, and ignored here: the up and down arrows, `j`, `k`, Home and End (moving
through the queue), Tab and Shift+Tab (leaving it), Space (selecting a row) and
Escape (left to a dialog or drawer around the queue, which closes on it). A
`Shortcut.sequence` of two or more keys is ignored too, and of two bindings for the
same keys the first wins. A bound key no longer does what the browser does with it,
so leave the browser's own keys alone (`mod (char 'c')` copies, `mod (char 'f')`
finds).

These keys are not in [`Klar.ShortcutHelp`](Klar.ShortcutHelp.md) by themselves: give
them to `ShortcutHelp.extra` to list them there. For keys that act wherever the focus
is, use [`Klar.Shortcut`](Klar.Shortcut.md) with `selected`, and `Shortcut.conflicts` to
check them.

### `searchable`

```elm
searchable : Attribute record id msg
```

Adds a search field for loaded titles, summaries and `meta` texts. Off by default.

### `onLoadMore`

```elm
onLoadMore : msg -> Attribute record id msg
```

Adds a load-more button. The application appends or replaces the loaded page.

### `onRetry`

```elm
onRetry : msg -> Attribute record id msg
```

Retry for initial failures and failed refreshes. Absent by default.

### `settings`

```elm
settings : Settings.Settings -> Attribute record id msg
```

Built-in text language, how the keys of `onKey` are shown and announced (PC or Mac
key caps; the keys fire with Ctrl or Cmd either way) and formatting of retained-data
timestamps. Defaults to `Settings.default`: English, a PC keyboard, explicitly UTC.
