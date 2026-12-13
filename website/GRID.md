# Klar.Grid: design

The API sketch below is superseded by the module docs of `Klar.DataGrid`.

Status: slice 1 built as the unexposed module `Klar.DataGrid` (December 2026). It is
named DataGrid, not Grid, because `Klar.Layout` already uses "grid" (and the class
`klar-grid`) for its responsive layout grid; the name below is the provisional one. This is the
"write the design first" step that ROADMAP asks for before a grid is implemented.

## What it is for

An editable table for the work that business applications do in a spreadsheet today:
correcting a price list, filling in order lines, fixing a batch of imported rows. Every
column has a type (text, whole number, decimal, money, date, choice), every cell is
checked as it is typed, and the application reads back exactly which rows changed and
how. The grid never owns the rows: they stay the application's records, and the grid
keeps only what the user typed.

`Klar.Table` stays the component for reading, sorting, filtering and selecting rows.
The grid is for typing into cells. One way for each job.

## Not in the grid (non-goals)

- Formulas, merged cells, cell styles chosen by the user, charts in cells.
- Rows the user adds or removes in the grid itself (the application adds a row to its
  list; slice 2 may add an "add row" action that asks the application).
- Server-side paging and sorting (the grid edits the rows it is given; for large sets
  the application pages and saves between pages).
- In the first slice also: range selection, copy and paste of ranges, fill down, undo
  (slice 2, on `Klar.History`), pinned columns, column resize, a date picker popup.

## Decisions

1. **Cell editing, not row editing.** A cell is edited on its own (Enter or typing starts,
   Enter, Tab or leaving the cell ends). A row has no Save or Cancel of its own; the
   application saves the changes it reads with `changes`, and `revertRow` undoes a row.
   Reason: correcting many cells in a column is the common job, and a save per row is
   a round trip per row. A row mode can be added later without changing cell mode.
2. **Typed columns with `get` and `set`, no value union.** Each column reads its value from
   the row (`get`) and writes a valid value back into a copy of the row (`set`). A change
   is `{ id, before : row, after : row, columns : List String }`: the application encodes
   `after` with its own encoder. Money stays `Money`, dates stay `Date`, choices stay the
   application's own type. The functions live in the column list, which `view` and
   `changes` take as arguments; `State` and `Msg` hold only strings (AGENTS.md).
3. **What the user typed is kept, always.** `State` holds the exact text of every edited
   cell. It is never reformatted, rounded, clamped or put back while it is invalid or
   being edited (AGENTS.md rule 7). Validity is derived in `view`, `changes` and
   `problems` from that text, the column and the language of `settings`. `changes` leaves
   an invalid cell out of `after`; `problems` lists it with its text and the reason;
   `canSave` is false while there is one. Only `revertRow`, `revertAll` and `accept`
   (after a successful save) remove typed text.
4. **The same readers as the rest of Klar.** Numbers through `Klar.Internal.Number.read`
   (both languages, the "unclear 10.000" refusal), money through `Money.parse`, dates
   through `Klar.Date`, and the column rules use the names and texts of `Form.Spec`
   (`required`, `range`, `rule`, `minDate`, `minMoney` ...). A test checks that a grid
   column and a form field give the same verdict for the same typed text.
5. **Keyboard (WAI-ARIA data grid).** The grid is one Tab stop (roving tabindex on the
   focused cell). Arrows, Home and End (row), Ctrl+Home and Ctrl+End (grid), PageUp and
   PageDown move. Enter or F2 starts editing with the text kept and the caret at the end;
   a printable key starts editing and replaces the text with that key. Escape ends
   editing and restores the text the cell had when editing started; focus stays on the
   cell. Enter keeps the text and moves down (Shift+Enter up), Tab keeps it and moves
   right (Shift+Tab left), wrapping to the next row, and at the first and last cell
   leaves the grid. Leaving the cell with the pointer keeps the text too. While editing,
   the arrows belong to the text box. Keys of an input method composition are left alone.
6. **Dates are typed in slice 1** (ISO and the order of the language); the picker popup
   comes in slice 2. Money has one currency per column.

## Accessibility

`role=grid` with `aria-label`, `aria-rowcount` and `aria-colcount` (the grid may draw
only a window of its rows), rows with `aria-rowindex` (the header row is 1), cells
`gridcell` / `columnheader` with `aria-colindex`, `aria-readonly` on read-only columns.
An invalid cell has `aria-invalid=true` and `aria-describedby` pointing at a hidden
message element drawn only for invalid cells; it also has a red inset border and an
icon (never colour alone), and the focused invalid cell shows its message as a visible
bubble. A changed cell has a visible mark and a hidden "changed" text. One always-drawn
polite status line under the grid says how many cells need attention (no announcement
per keystroke; see the live-region rules in AGENTS.md).

## API sketch (slice 1)

```elm
Grid.init : String -> State id
Grid.update : Msg -> State id -> ( State id, Cmd Msg )
Grid.view : (Msg -> msg) -> List (Attribute id row msg) -> State id -> Html msg

-- attributes
Grid.rowId : Ids id -> (row -> id) -> Attribute id row msg
Grid.rows : List row -> Attribute id row msg
Grid.columns : List (Column row) -> Attribute id row msg
Grid.ariaLabel : String -> Attribute id row msg
Grid.settings : Settings -> Attribute id row msg
Grid.maxHeight : Int -> Attribute id row msg -- draws a window of the rows

-- columns: an id, a header, how to read and write the row, and the rules
Grid.text : String -> { header : String, get : row -> String, set : String -> row -> row } -> List Rule -> Column row
Grid.int : String -> { header : String, get : row -> Maybe Int, set : Maybe Int -> row -> row } -> List Rule -> Column row
Grid.decimal, Grid.money, Grid.date, Grid.select -- same shape, typed
-- (as built: the id is an opaque Grid.ColumnId made with Grid.columnId, as Table's;
--  Grid.money takes its Currency first and Grid.choice its Ids first, as Form.Spec)

-- reading
Grid.changes : List (Attribute id row msg) -> State id -> List (Change id row)
Grid.problems : List (Attribute id row msg) -> State id -> List (Problem id)
Grid.canSave : List (Attribute id row msg) -> State id -> Bool
Grid.accept, Grid.revertAll : State id -> State id
Grid.revertRow : Ids id -> id -> State id -> State id
```

`update` needs no columns and no rows: the messages carry keys and text only (the key
handlers in `view` know the neighbouring cell and put it in the message), as
`Klar.Table` does. Names are provisional until slice 1 is reviewed against AGENTS.md
rule 8 (one way, `label`/`ariaLabel`, `onChange`).

## Slices

- S1: types, `State`, `Msg`, DOM ids; read-only text columns; `role=grid`, roving
  tabindex, navigation keys; tests of the key table and the ARIA.
- S2: editing text cells: start, typed text, Enter/Tab/Escape/leaving, the typed text kept,
  changed marks, `changes`, `revertRow`, `revertAll`, `accept`; tests, rule 7 included.
- S3: whole number, decimal and money columns with their rules, `problems`, invalid cells
  (ARIA, message, bubble, status line); tests in both languages.
- S4: date and choice columns; 10 000-row window (only the drawn rows in the DOM,
  Ctrl+End draws the last row); price-list example on the website; generated docs.
- Later: ranges, copy and paste as tab-separated text, fill down, undo with `Klar.History`,
  a date picker, pinned columns.
