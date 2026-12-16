module Klar.DataGrid exposing
    ( view
    , State, init, Msg, update, focusedCell, selection, editing, revertRow, revertAll
    , undo, redo, canUndo, canRedo
    , Attribute, rowId, remote, onRetry, columns, virtual, ariaLabel, settings
    , Column, ColumnId, columnId, columnName, text, number, money, date, choice, computed, readOnly, readOnlyWhen, required, range, whole
    , pinned
    , serverChoice, query
    , footerSum, footerAverage, footerCount
    , changes, Change, problems, Problem, canSave, accept
    , setCells
    , rejected
    , saves, onRetrySave
    , cellId, inputId, focus, focusCell, focusAfterRemoval
    )

{-| An editable grid of typed cells: rows of text, numbers, amounts, dates and choices
that the user edits in place with the keyboard, like a spreadsheet.

Use when: the user edits many typed values in rows (a price list, stock counts) and saves them together.
Do not use when: the data is read-only; use [Klar.Table](Klar-Table). One record with labelled fields is [Klar.Form](Klar-Form).
Quick path: `init`, `update`, `view` with `rowId` (required: without it the grid is read-only), `remote`, `columns`, `ariaLabel`; save with `changes`, then `accept`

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

    sku : Grid.ColumnId
    sku =
        Grid.columnId "sku"

    -- price and stock likewise
    gridAttributes model =
        [ Grid.ariaLabel "Price list"
        , Grid.settings model.settings
        , Grid.rowId Ids.string .sku
        , Grid.remote model.products
        , Grid.onRetry RetryProducts
        , Grid.columns
            [ Grid.text sku { header = "SKU", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly
            , Grid.money Money.nok price { header = "Price", get = .price, set = \v p -> { p | price = v } } |> Grid.required
            , Grid.number stock { header = "In stock", get = .stock, set = \v p -> { p | stock = v } } |> Grid.whole |> Grid.range 0 100000
            ]
        ]

The type variables are in the order of [Klar.Table](Klar-Table): `id` is the type of a
row's id (`String` with `Ids.string`, see `rowId`), `row` is your record and `msg` your
application's message; a `Column row` (`Grid.Column Product`) sends no message of yours,
`Attribute id row msg` (for `onRetry`, `onRetrySave`) and `State id` add what they need.

Give `changes`, `problems`, `canSave`, `accept` and `rejected` the same attributes as `view`. Draw the
save button disabled while `canSave` is `False`.

The rows are [Klar.Remote](Klar-Remote) data (`remote`): the grid draws every state (loading,
failed with `onRetry`, empty, data, refreshing, old), and the grid's DOM id (the one given to
`init`) is on its root in every state, so `Klar.focus id` after Try again lands on it.
What the user typed is kept as typed until `revertRow`, `revertAll` or `accept`.

The state holds only strings: the DOM id of the grid, the focused cell (row key and
column id), the typed text per cell and the cell being edited. The key handlers in
`view` know the neighbouring cell and put it in the message, so `update` needs neither
rows nor columns, as in [Klar.Table](Klar-Table). The grid has the WAI-ARIA data grid roles and one Tab
stop: a hidden text box inside the focused cell holds the focus, so that the browser's own
copy, cut and paste reach the grid (see Clipboard below).

@docs view


# State

@docs State, init, Msg, update, focusedCell, selection, editing, revertRow, revertAll


## Undo

The state keeps the last 100 steps of typed text. A committed edit (Enter, Tab, leaving
the text box with a changed text), Delete on a cell, a paste, a cut, emptying a range,
a fill (Mod+D, Mod+R, a drag or a double click of the fill handle, a series included)
`setCells` and `revertRow` are one step each;
Escape and an edit that ends with the text it began with are none. Mod+Z on a cell undoes,
Mod+Y or Mod+Shift+Z redoes, and the focus goes to the cell that changed; the grid's status
line says "Undone: Price of Hammer" (the row is named by its first column). In the text box of a cell being edited the keys are the
browser's own text undo. `revertAll` and `accept` forget the history (after a save the past
is no longer the user's to undo; both throw away the whole history, past and redo); a new
step forgets what could be redone. A step whose row is no longer in the grid is skipped
and dropped by the keys. The functions are for the application's own buttons and do nothing
while a cell is being edited; they only change the state, they do not move the DOM
focus (the keys do: Mod+Z focuses the undone cell, also in a `virtual` grid).

@docs undo, redo, canUndo, canRedo


# Attributes

@docs Attribute, rowId, remote, onRetry, columns, virtual, ariaLabel, settings


# Columns

`text`, `number`, `money` (exact, one currency), `date` and `choice` (one of a few
[Klar.Select](Klar-Select) options) read and write a cell as a typed value. The rules
`required`, `range` and `whole` make a typed text invalid, `readOnly` makes a column
not editable and `readOnlyWhen` its cells in some rows; `computed` is a read-only column
worked out from the row as it is being edited. Every column is named by a `ColumnId`, made once with `columnId` and kept
as a value, as in [Klar.Table](Klar-Table): the same value names the column in
`focusedCell`, `changes`, `problems` and `cellId`.

@docs Column, ColumnId, columnId, columnName, text, number, money, date, choice, computed, readOnly, readOnlyWhen, required, range, whole


## Pinned columns

A grid wider than its box scrolls sideways; `pinned` on its leading columns keeps them
(the row's name, its code) in view, with their header and footer cells, by the rule of
`Klar.Table.pinned`. The focused cell is never hidden under them: the browser scrolls a
cell the keys move to clear of them.

@docs pinned


## Searched on the server

A `serverChoice` column is a `choice` whose options the server finds as the user types:
the grid says what to search for (`query`), the application asks its server and gives
the answer back (`options`), as `Autocomplete.serverSearch` does. The grid sends no request.

@docs serverChoice, query


## Footer totals

A column with `footerSum`, `footerAverage` or `footerCount` (the names and texts of
[Klar.Table](Klar-Table)'s footer) gets a cell in a footer row under the rows
(`role=rowgroup` with one `row`, after the body; in a `virtual` grid it stays in view
at the bottom of the scroll box, and a key never moves the focus under it). Each footer
cell says what it is ("Sum", "Avg", "Count"; "Sum", "Snitt", "Antall") before its
value, in the language of `settings`, and follows the edits as they are typed.
`aria-rowcount` counts the footer row.

The footer cells are read, not edited, and they are in the arrow path, as in a
spreadsheet's pinned total row: ArrowDown from the last row and Mod+End go to the
footer; there ArrowLeft, ArrowRight, Home and End move along it, and ArrowUp,
Mod+ArrowUp or PageUp go back to the last row (Mod+Home to the first cell). A footer
cell holds no Tab stop: Tab from it leaves the grid, and the grid's Tab stop stays on
the cell it was on. A key that would edit does nothing there.

Every total runs over all the rows on every view (each key, each scroll of a `virtual`
grid): one pass per total column that reads the column's value, with no formatting
except for the total itself. Measured roughly (an optimized build in Node, 10 000 rows,
three total columns): a few milliseconds per total column per view, beside some 25 to
40 ms for the view of the grid itself.

    Grid.money Money.nok price { header = "Price", get = .price, set = \v p -> { p | price = v } }
        |> Grid.footerSum

@docs footerSum, footerAverage, footerCount


# Saving

The application reads the edited rows with `changes`: each with the row as it was and the
row with the typed values written in by the columns' `set`. Text that cannot be read is
listed by `problems` and left out of `after`.

@docs changes, Change, problems, Problem, canSave, accept


## Values the application writes

`setCells` writes values into cells for the user (a button that sets a whole column, a
looked-up value): typed text, checked, marked, in `changes` and one undo step, as a paste.

@docs setCells


## Problems the server found

The rules of the columns are checked as the user types; what only the server can know
(an account that was closed, a code already taken) comes back when it refuses the save.
Give those problems to the grid with `rejected`: each cell shows its message as it
shows a rule's problem, and it goes away when the user edits the cell.

A server usually names a cell by a path such as `lines.2.price`: the third row of the
list that was sent (from 0) and a field. Keep the rows as they were sent, in order (here
in the message that carries the answer), and turn each path into the row sent and a
`ColumnId` (`columnName` is the field when the column ids are the server's field
names). The grid reads the row's id and the cell's text from the row sent, so a cell
the user changed while the request was on its way shows no problem about the old
value. A problem that names no cell (a field that is not a column, a problem of the
whole save) is the application's to show, beside the save button.

    SaveClicked ->
        let
            sent =
                List.map .after (Grid.changes (gridAttributes model) model.grid)
        in
        ( model, saveProducts sent )

    Saved _ (Ok saved) ->
        -- accept also forgets the server's problems of the rows it accepts
        ( { model | products = Remote.settle model.products (Ok saved) }
            |> (\m -> { m | grid = Grid.accept (gridAttributes m) m.grid })
        , Cmd.none
        )

    Saved sent (Err (Refused found)) ->
        -- found : List { field : String, message : String }, decoded from the 422
        ( { model | grid = Grid.rejected (gridAttributes model) (List.filterMap (cellOf sent) found) model.grid }
        , Cmd.none
        )

    cellOf : List Product -> { field : String, message : String } -> Maybe { row : Product, column : Grid.ColumnId, problem : String }
    cellOf sent found =
        case String.split "." found.field of
            [ "lines", index, field ] ->
                Maybe.map2 (\row column -> { row = row, column = column, problem = found.message })
                    (String.toInt index |> Maybe.andThen (\i -> List.head (List.drop i sent)))
                    (List.head (List.filter (\column -> Grid.columnName column == field) [ sku, price, stock ]))

            _ ->
                Nothing

(`cellOf` is compiled and tested in the package's own tests.)

@docs rejected


## Saving row by row

An application that sends each edited row to the server on its own tells the grid how
each save stands with `saves`: a [Klar.Remote](Klar-Remote) `()` per row id. The row's
first cell shows it (a clock while saving, a check mark when saved, a warning mark
when not saved, each with a word for screen readers), a polite status line counts the
rows, and a row that was not saved is listed under the grid with the server's problem
(the first cell's description) and a "Try again" button that sends `onRetrySave`.

    -- model: { saves : Dict String (Remote ()) } (by SKU), beside grid and products
    SaveClicked ->
        let
            -- a row whose save is on its way is not sent twice
            onItsWay save =
                Remote.isLoading save || Remote.isRefreshing save

            edited =
                Grid.changes (gridAttributes model) model.grid
                    |> List.filter (\change -> not (Dict.get change.id model.saves |> Maybe.map onItsWay |> Maybe.withDefault False))
        in
        -- a new save starts afresh: only the saves on their way are kept
        ( { model | saves = List.foldl (\change -> Dict.insert change.id Remote.Loading) (Dict.filter (\_ save -> onItsWay save) model.saves) edited }
        , Cmd.batch (List.map (\change -> saveProduct change.after) edited)
        )

    RetrySave sku ->
        -- the grid has moved the focus to the row's first cell
        case List.filter (\change -> change.id == sku) (Grid.changes (gridAttributes model) model.grid) of
            [] ->
                -- the user typed the old values back: nothing is left to save
                ( { model | saves = Dict.remove sku model.saves }, Cmd.none )

            edited ->
                ( { model | saves = Dict.update sku (Maybe.map Remote.refresh) model.saves }
                , Cmd.batch (List.map (\change -> saveProduct change.after) edited)
                )

    ProductSaved sku (Ok saved) ->
        -- the row now holds the saved values: forget its typed text
        let
            next =
                { model
                    | saves = Dict.update sku (Maybe.map (\save -> Remote.settle save (Ok ()))) model.saves
                    , products = Remote.map (List.map (\p -> if p.sku == sku then saved else p)) model.products
                }
        in
        ( { next | grid = Grid.accept (gridAttributes next) next.grid }, Cmd.none )

    ProductSaved sku (Err problem) ->
        -- problem : Klar.Remote.Problem, with the server's message as its detail
        ( { model | saves = Dict.update sku (Maybe.map (\save -> Remote.settle save (Err problem))) model.saves }, Cmd.none )

    -- in gridAttributes:
    , Grid.saves (\sku -> Dict.get sku model.saves |> Maybe.withDefault Remote.NotAsked)
    , Grid.onRetrySave RetrySave

The typed text stays in the grid until `accept`, so a row that was not saved keeps
what the user typed; editing it again and saving sends it again. A saved row that is
edited again shows its "changed" marks and no longer "saved". Drop the saves of the
last round (`Dict.remove`, or back to `NotAsked`) when a new save starts, as
`SaveClicked` does, so "saved" and the count speak of the latest save. `accept`
forgets the undo history, so with rows saved one by one each answer ends what can be
undone.

"Try again" moves the focus to the row's first cell and sends `onRetrySave`, so the
focus is not lost when the line goes away after the save succeeds.

@docs saves, onRetrySave


# Focus

@docs cellId, inputId, focus, focusCell, focusAfterRemoval


# Keys

Keys on a cell: the arrows, Home and End (in the row), Mod+Arrow (to the edge of the
grid in that direction), Mod+Home and Mod+End (the first and the last cell), PageUp
and PageDown (ten rows). Enter (without a range) or F2 starts editing with the cell's text; a printable
key starts editing with that key as the text; Backspace starts editing with an empty
text; Delete empties the cell at once (as in a spreadsheet); a double click starts
editing with the cell's text. A key typed before the text box has the focus is added to the text.
Shift with any of the moves (Shift+Arrow, Shift+Home, Mod+Shift+Arrow, Shift+PageDown ...) or a click
with Shift selects the box of cells from where it started to the cell with the focus.
Mod+A (or Mod+Shift+Space) selects every cell, Shift+Space the focused cell's row and
Mod+Space its column; with each the focus stays on its cell (nothing scrolls) and the
status line says "25 cells selected". Mod+Space is Ctrl+Space on a Mac too (Cmd+Space
is the system's search), and where the system or an input method takes Ctrl+Space
(switching the input language) it never reaches the grid.
Escape, a move without Shift or a click ends the range (read it with `selection`);
editing the focused cell keeps it.
With a range, Tab and Shift+Tab move the focus inside it, along the rows, wrapping to
the next row and from the last cell back to the first, and Enter and Shift+Enter move it
down the columns, wrapping to the top of the next column (read-only cells are passed
over by both); the range stays, so Tab leaves the grid only after Escape has ended the
range (the clipboard box's description says so while there is a range). Without a
range Tab leaves the grid (one Tab stop) and Enter edits. With the focus moved inside
the range, a Shift move starts from the range's far corner: the box grows or shrinks at
that corner and the focus stays (a box that would no longer hold the focused cell is
made from the anchor to the new corner, with the focus there). In a range F2 or a
printable key edits the focused cell, and the edit's own Enter and Tab move inside the
range (see below), so typing, Enter, typing, Enter fills a range as in a spreadsheet.

Pointer: a click focuses a cell; pressing a cell with the mouse and dragging to another
cell selects the box between them, as Shift+click does (with Shift held, from where the
range started); letting go or Escape ends the drag. Near the edge of the grid's scroll
area (a `virtual` grid, or one the page gives a height) or of the window, each move of
the mouse scrolls it a step, larger closer to the edge, so the range can grow past
what is in view; holding the mouse still stops the scrolling. On a touch screen (or with a pen) a
tap focuses a cell and opens no keyboard; a tap on the cell that already has the focus
starts editing it, as Enter does (a read-only cell says why it does not).
Delete or Backspace on a range empties every editable cell in it, as one undo step, and
the status line says "Emptied 6 cells" (read-only cells are left as they are).
Mod+D fills down: the top row of the range is written into the rows below it, and a
range of one row (or a cell alone) takes the row above; Mod+R fills right the same way
from the left column. The text written is what the source cells show, checked as typed
(a paste's rules: read-only cells are skipped and counted), as one undo step, and the
status line says "Filled 6 cells". The fill handle is their pointer form: a small square
drawn in the corner of the range (or of the focused cell) while the grid has the focus,
the box has an editable cell and no cell is being edited. Dragging it down, up, left or
right (one way only, the one the pointer moved further) outlines the cells it will fill;
letting go fills them, with the same rules and status line as the keys, and the range
then covers the range and the filled cells. As in a spreadsheet, a line of the range
along the drag (a column dragged down or up, a row dragged left or right) that holds two
or more numbers, amounts or dates with one step between them goes on as a series: 1, 2
fills 3, 4, 5; 10, 20 fills 30; two dates a week apart go on weekly; up or left it counts
back. Every other line repeats its values (a range of two rows fills a, b, a, b ...), so a
single value, text and choices are copied. Mod (Ctrl, or Cmd on a Mac) held when letting
go repeats the values instead of extending a series. A dragged row reads its numbers
with the column of its first cell. A value of a series is written as typed text and
checked as typed: one the column's rules refuse (below the `range`, say) is kept with its
problem, never moved into range. A double click on the handle fills down as far as the
block beside the range goes (the column before it, else the one after it, read from the
row below the range to its first blank cell), as one fill; with nothing beside the row
below, nothing is filled. Escape during the drag cancels it, and so does a button
let go outside the grid (seen when the pointer next enters a cell) or the focus leaving
the grid. It works with a finger or a pen too (the handle does not scroll the page). The handle is hidden from assistive
technology and is no Tab stop: Mod+D and Mod+R are the way from the keyboard. Read-only cells do not edit: Enter, F2, a printable key,
Backspace or Delete on one leaves it as it is and the status line says "SKU is read-only"
(the column's header). A key that goes nowhere does nothing. Keys with Alt alone are left
to the browser (Alt+ArrowLeft goes back). Mod+Enter and Mod+Shift+Enter (and Enter with
Alt) are never the grid's, on a cell or while editing: they are not prevented and reach
the page, so a [Klar.Shortcut](Klar-Shortcut) on them (a save) fires from inside the grid;
see `changes` for a save while a cell is being edited. Text that comes without a plain key (a dead key
such as ´ then e, Option+key on a Mac, an input method for Japanese, Chinese or Korean)
starts editing with the finished text; to see a composition as it is typed, start with
Enter or F2.

Keys while editing: Enter keeps the text and moves down (Shift+Enter up), Tab keeps it
and moves right (Shift+Tab left) past read-only cells, wrapping to the next row and leaving the grid at
its first and last cell; at the top or bottom row Enter ends the edit on its own
cell. With a range (the edit began in it), Enter keeps the text and moves down the
range's column, wrapping to the top of its next column, Tab along the range's row,
wrapping to its next row, both from the last cell back to the first and Shift going
back; the range stays. Escape puts back the text the cell had when editing started
and keeps the focus on the cell. Leaving the text box with the pointer keeps the text.
The arrows belong to the text box. Switching to another
application keeps the edit open.


# Clipboard

Copy, cut and paste are the browser's own (Mod+C, Mod+X, Mod+V, the Edit menu), with
text that spreadsheets read and write: cells separated by tabs, rows by line breaks.
Nothing needs wiring.

  - **Copy** takes the range of cells, or the focused cell, as it is shown (the typed text
    where there is one); the status line says "Copied 6 cells". A range of more than
    100 000 cells is not copied, and the status line says so.
  - **Cut** copies the same and empties the editable cells of it, as one undo step.
  - **Paste** writes the cells from the focused cell, or from the top left cell of the
    range, to the right and down. One value pasted on a range fills the range. Every
    pasted cell is typed text, kept as pasted and checked as if typed, so a value that
    cannot be read shows its problem on the cell and in `problems`; a cell copied from a
    spreadsheet with line breaks in it becomes one line (each break a space), as every
    cell edits on one line. Read-only cells and cells beyond the last row or column are
    skipped (the grid never adds rows), and the status line says "Pasted 4 of 6 cells",
    or "Nothing changed: the cells are read-only." A paste is one undo step.

**Rows for a longer paste**: the rows of a paste below the last row are dropped, and the
grid does not tell the application how many (the status line tells the user). A grid
that grows, such as the lines of an order, keeps rows to paste into: an empty row last
(the application adds the next one as soon as the last is used), or a button that adds
rows. After rows are added, the user pastes again on the same cell: the cells the first
paste wrote are written again with the same text, the rest go into the new rows.

**Pasting in a browser test**: the grid reads a paste from the `input` event of the
hidden text box (`inputType` `"insertFromPaste"`, the box's `value` then being the
pasted text), never from the `paste` event, whose `clipboardData` Elm cannot read. A
`ClipboardEvent` made by a script does not paste (the browser runs no default action
for it). Paste either with a real key press that the browser runs as a paste (Mod+V
through the DevTools protocol, with the `paste` command and the clipboard holding the
text), or by doing what the browser does, on the focused cell's box:

    // tabs between cells, line breaks between rows
    const box = document.activeElement // the box: class klar-data-grid__clipboard
    box.value = "12.50\tabc\n4\tdef"
    box.dispatchEvent(new InputEvent("input", { inputType: "insertFromPaste", bubbles: true }))

A paste while a cell is being edited goes into its text box as plain text. The
clipboard works on the focused cell's hidden text box, which a screen reader announces
as a text box named by the column header (with a range: "Price, 6 cells selected",
described also by "Escape ends the range."), holding the focused cell's text. On a touch screen a tap on a cell opens no keyboard;
a second tap on it edits it.

-}

import Array
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.DataGrid.Chunks as Chunks
import Klar.DataGrid.Clipboard exposing (rangeTsv)
import Klar.DataGrid.DomIds exposing (cellDomId, inputDomId, proxyDomId)
import Klar.DataGrid.Fill exposing (fillPlan)
import Klar.DataGrid.Focus exposing (edgeScroll, holdFocus, moveFocus)
import Klar.DataGrid.Layout exposing (bodyLayout, boxPx, chunkRows, first, indexOf, pageSize, rowPx)
import Klar.DataGrid.Selection exposing (farCorner, selectedRange, targetAt)
import Klar.DataGrid.Series as Series
import Klar.DataGrid.Types exposing (Action(..), ColumnData, Config, Editing, Env, Hop, Kind(..), Known, Outcome(..), RowSave(..), Saying(..), Scope(..), Search, Start(..), StateData, Target, Total(..), Write(..), Writes)
import Klar.DataGrid.Values exposing (answered, cellEditable, dataRows, draftOf, editedCells, isErr, isSearched, keyed, pinCount, rowProblems, seriesOf, setTyped, shownOf, shownSave, typedText, verdict, verdictAt)
import Klar.DataGrid.ViewStatus exposing (fresh, viewEmpty, viewSaveProblems, viewSaveStatus, viewSkeleton, viewStatus)
import Klar.DataGrid.ViewTable exposing (hasFooter, viewTable)
import Klar.Date as Date exposing (Date)
import Klar.ErrorState as ErrorState
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness
import Klar.Internal.Removal as Removal
import Klar.Internal.Window as Window
import Klar.Locale as Locale
import Klar.Money as Money exposing (Currency, Money)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Select.Option as Option
import Klar.Settings as Settings exposing (Settings)
import Process
import Set
import Task



-- STATE


{-| What the grid remembers: which cell has the Tab stop, what was typed and which
cell is being edited. The type variable is the application's row id type, as in
`rowId`.
-}
type State id
    = State StateData


{-| A grid message: give it to `update`.
-}
type Msg
    = Msg Action


{-| A grid with this DOM id (unique on the page).
-}
init : String -> State id
init id =
    State { id = id, cell = Nothing, anchor = Nothing, corner = Nothing, drag = Nothing, tap = Nothing, fill = Nothing, typed = Dict.empty, editing = Nothing, past = [], future = [], said = Nothing, scroll = 0, rounds = 0, clip = Nothing, server = Dict.empty, pins = Dict.empty, searched = Nothing, wait = 0 }


{-| Keep the focused cell and the typed text, and move the focus where a key asked.
-}
update : Msg -> State id -> ( State id, Cmd Msg )
update (Msg action) state =
    Tuple.mapSecond (Cmd.map Msg) (updateAction action state)


updateAction : Action -> State id -> ( State id, Cmd Action )
updateAction msg (State state) =
    let
        -- the text of the range lives for one view only (`clip`)
        s =
            case msg of
                Copying _ ->
                    state

                _ ->
                    { state | clip = Nothing }
    in
    case msg of
        Focused row column ->
            -- Another cell taking the focus ends an edit whose text box is gone (its
            -- row was filtered away; not every browser sends a blur for a removed box).
            case s.editing of
                Just e ->
                    if e.row == row && e.column == column then
                        ( State { s | cell = Just { row = row, column = column } }, Cmd.none )

                    else
                        ( State (record OneCell e.row e.column (before e s.typed) (settle e s.typed) { s | cell = Just { row = row, column = column }, anchor = Nothing, editing = Nothing }), holdFocus s.id )

                Nothing ->
                    -- the focus that follows a Shift key or click already is the cell: the range stays
                    if s.cell == Just { row = row, column = column } then
                        ( State s, holdFocus s.id )

                    else
                        ( State { s | cell = Just { row = row, column = column }, anchor = Nothing, said = Nothing }, holdFocus s.id )

        Moved t ->
            let
                moved =
                    { s | cell = Just { row = t.row, column = t.column }, anchor = Nothing, said = Nothing, scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top) }
            in
            -- a move comes from a cell that is not being edited: an edit still open lost
            -- its text box with no blur (its row became read-only, `readOnlyWhen`), so it
            -- ends here as a blur would end it
            ( State
                (case s.editing of
                    Just e ->
                        record OneCell e.row e.column (before e s.typed) (settle e s.typed) { moved | editing = Nothing }

                    Nothing ->
                        moved
                )
            , moveFocus s.id t
            )

        Extended from t ->
            ( State
                { s
                    | cell = Just { row = t.row, column = t.column }
                    , anchor = Just from
                    , corner = Nothing
                    , said = Nothing
                    , scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top)
                }
            , moveFocus s.id t
            )

        Boxed box ->
            -- the focus stays on its cell (inside the box), so nothing scrolls; the far
            -- corner is kept, as after Tab inside a range, and the status line says the size
            ( State
                { s
                    | cell = Just box.at
                    , anchor = Just box.anchor
                    , corner = Just box.far
                    , said = Just { what = SaidSelected box.count, flip = nextFlip s }
                }
            , Cmd.none
            )

        DragNearEdge pointer ->
            case s.drag of
                Just _ ->
                    ( State s, edgeScroll s.id pointer )

                Nothing ->
                    ( State s, Cmd.none )

        Collapsed ->
            ( State { s | anchor = Nothing }, Cmd.none )

        Escaped ->
            -- Escape ends the range and a drag going on (or the next cell entered would
            -- make the range again); a plain click's `Collapsed` comes after its own press
            -- and keeps the drag that press began
            ( State { s | anchor = Nothing, drag = Nothing, fill = Nothing }, Cmd.none )

        Stretched far ->
            -- Shift+Arrow while Tab or Enter has put the focus inside the range: the far
            -- corner moves and the focus stays (the view sends this only when the new box
            -- still holds the focused cell)
            ( State { s | corner = Just far, said = Nothing }, Cmd.none )

        Cycled t outcome ->
            -- Tab or Enter inside a range: the focus moves, the box stays (its far corner
            -- is kept); an edit on the way is committed, as Tab and Enter commit
            let
                moved =
                    { s
                        | cell = Just { row = t.row, column = t.column }
                        , corner = farCorner s
                        , said = Nothing
                        , scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top)
                    }
            in
            ( State
                (case s.editing of
                    Just e ->
                        commitEdit outcome e moved

                    Nothing ->
                        moved
                )
            , moveFocus s.id t
            )

        Pressed press ->
            -- a new press (or a touch that became a scroll) ends a fill drag too
            ( State { s | drag = press.drag, tap = press.tap, fill = Nothing }, Cmd.none )

        Released ->
            ( State { s | drag = Nothing }, Cmd.none )

        FillPressed at ->
            -- the status line keeps what it said until the fill is done
            ( State { s | fill = Just at, drag = Nothing, tap = Nothing }, Cmd.none )

        FillOver over ->
            case s.fill of
                Just _ ->
                    ( State { s | fill = Just over }, Cmd.none )

                Nothing ->
                    ( State s, Cmd.none )

        Filled result ->
            -- the drag let go (`Just`: the cells it fills) or cancelled (Escape: `Nothing`)
            case ( s.fill, s.editing, result ) of
                ( Just _, Nothing, Just f ) ->
                    let
                        done =
                            writeBlock Fill f.writes { s | fill = Nothing }
                    in
                    ( State { done | anchor = Just f.anchor, corner = Just f.corner }, Cmd.none )

                _ ->
                    ( State { s | fill = Nothing }, Cmd.none )

        FilledDown result ->
            -- a double click on the fill handle (no drag: the clicks' own presses started
            -- and ended one, or left it to the next press); `Nothing`: nothing beside it
            case ( s.editing, result ) of
                ( Nothing, Just f ) ->
                    let
                        done =
                            writeBlock Fill f.writes { s | fill = Nothing }
                    in
                    ( State { done | anchor = Just f.anchor, corner = Just f.corner }, Cmd.none )

                _ ->
                    ( State { s | fill = Nothing }, Cmd.none )

        Scrolled top ->
            ( State { s | scroll = max 0 top }, Cmd.none )

        Started how start outcome ->
            let
                { row, column, own } =
                    start
            in
            case s.editing of
                Just e ->
                    if e.row == row && e.column == column then
                        -- a key that came before the text box had the focus
                        case how of
                            WithKey ->
                                ( State { s | typed = setTyped row column (Just (Maybe.withDefault "" (typedText row column s.typed) ++ start.text)) s.typed, wait = s.wait + 1 }
                                , pause (s.wait + 1)
                                )

                            WithText ->
                                ( State s, Cmd.none )

                    else
                        -- the open edit lost its text box without a blur (its row went
                        -- away): it is done, as a blur would have done it, and one undo step
                        beginEdit row column start.text own (commitEdit outcome e s)

                Nothing ->
                    -- a cell still searched after its edit ended keeps the option the
                    -- answer gave it before the new edit takes the search
                    beginEdit row column start.text own (pinOutcome outcome s)

        Typed value searchedColumn ->
            case s.editing of
                Just e ->
                    if searchedColumn then
                        ( State { s | typed = setTyped e.row e.column (Just value) s.typed, wait = s.wait + 1 }, pause (s.wait + 1) )

                    else
                        ( State { s | typed = setTyped e.row e.column (Just value) s.typed }, Cmd.none )

                Nothing ->
                    ( State s, Cmd.none )

        Settle n ->
            case s.editing of
                Just e ->
                    if n == s.wait then
                        ( State { s | searched = Just { row = e.row, column = e.column, text = Maybe.withDefault "" (typedText e.row e.column s.typed) } }, Cmd.none )

                    else
                        ( State s, Cmd.none )

                Nothing ->
                    ( State s, Cmd.none )

        Retried ->
            -- the search is asked for again: `query` goes away for one update and comes
            -- back with the same text, so the application sees it change
            case s.editing of
                Just _ ->
                    ( State { s | searched = Nothing, wait = s.wait + 1 }, Task.perform (\_ -> Settle (s.wait + 1)) (Task.succeed ()) )

                Nothing ->
                    ( State s, Cmd.none )

        Committed destination outcome ->
            case ( s.editing, destination ) of
                ( Nothing, _ ) ->
                    ( State s, Cmd.none )

                ( Just e, Just t ) ->
                    ( State (commitEdit outcome e { s | anchor = Nothing, cell = Just { row = t.row, column = t.column }, scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top) })
                    , moveFocus s.id t
                    )

                ( Just e, Nothing ) ->
                    ( State (commitEdit outcome e s), Cmd.none )

        Cancelled ->
            case s.editing of
                Just e ->
                    ( State { s | editing = Nothing, typed = setTyped e.row e.column e.before s.typed, searched = Nothing }
                    , holdFocus s.id
                    )

                Nothing ->
                    ( State s, Cmd.none )

        Cleared cell ->
            ( State
                (record OneCell
                    cell.row
                    cell.column
                    s.typed
                    (setTyped cell.row
                        cell.column
                        (if cell.own == "" then
                            Nothing

                         else
                            Just ""
                        )
                        s.typed
                    )
                    { s | cell = Just { row = cell.row, column = cell.column }, anchor = Nothing }
                )
            , Cmd.none
            )

        Undid hop ->
            hopped True hop s

        Redid hop ->
            hopped False hop s

        Wrote how writes ->
            case s.editing of
                Just _ ->
                    ( State s, Cmd.none )

                Nothing ->
                    ( State (writeBlock how writes s), Cmd.none )

        Copying rangeText ->
            ( State { s | clip = Just rangeText, rounds = s.rounds + 1 }, Cmd.none )

        Copied cells ->
            ( State { s | said = Just { what = SaidCopy cells, flip = nextFlip s } }, Cmd.none )

        TooMany cells ->
            ( State { s | said = Just { what = SaidTooMany cells, flip = nextFlip s } }, Cmd.none )

        Refused column ->
            ( State { s | said = Just { what = SaidReadOnly column, flip = nextFlip s }, tap = Nothing }, Cmd.none )

        Restored ->
            ( State { s | rounds = s.rounds + 1 }, Cmd.none )

        ToFoot domId ->
            -- the footer is no part of the state: the focused cell (the Tab stop) stays,
            -- and ArrowUp there goes back to the last row
            ( State { s | anchor = Nothing, said = Nothing }, Internal.focus domId NoOp )

        NoOp ->
            ( State s, Cmd.none )


{-| A block of cells written at once (a paste, a cut, a range emptied, a fill), as one
undo step, and the status line says how many.
-}
writeBlock : Write -> Writes -> StateData -> StateData
writeBlock how writes s =
    let
        next =
            List.foldl (\c acc -> setTyped c.row c.column c.text acc) s.typed writes.cells

        -- the `serverChoice` cells written keep the option their text named
        recorded =
            record (Cells how writes.done) writes.at.row writes.at.column s.typed next (pinAll writes.pins { s | rounds = s.rounds + 1 })
    in
    { recorded | said = Just { what = SaidWrite how { done = writes.done, total = writes.total }, flip = nextFlip s } }


{-| Every other announcement ends differently, so the same words are read again.
-}
nextFlip : StateData -> Bool
nextFlip s =
    not (Maybe.map .flip s.said |> Maybe.withDefault False)


{-| The typed text as it was when the edit began.
-}
before : Editing -> Dict String (Dict String String) -> Dict String (Dict String String)
before e typed =
    setTyped e.row e.column e.before typed


{-| Write `next` as the typed text and, if it differs from `previous`, keep `previous` as a
step that touched this cell. A new step forgets what could be redone.
-}
record : Scope -> String -> String -> Dict String (Dict String String) -> Dict String (Dict String String) -> StateData -> StateData
record scope row column previous next s =
    if previous == next then
        { s | typed = next }

    else
        { s | typed = next, past = List.take historyLimit ({ typed = previous, cell = { row = row, column = column }, scope = scope } :: s.past), future = [], said = Nothing }


historyLimit : Int
historyLimit =
    100


hopped : Bool -> Maybe Hop -> StateData -> ( State id, Cmd Action )
hopped undoing hop s =
    case hop of
        Just h ->
            stepped undoing h.skip (Just h.target) s

        Nothing ->
            ( State s, Cmd.none )


{-| Undo (`True`) or redo one step, after dropping `skip` steps (their row is gone), and
move the focus to the cell it changed. Nothing to do, or a cell being edited (the text box
has its own undo), changes nothing.
-}
stepped : Bool -> Int -> Maybe Target -> StateData -> ( State id, Cmd Action )
stepped undoing skip maybeTarget s =
    let
        ( from, to ) =
            if undoing then
                ( List.drop skip s.past, s.future )

            else
                ( List.drop skip s.future, s.past )
    in
    case ( s.editing, from ) of
        ( Nothing, step :: rest ) ->
            let
                other =
                    { typed = s.typed, cell = step.cell, scope = step.scope }

                next =
                    if undoing then
                        { s | past = rest, future = other :: to }

                    else
                        { s | future = rest, past = other :: to }

                cell =
                    case maybeTarget of
                        Just t ->
                            { row = t.row, column = t.column }

                        Nothing ->
                            step.cell
            in
            ( State
                { next
                    | typed = step.typed
                    , cell = Just cell
                    , anchor = Nothing
                    , said = Just { what = SaidStep { undone = undoing, cell = cell, scope = step.scope }, flip = nextFlip s }
                }
            , case maybeTarget of
                Just t ->
                    moveFocus s.id t

                Nothing ->
                    Cmd.none
            )

        _ ->
            ( State s, Cmd.none )


beginEdit : String -> String -> String -> String -> StateData -> ( State id, Cmd Action )
beginEdit row column startText own s =
    ( State
        { s
            | cell = Just { row = row, column = column }

            -- an edit of the focused cell keeps the range: its Enter and Tab move inside it
            , anchor =
                if s.cell == Just { row = row, column = column } then
                    s.anchor

                else
                    Nothing
            , tap = Nothing
            , editing = Just { row = row, column = column, before = typedText row column s.typed, own = own }
            , said = Nothing
            , typed = setTyped row column (Just startText) s.typed

            -- the search follows the text the edit starts with at once (`query`)
            , searched = Just { row = row, column = column, text = startText }
            , wait = s.wait + 1
        }
    , Internal.focus (inputDomId s.id row column) NoOp
    )


{-| An edit ends with its text kept (Enter, Tab, a move inside a range, leaving the
text box): one undo step. A `serverChoice` cell keeps the option its text named as a
pin; a text no option named yet stays searched (`query`) until the next edit starts,
so a text committed before the pause is still searched for.
-}
commitEdit : Outcome -> Editing -> StateData -> StateData
commitEdit outcome e s =
    let
        typed =
            settle e s.typed

        final =
            typedText e.row e.column typed

        -- the outcome was worked out by the last view, which may be older than the
        -- last typed text (a fast Enter right after typing): an option picked for
        -- another text does not count, the cell stays searched with its final text
        current =
            case outcome of
                Picked k ->
                    if Maybe.map normal final == Just (normal k.text) then
                        outcome

                    else
                        Unpicked

                _ ->
                    outcome

        searched =
            case current of
                Unpicked ->
                    final |> Maybe.map (\written -> { row = e.row, column = e.column, text = written })

                _ ->
                    Nothing

        ended =
            pinOutcome current { s | editing = Nothing }
    in
    record OneCell e.row e.column (before e s.typed) typed { ended | searched = searched }


pinOutcome : Outcome -> StateData -> StateData
pinOutcome outcome s =
    case outcome of
        Picked k ->
            pinAll [ k ] s

        _ ->
            s


{-| How long the text of a cell being edited must stay still before `query` follows
it (as `Autocomplete.query`).
-}
pause : Int -> Cmd Action
pause n =
    Process.sleep 300 |> Task.perform (\_ -> Settle n)


{-| An edit that ends with the row's own text leaves nothing typed: the cell shows
the row's value again, and follows it when the application refreshes the row.
-}
settle : Editing -> Dict String (Dict String String) -> Dict String (Dict String String)
settle e typed =
    if typedText e.row e.column typed == Just e.own then
        setTyped e.row e.column Nothing typed

    else
        typed


{-| The cell that holds the Tab stop as the user left it: the row id and the
column id. `Nothing` before the user has been in the grid. A row or column that is
gone is still answered here; the grid itself hands the stop to the first cell.
-}
focusedCell : Ids id -> State id -> Maybe { row : id, column : ColumnId }
focusedCell ids (State s) =
    s.cell
        |> Maybe.andThen
            (\cell ->
                Ids.fromKey ids cell.row |> Maybe.map (\row -> { row = row, column = ColumnId cell.column })
            )


{-| The range of cells the user has selected with Shift+Arrow, Shift+click, a pointer drag
Mod+A, Shift+Space or Mod+Space: `from` is the cell where the selection started, `to`
its other corner (the range is the box between them, in the grid's row and column
order). `to` is the cell that has the focus, unless Tab or Enter moved the focus inside
the range or the range was selected whole by Mod+A, Shift+Space or Mod+Space (then
`focusedCell` is somewhere in the box; for those keys `from` is the box's first cell
and `to` its last). `Nothing` when at most one cell is selected:
the focused cell alone is `focusedCell`. Escape, a plain arrow and a plain click end
the range; editing the focused cell keeps it.

It is the box in the order of the rows and columns last given to `view`, and is only
meaningful against them: `Nothing` when its anchor or corner is not in the ids given here.

-}
selection : Ids id -> State id -> Maybe { from : { row : id, column : ColumnId }, to : { row : id, column : ColumnId } }
selection ids (State s) =
    case ( s.anchor, farCorner s ) of
        ( Just a, Just f ) ->
            if a == f then
                Nothing

            else
                Maybe.map2 (\from to -> { from = { row = from, column = ColumnId a.column }, to = { row = to, column = ColumnId f.column } })
                    (Ids.fromKey ids a.row)
                    (Ids.fromKey ids f.row)

        _ ->
            Nothing


{-| The cell being edited, if any.
-}
editing : Ids id -> State id -> Maybe { row : id, column : ColumnId }
editing ids (State s) =
    s.editing
        |> Maybe.andThen
            (\e ->
                Ids.fromKey ids e.row |> Maybe.map (\row -> { row = row, column = ColumnId e.column })
            )


{-| The text to search for in this `serverChoice` column (as `Form.query` names its
field). While a cell of the column is being edited it is the cell's text: at once when
the edit starts, then after a pause of 300 ms in the typing, so **write no debounce of
your own**. A cell committed with a text no option of the answer named (Enter pressed
before the pause, or before the answer came) stays searched: `query` keeps its text
until the next edit starts, and the cell is read against the answer to it, so it
settles when the answer comes. `""` when no cell of the column is searched (Escape,
and an undo or a paste that changes the searched text, end the search too) and when the
searched text is empty: either way there is nothing to search for, as with the `query`
of [Klar.Select](Klar-Select#query) and `Form.query`.

One cell is searched at a time. A text committed before its answer that is left at
once for the next edit (type a code, press Enter, type in the next row before the
server answers) is read against the known options only, and is "Choose one of the
options" until it is edited again: the edit searches its text, and Enter settles it.
The cell is marked, so nothing is saved wrongly.

Search when it changed in `update` (compare before and after), keeping the grid's
command:

    GridMsg inner ->
        let
            ( grid, cmd ) =
                Grid.update inner model.grid
        in
        if Grid.query account grid /= Grid.query account model.grid then
            if Grid.query account grid == "" then
                -- nothing to search for: no suggestions, and a late answer is dropped
                ( { model | grid = grid, accounts = Remote.NotAsked, searchedFor = "" }, Cmd.map GridMsg cmd )

            else
                ( { model | grid = grid, accounts = Remote.refresh model.accounts, searchedFor = Grid.query account grid }
                , Cmd.batch [ Cmd.map GridMsg cmd, searchAccounts (Grid.query account grid) ]
                )

        else
            ( { model | grid = grid }, Cmd.map GridMsg cmd )

-}
query : ColumnId -> State id -> String
query (ColumnId column) (State s) =
    case s.searched of
        Just q ->
            let
                -- a cell searched after its edit ended is searched while it holds the
                -- text (an undo, a paste or a revert over it ends the search)
                current =
                    case s.editing of
                        Just _ ->
                            True

                        Nothing ->
                            typedText q.row q.column s.typed == Just q.text
            in
            if q.column == column && current then
                q.text

            else
                ""

        Nothing ->
            ""


{-| Forget what was typed in this row: it shows the application's values again. The
problems the server found in it (`rejected`) are forgotten too; an undo brings back
the typed text, not them.
-}
revertRow : Ids id -> id -> State id -> State id
revertRow ids id (State s) =
    let
        key =
            Ids.toKey ids id
    in
    let
        removed =
            keepEditing s (Dict.remove key s.typed)

        cell =
            Dict.get key s.typed |> Maybe.andThen (Dict.keys >> List.head) |> Maybe.withDefault ""
    in
    State (record WholeRow key cell s.typed removed { s | editing = forgetBefore (\e -> e.row == key) s.editing, server = Dict.remove key s.server })


{-| Forget everything that was typed, after a save (the application's rows now hold
the values) or to throw the edits away. A cell being edited keeps its text box and
its text, so a revert never takes the focus away from someone typing. The problems
the server found (`rejected`) are forgotten too.
-}
revertAll : State id -> State id
revertAll (State s) =
    -- with the history gone no text can come back, so the pins go too
    State { s | typed = keepEditing s Dict.empty, editing = forgetBefore (\_ -> True) s.editing, past = [], future = [], said = Nothing, server = Dict.empty, pins = Dict.empty }


{-| Undo the last step: the typed text goes back to what it was and the focus to the cell.
Nothing happens while a cell is being edited or when there is nothing to undo.
-}
undo : State id -> State id
undo (State s) =
    stepped True 0 Nothing s |> Tuple.first


{-| Do again what `undo` took back.
-}
redo : State id -> State id
redo (State s) =
    stepped False 0 Nothing s |> Tuple.first


{-| Whether `undo` has a step to take back (and no cell is being edited).
-}
canUndo : State id -> Bool
canUndo (State s) =
    s.editing == Nothing && s.past /= []


{-| Whether `redo` has a step to do again.
-}
canRedo : State id -> Bool
canRedo (State s) =
    s.editing == Nothing && s.future /= []


{-| A revert empties what Escape would put back in the cell being edited.
-}
forgetBefore : (Editing -> Bool) -> Maybe Editing -> Maybe Editing
forgetBefore reverted =
    Maybe.map
        (\e ->
            if reverted e then
                { e | before = Nothing }

            else
                e
        )


keepEditing : StateData -> Dict String (Dict String String) -> Dict String (Dict String String)
keepEditing s typed =
    case s.editing of
        Just e ->
            setTyped e.row e.column (typedText e.row e.column s.typed) typed

        Nothing ->
            typed



-- ATTRIBUTES


{-| An attribute of `view` (and of `changes`, which reads the same rows and columns).
-}
type Attribute id row msg
    = Attribute (Config id row msg -> Config id row msg)


defaults : Config id row msg
defaults =
    { rowKey = \index _ -> String.fromInt index
    , toId = Nothing
    , idKey = Nothing
    , remote = Remote.Loading
    , saves = Nothing
    , onRetrySave = Nothing
    , onRetry = Nothing
    , columns = []
    , ariaLabel = ""
    , locale = Settings.locale Settings.default
    , settings = Settings.default
    , today = Nothing
    , virtual = False
    }


configure : List (Attribute id row msg) -> Config id row msg
configure attributes =
    let
        config =
            List.foldl (\(Attribute f) c -> f c) defaults attributes
    in
    case config.toId of
        Just _ ->
            config

        Nothing ->
            -- Without row ids no edit could be read back by changes, and typed text
            -- would stay at its place when rows move: every column is read-only.
            { config | columns = List.map (\c -> { c | editable = False }) config.columns }


{-| The attributes read with the state: each cell of a `serverChoice` column gets its
own reading (`Search.at`, see `searching`).
-}
configureFor : StateData -> List (Attribute id row msg) -> Config id row msg
configureFor s attributes =
    let
        config =
            configure attributes
    in
    if List.any isSearched config.columns then
        { config | columns = List.map (searching s (Maybe.withDefault [] (dataRows config))) config.columns }

    else
        config


{-| How the cells of a `serverChoice` column read a typed text:

  - a cell with a pin (the option its text was resolved to when it was written) whose
    text is still the pinned text means that option, whatever the server answers later;
  - the searched cell (being edited, or committed with a text no option answered and
    still holding it) reads the server's answer and the known options;
  - any other typed text reads the known options only: the pins of the column and the
    rows' own options, never an answer to another cell's search.

The known options are worked out only when the column has a typed cell or is searched
(a grid of thousands of rows pays nothing while nobody types in the column).

-}
searching : StateData -> List row -> ColumnData row -> ColumnData row
searching s rows c =
    case c.search of
        Just search ->
            let
                typedHere =
                    isSearchedColumn s c.id || Dict.foldl (\_ cells found -> found || Dict.member c.id cells) False s.typed
            in
            if typedHere then
                let
                    answer =
                        Remote.withDefault [] search.options

                    known =
                        knownOptions s rows c.id search

                    stable =
                        search.build known

                    live =
                        search.build (once (answer ++ known))

                    liveRow =
                        searchedRow s c.id

                    pinAt key =
                        Dict.get key s.pins |> Maybe.andThen (Dict.get c.id)
                in
                { c
                    | search =
                        Just
                            { search
                                | at =
                                    \key ->
                                        if liveRow == Just key then
                                            live

                                        else
                                            case pinAt key of
                                                Just pin ->
                                                    pinnedKind search pin stable

                                                Nothing ->
                                                    stable
                            }
                }

            else
                c

        Nothing ->
            c


{-| The kind of a cell with a pin: its pinned text names the pinned option (and nothing
else), any other text reads as `fallback` reads it.
-}
pinnedKind : Search row -> { text : String, key : String, label : String } -> Kind row -> Kind row
pinnedKind search pin fallback =
    case ( search.build [ { key = pin.key, label = pin.label } ], fallback ) of
        ( ChoiceKind one, ChoiceKind other ) ->
            ChoiceKind
                { other
                    | pick =
                        \typed ->
                            if normal typed == normal pin.text then
                                { exact = (one.pick pin.label).exact, starting = [] }

                            else
                                other.pick typed
                }

        _ ->
            fallback


normal : String -> String
normal value =
    String.toLower (String.trim value)


{-| The options a `serverChoice` column knows without a search: those its cells were
pinned to and the rows' own, each key once.
-}
knownOptions : StateData -> List row -> String -> Search row -> List { key : String, label : String }
knownOptions s rows column search =
    once
        (Dict.foldl
            (\_ cells acc ->
                case Dict.get column cells of
                    Just pin ->
                        { key = pin.key, label = pin.label } :: acc

                    Nothing ->
                        acc
            )
            []
            s.pins
            ++ List.filterMap search.own rows
        )


{-| Each key once, the first label kept (the answer comes first, so its label wins).
-}
once : List { key : String, label : String } -> List { key : String, label : String }
once options =
    List.foldl
        (\option ( seen, kept ) ->
            if Set.member option.key seen then
                ( seen, kept )

            else
                ( Set.insert option.key seen, option :: kept )
        )
        ( Set.empty, [] )
        options
        |> Tuple.second
        |> List.reverse


isSearchedColumn : StateData -> String -> Bool
isSearchedColumn s column =
    Maybe.map .column s.searched == Just column


{-| The row of the searched cell of this column, while it is searched: being edited, or
still holding the text that was committed with no option.
-}
searchedRow : StateData -> String -> Maybe String
searchedRow s column =
    s.searched
        |> Maybe.andThen
            (\q ->
                if q.column /= column then
                    Nothing

                else
                    case s.editing of
                        Just e ->
                            if e.row == q.row && e.column == q.column then
                                Just q.row

                            else
                                Nothing

                        Nothing ->
                            if typedText q.row q.column s.typed == Just q.text then
                                Just q.row

                            else
                                Nothing
            )


{-| The option a text written into a cell names, for a `serverChoice` column: read
against the answer and the known options (`searching`); `Nothing` for other columns or
a text that names none or several.
-}
pinFor : Config id row msg -> StateData -> List row -> String -> String -> String -> Maybe Known
pinFor config s rows row column written =
    List.filter (\c -> c.id == column) config.columns
        |> List.head
        |> Maybe.andThen .search
        |> Maybe.andThen
            (\search ->
                answered (once (Remote.withDefault [] search.options ++ knownOptions s rows column search)) written
                    |> Maybe.map (\option -> { row = row, column = column, text = written, key = option.key, label = option.label })
            )


{-| How the server's answer for the searched cell stands, for the status line.
-}
type SearchStanding
    = SearchWaiting
    | SearchFailed
    | SearchEmpty
    | SearchSettled


standingOf : Remote (List a) -> SearchStanding
standingOf options =
    case options of
        Remote.Loading ->
            SearchWaiting

        Remote.Failed _ ->
            SearchFailed

        Remote.Loaded [] ->
            SearchEmpty

        Remote.Kept _ ->
            if Remote.isRefreshing options then
                SearchWaiting

            else if Remote.isStale options then
                SearchFailed

            else if List.isEmpty (Remote.withDefault [] options) then
                SearchEmpty

            else
                SearchSettled

        _ ->
            SearchSettled


{-| Keeps the options these cells were resolved to.
-}
pinAll : List Known -> StateData -> StateData
pinAll known s =
    { s
        | pins =
            List.foldl
                (\k pins ->
                    Dict.insert k.row
                        (Dict.insert k.column { text = k.text, key = k.key, label = k.label } (Maybe.withDefault Dict.empty (Dict.get k.row pins)))
                        pins
                )
                s.pins
                known
    }


{-| How a row is known: its id, with the `Ids` of the id type (the same attribute as
`Klar.Table.rowId`). Every row needs one, unique in the grid; the focused cell and the
typed text follow their row when the rows are sorted.

A grid needs it, unlike a table. Without it a row is known by its position, as in
`Klar.Table`, but no cell can be edited (`changes` could not name the rows, and typed
text would stay at its place when the order changes). The grid stays read-only
(`aria-readonly`) and shows end users nothing about it; its root carries
`data-klar-problem="no-row-id"` for you to find in tests. A grid that is only
read is a [Klar.Table](Klar-Table).

-}
rowId : Ids id -> (row -> id) -> Attribute id row msg
rowId ids toId =
    Attribute (\config -> { config | rowKey = \_ row -> Ids.toKey ids (toId row), toId = Just toId, idKey = Just (Ids.toKey ids) })


{-| The rows, in the order they are drawn, as [Klar.Remote](Klar-Remote) data (the same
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

-}
remote : Remote (List row) -> Attribute id row msg
remote data =
    Attribute (\config -> { config | remote = data })


{-| The message `view` sends when the user presses Try again after the rows failed
(`Remote.Failed`). Send the request again and set the rows to `Remote.refresh model.products`
(or `Loading`); then call `Klar.focus` with the grid's id (the one given to `init`),
because the button goes away with the failure. Without it a failure draws no button.
-}
onRetry : msg -> Attribute id row msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| The columns, in the order they are drawn.
-}
columns : List (Column row) -> Attribute id row msg
columns list =
    Attribute (\config -> { config | columns = List.map (\(Column c) -> c) list })


{-| Draw only the rows in view, for a long grid (thousands of rows): the grid scrolls
in a box 30rem high with its header in view, and the rows are one line high. The keys
scroll to the cell they move to, and PageUp and PageDown move a screenful.
-}
virtual : Attribute id row msg
virtual =
    Attribute (\config -> { config | virtual = True })


{-| The accessible name of the grid, for a grid with no visible heading.
-}
ariaLabel : String -> Attribute id row msg
ariaLabel name =
    Attribute (\config -> { config | ariaLabel = name })


{-| The language of the grid's own text and of the numbers, amounts and dates in
its cells, and today (for a date typed as `today` or `+3`), from the application's
settings.
-}
settings : Settings -> Attribute id row msg
settings given =
    Attribute (\config -> { config | locale = Settings.locale given, settings = given, today = Settings.today given })



-- COLUMNS


{-| A column: an id (unique in the grid), a header, how a cell shows its row, how a
typed text is read and written back into a copy of the row, and its rules.
-}
type Column row
    = Column (ColumnData row)


{-| The id of a column, which `focusedCell`, `selection`, `editing`, `changes`,
`problems` and `cellId` name the column by. Make it once with `columnId`, keep it as a
value of your own and give it to the column and to the functions that talk about the
column, so that a misspelled id cannot happen (as `Klar.Table.ColumnId`):

    price : Grid.ColumnId
    price =
        Grid.columnId "price"

    Grid.money Money.nok price { header = "Price", get = .price, set = \v p -> { p | price = v } }

    Klar.focus (Grid.cellId Ids.string model.grid "sku-17" price) NoOp

-}
type ColumnId
    = ColumnId String


{-| Names a column. The text has to be unique in the grid; it is also part of the DOM
id of the column's cells.
-}
columnId : String -> ColumnId
columnId =
    ColumnId


{-| The text a column id was made from, for a message to the server that names the
fields that changed (`Change.columns`) or a problem's field.
-}
columnName : ColumnId -> String
columnName (ColumnId name) =
    name


plain : ColumnId -> String -> Kind row -> Column row
plain (ColumnId id) header kind =
    Column { id = id, header = header, kind = kind, editable = True, required = False, range = Nothing, whole = False, lockedWhen = Nothing, total = Nothing, pinned = False, search = Nothing, live = False }


{-| A text column: what the cell shows (`get`) and how a typed text goes into a
copy of the row (`set`). The text is kept and written exactly as typed.

    Grid.text name { header = "Product", get = .name, set = \value product -> { product | name = value } }

-}
text : ColumnId -> { header : String, get : row -> String, set : String -> row -> row } -> Column row
text id spec =
    plain id spec.header (TextKind { get = spec.get, set = spec.set })


{-| A number column. The cell shows the number as the language writes it, and a
typed text is read in that language (`1 234,5` in Norwegian, `1,234.5` in English;
the unclear `10.000` is refused, as in every number field of Klar). An empty cell
is `Nothing`. Add `required`, `range` or `whole`.

    Grid.number price { header = "Price", get = .price, set = \value product -> { product | price = value } }
        |> Grid.required
        |> Grid.range 0 100000

-}
number : ColumnId -> { header : String, get : row -> Maybe Float, set : Maybe Float -> row -> row } -> Column row
number id spec =
    plain id spec.header (NumberKind { get = spec.get, set = spec.set })


{-| An amount of money in this currency, exact (never a `Float`); the currency comes
first, as in `Form.Spec.money`. The cell shows the
amount as the language writes it, without the currency (put it in the header), and a
typed text is read like `Money.parse` reads it: `1 234,50` in Norwegian, `1,234.50`
in English, the currency's code or symbol around it allowed, more decimals than the
currency has refused. An empty cell is `Nothing`; add `required`.

    Grid.money Money.nok price { header = "Price (NOK)", get = .price, set = \value product -> { product | price = value } }

The currency can follow the model: the columns are read on every call of `view`,
`changes` and the rest (the state keeps no column), so build them from the model and a
change of currency needs nothing else. The typed text, the edit going on and the undo
history stay; each typed text is read again in the new currency (`12,50` typed for
NOK is 12.50 EUR once the column is EUR; for JPY, which has no decimals, it becomes a
problem on the cell, never rounded). A row's own
amount in another currency shows with its currency (as `Money.toString` writes it) and is no change until
the user edits it, so map the application's rows to the new currency when the amounts
are to move with it.

    -- model.currency : Currency, picked on the page
    Grid.money model.currency amount { header = "Amount (" ++ Money.currencyCode model.currency ++ ")", get = .amount, set = \value line -> { line | amount = value } }

-}
money : Currency -> ColumnId -> { header : String, get : row -> Maybe Money, set : Maybe Money -> row -> row } -> Column row
money currency id spec =
    plain id spec.header (MoneyKind { currency = currency, get = spec.get, set = spec.set })


{-| A date. The cell shows it in the short form of the language (`20.10.2026` in
Norwegian, `2026-10-20` in English) and reads a typed date the way `Klar.DatePicker`
does (`20.10`, `2026-10-20`, `today`, `+3` with today from `settings`). An empty cell is
`Nothing`; add `required`.

    Grid.date due { header = "Due", get = .due, set = \value order -> { order | due = value } }

-}
date : ColumnId -> { header : String, get : row -> Maybe Date, set : Maybe Date -> row -> row } -> Column row
date id spec =
    plain id spec.header (DateKind { get = spec.get, set = spec.set })


{-| One of a few options (`Select.option value label`). The cell shows the label of
the row's value; while editing, the text box suggests the labels, and a typed text
must be one of them (upper or lower case alike; a name two options share is refused)
or the start of exactly one of them, so an account is picked by its code: "30" picks
"3000 Bank" when no other label starts with "30" ("Several options start with this"
when one does). The cell keeps the text as typed until it is saved and `accept`ed.
A disabled option is shown but not chosen: its name typed in full is refused ("This
option cannot be chosen"), never taken as the start of another. An empty cell is `Nothing`; add `required`.
Values are compared by their key in `Ids`, which comes first, as in `Form.Spec.choice`.

    Grid.choice statusIds
        status
        { header = "Status"
        , options = [ Select.option Active "Active", Select.option Paused "Paused" ]
        , get = .status >> Just
        , set = \value product -> { product | status = Maybe.withDefault product.status value }
        }

-}
choice : Ids value -> ColumnId -> { header : String, options : List (Select.Option value), get : row -> Maybe value, set : Maybe value -> row -> row } -> Column row
choice ids id spec =
    let
        open =
            List.filter (not << Option.isDisabled) spec.options
    in
    plain id
        spec.header
        (ChoiceKind
            { labels = List.map Option.label open
            , label =
                \row ->
                    case spec.get row of
                        Just value ->
                            List.filter (\option -> Ids.toKey ids (Option.value option) == Ids.toKey ids value) spec.options
                                |> List.head
                                |> Maybe.map Option.label
                                |> Maybe.withDefault ""

                        Nothing ->
                            ""
            , pick =
                -- a whole name is looked up among all options, so a disabled one is
                -- refused and never passed over for another that starts the same
                pickFrom
                    (List.map
                        (\option ->
                            { label = Option.label option
                            , write =
                                if Option.isDisabled option then
                                    Nothing

                                else
                                    Just (spec.set (Just (Option.value option)))
                            }
                        )
                        spec.options
                    )
            , clear = spec.set Nothing
            }
        )


{-| The options a typed text names: those whose whole label it is (upper or lower case
alike; `Nothing` for an option that cannot be chosen) and the choosable ones whose label
starts with it.
-}
pickFrom : List { label : String, write : Maybe (row -> row) } -> String -> { exact : List (Maybe (row -> row)), starting : List (row -> row) }
pickFrom options typed =
    let
        key label =
            String.toLower (String.trim label)
    in
    { exact =
        List.filter (\option -> key option.label == key typed) options
            |> List.map .write
    , starting =
        List.filter (\option -> String.startsWith (key typed) (key option.label)) options
            |> List.filterMap .write
    }


{-| A choice among options the server finds as the user types: an account among
thousands, a customer, a product. It reads and checks a typed text as `choice` does (a
whole label, or the start of exactly one: "1920" picks "1920 Operating bank account"),
but against the server's answer (`options`, the same name as `choice`'s list) instead
of a fixed list, and it keeps the label with the value, since no list holds every
option: `get` and `set` carry a [`Select.Option`](Klar-Select#Option), the shape every
labelled choice has in Klar; read it with `Select.optionValue` and `Select.optionLabel`.
A disabled option is not offered.

It is a column of its own rather than `choice` with a `serverSearch` attribute (as
Select, MultiSelect, Autocomplete and Transfer turn on the same idea), because its spec
differs: `options` is a `Remote` answer and `get` gives the label as well as the value.

While a cell of the column is edited, its text box suggests the labels of `options`,
and `query` gives the text to search for (see `query`). Search when it changes and give
the answer to `options`; drop an answer whose text is no longer the current `query`.
The grid's status line says "Searching…" while `options` is `Loading` or refreshed, "No
matches" on `Loaded []`, and on `Failed` (or old data whose refresh failed) "The search
failed. Press Alt+Down to try again.": Alt+ArrowDown in the text box makes `query`
`""` and then its text again, so the application asks again.

A written text keeps its meaning. When an edit is committed, or a text is pasted,
filled or written with `setCells`, the cell is tied to the option its text named then
(in the answer, among the options other cells were tied to, or a row's own option); an
answer to a later search for another cell does not change it, and Undo and Redo bring
back the text with its option. A committed text no option named stays searched (see
`query`) and settles when its answer comes, if no other edit has taken the search
before it (then it waits for its next edit, see `query`); a text that names nothing
the grid knows is "Choose one of the options".

    account : Grid.ColumnId
    account =
        Grid.columnId "account"

    -- model: { grid : Grid.State String, accounts : Remote (List (Select.Option String)), searchedFor : String }
    Grid.serverChoice accountIds
        account
        { header = "Account"
        , options = model.accounts
        , get = \line -> Maybe.map2 Select.option line.account line.accountName
        , set =
            \picked line ->
                { line | account = Maybe.map Select.optionValue picked, accountName = Maybe.map Select.optionLabel picked }
        }

    -- update
    GridMsg inner ->
        let
            ( grid, cmd ) =
                Grid.update inner model.grid
        in
        if Grid.query account grid /= Grid.query account model.grid then
            if Grid.query account grid == "" then
                -- nothing to search for: no suggestions, and a late answer is dropped
                ( { model | grid = grid, accounts = Remote.NotAsked, searchedFor = "" }, Cmd.map GridMsg cmd )

            else
                ( { model | grid = grid, accounts = Remote.refresh model.accounts, searchedFor = Grid.query account grid }
                , Cmd.batch [ Cmd.map GridMsg cmd, searchAccounts (Grid.query account grid) ]
                )

        else
            ( { model | grid = grid }, Cmd.map GridMsg cmd )

    AccountsFound text result ->
        -- an answer to an older text is dropped
        if text == model.searchedFor then
            ( { model | accounts = Remote.settle model.accounts result }, Cmd.none )

        else
            ( model, Cmd.none )

-}
serverChoice :
    Ids value
    -> ColumnId
    -> { header : String, options : Remote (List (Select.Option value)), get : row -> Maybe (Select.Option value), set : Maybe (Select.Option value) -> row -> row }
    -> Column row
serverChoice ids id spec =
    let
        build options =
            ChoiceKind
                { labels = List.map .label options
                , label = \row -> spec.get row |> Maybe.map Option.label |> Maybe.withDefault ""
                , pick =
                    pickFrom
                        (List.map
                            (\option ->
                                { label = option.label
                                , write = Maybe.map (\value -> spec.set (Just (Option.option value option.label))) (Ids.fromKey ids option.key)
                                }
                            )
                            options
                        )
                , clear = spec.set Nothing
                }

        answer =
            Remote.map
                (List.filter (not << Option.isDisabled)
                    >> List.map (\option -> { key = Ids.toKey ids (Option.value option), label = Option.label option })
                )
                spec.options

        -- the column's own kind: the text box suggests the answer; a cell reads its
        -- typed text through `at` (set by `configureFor`)
        kind =
            build (Remote.withDefault [] answer)

        (Column c) =
            plain id spec.header kind
    in
    Column
        { c
            | search =
                Just
                    { options = answer
                    , own = \row -> spec.get row |> Maybe.map (\option -> { key = Ids.toKey ids (Option.value option), label = Option.label option })
                    , build = build
                    , at = \_ -> kind
                    }
        }


{-| A read-only column worked out from the row as the user is editing it: a line
total from the typed quantity and price, a balance, a check that two cells agree. The
cell shows `get` of the row with the valid typed values of the other cells written in
(what `changes` would save), so it follows the typing, before anything is saved (while
"12" is typed it shows the total for "1" first); a text the rules refuse counts with
the row's own value. It is `readOnly` (`aria-readonly`, a lock on its header) and never
in `changes`. It is a text column: format the text yourself, in the language of the
page; it is drawn at the start of the cell and has no footer total (for a sum, give a
`number` or `money` column `footerSum`).

    Grid.computed lineTotal
        { header = "Total"
        , get = \line -> Maybe.map2 (*) line.quantity line.price |> Maybe.map (Format.decimal locale 2) |> Maybe.withDefault ""
        }

-}
computed : ColumnId -> { header : String, get : row -> String } -> Column row
computed id spec =
    let
        (Column c) =
            plain id spec.header (TextKind { get = spec.get, set = \_ row -> row })
    in
    Column { c | editable = False, live = True }


{-| Keeps the column in view at the start while the grid scrolls sideways: the name of
a row (a student, a product, an account) stays beside its cells. The rule is
`Klar.Table.pinned`'s: the leading columns that are `pinned` stay, side by side in
their order, and a pinned column after one that scrolls scrolls too. At least one
column is always left to scroll: if every column is pinned, the last one scrolls. The
pinned columns keep their cells, headers and footers over the others, with a line at
the edge of the last. A grid's columns have no width of their own, so each pinned
column is 12rem wide (they sit exactly side by side): name the row briefly, and pin
few. A cell the keys move to is scrolled clear of them. In a grid narrower than 480px
(a phone, a side panel) they scroll with the rest, or they would cover most of the grid. The grid then measures its own width (a size
container, as `Klar.Table`): give it a width from its parent, not one that shrinks to
its content (a flex item with no basis, an `auto` grid track), or it collapses.

    -- the order of the column modifiers does not matter; Student and Code stay
    -- side by side, Minutes scrolls
    [ Grid.text name { header = "Student", get = .name, set = \v s -> { s | name = v } }
        |> Grid.readOnly
        |> Grid.pinned
    , Grid.text code { header = "Code", get = .code, set = \v s -> { s | code = v } }
        |> Grid.pinned
    , Grid.number minutes { header = "Minutes late", get = .minutes, set = \v s -> { s | minutes = v } }
    ]

-}
pinned : Column row -> Column row
pinned (Column c) =
    Column { c | pinned = True }


{-| A column that is shown but not edited (`aria-readonly`).
-}
readOnly : Column row -> Column row
readOnly (Column c) =
    Column { c | editable = False }


{-| The column's cell is read-only in the rows where the test holds: a posted journal
line, a closed order, a grade already signed. The cell looks and acts as a cell of a
`readOnly` column (`aria-readonly`, muted on a sunken background, a key that would edit
it says why in the status line; a paste, a fill or `setCells` skip it), and its typed
text, if the row became read-only after an edit, is no longer a change. The header has
no lock, since the other rows can be edited. To lock whole rows, give every editable
column the same test.

    Grid.money Money.nok amount { header = "Amount", get = .amount, set = \v l -> { l | amount = v } }
        |> Grid.readOnlyWhen .posted

-}
readOnlyWhen : (row -> Bool) -> Column row -> Column row
readOnlyWhen locked (Column c) =
    Column { c | lockedWhen = Just locked }


{-| The sum of the column in the footer row, as in "Sum 12,345" (the name and the text
of `Klar.Table.footerSum`): the numbers of a `number` column, the amounts of a `money`
column (exact, in the column's currency), written with the most decimals of the values
added (0.1 + 0.2 is 0.3). It adds the values as they stand now, edits included: a valid
typed text counts with its value, a text the rules refuse with the row's own value
(what `changes` would save). Empty cells add nothing. A `text`, `date` or `choice`
column ignores it. A column has one footer value: the last of `footerSum`,
`footerAverage` and `footerCount` wins.

    Grid.money Money.nok amount { header = "Amount", get = .amount, set = \v l -> { l | amount = v } }
        |> Grid.footerSum

-}
footerSum : Column row -> Column row
footerSum (Column c) =
    Column { c | total = Just Sum }


{-| The average of the column in the footer row, as in "Avg 51.2" (as
`Klar.Table.footerAverage`), over the cells that are not empty. It is written with the
decimals of the column (the most the values have, one at least, so an average of whole
numbers is not rounded to a whole number); an amount is rounded to the currency's
smallest unit. With no values it shows a dash.
-}
footerAverage : Column row -> Column row
footerAverage (Column c) =
    Column { c | total = Just Average }


{-| The number of cells in the column that have a value, in the footer row, as in
"Count 42" (as `Klar.Table.footerCount`): a number, an amount, a date or a choice, or a
text that is not empty, as they stand now, edits included. Any kind of column.
-}
footerCount : Column row -> Column row
footerCount (Column c) =
    Column { c | total = Just Count }


{-| An empty cell is a problem ("Required"), as `Form.Spec.required`.
-}
required : Column row -> Column row
required (Column c) =
    Column { c | required = True }


{-| A number from `low` to `high`, both included, as `Form.Spec.range`. A number
outside stays as typed, with the problem. It checks `number` columns and `money`
columns (the amount in the main unit, 125.5 for 125.50 NOK); `text`, `date` and
`choice` columns ignore it.
-}
range : Float -> Float -> Column row -> Column row
range low high (Column c) =
    Column { c | range = Just ( low, high ) }


{-| A whole number: no decimals, as `Form.Spec.whole`. It checks `number` columns and
`money` columns (whole currency units, no minor units); `text`, `date` and `choice`
columns ignore it.
-}
whole : Column row -> Column row
whole (Column c) =
    Column { c | whole = True }


{-| An edited row: its id, the row as the application gave it, the row with the
valid typed values written in, and the ids of those columns.
-}
type alias Change id row =
    { id : id
    , before : row
    , after : row
    , columns : List ColumnId
    }


{-| The rows with valid typed values that differ from the row's own, in the order
of the rows. Give it the same attributes as `view` (it needs `rowId`, `remote` and
`columns`; it reads the rows of `Loaded` and `Kept`, and is empty with no rows). A cell whose typed text is what the row shows is no change; an invalid
cell is left out of `after` and listed by `problems`.

The cell being edited counts with its text as typed so far (every keystroke is in the
state), read by the column's rules exactly as Enter would leave it: `changes`,
`problems` and `canSave` need no commit first. So a save shortcut pressed while a cell
is being edited (Mod+S or Mod+Enter, which the grid leaves to the page) saves what is
in the text box, and the edit stays open for the user:

    -- the shortcut: it needs `inInputs`, or it does not fire while a cell's edit box is open
    Shortcut.shortcut (Shortcut.mod (Shortcut.char 's')) "Products" "Save" SaveClicked
        |> Shortcut.inInputs

    -- Klar.Shortcut fires SaveClicked from anywhere on the page, inside the grid too
    SaveClicked ->
        if Grid.canSave (gridAttributes model) model.grid then
            ( model, saveProducts (List.map .after (Grid.changes (gridAttributes model) model.grid)) )

        else
            ( model, Cmd.none )

When the answer comes, `accept` takes the saved text of the cell being edited as the
row's: the edit stays open, and Enter or Escape on it then changes nothing.

-}
changes : List (Attribute id row msg) -> State id -> List (Change id row)
changes attributes (State s) =
    let
        config =
            configureFor s attributes
    in
    case config.toId of
        Nothing ->
            []

        Just toId ->
            List.filterMap
                (\( key, row ) ->
                    let
                        valid =
                            editedCells config s key row
                                |> List.filterMap (\e -> Result.toMaybe e.verdict |> Maybe.map (\write -> ( e.column.id, write )))
                    in
                    if List.isEmpty valid then
                        Nothing

                    else
                        Just
                            { id = toId row
                            , before = row
                            , after = List.foldl (\( _, write ) acc -> write acc) row valid
                            , columns = List.map (Tuple.first >> ColumnId) valid
                            }
                )
                (keyed config)


{-| A cell whose typed text cannot be saved: the row id, the column id, the text as
typed and the problem, in the language of `settings`.
-}
type alias Problem id =
    { id : id
    , column : ColumnId
    , typed : String
    , problem : String
    }


{-| The cells whose typed text cannot be saved, in the order of the rows and columns.
-}
problems : List (Attribute id row msg) -> State id -> List (Problem id)
problems attributes (State s) =
    let
        config =
            configureFor s attributes
    in
    case config.toId of
        Nothing ->
            []

        Just toId ->
            List.concatMap
                (\( key, row ) ->
                    rowProblems config s key row
                        |> List.map (\p -> { id = toId row, column = ColumnId p.column.id, typed = p.typed, problem = p.problem })
                )
                (keyed config)


{-| Whether the typed values can be saved: there is no problem. Draw the save button
disabled (or show the problems) while this is `False`.
-}
canSave : List (Attribute id row msg) -> State id -> Bool
canSave attributes state =
    List.isEmpty (problems attributes state)


{-| After a save: forget the typed text that the rows now hold. Call it when the
server has answered and your rows carry the saved values, with the same attributes as
`view`. A cell typed after the save started (its text differs from the row), an
invalid cell and the cell being edited keep their text, so nothing the user typed
while the request was on its way is lost. A cell being edited whose text the save
took (a save made mid-edit, see `changes`) stays open, and its text is the row's own
from then on: Enter or Escape on it leaves nothing typed and no undo step. The text of rows that are no longer in
the rows is forgotten. Use `revertAll` to throw edits away.
-}
accept : List (Attribute id row msg) -> State id -> State id
accept attributes (State s) =
    let
        config =
            configureFor s attributes
    in
    -- with no rows to compare to (Loading, Failed) nothing is known to be saved
    case dataRows config of
        Nothing ->
            State s

        Just _ ->
            acceptRows config s


acceptRows : Config id row msg -> StateData -> State id
acceptRows config s =
    let
        held key row c typed =
            typed
                == shownOf config.locale c row
                || (case verdictAt config key c typed of
                        Ok write ->
                            write row == row

                        Err _ ->
                            False
                   )

        isEditingCell key column =
            case s.editing of
                Just e ->
                    e.row == key && e.column == column

                Nothing ->
                    False

        forget ( key, row ) typed =
            List.foldl
                (\c acc ->
                    case typedText key c.id acc of
                        Just value ->
                            if not (isEditingCell key c.id) && held key row c value then
                                setTyped key c.id Nothing acc

                            else
                                acc

                        Nothing ->
                            acc
                )
                typed
                config.columns

        present =
            List.map Tuple.first (keyed config) |> Set.fromList

        -- typed text of rows that are gone would come back with a row of that id
        kept =
            Dict.filter (\key _ -> Set.member key present || isEditingRow key) s.typed

        isEditingRow key =
            Maybe.map .row s.editing == Just key

        stillTyped =
            List.foldl forget kept (keyed config)

        -- the server's problems stay only with a row that still has typed text of which
        -- the save took none (a row not saved yet); a row the save took is done with them
        server =
            Dict.filter
                (\key _ ->
                    case Dict.get key stillTyped of
                        Just cells ->
                            not (Dict.isEmpty cells) && Dict.get key s.typed == Just cells

                        Nothing ->
                            False
                )
                s.server
    in
    -- the history is gone: only the pins of cells that still hold typed text stay
    State
        { s
            | typed = stillTyped
            , editing = Maybe.map (savedEdit config held s.typed) s.editing
            , server = server
            , past = []
            , future = []
            , said = Nothing
            , pins =
                Dict.filter (\key _ -> Dict.member key stillTyped) s.pins
                    |> Dict.map (\key cells -> Dict.filter (\column _ -> typedText key column stillTyped /= Nothing) cells)
                    |> Dict.filter (\_ cells -> not (Dict.isEmpty cells))
        }


{-| The cell being edited after `accept`: when the saved row holds its text (a save
made while it was being edited), that text is the row's own now. Enter with it leaves
nothing typed and no undo step (`settle`), and Escape empties the cell's typed text
(the row shows the saved value) instead of putting back a text from before the save.
-}
savedEdit : Config id row msg -> (String -> row -> ColumnData row -> String -> Bool) -> Dict String (Dict String String) -> Editing -> Editing
savedEdit config held typed e =
    let
        found =
            Maybe.map3 (\row c value -> { row = row, c = c, value = value })
                (List.filter (\( key, _ ) -> key == e.row) (keyed config) |> List.head |> Maybe.map Tuple.second)
                (List.filter (\c -> c.id == e.column) config.columns |> List.head)
                (typedText e.row e.column typed)
    in
    case found of
        Just f ->
            if held e.row f.row f.c f.value then
                { e | before = Nothing, own = f.value }

            else
                e

        Nothing ->
            e


{-| The problems the server found in cells when it refused a save (a 422 that says
`lines.2.price: "Price is locked"`). Each is the row **as it was sent** (the `after`
of its `Change`, or whichever row the application sent), the column and the server's
message, shown as given (the application's own text, in the language it chose). Give
it the same attributes as `view`, as `changes` and `accept`: the grid reads the row's
id with `rowId` and the cell's text from the row sent. Without `rowId` it does nothing
(no cell is editable, and `problems` is empty).

A problem the server found is shown exactly as one of the column's rules: the cell is
marked invalid (`aria-invalid`, described by the message), it is listed by
`problems`, counted by the status line ("1 cell needs attention") and `canSave` is
`False` while it shows. It shows while the cell holds the value that was sent: a
cell the user changed while the request was on its way shows nothing, and so does a
cell whose row the application refreshed with another value. Typing, a paste, a fill
or emptying the cell hides it at once; an undo, or typing the same value again,
shows it again (the server refused that value).

The problems of the rows named replace what those rows had; other rows keep theirs,
so rows saved one by one each keep their own answer. They are forgotten by `accept`
for every row whose typed text the save took (the row was saved) or that has no
typed text left, by `revertRow` for its row and by `revertAll` for all. A row
that is not in the grid's rows or a column that is not in the grid is skipped. One
problem per cell is shown, the first given; a cell whose typed text breaks a rule
shows the rule's problem. Unlike `Klar.Form.rejected` there is no `Cmd`: the grid has
no summary to move the focus to (its status line says the count; `focus` with
`cellId` moves it), and the message is in `problem`, as in `Problem`.

-}
rejected : List (Attribute id row msg) -> List { row : row, column : ColumnId, problem : String } -> State id -> State id
rejected attributes found (State s) =
    let
        config =
            configureFor s attributes

        present =
            Maybe.map (\_ -> List.map Tuple.first (keyed config) |> Set.fromList) (dataRows config)

        named =
            List.map (\p -> config.rowKey 0 p.row) found |> Set.fromList

        add p server =
            let
                key =
                    config.rowKey 0 p.row

                cells =
                    Dict.get key server |> Maybe.withDefault Dict.empty

                inRows =
                    Maybe.map (Set.member key) present |> Maybe.withDefault True
            in
            case List.filter (\c -> c.id == columnName p.column) config.columns of
                c :: _ ->
                    if not inRows || Dict.member c.id cells then
                        server

                    else
                        Dict.insert key (Dict.insert c.id { problem = p.problem, shown = shownOf config.locale c p.row } cells) server

                [] ->
                    server
    in
    case config.toId of
        Just _ ->
            State { s | server = Dict.union (List.foldl add Dict.empty found) (Dict.filter (\key _ -> not (Set.member key named)) s.server) }

        Nothing ->
            State s


{-| Write values into cells for the user, as if typed: a button "All present" that
sets a column, a value the application looked up, a suggestion taken. Each cell is a
row id, a column and the text, written as the cell shows its value (`"Present"`, a
choice's label; `"1 234,50"` or `"1234.5"`, read in the language of `settings` as a
typed text is). Give it the same attributes as `view`.

The text is typed text like any other: kept as given, checked by the column's rules
(a value they refuse shows its problem on the cell and in `problems`, never moved
into range), a changed cell is marked and reported by `changes`, and a text that is
what the row shows already leaves nothing typed. It hides a problem the server found
in the cell (`rejected`) as typing does, since the cell no longer holds the value that
was sent. All the cells are one undo step (Mod+Z on the grid, or `undo`), and the
status line says how many cells changed: "Changed 30 cells", or "Changed 28 of 30
cells" when two could not be changed. Read-only cells (`readOnly`, `readOnlyWhen`) and
the cell being edited are left as they are and counted in the second number. A cell
that already shows the text is not counted (setting a column where every cell already
holds the value says nothing and keeps no undo step), and a cell named twice takes
the last text. A row that is not in the rows (or no rows yet, as while `Loading`), a
column that is not in the grid and a grid without `rowId` change nothing. A line break
in the text becomes a space, as in a paste.

The field is `text`, not `typed` as in `Problem`: it is the application's text, which
the grid then keeps as if typed.

    MarkAllPresent ->
        let
            everyone =
                Remote.toMaybe model.students |> Maybe.withDefault []
        in
        ( { model | grid = Grid.setCells (gridAttributes model) (List.map (\s -> { id = s.id, column = attendance, text = "Present" }) everyone) model.grid }
        , Cmd.none
        )

-}
setCells : List (Attribute id row msg) -> List { id : id, column : ColumnId, text : String } -> State id -> State id
setCells attributes cells (State s) =
    let
        config =
            configureFor s attributes

        rowsByKey =
            Dict.fromList (keyed config)

        rowList =
            Maybe.withDefault [] (dataRows config)

        columnsById =
            Dict.fromList (List.map (\c -> ( c.id, c )) config.columns)

        isEditingCell key column =
            case s.editing of
                Just e ->
                    e.row == key && e.column == column

                Nothing ->
                    False

        -- the cells in the grid, each once (a cell named twice takes the last text)
        found =
            case config.idKey of
                Just idKey ->
                    List.foldl
                        (\cell acc ->
                            let
                                key =
                                    idKey cell.id
                            in
                            case ( Dict.get key rowsByKey, Dict.get (columnName cell.column) columnsById ) of
                                ( Just row, Just c ) ->
                                    Dict.insert ( key, c.id ) { key = key, row = row, column = c, text = oneLine cell.text } acc

                                _ ->
                                    acc
                        )
                        Dict.empty
                        cells
                        |> Dict.values

                Nothing ->
                    []

        -- read-only cells and the cell being edited are left alone (and counted)
        ( writable, skipped ) =
            List.partition (\f -> cellEditable f.column f.row && not (isEditingCell f.key f.column.id)) found

        -- the cells whose typed text changes: only these are written and counted done
        changed =
            List.filterMap
                (\w ->
                    let
                        next =
                            if w.text == shownOf config.locale w.column w.row then
                                Nothing

                            else
                                Just w.text
                    in
                    if next == typedText w.key w.column.id s.typed then
                        Nothing

                    else
                        Just { row = w.key, column = w.column.id, text = next }
                )
                writable
    in
    case ( changed, skipped ) of
        ( [], [] ) ->
            -- nothing to change and nothing refused: no step, nothing said
            State s

        _ ->
            let
                at =
                    case ( changed, skipped ) of
                        ( first :: _, _ ) ->
                            { row = first.row, column = first.column }

                        ( [], first :: _ ) ->
                            { row = first.key, column = first.column.id }

                        _ ->
                            { row = "", column = "" }
            in
            -- with no cell changed only the refused ones are said ("Nothing changed: the
            -- cells are read-only"), and no undo step is kept
            State
                (writeBlock Set
                    { cells = changed
                    , pins =
                        List.filterMap
                            (\cell -> cell.text |> Maybe.andThen (pinFor config s rowList cell.row cell.column))
                            changed
                    , at = at
                    , done = List.length changed
                    , total = List.length changed + List.length skipped
                    }
                    s
                )


{-| A cell edits on one line: each line break of a text written into it is a space.
-}
oneLine : String -> String
oneLine value =
    value |> String.replace "\u{000D}\n" " " |> String.replace "\n" " " |> String.replace "\u{000D}" " "


{-| The save of each row, for an application that saves rows one by one: the same
[Klar.Remote](Klar-Remote) vocabulary as the rows themselves, with `()` for "the
server took it". Give the grid a function from a row id to its save; a row whose save
is `NotAsked` (the default for every row) shows nothing.

  - `Loading`, or `Remote.refresh` of an earlier save: **saving**. The row's first cell
    shows a clock and says "(saving)" to a screen reader.
  - `Loaded ()` (and a fresh `Kept`): **saved**, a check mark and "(saved)", while the
    row has no typed text that differs from it (a saved row edited again shows only
    its "changed" marks).
  - `Failed problem` (and a `Kept` whose last save failed, as `Remote.settle` leaves an
    `Err` after an earlier success): **not saved**. The first cell shows a warning mark
    and is described (`aria-describedby`) by a line under the grid that names the row
    and the problem's `Remote.title` and `Remote.detail` (the server's message, from
    `Remote.withDetail`), with a "Try again" button (named "Try again: Hammer", the
    row's first column) that moves the focus to the row's first cell and sends
    `onRetrySave`. It is left out when `Remote.isRetryable` says the same request would
    fail the same way, as a conflict or a validation problem. `Remote.refresh` of the
    failure keeps the line, with its button busy, while the row is sent again.

A polite status line under the grid counts the rows: "Saving 2 rows", "1 row not
saved", "Saved 3 rows" (the saved rows only once nothing is saving, so a batch is
announced as it starts and when it ends, not at each answer). The grid keeps no copy:
start a save with `Remote.refresh` (or `Loading`), end it with `Remote.settle`, and
call `accept` when a row's values come back, as for a save of the whole grid. Drop a
row's save (`NotAsked`) when it no longer matters, at the latest when the next save
starts.

-}
saves : (id -> Remote ()) -> Attribute id row msg
saves saveOf =
    Attribute (\config -> { config | saves = Just saveOf })


{-| The message of "Try again" on a row that was not saved (see `saves`), with the
row's id. Without it a failed row shows its problem and no button.
-}
onRetrySave : (id -> msg) -> Attribute id row msg
onRetrySave toMsg =
    Attribute (\config -> { config | onRetrySave = Just toMsg })


{-| The DOM id of a cell, for `Klar.focus` (after a save, or to bring the user to a
problem): the row id and the column id.

    Klar.focus (Grid.cellId Ids.string model.grid "sku-17" price) NoOp

-}
cellId : Ids id -> State id -> id -> ColumnId -> String
cellId ids (State s) row (ColumnId column) =
    cellDomId s.id (Ids.toKey ids row) column


{-| The DOM id of the text box of the cell being edited, for `Klar.focus`.
-}
inputId : Ids id -> State id -> id -> ColumnId -> String
inputId ids (State s) row (ColumnId column) =
    inputDomId s.id (Ids.toKey ids row) column


{-| Moves keyboard focus to the grid: to the focused cell, else to whatever holds the
Tab stop (the first cell when none was focused, or when the focused row is gone or not
drawn in a `virtual` grid), else to the grid itself (the id given to `init`). Use it when whatever had focus is gone, as
`Klar.Table.focus`: a bar of actions on the grid that went away, say.

    ( model, Cmd.map GridMsg (Grid.focus model.grid) )

-}
focus : State id -> Cmd Msg
focus (State s) =
    Internal.focusFirst
        [ Maybe.map (\cell -> cellDomId s.id cell.row cell.column) s.cell |> Maybe.withDefault ""

        -- the Tab stop is the clipboard box of the stop cell, the first one when no cell has focus
        , proxyDomId s.id
        , s.id
        ]
        (Msg NoOp)


{-| Moves focus after your application removes a row, because the cell that had it is
gone. Focus goes to the cell in the same column as the grid's focused cell, in the next
row, else in the row before it. When there is no such cell, or it is not drawn (a `virtual`
grid scrolled away from it), focus goes to the grid itself: its Tab stop, the cell that Tab
would reach, else the grid's root (the id given to `init`). Give it
the row ids as they were **before** you removed the row, and the id that goes. Use it
after your update has taken the row out of the rows. It is a grid command, as `focus`
and `Klar.Table.focus`: map it with the grid's message.

    RemoveRow id ->
        ( { model | products = Remote.map (List.filter (\p -> p.sku /= id)) model.products }
        , Cmd.map GridMsg (Grid.focusAfterRemoval Ids.string model.grid (model.products |> Remote.toMaybe |> Maybe.withDefault [] |> List.map .sku) id)
        )

-}
focusAfterRemoval : Ids id -> State id -> List id -> id -> Cmd Msg
focusAfterRemoval ids state rowIds removed =
    -- the neighbour's cell may not be drawn (a `virtual` grid scrolled away from it):
    -- then the grid's Tab stop, the clipboard box of its stop cell
    Internal.focusFirst [ idAfterRemoval ids state rowIds removed, proxyDomId (stateId state), stateId state ] (Msg NoOp)


{-| Makes a cell the focused one and moves keyboard focus to it, also before the user
has been in the grid: the row by its id (as in `rowId`), the column by its `ColumnId`.
Use it to start the user on another cell than the first one (the code column, past a
`pinned` name column) when the rows first come, or to bring them to a row the
application just added. Give it the same attributes as `view`.

It always moves the keyboard focus, wherever it is on the page: call it on a step
the user took (the first load, "Add row"), never on a refresh or a late answer, which
would pull the keyboard out of a search box mid-word. It changes the state, so it
returns one, as `update` does: keep the state and map the command with the grid's
message.

    ProductsLoaded result ->
        let
            next =
                { model | products = Remote.settle model.products result }

            -- only when the rows come for the first time, not on a refresh
            firstLoad =
                Remote.toMaybe model.products == Nothing

            ( grid, cmd ) =
                case ( firstLoad, Remote.toMaybe next.products |> Maybe.andThen List.head ) of
                    ( True, Just product ) ->
                        Grid.focusCell (gridAttributes next) product.sku price next.grid

                    _ ->
                        ( next.grid, Cmd.none )
        in
        ( { next | grid = grid }, Cmd.map GridMsg cmd )

The cell takes the grid's Tab stop, the range ends, and the focus moves there as Tab
moves it: an edit still open on another cell ends as Tab ends it (its text kept, one
undo step, a `serverChoice` cell keeping the option its text names), and the grid and
the page scroll the cell into view, clear of the `pinned` columns. In a `virtual` grid
the rows are scrolled to it first, so a row far below what is drawn is drawn and
focused. On the cell being edited the edit stays open and the focus goes to its text
box. A row that is not in the rows (or no rows yet, as while `Loading`), a column that
is not in the grid and a grid without `rowId` change nothing and move no focus. To
focus the cell the grid already has, use `focus`.

-}
focusCell : List (Attribute id row msg) -> id -> ColumnId -> State id -> ( State id, Cmd Msg )
focusCell attributes rowValue (ColumnId column) (State s) =
    let
        config =
            configureFor s attributes

        rows =
            keyed config

        keys =
            List.map Tuple.first rows

        targetFor key =
            targetAt
                { gridId = s.id
                , scroll = s.scroll
                , keys = Array.fromList keys
                , columnIds = Array.fromList (List.map .id config.columns)
                , pins = pinCount config
                , geometry = geometryOf config (List.length keys)
                , footed = hasFooter config
                }
                (indexOf key keys)
                (indexOf column (List.map .id config.columns))
    in
    case config.idKey |> Maybe.andThen (\idKey -> targetFor (idKey rowValue)) of
        Just t ->
            case s.editing of
                Just e ->
                    if e.row == t.row && e.column == t.column then
                        ( State s, Internal.focus (inputDomId s.id e.row e.column) (Msg NoOp) )

                    else
                        -- as Tab ends it: with the outcome of a searched cell, so its option is kept
                        update (Msg (Committed (Just t) (outcomeOf config s (List.map Tuple.second rows)))) (State s)

                Nothing ->
                    update (Msg (Moved t)) (State s)

        Nothing ->
            ( State s, Cmd.none )


{-| The searched cell (being edited, or committed with no option and still holding
its text), when its column is a `serverChoice` column, with its text.
-}
searchedCellOf : Config id row msg -> StateData -> Maybe { row : String, column : String, text : String, search : Search row, editing : Bool }
searchedCellOf config s =
    s.searched
        |> Maybe.andThen
            (\q ->
                let
                    editingIt =
                        Maybe.map (\e -> e.row == q.row && e.column == q.column) s.editing == Just True

                    now =
                        typedText q.row q.column s.typed
                in
                if editingIt || now == Just q.text then
                    List.filter (\c -> c.id == q.column) config.columns
                        |> List.head
                        |> Maybe.andThen .search
                        |> Maybe.map (\search -> { row = q.row, column = q.column, text = Maybe.withDefault q.text now, search = search, editing = editingIt })

                else
                    Nothing
            )


{-| How the searched cell stands when its edit ends or the next edit starts: the one
reading for the keys (worked out by the view) and for `focusCell`.
-}
outcomeOf : Config id row msg -> StateData -> List row -> Outcome
outcomeOf config s rowList =
    case searchedCellOf config s of
        Just q ->
            case pinFor config s rowList q.row q.column q.text of
                Just k ->
                    Picked k

                Nothing ->
                    Unpicked

        Nothing ->
            Plain


{-| The rows of a `virtual` grid as the window of rows sees them: the header row, and
a footer row of totals, stay in view in the box. `Nothing` for a grid that is not virtual.
-}
geometryOf : Config id row msg -> Int -> Maybe Window.Geometry
geometryOf config rowCount =
    if config.virtual then
        Just
            { rowHeight = rowPx
            , viewport =
                boxPx
                    - rowPx
                    - (if hasFooter config then
                        rowPx

                       else
                        0
                      )
            , count = rowCount
            }

    else
        Nothing


stateId : State id -> String
stateId (State s) =
    s.id


{-| The DOM id focusAfterRemoval focuses (Klar.Internal.Removal picks the row).
-}
idAfterRemoval : Ids id -> State id -> List id -> id -> String
idAfterRemoval ids (State s) rowIds removed =
    case ( s.cell, Removal.neighbour (List.map (Ids.toKey ids) rowIds) (Ids.toKey ids removed) ) of
        ( Just cell, Just key ) ->
            cellDomId s.id key cell.column

        _ ->
            s.id


{-| The grid. Draw it with the rows and the columns as attributes:

    Grid.view GridMsg
        [ Grid.ariaLabel "Price list"
        , Grid.rowId Ids.string .sku
        , Grid.remote model.products
        , Grid.onRetry RetryProducts
        , Grid.columns [ Grid.text name { header = "Product", get = .name, set = \v p -> { p | name = v } } ]
        ]
        model.grid

Without `rowId` no cell can be edited: the grid is `aria-readonly` and its root carries
`data-klar-problem="no-row-id"`.

-}
view : (Msg -> msg) -> List (Attribute id row msg) -> State id -> Html msg
view toMsg_ attributes (State s) =
    let
        config =
            configureFor s attributes

        -- the rows with their keys, worked out once per view
        rows =
            keyed config

        keys =
            List.map Tuple.first rows

        columnIds =
            List.map .id config.columns

        rowCount =
            List.length keys

        colCount =
            List.length columnIds

        -- The cell with the Tab stop: the remembered one while its row and column
        -- are still drawn, else the first cell.
        stop =
            case s.cell of
                Just cell ->
                    if List.member cell.row keys && List.member cell.column columnIds then
                        Just ( cell.row, cell.column )

                    else
                        first keys columnIds

                Nothing ->
                    first keys columnIds

        geometry =
            geometryOf config rowCount

        drawn =
            case geometry of
                Just g ->
                    Window.window { overscan = 4, chunk = chunkRows } g s.scroll

                Nothing ->
                    { first = 0, end = rowCount, before = 0, after = 0 }

        -- the cells a fill drag going on would fill, worked out once per view (none
        -- without a fill drag)
        env =
            { unfilled | fill = Maybe.andThen (fillPlan unfilled) s.fill }

        unfilled =
            { toMsg = Msg >> toMsg_
            , state = s
            , keys = keyArray
            , columnIds = Array.fromList columnIds
            , pins = pinCount config
            , columnsEditable = Array.fromList (List.map .editable config.columns)
            , editable =
                \r c ->
                    case ( Array.get r rowArray, Array.get c columnArray ) of
                        ( Just row, Just col ) ->
                            cellEditable col row

                        _ ->
                            False
            , lastRow = rowCount - 1
            , lastCol = colCount - 1
            , stop = stop
            , geometry = geometry
            , footed = hasFooter config
            , pageRows = Maybe.map Window.rowsPerScreen geometry |> Maybe.withDefault pageSize
            , changedText = Locale.pick config.locale { en = "changed", nb = "endret" }
            , outcome = outcome
            , pinOf = pinFor config s rowList
            , searchFailed = editingSearched && searchStanding == SearchFailed
            , searchWaiting = editingSearched && searchStanding == SearchWaiting
            , locale = config.locale
            , today = config.today
            , range = selected
            , ownAt = ownAt
            , seriesAt = \c texts -> Array.get c columnArray |> Maybe.andThen (\col -> seriesOf config col texts)
            , rangeText = rangeTsv config s
            , fill = Nothing
            }

        selected =
            selectedRange s keys columnIds

        rowArray =
            Array.fromList (List.map Tuple.second rows)

        keyArray =
            Array.fromList keys

        columnArray =
            Array.fromList config.columns

        rowList =
            List.map Tuple.second rows

        -- the searched cell (being edited, or committed with no option and still holding
        -- its text), when its column is a `serverChoice` column, with its text
        searchedCell =
            searchedCellOf config s

        editingSearched =
            Maybe.map .editing searchedCell == Just True

        -- how the searched cell stands when its edit ends or the next edit starts
        outcome =
            outcomeOf config s rowList

        searchStanding =
            case searchedCell of
                Just q ->
                    standingOf q.search.options

                Nothing ->
                    SearchSettled

        searchNote =
            case searchStanding of
                SearchWaiting ->
                    Locale.pick config.locale { en = "Searching…", nb = "Søker …" }

                SearchFailed ->
                    Locale.pick config.locale { en = "The search failed. Press Alt+Down in the cell to try again.", nb = "Søket mislyktes. Trykk Alt+Pil ned i cellen for å prøve igjen." }

                SearchEmpty ->
                    Locale.pick config.locale { en = "No matches", nb = "Ingen treff" }

                SearchSettled ->
                    ""

        ownAt r c =
            case ( Array.get r rowArray, Array.get c columnArray ) of
                ( Just row, Just col ) ->
                    if col.live then
                        shownOf config.locale col (draftOf config s (Maybe.withDefault "" (Array.get r keyArray)) row)

                    else
                        shownOf config.locale col row

                _ ->
                    ""

        -- one pass over every row: the cells that need attention and the rows' saves
        -- (counted for the status lines, and the failed ones listed under the grid)
        tally =
            List.foldl
                (\( key, row ) t ->
                    let
                        edited =
                            editedCells config s key row

                        problemsHere =
                            if Dict.member key s.server then
                                List.length (rowProblems config s key row)

                            else
                                List.length (List.filter (\e -> isErr e.verdict) edited)

                        counted =
                            { t | problems = t.problems + problemsHere, index = t.index + 1 }
                    in
                    case shownSave config (not (List.isEmpty edited)) row of
                        Just ( _, Saving ) ->
                            { counted | saving = t.saving + 1 }

                        Just ( _, Saved ) ->
                            { counted | saved = t.saved + 1 }

                        Just ( id, NotSaved f ) ->
                            { counted
                                | saving =
                                    t.saving
                                        + (if f.retrying then
                                            1

                                           else
                                            0
                                          )
                                , failed =
                                    t.failed
                                        + (if f.retrying then
                                            0

                                           else
                                            1
                                          )
                                , failures = { key = key, id = id, row = row, index = t.index, problem = f.problem, retrying = f.retrying } :: t.failures
                            }

                        Nothing ->
                            counted
                )
                { problems = 0, saving = 0, saved = 0, failed = 0, failures = [], index = 0 }
                rows

        problemCount =
            tally.problems
    in
    Freshness.region s.id
        [ Internal.cls
            [ "klar-data-grid"
            , if pinCount config > 0 then
                "klar-data-grid--pinned"

              else
                ""
            ]
        ]
        (if Freshness.waiting config.remote then
            Locale.pick config.locale { en = "Loading", nb = "Laster" }

         else
            ""
        )
        ((case Freshness.settle config.remote of
            ( Remote.Loaded loaded, freshness ) ->
                -- no rows: the header stays (the grid keeps its Tab stop) and a line says so
                [ fresh config
                    freshness
                    (viewTable env config (Array.fromList rows) (bodyLayout drawn stop keys rowCount) rowCount colCount
                        :: (if List.isEmpty loaded then
                                [ viewEmpty config ]

                            else
                                []
                           )
                        ++ [ viewSaveProblems env config (List.reverse tally.failures) ]
                    )
                ]

            ( Remote.Failed problem, _ ) ->
                -- klar-live: one-shot the failure is the answer to a request: announced once, when it comes
                [ ErrorState.view
                    (List.filterMap identity
                        [ Just ErrorState.compact
                        , Just (ErrorState.settings config.settings)
                        , Maybe.map ErrorState.onRetry config.onRetry
                        ]
                    )
                    problem
                ]

            _ ->
                [ viewSkeleton config ]
         )
            ++ [ viewStatus config s.said searchNote problemCount
               , viewSaveStatus config tally
               ]
        )
