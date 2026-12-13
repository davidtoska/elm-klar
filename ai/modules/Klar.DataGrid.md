# Klar.DataGrid

An editable grid of typed cells: rows of text, numbers, amounts, dates and choices that the user edits in place with the keyboard, like a spreadsheet.

Import: `import Klar.DataGrid as Grid` | Group: Tables and lists

Types: `Msg`, `State`, `Column`, `Attribute`, `Change`, `Problem`

## Signatures

```elm
view : (Msg -> msg) -> List (Attribute id row msg) -> State id -> Html msg

-- State
type State id  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State id
update : Msg -> State id -> ( State id, Cmd Msg )
focusedCell : Ids.Ids id -> State id -> Maybe { row : id, column : String }
selection :
    Ids.Ids id
    -> State id
    -> Maybe { from : { row : id, column : String }, to : { row : id, column : String } }
editing : Ids.Ids id -> State id -> Maybe { row : id, column : String }
revertRow : Ids.Ids id -> id -> State id -> State id
revertAll : State id -> State id

-- Undo
undo : State id -> State id
redo : State id -> State id
canUndo : State id -> Bool
canRedo : State id -> Bool

-- Attributes
type Attribute id row msg  -- opaque: no constructors are exposed
rowId : Ids.Ids id -> (row -> id) -> Attribute id row msg
remote : Remote.Remote (List row) -> Attribute id row msg
onRetry : msg -> Attribute id row msg
columns : List (Column row) -> Attribute id row msg
virtual : Attribute id row msg
ariaLabel : String -> Attribute id row msg
settings : Settings.Settings -> Attribute id row msg

-- Columns
type Column row  -- opaque: no constructors are exposed
text : String -> { header : String, get : row -> String, set : String -> row -> row } -> Column row
number :
    String
    -> { header : String, get : row -> Maybe Float, set : Maybe Float -> row -> row }
    -> Column row
money :
    String
    -> { header : String, currency : Money.Currency, get : row -> Maybe Money.Money, set : Maybe Money.Money -> row -> row }
    -> Column row
date :
    String
    -> { header : String, get : row -> Maybe Date.Date, set : Maybe Date.Date -> row -> row }
    -> Column row
choice :
    String
    -> Ids.Ids value
    -> { header : String, options : List (Select.Option value), get : row -> Maybe value, set : Maybe value -> row -> row }
    -> Column row
readOnly : Column row -> Column row
required : Column row -> Column row
range : Float -> Float -> Column row -> Column row
whole : Column row -> Column row

-- Saving
type alias Change id row = { id : id, before : row, after : row, columns : List String }
type alias Problem id = { id : id, column : String, typed : String, problem : String }
changes : List (Attribute id row msg) -> State id -> List (Change id row)
problems : List (Attribute id row msg) -> State id -> List (Problem id)
canSave : List (Attribute id row msg) -> State id -> Bool
accept : List (Attribute id row msg) -> State id -> State id

-- Focus
cellId : Ids.Ids id -> State id -> id -> String -> String
inputId : Ids.Ids id -> State id -> id -> String -> String
focusAfterRemoval : Ids.Ids id -> State id -> List id -> id -> msg -> Cmd msg
```

## Documentation

An editable grid of typed cells: rows of text, numbers, amounts, dates and choices
that the user edits in place with the keyboard, like a spreadsheet.

Use when: the user edits many typed values in rows (a price list, stock counts) and saves them together.
Do not use when: the data is read-only; use [Klar.Table](Klar.Table.md). One record with labelled fields is [Klar.Form](Klar.Form.md).
Quick path: `init`, `update`, `view` with `rowId`, `remote`, `columns`, `ariaLabel`; save with `changes`, then `accept`

    import Klar.DataGrid as Grid
    import Klar.Ids as Ids
    import Klar.Money as Money
    import Klar.Remote as Remote exposing (Remote)

    -- model: { grid : Grid.State String, products : Remote (List Product) }
    -- init:  grid = Grid.init "price-grid"
    -- update:
    RetryProducts ->
        ( { model | products = Remote.refresh model.products }, loadProducts )

    GridMsg inner ->
        let
            ( grid, cmd ) =
                Grid.update inner model.grid
        in
        ( { model | grid = grid }, Cmd.map GridMsg cmd )

    SaveClicked ->
        -- the edited rows, each with the row as it was and with the typed values written in
        ( model, saveProducts (List.map .after (Grid.changes (gridAttributes model) model.grid)) )

    Saved (Ok saved) ->
        -- the application's rows now hold the values; forget the typed text
        ( { model | products = Remote.settle model.products (Ok saved) }
            |> (\m -> { m | grid = Grid.accept (gridAttributes m) m.grid })
        , Cmd.none
        )

    -- view:
    Grid.view GridMsg (gridAttributes model) model.grid

    gridAttributes model =
        [ Grid.ariaLabel "Price list"
        , Grid.settings model.settings
        , Grid.rowId Ids.string .sku
        , Grid.remote model.products
        , Grid.onRetry RetryProducts
        , Grid.columns
            [ Grid.text "sku" { header = "SKU", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly
            , Grid.money "price" { header = "Price", currency = Money.nok, get = .price, set = \v p -> { p | price = v } } |> Grid.required
            , Grid.number "stock" { header = "In stock", get = .stock, set = \v p -> { p | stock = v } } |> Grid.whole |> Grid.range 0 100000
            ]
        ]

Give `changes`, `problems`, `canSave` and `accept` the same attributes as `view`. Draw the
save button disabled while `canSave` is `False`.

The rows are [Klar.Remote](Klar.Remote.md) data (`remote`): the grid draws every state (loading,
failed with `onRetry`, empty, data, refreshing, old), and the grid's DOM id (the one given to
`init`) is on its root in every state, so `Klar.focus id` after Try again lands on it.
What the user typed is kept as typed until `revertRow`, `revertAll` or `accept`.

The state holds only strings: the DOM id of the grid, the focused cell (row key and
column id), the typed text per cell and the cell being edited. The key handlers in
`view` know the neighbouring cell and put it in the message, so `update` needs neither
rows nor columns, as in [Klar.Table](Klar.Table.md). The grid has the WAI-ARIA data grid roles and one Tab
stop (a roving `tabindex` on the focused cell).

### `view`

```elm
view : (Msg -> msg) -> List (Attribute id row msg) -> State id -> Html msg
```

The grid. Draw it with the rows and the columns as attributes:

    Grid.view GridMsg
        [ Grid.ariaLabel "Price list"
        , Grid.rowId Ids.string .sku
        , Grid.remote model.products
        , Grid.onRetry RetryProducts
        , Grid.columns [ Grid.text "name" { header = "Product", get = .name, set = \v p -> { p | name = v } } ]
        ]
        model.grid

## State

### `State`

```elm
type State id  -- opaque: no constructors are exposed
```

What the grid remembers: which cell has the Tab stop, what was typed and which
cell is being edited. The type variable is the application's row id type, as in
`rowId`.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

A grid message: give it to `update`.

### `init`

```elm
init : String -> State id
```

A grid with this DOM id (unique on the page).

### `update`

```elm
update : Msg -> State id -> ( State id, Cmd Msg )
```

Keep the focused cell and the typed text, and move the focus where a key asked.

### `focusedCell`

```elm
focusedCell : Ids.Ids id -> State id -> Maybe { row : id, column : String }
```

The cell that holds the Tab stop as the user left it: the row id and the
column id. `Nothing` before the user has been in the grid. A row or column that is
gone is still answered here; the grid itself hands the stop to the first cell.

### `selection`

```elm
selection :
    Ids.Ids id
    -> State id
    -> Maybe { from : { row : id, column : String }, to : { row : id, column : String } }
```

The range of cells the user has selected with Shift+Arrow, Shift+click or Mod+A:
`from` is the cell where the selection started, `to` the cell that has the focus (the
range is the box between them, in the grid's row and column order). `Nothing` when
at most one cell is selected: the focused cell alone is `focusedCell`. Escape, a
plain arrow, a plain click and editing end the range.

It is the box in the order of the rows and columns last given to `view`, and is only
meaningful against them: `Nothing` when its anchor or corner is not in the ids given here.

### `editing`

```elm
editing : Ids.Ids id -> State id -> Maybe { row : id, column : String }
```

The cell being edited, if any.

### `revertRow`

```elm
revertRow : Ids.Ids id -> id -> State id -> State id
```

Forget what was typed in this row: it shows the application's values again.

### `revertAll`

```elm
revertAll : State id -> State id
```

Forget everything that was typed, after a save (the application's rows now hold
the values) or to throw the edits away. A cell being edited keeps its text box and
its text, so a revert never takes the focus away from someone typing.

### Undo

The state keeps the last 100 steps of typed text. A committed edit (Enter, Tab, leaving
the text box with a changed text), Delete on a cell and `revertRow` are one step each;
Escape and an edit that ends with the text it began with are none. Mod+Z on a cell undoes,
Mod+Y or Mod+Shift+Z redoes, and the focus goes to the cell that changed; the grid's status
line says "Undone: Price of Hammer" (the row is named by its first column). In the text box of a cell being edited the keys are the
browser's own text undo. `revertAll` and `accept` forget the history (after a save the past
is no longer the user's to undo; both throw away the whole history, past and redo); a new
step forgets what could be redone. A step whose row is no longer in the grid is skipped
and dropped by the keys. The functions are for the application's own buttons and do nothing
while a cell is being edited; they only change the state, they do not move the DOM
focus (the keys do: Mod+Z focuses the undone cell, also in a `virtual` grid).

### `undo`

```elm
undo : State id -> State id
```

Undo the last step: the typed text goes back to what it was and the focus to the cell.
Nothing happens while a cell is being edited or when there is nothing to undo.

### `redo`

```elm
redo : State id -> State id
```

Do again what `undo` took back.

### `canUndo`

```elm
canUndo : State id -> Bool
```

Whether `undo` has a step to take back (and no cell is being edited).

### `canRedo`

```elm
canRedo : State id -> Bool
```

Whether `redo` has a step to do again.

## Attributes

### `Attribute`

```elm
type Attribute id row msg  -- opaque: no constructors are exposed
```

An attribute of `view` (and of `changes`, which reads the same rows and columns).

### `rowId`

```elm
rowId : Ids.Ids id -> (row -> id) -> Attribute id row msg
```

How a row is known: its id, with the `Ids` of the id type. Every row needs one,
unique in the grid; the focused cell and the typed text follow their row when the
rows are sorted. Without it a row is known by its position (as in `Klar.Table`)
and every column is read-only: `changes` could not name the rows, and typed text
would stay at its place when the order changes.

### `remote`

```elm
remote : Remote.Remote (List row) -> Attribute id row msg
```

The rows, in the order they are drawn, as [Klar.Remote](Klar.Remote.md) data (the same
name and meaning as `Klar.Table.remote`). `Loading` and `NotAsked` draw a skeleton of a
few rows (`aria-busy`), `Failed` draws the error with a Try again button that sends
`onRetry`, `Loaded []` says that there are no rows, and `Loaded` rows draw the grid.
Rows that are `Kept` are drawn as the grid whatever their freshness (dimmed and busy
while they are refreshed, with an "Old data" marker and a retry when the last refresh
failed): the same elements, so the focused cell and an open edit survive a refresh.
Without `remote` the grid shows the loading skeleton.

What the user typed is not touched by any of this: it stays in the `State` while the
rows are `Loading` or `Failed`, and meets its row again when the rows come back.
`changes`, `problems`, `canSave` and `accept` read the rows of `Loaded` and `Kept`; with
no rows (`Loading`, `NotAsked`, `Failed`) `changes` and `problems` are empty, `canSave`
is `True` and `accept` leaves the state as it is.

    Grid.remote model.products

### `onRetry`

```elm
onRetry : msg -> Attribute id row msg
```

The message `view` sends when the user presses Try again after the rows failed
(`Remote.Failed`). Send the request again and set the rows to `Remote.refresh model.products`
(or `Loading`); then call `Klar.focus` with the grid's id (the one given to `init`),
because the button goes away with the failure. Without it a failure draws no button.

### `columns`

```elm
columns : List (Column row) -> Attribute id row msg
```

The columns, in the order they are drawn.

### `virtual`

```elm
virtual : Attribute id row msg
```

Draw only the rows in view, for a long grid (thousands of rows): the grid scrolls
in a box 30rem high with its header in view, and the rows are one line high. The keys
scroll to the cell they move to, and PageUp and PageDown move a screenful.

### `ariaLabel`

```elm
ariaLabel : String -> Attribute id row msg
```

The accessible name of the grid, for a grid with no visible heading.

### `settings`

```elm
settings : Settings.Settings -> Attribute id row msg
```

The language of the grid's own text and of the numbers, amounts and dates in
its cells, and today (for a date typed as `today` or `+3`), from the application's
settings.

## Columns

`text`, `number`, `money` (exact, one currency), `date` and `choice` (one of a few
[Klar.Select](Klar.Select.md) options) read and write a cell as a typed value. The rules
`required`, `range` and `whole` make a typed text invalid, and `readOnly` makes a column
not editable.

### `Column`

```elm
type Column row  -- opaque: no constructors are exposed
```

A column: an id (unique in the grid), a header, how a cell shows its row, how a
typed text is read and written back into a copy of the row, and its rules.

### `text`

```elm
text : String -> { header : String, get : row -> String, set : String -> row -> row } -> Column row
```

A text column: what the cell shows (`get`) and how a typed text goes into a
copy of the row (`set`). The text is kept and written exactly as typed.

    Grid.text "name" { header = "Product", get = .name, set = \value product -> { product | name = value } }

### `number`

```elm
number :
    String
    -> { header : String, get : row -> Maybe Float, set : Maybe Float -> row -> row }
    -> Column row
```

A number column. The cell shows the number as the language writes it, and a
typed text is read in that language (`1 234,5` in Norwegian, `1,234.5` in English;
the unclear `10.000` is refused, as in every number field of Klar). An empty cell
is `Nothing`. Add `required`, `range` or `whole`.

    Grid.number "price" { header = "Price", get = .price, set = \value product -> { product | price = value } }
        |> Grid.required
        |> Grid.range 0 100000

### `money`

```elm
money :
    String
    -> { header : String, currency : Money.Currency, get : row -> Maybe Money.Money, set : Maybe Money.Money -> row -> row }
    -> Column row
```

An amount of money in one currency, exact (never a `Float`). The cell shows the
amount as the language writes it, without the currency (put it in the header), and a
typed text is read like `Money.parse` reads it: `1 234,50` in Norwegian, `1,234.50`
in English, the currency's code or symbol around it allowed, more decimals than the
currency has refused. An empty cell is `Nothing`; add `required`.

    Grid.money "price" { header = "Price (NOK)", currency = Money.nok, get = .price, set = \value product -> { product | price = value } }

### `date`

```elm
date :
    String
    -> { header : String, get : row -> Maybe Date.Date, set : Maybe Date.Date -> row -> row }
    -> Column row
```

A date. The cell shows it in the short form of the language (`20.10.2026` in
Norwegian, `2026-10-20` in English) and reads a typed date the way `Klar.DatePicker`
does (`20.10`, `2026-10-20`, `today`, `+3` with today from `settings`). An empty cell is
`Nothing`; add `required`.

    Grid.date "due" { header = "Due", get = .due, set = \value order -> { order | due = value } }

### `choice`

```elm
choice :
    String
    -> Ids.Ids value
    -> { header : String, options : List (Select.Option value), get : row -> Maybe value, set : Maybe value -> row -> row }
    -> Column row
```

One of a few options (`Select.option value label`). The cell shows the label of
the row's value; while editing, the text box suggests the labels, and a typed text
must be one of them (upper or lower case alike; a name two options share is refused).
A disabled option is shown but not chosen. An empty cell is `Nothing`; add `required`.
Values are compared by their key in `Ids`, as `Form.Spec.choice` does.

    Grid.choice "status"
        statusIds
        { header = "Status"
        , options = [ Select.option Active "Active", Select.option Paused "Paused" ]
        , get = .status >> Just
        , set = \value product -> { product | status = Maybe.withDefault product.status value }
        }

### `readOnly`

```elm
readOnly : Column row -> Column row
```

A column that is shown but not edited (`aria-readonly`).

### `required`

```elm
required : Column row -> Column row
```

An empty cell is a problem ("Required"), as `Form.Spec.required`.

### `range`

```elm
range : Float -> Float -> Column row -> Column row
```

A number from `low` to `high`, both included, as `Form.Spec.range`. A number
outside stays as typed, with the problem. It checks `number` columns and `money`
columns (the amount in the main unit, 125.5 for 125.50 NOK); `text`, `date` and
`choice` columns ignore it.

### `whole`

```elm
whole : Column row -> Column row
```

A whole number: no decimals, as `Form.Spec.whole`. It checks `number` columns and
`money` columns (whole currency units, no minor units); `text`, `date` and `choice`
columns ignore it.

## Saving

The application reads the edited rows with `changes`: each with the row as it was and the
row with the typed values written in by the columns' `set`. Text that cannot be read is
listed by `problems` and left out of `after`.

### `Change`

```elm
type alias Change id row = { id : id, before : row, after : row, columns : List String }
```

An edited row: its id, the row as the application gave it, the row with the
valid typed values written in, and the ids of those columns.

### `Problem`

```elm
type alias Problem id = { id : id, column : String, typed : String, problem : String }
```

A cell whose typed text cannot be saved: the row id, the column id, the text as
typed and the problem, in the language of `settings`.

### `changes`

```elm
changes : List (Attribute id row msg) -> State id -> List (Change id row)
```

The rows with valid typed values that differ from the row's own, in the order
of the rows. Give it the same attributes as `view` (it needs `rowId`, `remote` and
`columns`; it reads the rows of `Loaded` and `Kept`, and is empty with no rows). A cell whose typed text is what the row shows is no change; an invalid
cell is left out of `after` and listed by `problems`.

### `problems`

```elm
problems : List (Attribute id row msg) -> State id -> List (Problem id)
```

The cells whose typed text cannot be saved, in the order of the rows and columns.

### `canSave`

```elm
canSave : List (Attribute id row msg) -> State id -> Bool
```

Whether the typed values can be saved: there is no problem. Draw the save button
disabled (or show the problems) while this is `False`.

### `accept`

```elm
accept : List (Attribute id row msg) -> State id -> State id
```

After a save: forget the typed text that the rows now hold. Call it when the
server has answered and your rows carry the saved values, with the same attributes as
`view`. A cell typed after the save started (its text differs from the row), an
invalid cell and the cell being edited keep their text, so nothing the user typed
while the request was on its way is lost. The text of rows that are no longer in
the rows is forgotten. Use `revertAll` to throw edits away.

## Focus

### `cellId`

```elm
cellId : Ids.Ids id -> State id -> id -> String -> String
```

The DOM id of a cell, for `Klar.focus` (after a save, or to bring the user to a
problem): the row id and the column id.

    Klar.focus (Grid.cellId Ids.string model.grid "sku-17" "price") NoOp

### `inputId`

```elm
inputId : Ids.Ids id -> State id -> id -> String -> String
```

The DOM id of the text box of the cell being edited, for `Klar.focus`.

### `focusAfterRemoval`

```elm
focusAfterRemoval : Ids.Ids id -> State id -> List id -> id -> msg -> Cmd msg
```

Moves focus after your application removes a row, because the cell that had it is
gone. Focus goes to the cell in the same column as the grid's focused cell, in the next
row, else in the row before it, else to the grid itself (the id given to `init`). Give it
the row ids as they were **before** you removed the row, and the id that goes. Use it
after your update has taken the row out of the rows; the last argument is the message
the focus task sends (usually a no-op).

    RemoveRow id ->
        ( { model | products = Remote.map (List.filter (\p -> p.sku /= id)) model.products }
        , Grid.focusAfterRemoval Ids.string model.grid (model.products |> Remote.toMaybe |> Maybe.withDefault [] |> List.map .sku) id NoOp
        )

## Keys

Keys on a cell: the arrows, Home and End (in the row), Mod+Arrow (to the edge of the
grid in that direction), Mod+Home and Mod+End (the first and the last cell), PageUp
and PageDown (ten rows). Enter or F2 starts editing with the cell's text; a printable
key starts editing with that key as the text; Backspace starts editing with an empty
text; Delete empties the cell at once (as in a spreadsheet); a double click starts
editing with the cell's text. A key typed before the text box has the focus is added to the text.
Shift with any of the moves (Shift+Arrow, Shift+Home, Mod+Shift+Arrow, Shift+PageDown ...) or a click
with Shift selects the box of cells from where it started to the cell with the focus; Mod+A selects every cell;
Escape, a move without Shift, a click or editing ends the range (read it with `selection`).
While a range exists Backspace and Delete do nothing: they are left for clearing the range.
Read-only cells do not edit. With an input method (Japanese, Chinese, Korean) start
with Enter or F2: a key on a cell is not composed.

Keys while editing: Enter keeps the text and moves down (Shift+Enter up), Tab keeps it
and moves right (Shift+Tab left) past read-only cells, wrapping to the next row and leaving the grid at
its first and last cell; at the top or bottom row Enter ends the edit on its own
cell. Escape puts back the text the cell had when editing started
and keeps the focus on the cell. Leaving the text box with the pointer keeps the text.
The arrows belong to the text box. Switching to another
application keeps the edit open.
