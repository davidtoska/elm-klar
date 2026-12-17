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
assignee : (record -> Maybe String) -> Attribute record id msg
onKey :
    List { keys : Shortcut.Keys, label : String, onPress : id -> msg }
    -> Attribute record id msg
searchable : Attribute record id msg
onLoadMore : msg -> Attribute record id msg
loadingMore : Bool -> Attribute record id msg
totalCount : Int -> Attribute record id msg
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
a severity, an amount, an age) with `meta`, and who it is assigned to with `assignee`
(a small avatar after the facts), and the selected row can take the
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
the list for the detail pane. Search matches loaded titles, summaries, `meta` texts and
`assignee` names,
preserves their order and does not erase the selection. A selected record missing
after a refresh is reported, never silently replaced with another record. The detail
pane is keyed by id, so native form state cannot leak between records. All remote
states, including retained empty data, are drawn.

**Opening a record.** Selecting a row already shows its `detail` beside the list,
so most queues need nothing more. When a record also has a page or a drawer of its
own, bind Enter with `onKey` (as above: it sends the selected record's id) and put
an "Open" button in `detail` for the mouse. That is the one way to open: the queue
has no `onOpen` of its own and no double click.

**Paging.** The queue draws the records it is given. To fetch the next page from
the server, add `onLoadMore` (a "Load more" button under the list) and append the
answer to `items`; give the server's count with `totalCount`, so the queue says how
many of them are loaded and turns "Load more" into an unavailable "All loaded"
once all of them are:

    WorkQueue.view QueueMsg
        [ WorkQueue.onLoadMore LoadMoreOrders
        , WorkQueue.loadingMore model.loadingMore
        , WorkQueue.totalCount model.orderCount
        ]
        { label = "Orders to review"
        , items = model.orders
        , ids = orderIds
        , id = .id
        , title = .number
        , summary = .customer
        , detail = viewOrder
        }
        model.queue

`loadingMore` says a page is on its way: "Load more" is then busy and ignores
presses, so a double press never asks for the same page twice. `items` stays as it
is while the page loads (the records the user works on are not being replaced):

    LoadMoreOrders ->
        ( { model | loadingMore = True }, fetchOrders (List.length (Remote.withDefault [] model.orders)) )

    GotMoreOrders (Ok page) ->
        ( { model | loadingMore = False, orders = Remote.map (\loaded -> loaded ++ page) model.orders }, Cmd.none )

    GotMoreOrders (Err _) ->
        ( { model | loadingMore = False }, Cmd.none )

The status above the list then reads "20 of 20 loaded · 340 in queue". For a queue
of tens of thousands of rows that people scan rather than work through, use
[`Klar.Table`](Klar.Table.md) with virtual rows.

**Saved views.** The queue keeps no filter of its own: which records it holds is the
application's request (`items`), and `searchable` only narrows the loaded ones. So a
[`Klar.SavedViews`](Klar.SavedViews.md) beside the queue works on the application's filter
directly, with no [`Klar.ServerList`](Klar.ServerList.md) behind it: keep the rule (from a
[`Klar.FilterBar`](Klar.FilterBar.md), or one made with `Rule.setConditionOn` from a
`Select`) and any quick filter of your own in the model, give them to the views as
`currentRule` and `currentParams`, and when `revision` changes, load the active view's
`.rule` and `.params` and ask the server for the queue again:

    -- model: { views : SavedViews.State, rule : Rule, quick : String, queue : WorkQueue.State, cases : Remote (List Case) }
    ViewsMsg m ->
        let
            ( views, cmd ) =
                SavedViews.update m model.views

            next =
                { model | views = views }
        in
        if SavedViews.revision views /= SavedViews.revision model.views then
            let
                active =
                    SavedViews.active views

                applied =
                    { next
                        | rule = active |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup
                        , quick = active |> Maybe.andThen .params |> Maybe.map quickOf |> Maybe.withDefault next.quick
                        , cases = Remote.refresh next.cases
                    }
            in
            ( applied, Cmd.batch [ Cmd.map ViewsMsg cmd, fetchCases applied ] )

        else
            ( next, Cmd.map ViewsMsg cmd )

    -- view, above the queue
    SavedViews.view ViewsMsg
        [ SavedViews.currentRule model.rule
        , SavedViews.currentParams [ ( "quick", model.quick ) ]
        ]
        model.views

Here `quickOf` reads the `"quick"` pair of the view's parameters and `fetchCases` sends
the rule and the quick filter to your server. Store and restore the views as
[`Klar.SavedViews`](Klar.SavedViews.md) says (`encode`, `changes`). A selection that is not
in the new answer is reported by the queue, not replaced; clear it with `setSelected`
when a view should start from no record. The queue's own search is not part of a view.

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
application's own, no search, no load-more action and no server count by default.
`record` and `id` are the application's types, as in `view`.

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

### `assignee`

```elm
assignee : (record -> Maybe String) -> Attribute record id msg
```

The name of the person a record is assigned to, drawn as a small
[`Klar.Avatar`](Klar.Avatar.md) with the initials after the `meta` facts at the end of
the row (the same name-only avatar as [`ListItem.avatar`](Klar.ListItem.md#avatar)).
`Nothing`, or a blank name, draws nothing: an unassigned record has no avatar. No
assignee by default.

    WorkQueue.assignee (\ticket -> Maybe.map .name ticket.assignee)

The name is not written out in the row (the row stays one line of facts), so it is
the avatar's tooltip, and a screen reader hears "Assigned to Ada Lovelace" once,
with the facts, as part of the row's description. Search also matches the name.
Like `meta` it is text, never a control: assigning belongs in `detail` or `onKey`.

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

Adds a search field for loaded titles, summaries, `meta` texts and `assignee`
names. Off by default.

### `onLoadMore`

```elm
onLoadMore : msg -> Attribute record id msg
```

Adds a "Load more" button under the list, for a queue that the server sends a
page at a time. The message asks for the next page; append the answer to `items`,
and give `loadingMore` while it is on its way. The selection stays, and so does the
focus on the button. Absent by default.

Give `totalCount` when the server counts: once every record is loaded the button
stays where it is as an unavailable "All loaded" (`aria-disabled`), so the
keyboard focus on it is not lost. Without a count, drop `onLoadMore` when the
server says there is nothing more; the button then goes away, so move the focus
yourself (`Klar.focus` on the queue's id, say).

### `loadingMore`

```elm
loadingMore : Bool -> Attribute record id msg
```

Whether the page that "Load more" asked for is on its way. Pass a field of your
model, set when you send the request and cleared when its answer (or its failure)
comes. While `True` the button is busy (`aria-busy` and `aria-disabled`, a spinner
over its label) and sends nothing, so a second press cannot load the same page
twice; it keeps its place and the keyboard focus. `False` by default.

    WorkQueue.loadingMore model.loadingMore

### `totalCount`

```elm
totalCount : Int -> Attribute record id msg
```

How many records the whole queue holds on the server, when the server counts
(the same idea as `FilterBar.totalCount`). The status above the list adds it
("20 of 20 loaded · 340 in queue"), and "Load more" becomes an unavailable "All
loaded" once every record is loaded. Unknown by default: the status counts the
loaded records only. A count below the number of loaded records cannot be true and
is ignored.

    WorkQueue.totalCount model.orderCount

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
