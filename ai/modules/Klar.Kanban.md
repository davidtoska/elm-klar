# Klar.Kanban

A dense board of ordered work columns, with explicit card moves, work-in-progress limits and keyboard operation that does not depend on dragging.

Import: `import Klar.Kanban as Kanban` | Group: Arranging

Types: `Msg`, `Move`, `Limit`, `State`, `Column`, `Problem`, `Attribute`

## Signatures

```elm
view :
    (Msg -> msg)
    -> List (Attribute cardId msg)
    -> { label : String, columns : Remote.Remote (List (Column columnId card)), columnIds : Ids.Ids columnId, cardIds : Ids.Ids cardId, cardId : card -> cardId, title : card -> String, content : card -> Html msg }
    -> State
    -> Html msg

-- Columns
type Column columnId card  -- opaque: no constructors are exposed
type Limit  -- opaque: no constructors are exposed
column : columnId -> String -> List card -> Column columnId card
remoteColumn : columnId -> String -> Remote.Remote (List card) -> Column columnId card
cards : Column columnId card -> List card
limit : Int -> Maybe Limit
withLimit : Limit -> Column columnId card -> Column columnId card

-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State
update : Msg -> State -> ( State, Cmd Msg )
focusCard : Ids.Ids cardId -> cardId -> State -> Cmd Msg
collapsedIds : Ids.Ids columnId -> State -> List columnId
setCollapsedIds : Ids.Ids columnId -> List columnId -> State -> State

-- Move requests
type Move cardId columnId  -- opaque: no constructors are exposed
type Problem  -- opaque: no constructors are exposed
move : Ids.Ids cardId -> Ids.Ids columnId -> State -> State -> Maybe (Move cardId columnId)
cardId : Move cardId columnId -> cardId
source : Move cardId columnId -> columnId
target : Move cardId columnId -> columnId
position : Move cardId columnId -> Int
applyMove :
    Ids.Ids cardId
    -> Ids.Ids columnId
    -> (card -> cardId)
    -> Move cardId columnId
    -> List (Column columnId card)
    -> Result Problem (List (Column columnId card))
problemText : Locale.Locale -> Problem -> String

-- Attributes
type Attribute cardId msg  -- opaque: no constructors are exposed
onOpen : (cardId -> msg) -> Attribute cardId msg
disabled : Bool -> Attribute cardId msg
headingLevel : Int -> Attribute cardId msg
onRetry : msg -> Attribute cardId msg
onRetryColumn : Ids.Ids columnId -> (columnId -> msg) -> Attribute cardId msg
saves : (cardId -> Remote.Remote ()) -> Attribute cardId msg
onRetrySave : (cardId -> msg) -> Attribute cardId msg
settings : Settings.Settings -> Attribute cardId msg
```

## Documentation

A dense board of ordered work columns, with explicit card moves, work-in-progress
limits and keyboard operation that does not depend on dragging.

Use when: work moves between stages and the order inside a stage matters.
Do not use when: one list only needs reordering; use `Klar.Sortable`, or `Klar.WorkQueue` for reviewing one record beside its details.
Quick path: `column`, `init`, `update`, `move`, `applyMove`, `view`

    import Klar.Kanban as Kanban

    -- model: board : Kanban.State, columns : List (Kanban.Column StageId Order)
    --        moveProblem : Maybe Kanban.Problem
    -- init: Kanban.init "orders-board"
    BoardMsg inner ->
        let
            ( board, cmd ) =
                Kanban.update inner model.board

            next =
                { model | board = board }
        in
        case Kanban.move orderIds stageIds model.board board of
            Just change ->
                case Kanban.applyMove orderIds stageIds .id change model.columns of
                    Ok columns ->
                        ( { next | columns = columns, moveProblem = Nothing }, Cmd.map BoardMsg cmd )

                    Err problem ->
                        ( { next | moveProblem = Just problem }, Cmd.map BoardMsg cmd )

            Nothing ->
                ( next, Cmd.map BoardMsg cmd )

    -- view:
    Kanban.view BoardMsg []
        { label = "Order fulfilment", columns = Remote.Loaded model.columns
        , columnIds = stageIds, cardIds = orderIds, cardId = .id
        , title = .number, content = viewOrderSummary
        }
        model.board

Make columns with `column`; `limit` validates a non-negative capacity and `withLimit`
attaches it. A full column refuses incoming cards, while cards already there may
be reordered or moved out, even if a server update put the count over the limit.
The board never truncates or silently removes cards.

Press a card's move button, then use Up/Down or Home/End to choose its position and
Left/Right to choose the next available column. Enter or Space confirms; Escape or Tab
cancels. Pointer and touch users use the same button and the native destination/position
selectors: this "Move to…" panel is the whole interaction, so there is no long-press or
drag gesture to learn. A move is a request: only the application applies or persists it.
Confirming the place the card started from is not a move: `move` returns `Nothing`.
A polite status region says each step in words: the card and its place when picked
(stage, "position 2 of 5"), each proposed place, any full stage that Left/Right passed
over, the request, and on Escape or Tab the place the card stays in.
`applyMove` rejects a request when column order, card ids/order or limits changed
since the move began. Editing only card content does not invalidate a move.
Show a rejected move with `problemText` in the page; do not silently discard an `Err`.

Column ids must be unique; card ids must be unique across the whole board. Bad data
is still shown, with a warning and all movement disabled. Unknown ids or stale
requests produce an explicit `Problem`, never a guessed destination. There is no drag
gesture or swimlane model; all operations have ordinary controls.

Dense boards: every column header has a collapse button (`aria-expanded`); a collapsed
column is a narrow strip with its title and count, and its button expands it again. The
board keeps this in its `State`, so nothing needs wiring; read it with `collapsedIds` to
save it and start from it with `setCollapsedIds`. A collapsed column is still a
destination: Left/Right and the "Move to…" panel reach it, and after a move into it focus
goes to its button. A column with more than 50 cards shows the first 50 and a
"Show 50 more" button; each press reveals 50 more and moves focus to the first newly shown
card; the polite status also says the count, which focus alone does not. The collapse
buttons and "Show more" are a view preference, not a move, so they stay enabled when the
board is `disabled`, stale or refreshing (only the open column of a card being moved
cannot be collapsed). The card being moved and the last moved card are always drawn. Cards are never
dropped from the data, only from the drawing: the count stays the whole column.

    -- Start with the finished stage folded away:
    Kanban.init "orders-board" |> Kanban.setCollapsedIds stageIds [ Shipped ]

Keep the command from `update`: it restores focus to the moved card after a local
move. For a server-confirmed move, call `focusCard` after applying the answer.
For an optimistic move, apply it at once, keep the columns and the `Move` from before,
and put the columns back if the server refuses. Give the board the save of each card
with `saves` (the same [Klar.Remote](Klar.Remote.md) `()` as `DataGrid.saves`): the card
shows "saving", then "not saved" with the server's problem and "Try again"
(`onRetrySave`), and a polite line counts the cards. Applying the kept `Move` again
works, as the columns are back to what it was made against. If the board changed in
the meantime (a refresh, another move), `applyMove` returns a `Problem`: do not retry;
drop the kept move and its save (`NotAsked`), keep the columns the refresh gave, and
show `problemText` instead of trying again:

    -- model: before : List (Kanban.Column StageId Order), pending : Maybe (Kanban.Move OrderId StageId)
    --        moveSave : Remote ()
    -- Ok columns from applyMove:
    ( { next | columns = columns, before = model.columns, pending = Just change, moveSave = Remote.Loading }, saveMove change )

    -- SavedMove result: on Err, the card goes back to where it was, marked "not saved"
    ( { model
        | columns =
            if result == Ok () then
                model.columns

            else
                model.before
        , moveSave = Remote.settle model.moveSave result
      }
    , Cmd.none
    )

    -- RetryMove _: apply model.pending to model.columns again and send it, with
    -- moveSave = Remote.refresh model.moveSave (the line stays, its button busy)
    -- view:
    Kanban.saves
        (\id ->
            if Maybe.map Kanban.cardId model.pending == Just id then
                model.moveSave

            else
                Remote.NotAsked
        )

    Kanban.onRetrySave RetryMove

Use the root id from `init` with `Klar.focus` in a retry handler. Every `Remote`
state is drawn; stale or refreshing data remains visible but cannot be moved.

Columns that load on their own: make them with `remoteColumn` and a `Remote` of the
cards, and give `onRetryColumn` the message that loads one column again. A loading
column shows placeholder cards and says once, politely, that it is loading; a failed
one shows the problem and "Try again"; a refreshing or old one keeps its cards, dimmed,
with the old-data marker. Its count shows only what is known: no count and never "full"
before the cards are there. Cards cannot be moved into or out of a column that is not
loaded, refreshing or old; the arrow keys pass over it and say so, and the "Move to…"
panel shows it disabled with its state. A column that finishes loading during a move
does not cancel it: it becomes a destination. A column that loses its cards while one
of them is being moved ends that move ("The board changed") and focus goes to the
column. After "Try again" the board puts the focus on the column's body, so nothing
needs wiring for focus. A collapsed failed column shows "Try again" on its strip.

    -- model: received : List Order, shipped : Remote (List Order)
    Kanban.view BoardMsg
        [ Kanban.onRetryColumn stageIds LoadStage ]
        { label = "Order fulfilment"
        , columns =
            Remote.Loaded
                [ Kanban.column Received "Received" model.received
                , Kanban.remoteColumn Shipped "Shipped" model.shipped
                ]
        , columnIds = stageIds, cardIds = orderIds, cardId = .id
        , title = .number, content = viewOrderSummary
        }
        model.board

    -- update: LoadStage Shipped -> ( { model | shipped = Remote.Loading }, fetchShipped )

### `view`

```elm
view :
    (Msg -> msg)
    -> List (Attribute cardId msg)
    -> { label : String, columns : Remote.Remote (List (Column columnId card)), columnIds : Ids.Ids columnId, cardIds : Ids.Ids cardId, cardId : card -> cardId, title : card -> String, content : card -> Html msg }
    -> State
    -> Html msg
```

Draws the supplied stages and records without truncation. Ids are your types;
`title` names each card and `content` supplies its body without wrapping its actions.
Stale and refreshing boards cannot be moved; inspect or retry them first.

## Columns

### `Column`

```elm
type Column columnId card  -- opaque: no constructors are exposed
```

One stage, containing your records in their displayed order.

### `Limit`

```elm
type Limit  -- opaque: no constructors are exposed
```

A validated maximum number of cards permitted to enter a stage.

### `column`

```elm
column : columnId -> String -> List card -> Column columnId card
```

Creates a stage without a WIP limit. The label is your text; empty stages stay visible.

### `remoteColumn`

```elm
remoteColumn : columnId -> String -> Remote.Remote (List card) -> Column columnId card
```

Creates a stage whose cards load on their own, as `column` with a `Remote` of the
cards. `Loading` and `NotAsked` draw placeholder cards, `Failed` the problem with
"Try again" (sent by `onRetryColumn`), `Loaded` the cards or "No cards", and `Kept`
the cards dimmed with the old-data marker. Only a loaded column that is not being
refreshed takes part in moves. `withLimit` works the same; the limit is shown, but a
column without cards is never "full".

    Kanban.remoteColumn Shipped "Shipped" model.shipped

### `cards`

```elm
cards : Column columnId card -> List card
```

Records in a stage, in order. The application owns these values. A `remoteColumn`
whose cards are not there yet (loading or failed) has none.

### `limit`

```elm
limit : Int -> Maybe Limit
```

Validates a capacity. Zero accepts no incoming cards; negatives return `Nothing`.

### `withLimit`

```elm
withLimit : Limit -> Column columnId card -> Column columnId card
```

Attaches a capacity to a stage. Existing cards are never removed or hidden.

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

Interaction state only: the current move proposal, which columns are collapsed and
how many cards long columns show; never your application records.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

Internal move controls. Route every message through `update`.

### `init`

```elm
init : String -> State
```

Creates a board with no card being moved, every column expanded and long columns
showing their first 50 cards. The DOM id must be unique on the page.

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Changes only the proposal until confirmation, then records one request and
restores focus to the card's move button. The application still decides what to save.

### `focusCard`

```elm
focusCard : Ids.Ids cardId -> cardId -> State -> Cmd Msg
```

Restores focus after an asynchronous server answer moves a card. Map the command
with the same message constructor used for `update`. When the card is in a collapsed
column, focus goes to that column's expand button when the card is the one last moved on
this board, else to the board itself.

### `collapsedIds`

```elm
collapsedIds : Ids.Ids columnId -> State -> List columnId
```

The columns the person has collapsed, in no particular order; save them to restore
the board later with `setCollapsedIds`. Keys that `Ids` cannot read back are left out.

### `setCollapsedIds`

```elm
setCollapsedIds : Ids.Ids columnId -> List columnId -> State -> State
```

Collapses exactly these columns and expands every other one. Use it with `init` to
start a board with finished stages folded away, or to restore a saved layout. An id that
is not on the board is kept, returned by `collapsedIds`, and collapses that column if it
appears later. A column holding the card being moved is drawn open
until the move ends.

## Move requests

### `Move`

```elm
type Move cardId columnId  -- opaque: no constructors are exposed
```

A request tied to the exact board order and limits the person reviewed.

### `Problem`

```elm
type Problem  -- opaque: no constructors are exposed
```

A rejected request. Read its localised explanation with `problemText`.

### `move`

```elm
move : Ids.Ids cardId -> Ids.Ids columnId -> State -> State -> Maybe (Move cardId columnId)
```

Reads a confirmation from the states immediately before and after one `update`.
The same pair cannot describe multiple moves; unknown keys return `Nothing`.

### `cardId`

```elm
cardId : Move cardId columnId -> cardId
```

Application id of the card that should move.

### `source`

```elm
source : Move cardId columnId -> columnId
```

Application id of the stage the card came from.

### `target`

```elm
target : Move cardId columnId -> columnId
```

Application id of the destination stage.

### `position`

```elm
position : Move cardId columnId -> Int
```

Zero-based insertion index in the destination after removing the card from its
source. A move within one stage uses this same rule and never counts the card twice.

### `applyMove`

```elm
applyMove :
    Ids.Ids cardId
    -> Ids.Ids columnId
    -> (card -> cardId)
    -> Move cardId columnId
    -> List (Column columnId card)
    -> Result Problem (List (Column columnId card))
```

Applies one request to current application data, or returns a problem without
changing it. Uses exact ids/order/limits as a revision guard; card content may change.
Reordering an already over-limit stage is allowed because it does not increase WIP.
Only columns that have cards on both sides are compared, so a `remoteColumn` that
loaded since the move does not reject it; a source or destination whose cards are not
there (loading or failed) is a problem ("The card or destination is no longer
available."). A column's `Remote` state is kept:
a refreshing column stays refreshing with the card in it.

### `problemText`

```elm
problemText : Locale.Locale -> Problem -> String
```

A human explanation of an invalid board, changed snapshot, full stage or unknown
destination. No application data is changed when `applyMove` returns a problem.

## Attributes

### `Attribute`

```elm
type Attribute cardId msg  -- opaque: no constructors are exposed
```

Optional board behaviour. Later attributes win; the board is movable by default.

### `onOpen`

```elm
onOpen : (cardId -> msg) -> Attribute cardId msg
```

Turns card titles into buttons sending their application id. Absent by default.

### `disabled`

```elm
disabled : Bool -> Attribute cardId msg
```

Prevents new moves and confirmation. Existing cards remain readable. Defaults to `False`.

### `headingLevel`

```elm
headingLevel : Int -> Attribute cardId msg
```

Level of column headings, from 1 through 6. Defaults to 3; other values use 3.

### `onRetry`

```elm
onRetry : msg -> Attribute cardId msg
```

Retry message for initial errors and failed refreshes. Absent by default.

### `onRetryColumn`

```elm
onRetryColumn : Ids.Ids columnId -> (columnId -> msg) -> Attribute cardId msg
```

The message that loads one `remoteColumn` again, given its id: sent by "Try again"
in a failed column (also on its strip when it is collapsed) and by the old-data marker of
a column whose refresh failed. Set the column to `Loading` (or `Remote.refresh` it) and
fetch it; either way the board moves the focus to the column's body (to its expand
button when collapsed), so it does not fall to the page when the button goes away. The
button is shown only when the problem is worth retrying (`Remote.isRetryable`). Absent by
default (no button). `onRetry` stays the retry of the whole board.

The `Ids` are the board's `columnIds`: the board reads the column's id back from them.
Other components' retries (`Tree.onRetryChildren`) take only the message, but here
neither `Column` (it has no `msg` type) nor `Attribute` (it has no `columnId` type) can
carry one.

    Kanban.onRetryColumn stageIds LoadStage

### `saves`

```elm
saves : (cardId -> Remote.Remote ()) -> Attribute cardId msg
```

The save of each card, for an application that saves moves (or any change of a
card) on a server: the same [Klar.Remote](Klar.Remote.md) vocabulary and the same meaning as
`DataGrid.saves`, given a card's id. A card whose save is `NotAsked` (the default for
every card) shows nothing.

  - `Loading`, or `Remote.refresh` of an earlier save: **saving**. A clock beside the
    card's title, and "(saving)" for a screen reader.
  - `Loaded ()` (and a fresh `Kept`): **saved**, a check mark and "(saved)".
  - `Failed problem` (and a `Kept` whose last save failed): **not saved**. A warning
    mark, and a line in the card with "Not saved." and the problem's `Remote.title` and
    `Remote.detail` (the server's message, from `Remote.withDetail`); the card's move
    button is described by it. "Try again" (named "Try again: ORD-1042", the card's
    title) sends `onRetrySave` and moves the focus to the card's move button, so it is
    not lost when the line goes away, also when the card moves to another stage (to
    that stage's expand button when it is collapsed, as with `focusCard`).
    The button is left out when `Remote.isRetryable` says the same request would fail
    the same way (a conflict, a validation problem), and while the board is `disabled`
    (the move buttons are disabled then and could not take the focus).
    `Remote.refresh` of the failure keeps the line, with its button busy, while the
    save is sent again.

A card with a save (saving, saved or not saved) is always drawn, also past the 50
cards a long column shows (with the cards before it), so a saved card does not vanish
under the focus; it goes back into the page once its save is `NotAsked`. A polite line
under the help text counts the cards of the whole board: "Saving 1 card", "1 card not
saved", "Saved 2 cards" (a failed card sent again counts as saving; the saved ones only
once nothing is saving). A card in a collapsed column is counted there, and shown
when the column is opened. The board keeps no copy: start a save with `Remote.Loading` (or
`Remote.refresh`), end it with `Remote.settle`, and drop it (`NotAsked`) when it no
longer matters. Whether the card stays in its new stage or goes back is the
application's choice (see the module documentation).

    Kanban.saves (\id -> Dict.get (Ids.toKey orderIds id) model.moveSaves |> Maybe.withDefault Remote.NotAsked)

### `onRetrySave`

```elm
onRetrySave : (cardId -> msg) -> Attribute cardId msg
```

The message of "Try again" on a card that was not saved (see `saves`), with the
card's id. Without it a card that was not saved shows its problem and no button.

### `settings`

```elm
settings : Settings.Settings -> Attribute cardId msg
```

Built-in text language and formatting of retained-data timestamps in the application's zone. Defaults to
`Settings.default`: English, explicitly UTC.
