# Klar.Grid: design

The API sketch below is superseded by the module docs of `Klar.DataGrid`.

Status: built and exposed as `Klar.DataGrid` (December 2026): editable typed cells, range selection, copy and paste, fill handle, undo/redo, virtual scrolling, remote states, pinned columns, computed columns, server-searched choices and footers. It is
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
  (slice 2, on `Klar.History`), column resize, a date picker popup.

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
7. **A save per row is the application's, shown by the grid.** An application that sends
   each edited row on its own tells the grid how each save stands with
   `Grid.saves : (id -> Remote ()) -> Attribute`, the `Klar.Remote` vocabulary of the rows
   themselves (`Loading` or `Remote.refresh`: saving; `Loaded ()`: saved; `Failed` or a
   `Kept` whose last save failed: not saved), and `Grid.onRetrySave : (id -> msg)` for its
   "Try again" (the shape of `Tree.onRetryChildren`). The grid keeps no copy and needs no
   new state; `accept` still forgets the typed text a saved row now holds.

## Keys added after slice 4

- **Mod+D / Mod+R** fill down / right: the top row (left column) of the range is written
  into the rest of it; a range of one row (or a lone cell) takes the row above (the column
  to the left). Read-only cells are skipped and counted ("Filled 4 of 6 cells"), one undo
  step. The key is the grid's while a cell has focus (no browser bookmark or reload).
- **Mod+A** (or Mod+Shift+Space) selects every cell, **Shift+Space** the row and
  **Mod+Space** the column (Excel, Sheets, AG Grid). The focus stays on its cell, so
  nothing scrolls: the range's anchor is the box's first cell and its far corner (kept in
  the state, as after Tab inside a range) the last, and a Shift move afterwards grows or
  shrinks the box at that far corner. The polite status line says "75 cells selected"
  (the clipboard box's name changes too, but a name change of the focused element is not
  announced reliably). Mod+Space is Ctrl+Space on a Mac as well (Cmd+Space is Spotlight);
  where the system or an input method takes Ctrl+Space (switching the input language on
  Windows and macOS) the grid never hears it and Shift+Arrow is the way.
- **Mod+Z** undoes, **Mod+Y** or **Mod+Shift+Z** redoes (the focus goes to the changed cell).
- A key that would edit a **read-only** cell says why in the status line ("SKU is read-only.").
- **Tab and Enter inside a range**: with a range selected, Tab / Shift+Tab move the focus
  inside it along the rows (wrapping to the next row, the last cell back to the first,
  read-only cells passed over) and Enter / Shift+Enter down the columns (wrapping to the
  top of the next column), as in Excel; the range stays. Without a range Tab still leaves
  the grid (one Tab stop) and Enter still edits. In a range F2 or a printable key edits
  the focused cell, and the edit keeps the range: while editing in it, Enter moves down
  the range's column and Tab along its row, Shift going back. So typing, Enter, typing,
  Enter fills a range as in Excel. The range's far corner is kept in the state, so the
  focus can be inside the box (`selection`'s `to` is that corner). With the focus inside,
  Shift+Arrow moves that far corner and the focus stays; a box that would no longer hold
  the focused cell is made from the anchor to the new corner, the focus there. While
  there is a range the clipboard box is described by "Escape ends the range." (Tab stays
  inside a range until Escape).

## Pointer and touch

- **Drag to select**: pressing a cell with the mouse and dragging to another cell
  selects the box between them, the same range as Shift+Arrow and Shift+click (with
  Shift held, the drag extends from where the range started). Letting go (heard on the
  grid always, also for a click faster than a view) or Escape ends the drag; a button let
  go outside the grid, or a press that began outside it (the grid does not hold the
  focus), ends it at the next cell the pointer enters. A pen pans as a finger does, so it
  is treated as touch. The cells
  under the pointer are the ones drawn, so it works in a `virtual` grid. Near the edges
  of the grid's scroll area (40px strips, as a header drag in `Klar.Table`) and the top
  and bottom of the window, each mouse move scrolls a step (1px at the strip's inner
  border to 28px at the edge), so the range grows past what is in view. There is no
  timer (no JavaScript, no subscription): holding the mouse still stops the scrolling,
  and a pointer outside the grid is not heard (no pointer capture), so the strips are
  inside the grid's box. Text is not selected while dragging. Chromium blurs the clipboard
  box it takes out of the old cell with no `relatedTarget`; during a range drag that
  `focusout` is not taken as the focus leaving the grid (before, a drag ended at the
  first cell it entered).
- **Tap to edit**: the clipboard box has `inputmode=none`, so a tap focuses a cell and
  opens no keyboard. A tap on the cell that already has the focus starts editing it (as
  Enter or F2), and the edit's text box takes the focus and brings the keyboard. Not yet
  tried on a device: iOS Safari opens the keyboard only for a focus inside the tap's own
  handler, and Elm focuses one frame later, so on iOS the keyboard may need a further
  tap on the text box. A touch starts no drag (it scrolls); a touch that becomes a scroll
  (`pointercancel`) drops its tap mark.
- **Fill handle**: the pointer form of Mod+D / Mod+R (Excel, Sheets, AG Grid). A small
  square in the corner of the range (else of the focused cell), drawn while the grid
  holds the focus, no cell is being edited and the box has an editable cell. Dragging it
  extends a fill target along one axis (the one the pointer moved further along, rows on
  a tie) down, up, left or right, outlined with a dashed line; letting go repeats the
  source's values over it (two rows a, b fill a, b, a ...; upward the row above the
  source takes its last row), each written as the source cell shows it, checked as
  typed, read-only cells skipped and counted, one undo step, "Filled 6 cells". The range
  then covers the source and the filled cells; the focus stays. Escape cancels the drag
  (the range stays). The press neither focuses a cell nor starts a range drag (its
  `mousedown` is prevented, so the clipboard box keeps the focus and hears Escape).
  A mouse follows the cells it enters (as drag to select) and fills to the cell it is let
  go on (that cell's own `pointerup`, so a release in the same frame as the last move is
  not one cell short). A button let go outside the grid cannot be heard (no pointer
  capture without JavaScript): the next cell entered with no button held cancels the
  drag, and so does the focus leaving the grid (`focusout`), so a drag left behind never
  fills later. A finger or a pen holds the pointer on the handle (implicit pointer
  capture: no other cell hears it), so its `pointermove` and `pointerup` on the handle
  work out the cell under the pointer from geometry read from the event (`offsetX/Y`,
  the handle's and its cell's offsets, the widths of the row's cells, and the row pitch:
  the distance to the next or previous row, border included). That assumes rows of
  equal height: true of a `virtual` grid and of one-line rows; a taller row (a wrapped
  header does not count) shifts a long touch drag. `touch-action: none` on the handle
  keeps the page from scrolling. No auto-scroll at the edges yet (drag to select has it). The
  handle's press area reaches a little into the cell (4px, 8px on a coarse pointer): a
  press there is a fill, not a second tap to edit or a range drag, so it is kept small;
  a double click there still edits. The handle is `aria-hidden` and no Tab stop: the
  keys are Mod+D and Mod+R.
- **Series fill** (Excel, Sheets, AG Grid): a line of the source along the drag (a
  column dragged down or up, a row dragged left or right) whose texts read as two or
  more numbers, amounts or dates with one step goes on with that step (1, 2 then 3, 4,
  5; 10, 20 then 30; dates by their step in days); up or left it counts back (1, 2 up
  gives 0, -1). Everything else repeats as before: a single value, text, choices, a
  blank or unreadable cell in the line, values that do not step evenly (no trend fit as
  Excel does for 1, 2, 4). Detection is pure (`Klar.DataGrid.Series`): numbers are
  compared and extended at the most decimals the source has (0.1, 0.2 gives 0.3, not
  0.30000000000000004), amounts in minor units, dates as epoch days. Each column kind
  reads the texts with its own reading (language, currency) and writes the values as it
  shows them; a dragged row reads its numbers with the column of its first cell. The
  rules (`range`, `whole`, `required`) are not consulted: a value of the series is typed
  text, checked as typed, so one that breaks a rule (a -1 under `range 0 100`) is kept
  with its problem (rule 7), never clamped or skipped. A modifier toggles: Mod (Ctrl, or
  Cmd on a Mac) held as the pointer is let go repeats the values instead (one way only:
  Excel's Ctrl also turns a single number into a +1 series; Klar keeps one rule, a
  series needs two values). Read when the pointer is let go (`ctrlKey`/`metaKey` of the
  `pointerup`), so it can be pressed during the drag. Mod+D and Mod+R still copy, as in
  Excel. One fill, series or not, is one undo step.
- **Double click on the fill handle** (Excel): fills down as far as the block beside
  the source goes. The column before the source (else the one after it) is read from
  the row below the source down to its first blank cell; the source fills down to that
  row, as one fill (series included, Mod held repeats), one undo step, the range then
  covering the source and the filled cells. With both neighbours blank in the row below
  (or the source on the last row) nothing is filled. What the filled cells held is
  written over (read-only cells skipped), as by a drag. Only a double click on the square itself (`offsetX/Y` not left of or
  above it): one on the press area reaching into the cell is the cell's own and edits.
  A finger's double tap also sends `dblclick`; nothing else depends on it.

## Row saves

The first cell of a row with a save shows it: a clock (saving), a check mark (saved) or
a warning mark (not saved), each with a hidden word ("(saving)", "(saved)", "(not
saved)"), so the state is a shape and a word, never a colour alone. A row that was not
saved is listed under the grid: the row's name (its first column), the problem's title
and detail (the server's message) and a "Try again" button named by its row ("Try
again: Hammer"), left out when `Remote.isRetryable` says the request would fail the
same way. That line is the `aria-describedby` of the row's first cell (of the clipboard
box when the cell has the focus). Try again moves the focus to the row's first cell and
sends `onRetrySave`: the button's click is the application's message and bubbles to the
line, whose handler sends the grid's own move (the grid's `update` has no `msg`, and
`Msg` holds no functions). So the focus is not lost when the line goes away after the
save succeeds. `Remote.refresh` of a failed save keeps the line with its button busy.

A saved row that is edited again shows only its "changed" marks, not "saved". A second
always-drawn polite status line counts the rows ("Saving 2 rows. 1 row not saved."); the
saved rows are counted only once nothing is saving ("Saved 10 rows."), so a batch is
announced when it starts and when it ends, not at each answer. The grid's own status
line stays for its own announcements, as `role=status` reads a whole line again on
every change. The application drops the saves of the last round when a new save
starts, and does not send a row whose save is still on its way. `accept` forgets the
undo history, so with rows saved one by one each answer ends what can be undone.

## Problems the server found

The columns' rules run as the user types; what only the server knows (an account that
is closed, a code already taken) comes back when it refuses a save, typically a 422 with
paths such as `lines.2.debit: "Account is closed"`. The application gives these to the
state with
`Grid.rejected : List (Attribute id row msg) -> List { row : row, column : ColumnId, problem : String } -> State id -> State id`.

- **The same attributes as `changes`, `problems`, `canSave` and `accept`.** The grid
  reads the row's key with the grid's own `rowId` (never a second `Ids` that could
  disagree with it); without `rowId` it does nothing, as `problems` is empty then. A row
  not in the rows (when there are rows) or a column not in the grid is skipped, so a
  row that comes back later does not bring an old message with it.
- **The row as it was sent, not its id.** Each problem carries the row the application
  sent (`Change.after`), and the grid stores the cell's text in it (`shownOf`). The
  server's `lines.2` is then simply `List.drop 2 sent`. The problem shows while the cell
  holds that value: its typed text read by the column and shown as the row would show
  it (so "1000" typed matches "1,000" sent), else the row's own text. So a cell the user
  changed while the request was on its way shows nothing about the old value, and a
  refresh that changes an untouched cell hides it too. Typing, a paste, a fill or Delete
  hides it with no work in `update`; an undo, or the same value typed again, shows it
  again (the server refused that value).
- **Shown as a rule's problem, through the same path.** `Values.rowProblems` gives a
  row's cells that need attention: the column's rules first, else `serverProblem`.
  The cell (`viewCell`), `problems`, `canSave` and the status line's count ("1 cell needs
  attention") all read it, so the cell has the same `klar-data-grid__cell--invalid`
  class, `aria-invalid` and `aria-describedby` message element; there is no new CSS
  class or built-in text. The message is the application's text, shown as given. One
  problem per cell, the first given. A row without server problems costs one `Dict.get`.
- **Per row, so rows saved one by one need no merging.** The problems of the rows named
  replace those rows' own; the other rows keep theirs. `accept` forgets every server
  problem of a row whose typed text the save took or that has no typed text left (the
  row was saved), untouched cells included; a row still waiting with all its typed text
  keeps them. `revertRow` forgets its row's, `revertAll` all of them (an undo of a revert
  brings back the typed text, not the problems).
- **No `Cmd`, `problem` not `message`.** Unlike `Form.rejected` nothing moves the focus:
  the grid has no summary, the status line announces the count, and `focus` with
  `cellId` is there. The field is `problem`, as in `Grid.Problem`.
- **Rejected alternatives.**
  - An attribute (`cellProblems`) holding the server's list in the application's model:
    the grid could not tell an edit after the answer from the text that was sent, so
    "gone when edited" would fall to the application, with a second copy of the problems.
  - `Ids id` and a row id (the first version): the snapshot had to be taken when the
    answer came, so a cell edited during the request showed the problem on a value the
    server never saw, an untouched cell followed the row's current value, and `Ids`
    could disagree with the grid's `rowId`.
  - Taking the `Change`s sent: the same information, but an application that sends whole
    rows (not only `changes`) has rows, not `Change`s.
  - Replacing all problems on each call: rows saved one by one would have to merge every
    answer in the application.
  - Parsing `Form.Submission.Problem` paths in the grid: ties the grid to one server's
    path shape and to `Klar.Form`.

## An import

A file read by the server and corrected in the grid before it is saved needs nothing of
its own: the parsed rows are the grid's rows (`remote`), and what the server found wrong is
given to `rejected` in the same update, before anything was edited. A raw text that could
not be read has no value in the row, so its cell is empty and the problem quotes it. A
rule of the column wins over the server's problem, so such a column is not `required`.
`setCells` is wrong here: it is the user's change ("Changed 3 cells"), and an undo empties
the grid. The module doc has the code; `tests/DataGridWidthTest.elm` and
`tests/DataGridImportTest.elm` hold both parts.

## Values the application writes

An application writes into cells for the user ("All present", a looked-up account, a
suggestion taken) with
`Grid.setCells : List (Attribute id row msg) -> List { id : id, column : ColumnId, text : String } -> State id -> State id`
(AG Grid's `setDataValue`, MUI X's `updateRows`, but through the grid's own edit path).

- **Text, as typed.** Each value is the text the cell would show (`"Present"`, a choice's
  label, `"1 234,50"` read in the language of `settings`), stored as typed text: the
  column reads and checks it, a refused value is kept with its problem (rule 7), a
  changed cell is marked and in `changes`, a text equal to the row's own leaves nothing
  typed. A typed value of the application's type would need a second path past the
  columns' readers and rules; a paste is text too.
- **One list, one undo step.** A single cell is a list of one; a whole column ("All
  present") is a `List.map` over the rows. All the cells are one undo step (a new
  `Write` scope, "Undone: change of 30 cells"), and the status line says "Changed 30
  cells" ("Changed 28 of 30 cells" when some were read-only or being edited), as a
  paste does, so a screen reader hears what the button did. Only cells whose typed text
  changes are counted (a column that already holds the value says nothing and keeps no
  step), and a cell named twice counts once with its last text. The field is `text`,
  not `Problem`'s `typed`: it is the application's text, which the grid then keeps as if
  typed. No `setColumn`: it would be a second way to
  do what the list does.
- **Ids, not rows.** The cells are named by row id (as `Problem` and `Change`), keyed
  with the `Ids` of `rowId` (kept in the config as `idKey`). `rejected` takes rows
  because it must see the value that was sent; here the current row is the one in the
  rows.
- **What it leaves alone**: read-only cells (`readOnly`, `readOnlyWhen`), the cell being
  edited (never written behind the typist's back), rows not in the rows (and every row
  while there are no rows), columns not in the grid; without `rowId` it does nothing.
  A line break becomes a space, as in a paste.
- **A problem the server found** in the cell is hidden as typing hides it: the cell no
  longer holds the value that was sent; setting the refused value again (or an undo)
  shows it again, the same rule as for the user's own edits.

## Footer totals

`Grid.footerSum`, `Grid.footerAverage` and `Grid.footerCount` (column modifiers; the
last wins) give a column a cell in a footer row. The names, the texts ("Sum", "Avg",
"Count"; nb "Sum", "Snitt", "Antall") and the average's decimals are those of
`Klar.Table`'s footer (rule 8: one name per idea). The footer is a second `rowgroup` after the body
with one `row` (`aria-rowindex` after the last row, counted in `aria-rowcount`), its
cells `gridcell` with `aria-readonly`, each saying what it is before its value. The
label gives way in a narrow column (flex, ellipsis), the value never does. The values are
the rows as they stand now: a valid typed text with its value, a refused one with the
row's own (what `changes` would save). Numbers are shown at the most decimals of the
values added (0.1 + 0.2 is 0.3), an average at those decimals, one at least (as Table);
money is added exactly in minor units (other currencies left out), an average rounded
to the smallest unit; an average of nothing is a dash. `footerCount` counts cells with
a value by the column's getter (no formatting). Every total runs over all rows on each
view: one pass per total column, `places` worked out only for values with a fraction.
In a `virtual` grid the footer row is sticky at the bottom of the box, the window of
drawn rows is one row shorter, and a key's scroll (`moveFocus`) keeps the focused row
above the footer (`Target.top.pinned`: header and footer), so the focus is never under it.

**Keys (AG Grid's pinned bottom row, MUI X's aggregation row).** The footer is in the
arrow path: ArrowDown from the last row and Mod+End focus a footer cell; there
ArrowLeft, ArrowRight, Home and End move along the footer, ArrowUp goes back to the
last row (same column), Mod+ArrowUp to the first row, PageUp a screenful up, Mod+Home to
the first cell; ArrowDown and PageDown go nowhere. The footer is not part of the state:
the grid's focused cell (its Tab stop) stays where it was, so Tab from a footer cell
leaves the grid and Shift+Tab comes back to that cell. Footer cells are `tabindex=-1`
with ids `<grid>_-_foot_-_<column>`. Not yet: copying a total with Mod+C.

## Rows that are read-only

`Grid.readOnlyWhen : (row -> Bool) -> Column row -> Column row` makes the column's cell
read-only in the rows where the test holds (a posted journal line, a closed order):
the cell gets the read-only column's cue (`--read-only`, `aria-readonly`, sunken
background), keys that would edit it say "Amount is read-only", and a paste, a fill,
Delete on a range and `setCells` skip it. The header has no lock, since other rows edit.
A cell's typed text in a row that became read-only is ignored everywhere, through one
helper (`Values.typedFor`): the cell shows the row's value, copy, fill and series read
it, totals count it, `changes` leaves it out (the state keeps the text until a revert or
`accept`). An edit open in a cell whose row becomes read-only loses its text box; the
next move (`Moved`) ends it as a blur would. It is a
column modifier, not a grid attribute, so a rule can lock one column (a signed grade)
or, given to every editable column, the whole row. The view's `editable` is now a
function of row and column index (it was an array of columns).

## Choices by the start of their name

A typed text that is not a whole label picks the one option whose label starts with it
(case ignored): "30" picks "3000 Bank" (accounts by code), "pa" picks "Paused". Two
options starting so is a problem ("Several options start with this"); a whole label
still wins over prefixes. A whole label is looked up among all options, disabled ones
included: a disabled option named in full is refused ("This option cannot be chosen")
and never falls through to another option that starts the same. The cell keeps the typed text until it is saved and
`accept`ed (rule 7); the suggestions of the text box show the full labels.

## Widths

`Grid.width : Int -> Column row -> Column row` gives a column a fixed width in pixels, as
`Klar.Table.width`; a grid without one is as before (equal parts, at least 8rem each).

- **Every track is said by the table.** Each row is a CSS grid of its own (the rows of a
  `virtual` grid come and go), so a track that depended on its content would differ from
  row to row. `Layout.columnTracks` writes them all in `--klar-data-grid-columns` on the
  table: `56px` for a width, `12rem` for a pinned column without one, the narrow column
  of Remove buttons, `minmax(8rem,1fr)` for the rest. A grid with none of these sets nothing.
- **Never narrower than the header needs**, by an estimate in Elm (`Layout.headerNeed`, as
  Klar.Table's), for the same reason: the longest word, since a header wraps, or the whole
  header in a `virtual` grid, whose rows are one line high.
- **The room left over** goes to the columns without a width; when all have one, to the last
  column of data, so the rows fill the box.
- Not done: resizing by the user, a minimum width per column, fitting to the content.

## Pinned columns

`pinned` is a column modifier with `Klar.Table.pinned`'s name and rule: the leading
run of `pinned` columns stays in view (`Values.pinCount`), a pinned column after one
that scrolls scrolls too, and at least one column scrolls (if every column is pinned,
the last one scrolls). A pinned column is as wide as its `width`, 12rem without one (see
Widths), and each pinned cell (header, body, footer) carries
`klar-data-grid__cell--pinned` and the width of the pinned columns before it as
`--klar-data-grid-pin-at` (`0px`, `56px`, `calc(56px + 12rem)` ...), so it is
`position: sticky` at that `inset-inline-start`, at `--klar-z-sticky`. The last pinned column (`klar-data-grid__cell--pin-edge`) has the
1px border at the edge (a shape, kept in forced colours). A sticky cell is a stacking
context, so the focused pinned cell (`:focus-within`: its text box, its problem bubble)
goes to +2, over the pinned cells of the rows below; the header cell is +1; in a
`virtual` grid the sticky header and footer rows go to +3, so pinned body cells, the
focused one included, scroll under them. The problem bubble of a non-pinned invalid
cell is also at +2. The ground is opaque (`--klar-surface`) in a one-class rule placed
before the tints, so changed, selected and read-only cells keep theirs; the sticky
rules are two classes deep, after `--changed` and `--invalid` (both `position:
relative`). The focus targets of the other cells (the cell, its clipboard box, its text
box) carry the pinned columns' width (`--klar-data-grid-pins-w`) as
`scroll-margin-inline-start`, so the browser scrolls a cell the keys move to clear of
them; it is not `scroll-padding` on the box, which would count a pinned cell as hidden
and throw the sideways scroll back to 0 on a move within the pinned columns. The
keys' own sideways scroll (`Focus.revealColumn`) measures the pinned strip from the
start of the first pinned cell to the end of the last in the target's row. The root
is a size container when pinned; under 480px (as `Klar.Table`) the columns scroll with
the rest. Like `Klar.Table`, a pinned grid in a shrink-to-fit parent collapses (the
`pinned` doc says so). Not done: pinning at the end, the edge shadow `Klar.Table` animates with a scroll
timeline, and a browser check of more than one pinned column
(`scripts/datagrid-browser.test.mjs`).

## Choices searched on the server

`serverChoice` is a `choice` whose options come from the server, in Klar's
transport-neutral pattern (as `Autocomplete.serverSearch`): the grid says what to search
for (`query : ColumnId -> State id -> String`, scoped by the column as
`Form.query` is by its field, `""` when nothing is searched or the text is empty, as
every other `query`), the application asks and gives the answer back as
`options : Remote (List (Select.Option value))` (the name of `choice`'s list).

The state keeps the searched cell (`searched`: row, column, text). An edit starts it at
once with the cell's text; a pause of 300 ms in the typing moves its text (a counter
drops old pauses, `Settle`; only a `serverChoice` text box schedules pauses, `Typed`
carries the flag). When the edit ends, the view has worked out the cell's `Outcome`
(the commit messages, a move inside a range and the next `Started` carry it, as moves
carry their target): `Picked` keeps the option as a pin and ends the search; `Unpicked`
(no option named the text yet, e.g. Enter before the pause) keeps the cell searched with
its final text, so `query` changes and the application searches it; Escape ends it.
`query` names the text only while the cell still holds it (an undo, a paste or a revert
over it ends the search). One cell is searched at a time: an `Unpicked` cell left for
the next edit before its answer came is read against the known options and is "Choose
one of the options" until it is edited again (documented in `query`; a queue of
searches was weighed and left out, because the answer reaches the grid through
`options` with no message, so a queued cell has no update to pin it in).

`pins` are pruned when the history is: `accept` keeps only the pins of cells that still
hold typed text, `revertAll` drops them all. `revertRow` keeps them, since an undo can
bring the row's text back.

A text means one option per cell. `pins` holds, per row and column, the option a text
was resolved to when it was written (a commit, a paste, a cut, a fill, `setCells`;
writes carry their pins, worked out by the view's decoders through `pinOf`) with that
text. `configureFor` gives each cell its own reading (`Search.at`, used through
`verdictAt` everywhere a typed text is read): a cell whose text is its pinned text
means the pinned option; the searched cell reads the answer and the known options;
any other text reads the known options only (the column's pins and the rows' own),
never an answer to another cell's search. Undo and redo restore text, and the pin
still matches it. The known options are worked out only for a column with a typed cell
or a search going on. Not done (M7): an index by label; a typed cell still scans the
known options.

`get` and `set` carry a `Select.Option` (value and label, the shape of every labelled
choice), since no list holds every option. It stays a column constructor rather than
`choice` with a `serverSearch` attribute (the other controls' name for the idea): its
spec differs (a `Remote` answer, `get` with the label). The text
box suggests the answer only (`datalist`); the status line says "Searching…" (`Loading`,
refreshing), "No matches" (`Loaded []`) and "The search failed. Press Alt+Down in the
cell to try again." (`Failed`, an old answer whose refresh failed). Alt+ArrowDown in the
text box (`Retried`) clears the search and sets it again on the next update, so `query`
is `""` and then the same text again and the application asks again. While the
answer is on its way the text being edited is not marked invalid. Disabled options are
dropped from the answer. Not done: a popup list of suggestions of the grid's own (the
native `datalist` filters by itself and cannot show a loading state).

## Computed columns

`computed : ColumnId -> { header : String, get : row -> String } -> Column row` is a
read-only text column drawn from the row with the valid typed values of its other cells
written in (`draftOf`, the same row `changes` would save), so a line total follows the
quantity as it is typed (each keystroke writes the typed text). The view works the draft
out only when the grid has such a column; the clipboard copies the drawn text. It is a
text column (start-aligned, no footer total). It is never in `changes`, and `setCells`,
a paste and a fill skip it as any read-only column.

## Read-only columns

The header of a read-only column has a lock on the line of its last word (no hidden
word: the cells' `aria-readonly` says it, and saying it in the header too would make a
screen reader say it twice); its cells have muted text, a sunken background
(`--klar-surface-sunken`, not on selected or changed cells), the modifier class
`klar-data-grid__cell--read-only` and `aria-readonly`. In forced colors the background
is the system's, so a 2px dotted start border says it without colour.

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
- Since built: ranges, copy and paste as tab-separated text, undo, fill down and right
  (Mod+D, Mod+R), Shift+Space, row saves (`saves`, `onRetrySave`), the read-only marker,
  drag to select, tap to edit, Tab and Enter inside a range, the fill handle, series
  fill and a double click on the fill handle, Mod+A / Shift+Space / Mod+Space keeping
  the focus, Enter moving inside a range, and drag-to-select scrolling at the edges,
  server problems (`rejected`), values the application writes (`setCells`), footer
  totals (`footerSum`, `footerAverage`, `footerCount`), per-row read-only (`readOnlyWhen`), choices by
  the start of their name, pinned leading columns (`pinned`, Table's rule), column widths (`width`), choices searched on the
  server (`serverChoice`, `query`) and computed columns (`computed`).
- Later: a date picker, auto-scroll for the fill handle, text series ("Item 1",
  "Item 2"; month names) and trend fill for values that do not step evenly.
