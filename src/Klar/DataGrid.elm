module Klar.DataGrid exposing
    ( view
    , State, init, Msg, update, focusedCell, selection, editing, revertRow, revertAll
    , undo, redo, canUndo, canRedo
    , Attribute, rowId, remote, onRetry, columns, virtual, ariaLabel, settings
    , Column, ColumnId, columnId, columnName, text, number, money, date, choice, readOnly, required, range, whole
    , changes, Change, problems, Problem, canSave, accept
    , saves, onRetrySave
    , cellId, inputId, focus, focusAfterRemoval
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

Give `changes`, `problems`, `canSave` and `accept` the same attributes as `view`. Draw the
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
and `revertRow` are one step each;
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
`required`, `range` and `whole` make a typed text invalid, and `readOnly` makes a column
not editable. Every column is named by a `ColumnId`, made once with `columnId` and kept
as a value, as in [Klar.Table](Klar-Table): the same value names the column in
`focusedCell`, `changes`, `problems` and `cellId`.

@docs Column, ColumnId, columnId, columnName, text, number, money, date, choice, readOnly, required, range, whole


# Saving

The application reads the edited rows with `changes`: each with the row as it was and the
row with the typed values written in by the columns' `set`. Text that cannot be read is
listed by `problems` and left out of `after`.

@docs changes, Change, problems, Problem, canSave, accept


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

@docs cellId, inputId, focus, focusAfterRemoval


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
to the browser (Alt+ArrowLeft goes back). Text that comes without a plain key (a dead key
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

A paste while a cell is being edited goes into its text box as plain text. The
clipboard works on the focused cell's hidden text box, which a screen reader announces
as a text box named by the column header (with a range: "Price, 6 cells selected",
described also by "Escape ends the range."), holding the focused cell's text. On a touch screen a tap on a cell opens no keyboard;
a second tap on it edits it.

-}

import Array exposing (Array)
import Browser.Dom as Dom
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Calendar.Parse as Parse
import Klar.DataGrid.Chunks as Chunks
import Klar.DataGrid.Series as Series
import Klar.Date as Date exposing (Date)
import Klar.ErrorState as ErrorState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness
import Klar.Internal.Number as Number
import Klar.Internal.Removal as Removal
import Klar.Internal.Tsv as Tsv
import Klar.Internal.Window as Window
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Currency, Money)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Select.Option as Option
import Klar.Settings as Settings exposing (Settings)
import Klar.Skeleton as Skeleton
import Set
import Task



-- STATE


{-| What the grid remembers: which cell has the Tab stop, what was typed and which
cell is being edited. The type variable is the application's row id type, as in
`rowId`.
-}
type State id
    = State StateData


type alias StateData =
    { id : String
    , cell : Maybe Cell

    -- the other corner of a range of cells (the focused cell is the first): Nothing is no range
    , anchor : Maybe Cell

    -- the far corner of the range when Tab or Enter moved the focus inside it (Nothing: the
    -- focused cell is the far corner); read only while there is an anchor
    , corner : Maybe Cell

    -- a pointer drag that extends a range: the cell it extends from (Nothing: no drag)
    , drag : Maybe Cell

    -- a touch pointer pressed the cell that already had the focus: its click starts editing
    , tap : Maybe Cell

    -- a drag of the fill handle: the cell the pointer is over (Nothing: no fill drag); the
    -- source is the range (or the focused cell), the cells filled are worked out by the view
    , fill : Maybe Cell
    , typed : Dict String (Dict String String)
    , editing : Maybe Editing

    -- undo: the typed text before each step (newest first), the text to come back to and
    -- the cell each step changed; `said` is what the status line announces
    , past : List Step
    , future : List Step
    , said : Maybe Said

    -- the scroll offset of a `virtual` grid, in pixels
    , scroll : Float

    -- counts the times the clipboard box was written to by the browser (a paste, a cut):
    -- the next view selects its text again (see `viewProxy`)
    , rounds : Int

    -- the text of the range, put in the clipboard box for the one view between a copy or
    -- cut key (or `beforecopy`) and the copy itself; every other message drops it, so the
    -- range is never formatted on an ordinary view (see `viewProxy`)
    , clip : Maybe String
    }


type alias Step =
    { typed : Dict String (Dict String String)

    -- the cell to focus when the step is undone (the first cell of a paste or a clear)
    , cell : Cell
    , scope : Scope
    }


{-| What a step changed: one cell, a whole row (`revertRow`: its cell has no column),
or a block of cells written at once (a paste, a cut, a range cleared), with their number.
-}
type Scope
    = OneCell
    | WholeRow
    | Cells Write Int


{-| How a block of cells was written (`Fill`: Mod+D or Mod+R).
-}
type Write
    = Paste
    | Cut
    | Clear
    | Fill


type alias Said =
    { what : Saying

    -- flips with each announcement, so the same words are announced again
    , flip : Bool
    }


type Saying
    = SaidStep { undone : Bool, cell : Cell, scope : Scope }
    | SaidWrite Write { done : Int, total : Int }
    | SaidCopy Int
    | SaidTooMany Int
      -- a key that would edit a read-only cell: the column (its header is said)
    | SaidReadOnly String
      -- a whole box selected by one key (Mod+A, Shift+Space, Mod+Space): its number of cells
    | SaidSelected Int


{-| A block of cells to write, worked out by the view when the key or the clipboard
event comes (as a move carries its target): each cell's new typed text (`Nothing` when
it is the row's own text), the first cell of the block, how many cells were written
(`done`, editable cells inside the grid) and how many the block had (`total`).
-}
type alias Writes =
    { cells : List { row : String, column : String, text : Maybe String }
    , at : Cell
    , done : Int
    , total : Int
    }


{-| A fill-handle drag let go: the cells it writes (as Mod+D and Mod+R do) and the range
that follows it, the source and the filled cells together (its corners; the focus stays).
-}
type alias Filling =
    { writes : Writes
    , anchor : Cell
    , corner : Cell
    }


{-| Where a key's undo goes: the first step whose row is still in the grid (the steps
before it are dropped) and the cell to focus, as any other move.
-}
type alias Hop =
    { skip : Int
    , target : Target
    }


type alias Cell =
    { row : String
    , column : String
    }


type alias Editing =
    { row : String
    , column : String

    -- what was typed in the cell before this edit, for Escape
    , before : Maybe String

    -- the row's own text for this cell: an edit that ends with it leaves nothing
    -- typed (Enter, Enter down a column pins no copies, and a later refresh of the
    -- row shows through)
    , own : String
    }


{-| A grid message: give it to `update`.
-}
type Msg
    = Focused String String
    | Moved Target
    | Extended Cell Target
    | Boxed Box
    | DragNearEdge Pointer
    | Collapsed
    | Escaped
    | Stretched Cell
    | Cycled Target
    | Pressed { drag : Maybe Cell, tap : Maybe Cell }
    | Released
    | FillPressed Cell
    | FillOver Cell
    | Filled (Maybe Filling)
    | FilledDown (Maybe Filling)
    | Scrolled Float
    | Started Start { row : String, column : String, text : String, own : String }
    | Typed String
    | Committed (Maybe Target)
    | Cancelled
    | Cleared { row : String, column : String, own : String }
    | Undid (Maybe Hop)
    | Redid (Maybe Hop)
    | Wrote Write Writes
    | Copying String
    | Copied Int
    | TooMany Int
    | Refused String
    | Restored
    | NoOp


{-| How a key started editing: with the cell's text (Enter, F2, a double click) or
an empty text (Backspace, Delete), or with a printable key, which a fast typist's
next key adds to while the text box is not focused yet.
-}
type Start
    = WithText
    | WithKey


{-| A whole box selected by one key (Mod+A, Shift+Space, Mod+Space): its anchor and far
corner, the focused cell (it stays where it is, inside the box) and the number of cells,
which the status line says.
-}
type alias Box =
    { anchor : Cell
    , far : Cell
    , at : Cell
    , count : Int
    }


{-| Where the pointer of a range drag is: on the page (for the grid's own scroll area,
whose place `Dom.getElement` gives on the page) and in the window (for the page's scroll).
-}
type alias Pointer =
    { pageX : Float
    , pageY : Float
    , clientY : Float
    }


type alias Target =
    { row : String
    , column : String
    , domId : String

    -- in a `virtual` grid: the row's index and the scroll offset that brings it into
    -- view, worked out from the last scroll event (so the row is drawn at once)
    , top : Maybe { index : Int, offset : Float }
    }


{-| A grid with this DOM id (unique on the page).
-}
init : String -> State id
init id =
    State { id = id, cell = Nothing, anchor = Nothing, corner = Nothing, drag = Nothing, tap = Nothing, fill = Nothing, typed = Dict.empty, editing = Nothing, past = [], future = [], said = Nothing, scroll = 0, rounds = 0, clip = Nothing }


{-| Keep the focused cell and the typed text, and move the focus where a key asked.
-}
update : Msg -> State id -> ( State id, Cmd Msg )
update msg (State state) =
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
            ( State { s | cell = Just { row = t.row, column = t.column }, anchor = Nothing, said = Nothing, scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top) }, moveFocus s.id t )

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

        Cycled t ->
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
                        record OneCell e.row e.column (before e s.typed) (settle e s.typed) { moved | editing = Nothing }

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

        Started how start ->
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
                                ( State { s | typed = setTyped row column (Just (Maybe.withDefault "" (typedText row column s.typed) ++ start.text)) s.typed }
                                , Cmd.none
                                )

                            WithText ->
                                ( State s, Cmd.none )

                    else
                        -- the open edit lost its text box without a blur (its row went
                        -- away): it is done, as a blur would have done it, and one undo step
                        beginEdit row column start.text own (record OneCell e.row e.column (before e s.typed) (settle e s.typed) { s | editing = Nothing })

                Nothing ->
                    beginEdit row column start.text own s

        Typed value ->
            case s.editing of
                Just e ->
                    ( State { s | typed = setTyped e.row e.column (Just value) s.typed }, Cmd.none )

                Nothing ->
                    ( State s, Cmd.none )

        Committed destination ->
            case ( s.editing, destination ) of
                ( Nothing, _ ) ->
                    ( State s, Cmd.none )

                ( Just e, Just t ) ->
                    ( State (record OneCell e.row e.column (before e s.typed) (settle e s.typed) { s | editing = Nothing, anchor = Nothing, cell = Just { row = t.row, column = t.column }, scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top) })
                    , moveFocus s.id t
                    )

                ( Just e, Nothing ) ->
                    ( State (record OneCell e.row e.column (before e s.typed) (settle e s.typed) { s | editing = Nothing }), Cmd.none )

        Cancelled ->
            case s.editing of
                Just e ->
                    ( State { s | editing = Nothing, typed = setTyped e.row e.column e.before s.typed }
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

        Copied count ->
            ( State { s | said = Just { what = SaidCopy count, flip = nextFlip s } }, Cmd.none )

        TooMany count ->
            ( State { s | said = Just { what = SaidTooMany count, flip = nextFlip s } }, Cmd.none )

        Refused column ->
            ( State { s | said = Just { what = SaidReadOnly column, flip = nextFlip s }, tap = Nothing }, Cmd.none )

        Restored ->
            ( State { s | rounds = s.rounds + 1 }, Cmd.none )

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

        recorded =
            record (Cells how writes.done) writes.at.row writes.at.column s.typed next { s | rounds = s.rounds + 1 }
    in
    { recorded | said = Just { what = SaidWrite how { done = writes.done, total = writes.total }, flip = nextFlip s } }


{-| Every other announcement ends differently, so the same words are read again.
-}
nextFlip : StateData -> Bool
nextFlip s =
    not (Maybe.map .flip s.said |> Maybe.withDefault False)


{-| Give the focus to the clipboard box of the focused cell (it is drawn in the view
that follows the message, which `Internal.focus` waits for).
-}
holdFocus : String -> Cmd Msg
holdFocus gridId =
    Internal.focus (proxyDomId gridId) NoOp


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


hopped : Bool -> Maybe Hop -> StateData -> ( State id, Cmd Msg )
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
stepped : Bool -> Int -> Maybe Target -> StateData -> ( State id, Cmd Msg )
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


{-| Focus the cell a key moved to. In a `virtual` grid the rows are scrolled first, so
the cell is drawn (the offset is in the state) and in view when it gets the focus;
focus in a cell out of view would make the browser scroll a second time.
-}
moveFocus : String -> Target -> Cmd Msg
moveFocus gridId t =
    case t.top of
        Just top ->
            -- the offset again from the box as it is (its real height, a sideways
            -- scroll bar, the size of the font), so the row is in view under the header
            Dom.getViewportOf (gridDomId gridId)
                |> Task.andThen
                    (\viewport ->
                        Dom.setViewportOf (gridDomId gridId)
                            viewport.viewport.x
                            (Window.scrollToRow
                                { rowHeight = rowPx, viewport = round viewport.viewport.height - rowPx, count = top.index + 1 }
                                viewport.viewport.y
                                top.index
                            )
                    )
                |> Task.andThen (\_ -> revealInPage gridId t)
                |> Task.andThen (\_ -> Dom.focus t.domId)
                |> Task.andThen (\_ -> revealColumn gridId t)
                |> Task.attempt (\_ -> NoOp)

        Nothing ->
            revealInPage gridId t
                |> Task.andThen (\_ -> Dom.focus t.domId)
                |> Task.andThen (\_ -> revealColumn gridId t)
                |> Task.attempt (\_ -> NoOp)


{-| Bring the target cell into the page's view when the page does not show all of it (the
grid runs below the window). The focus goes to the clipboard box, whose text is
selected, and Chrome scrolls nothing for that focus (it would show only a caret); the
cell itself, focused first, is scrolled into view by the browser in whatever scrolls the
page (Elm can scroll only the window or an element it knows the id of). Its `focus`
event (`Focused`, the cell the state already has) changes nothing; the clipboard box
takes the focus right after.
-}
revealInPage : String -> Target -> Task.Task Dom.Error ()
revealInPage gridId t =
    let
        id =
            cellDomId gridId t.row t.column
    in
    Dom.getElement id
        |> Task.andThen
            (\e ->
                if e.element.y < e.viewport.y || e.element.y + e.element.height > e.viewport.y + e.viewport.height then
                    Dom.focus id

                else
                    Task.succeed ()
            )


{-| Scroll the box sideways so the target cell is in view. The focus is in the
clipboard box, a hidden text box, and Chrome does not scroll a focused text box
into view the way it does a focused cell, so the grid does it: the cell's place is
read from the box as it is after the focus (a scroll the browser did itself leaves
nothing to do).
-}
revealColumn : String -> Target -> Task.Task Dom.Error ()
revealColumn gridId t =
    Task.map3
        (\viewport box cell ->
            let
                -- the cell's left edge from the box's left edge (its 1px border is
                -- not worth reading: a cell is never hidden by it), and the width of
                -- what the box shows (without a vertical scroll bar)
                left =
                    cell.element.x - box.element.x

                x =
                    if left < 0 then
                        viewport.viewport.x + left

                    else if left + cell.element.width > viewport.viewport.width then
                        -- a cell wider than the box shows its start
                        viewport.viewport.x + Basics.min left (left + cell.element.width - viewport.viewport.width)

                    else
                        viewport.viewport.x
            in
            { from = viewport.viewport.x, to = x, y = viewport.viewport.y }
        )
        (Dom.getViewportOf (gridDomId gridId))
        (Dom.getElement (gridDomId gridId))
        (Dom.getElement (cellDomId gridId t.row t.column))
        |> Task.andThen
            (\m ->
                if m.to == m.from then
                    Task.succeed ()

                else
                    Dom.setViewportOf (gridDomId gridId) m.to m.y
            )


beginEdit : String -> String -> String -> String -> StateData -> ( State id, Cmd Msg )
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
        }
    , Internal.focus (inputDomId s.id row column) NoOp
    )


{-| An edit that ends with the row's own text leaves nothing typed: the cell shows
the row's value again, and follows it when the application refreshes the row.
-}
settle : Editing -> Dict String (Dict String String) -> Dict String (Dict String String)
settle e typed =
    if typedText e.row e.column typed == Just e.own then
        setTyped e.row e.column Nothing typed

    else
        typed


typedText : String -> String -> Dict String (Dict String String) -> Maybe String
typedText row column typed =
    Dict.get row typed |> Maybe.andThen (Dict.get column)


setTyped : String -> String -> Maybe String -> Dict String (Dict String String) -> Dict String (Dict String String)
setTyped row column value typed =
    let
        cells =
            Dict.get row typed |> Maybe.withDefault Dict.empty

        next =
            case value of
                Just v ->
                    Dict.insert column v cells

                Nothing ->
                    Dict.remove column cells
    in
    if Dict.isEmpty next then
        Dict.remove row typed

    else
        Dict.insert row next typed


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


{-| The corner of the range across from the anchor: the focused cell, unless Tab or
Enter moved the focus inside the range.
-}
farCorner : StateData -> Maybe Cell
farCorner s =
    case s.corner of
        Just c ->
            Just c

        Nothing ->
            s.cell


{-| The cell being edited, if any.
-}
editing : Ids id -> State id -> Maybe { row : id, column : ColumnId }
editing ids (State s) =
    s.editing
        |> Maybe.andThen
            (\e ->
                Ids.fromKey ids e.row |> Maybe.map (\row -> { row = row, column = ColumnId e.column })
            )


{-| Forget what was typed in this row: it shows the application's values again.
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
    State (record WholeRow key cell s.typed removed { s | editing = forgetBefore (\e -> e.row == key) s.editing })


{-| Forget everything that was typed, after a save (the application's rows now hold
the values) or to throw the edits away. A cell being edited keeps its text box and
its text, so a revert never takes the focus away from someone typing.
-}
revertAll : State id -> State id
revertAll (State s) =
    State { s | typed = keepEditing s Dict.empty, editing = forgetBefore (\_ -> True) s.editing, past = [], future = [], said = Nothing }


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


type alias Config id row msg =
    { rowKey : Int -> row -> String
    , toId : Maybe (row -> id)
    , remote : Remote (List row)
    , onRetry : Maybe msg
    , columns : List (Column row)
    , ariaLabel : String
    , locale : Locale
    , settings : Settings
    , today : Maybe Date
    , virtual : Bool
    , saves : Maybe (id -> Remote ())
    , onRetrySave : Maybe (id -> msg)
    }


defaults : Config id row msg
defaults =
    { rowKey = \index _ -> String.fromInt index
    , toId = Nothing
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


{-| The rows there are to read: those of `Loaded` and of `Kept`, none otherwise.
-}
dataRows : Config id row msg -> Maybe (List row)
dataRows config =
    Remote.toMaybe config.remote


{-| The rows with their keys: from `rowId`, else their position.
-}
keyed : Config id row msg -> List ( String, row )
keyed config =
    List.indexedMap (\index row -> ( config.rowKey index row, row )) (Maybe.withDefault [] (dataRows config))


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
            { config | columns = List.map (\(Column c) -> Column { c | editable = False }) config.columns }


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
    Attribute (\config -> { config | rowKey = \_ row -> Ids.toKey ids (toId row), toId = Just toId })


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
    Attribute (\config -> { config | columns = list })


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


type alias ColumnData row =
    { id : String
    , header : String
    , kind : Kind row
    , editable : Bool
    , required : Bool
    , range : Maybe ( Float, Float )
    , whole : Bool
    }


type Kind row
    = TextKind { get : row -> String, set : String -> row -> row }
    | NumberKind { get : row -> Maybe Float, set : Maybe Float -> row -> row }
    | MoneyKind { currency : Currency, get : row -> Maybe Money, set : Maybe Money -> row -> row }
    | DateKind { get : row -> Maybe Date, set : Maybe Date -> row -> row }
    | ChoiceKind { labels : List String, label : row -> String, pick : String -> List (row -> row), clear : row -> row }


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
    Column { id = id, header = header, kind = kind, editable = True, required = False, range = Nothing, whole = False }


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
must be one of them (upper or lower case alike; a name two options share is refused).
A disabled option is shown but not chosen. An empty cell is `Nothing`; add `required`.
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
        key label =
            String.toLower (String.trim label)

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
                \typed ->
                    List.filter (\option -> key (Option.label option) == key typed) open
                        |> List.map (\option -> spec.set (Just (Option.value option)))
            , clear = spec.set Nothing
            }
        )


{-| A column that is shown but not edited (`aria-readonly`).
-}
readOnly : Column row -> Column row
readOnly (Column c) =
    Column { c | editable = False }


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


columnKey : Column row -> String
columnKey (Column c) =
    c.id


isNumeric : ColumnData row -> Bool
isNumeric c =
    case c.kind of
        NumberKind _ ->
            True

        MoneyKind _ ->
            True

        TextKind _ ->
            False

        DateKind _ ->
            False

        ChoiceKind _ ->
            False


{-| The text of a cell from the row, as the language writes it.
-}
shownOf : Locale -> ColumnData row -> row -> String
shownOf locale c row =
    case c.kind of
        TextKind k ->
            k.get row

        NumberKind k ->
            case k.get row of
                Just value ->
                    formatNumber locale value

                Nothing ->
                    ""

        MoneyKind k ->
            case k.get row of
                Just amount ->
                    if Money.currencyOf amount == k.currency then
                        Money.toAmountString locale amount

                    else
                        -- an amount of another currency says so: an edit reads the column's
                        Money.toString locale amount

                Nothing ->
                    ""

        DateKind k ->
            Maybe.map (Format.date locale) (k.get row) |> Maybe.withDefault ""

        ChoiceKind k ->
            k.label row


{-| The series a line of source texts makes in a column of this kind, for the fill
handle (`Klar.DataGrid.Series`): the text at each place (0 is the first source cell), as
the column shows it. Numbers, amounts and dates make a series; text and choices repeat
(`Nothing`), and so does a source with a blank or unreadable text in it. The texts are
read with the column's own reading but without its rules: a value of the series that
breaks `range` or `whole` is written all the same and shows its problem, as if typed.
An amount the currency cannot hold is `Nothing` at its place (the cell repeats its source).
-}
seriesOf : { a | locale : Locale, today : Maybe Date } -> ColumnData row -> List String -> Maybe (Int -> Maybe String)
seriesOf reading c texts =
    let
        locale =
            reading.locale

        all read =
            List.foldr (\t acc -> Maybe.map2 (::) (read t) acc) (Just []) texts
    in
    case c.kind of
        NumberKind _ ->
            all (\t -> Result.toMaybe (Number.read locale t))
                |> Maybe.andThen Series.decimal
                |> Maybe.map (\at i -> Just (formatNumber locale (at i)))

        MoneyKind k ->
            all (\t -> Result.toMaybe (Money.parse locale k.currency t) |> Maybe.map Money.toMinor)
                |> Maybe.andThen Series.whole
                |> Maybe.map (\at i -> Money.fromMinor k.currency (at i) |> Maybe.map (Money.toAmountString locale))

        DateKind _ ->
            all
                (\t ->
                    Parse.date { locale = locale, today = reading.today, min = Nothing, max = Nothing, isDisabled = \_ -> False } t
                        |> Result.toMaybe
                        |> Maybe.andThen identity
                        |> Maybe.map Date.toEpochDay
                )
                |> Maybe.andThen Series.whole
                |> Maybe.map (\at i -> Just (Format.date locale (Date.fromEpochDay (at i))))

        TextKind _ ->
            Nothing

        ChoiceKind _ ->
            Nothing


formatNumber : Locale -> Float -> String
formatNumber locale value =
    let
        -- the fewest decimals (at most 10) that write the value exactly; reading
        -- String.fromFloat would miss "1e-7"
        exact p =
            let
                scale =
                    10 ^ toFloat p
            in
            p >= 10 || toFloat (round (value * scale)) / scale == value

        places =
            firstFrom 0 exact
    in
    Format.decimal locale places value


firstFrom : Int -> (Int -> Bool) -> Int
firstFrom n ok =
    if ok n then
        n

    else
        firstFrom (n + 1) ok


{-| What a typed text means for the row: how to write it in, or the problem.
-}
verdict : { a | locale : Locale, today : Maybe Date } -> ColumnData row -> String -> Result String (row -> row)
verdict reading c typed =
    let
        locale =
            reading.locale

        blank =
            String.trim typed == ""

        requiredText =
            Locale.pick locale { nb = "Må fylles ut", en = "Required" }
    in
    if blank && c.required then
        Err requiredText

    else
        case c.kind of
            TextKind k ->
                Ok (k.set typed)

            MoneyKind k ->
                if blank then
                    Ok (k.set Nothing)

                else
                    Money.parse locale k.currency typed
                        |> Result.mapError (Money.problemText locale)
                        |> Result.andThen
                            (\amount ->
                                if c.whole && modBy (10 ^ Money.decimals k.currency) (Money.toMinor amount) /= 0 then
                                    Err (Locale.pick locale { nb = "Må være et helt beløp", en = "Must be a whole amount" })

                                else
                                    case c.range of
                                        Just ( low, high ) ->
                                            if Money.toFloat amount < low || Money.toFloat amount > high then
                                                Err (outsideRange locale low high)

                                            else
                                                Ok (k.set (Just amount))

                                        Nothing ->
                                            Ok (k.set (Just amount))
                            )

            DateKind k ->
                case Parse.date { locale = locale, today = reading.today, min = Nothing, max = Nothing, isDisabled = \_ -> False } typed of
                    Ok value ->
                        Ok (k.set value)

                    Err problem ->
                        Err (Parse.message locale problem)

            ChoiceKind k ->
                if blank then
                    Ok k.clear

                else
                    case k.pick typed of
                        [ write ] ->
                            Ok write

                        [] ->
                            Err (Locale.pick locale { nb = "Velg et av valgene", en = "Choose one of the options" })

                        _ ->
                            -- never pick one of two options with the same name behind the user's back
                            Err (Locale.pick locale { nb = "Flere valg har dette navnet", en = "Several options have this name" })

            NumberKind k ->
                if blank then
                    Ok (k.set Nothing)

                else
                    case Number.read locale typed of
                        Err failure ->
                            Err (Maybe.withDefault (Locale.pick locale { nb = "Må være et tall", en = "Must be a number" }) (Number.failureText locale failure))

                        Ok value ->
                            if c.whole && toFloat (round value) /= value then
                                Err (Locale.pick locale { nb = "Må være et helt tall", en = "Must be a whole number" })

                            else
                                case c.range of
                                    Just ( low, high ) ->
                                        if value < low || value > high then
                                            Err (outsideRange locale low high)

                                        else
                                            Ok (k.set (Just value))

                                    Nothing ->
                                        Ok (k.set (Just value))


outsideRange : Locale -> Float -> Float -> String
outsideRange locale low high =
    Locale.pick locale
        { nb = "Må være mellom " ++ formatNumber locale low ++ " og " ++ formatNumber locale high
        , en = "Must be between " ++ formatNumber locale low ++ " and " ++ formatNumber locale high
        }


{-| A typed cell that differs from its row: the column, the typed text and what it
means. A read-only column has no typed cells that count.
-}
type alias Edited row =
    { column : ColumnData row
    , typed : String
    , verdict : Result String (row -> row)
    }


editedCells : Config id row msg -> StateData -> String -> row -> List (Edited row)
editedCells config s key row =
    List.filterMap
        (\(Column c) ->
            case typedText key c.id s.typed of
                Just value ->
                    if c.editable && value /= shownOf config.locale c row then
                        Just { column = c, typed = value, verdict = verdict config c value }

                    else
                        Nothing

                Nothing ->
                    Nothing
        )
        config.columns



-- CHANGES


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
-}
changes : List (Attribute id row msg) -> State id -> List (Change id row)
changes attributes (State s) =
    let
        config =
            configure attributes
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
            configure attributes
    in
    case config.toId of
        Nothing ->
            []

        Just toId ->
            List.concatMap
                (\( key, row ) ->
                    editedCells config s key row
                        |> List.filterMap
                            (\e ->
                                case e.verdict of
                                    Err problem ->
                                        Just { id = toId row, column = ColumnId e.column.id, typed = e.typed, problem = problem }

                                    Ok _ ->
                                        Nothing
                            )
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
while the request was on its way is lost. The text of rows that are no longer in
the rows is forgotten. Use `revertAll` to throw edits away.
-}
accept : List (Attribute id row msg) -> State id -> State id
accept attributes (State s) =
    let
        config =
            configure attributes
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
        held row c typed =
            typed
                == shownOf config.locale c row
                || (case verdict config c typed of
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
                (\(Column c) acc ->
                    case typedText key c.id acc of
                        Just value ->
                            if not (isEditingCell key c.id) && held row c value then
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
    in
    State { s | typed = List.foldl forget kept (keyed config), past = [], future = [], said = Nothing }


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


{-| Where a row's save stands, read from its `Remote ()` (see `saves`).
-}
type RowSave
    = Saving
    | Saved
    | NotSaved { problem : Remote.Problem, retrying : Bool }


rowSaveOf : Remote () -> Maybe RowSave
rowSaveOf save =
    case save of
        Remote.NotAsked ->
            Nothing

        Remote.Loading ->
            Just Saving

        Remote.Loaded () ->
            Just Saved

        Remote.Failed problem ->
            Just (NotSaved { problem = problem, retrying = Remote.isRefreshing save })

        Remote.Kept _ ->
            case Remote.staleProblem save of
                Just problem ->
                    Just (NotSaved { problem = problem, retrying = Remote.isRefreshing save })

                Nothing ->
                    if Remote.isRefreshing save then
                        Just Saving

                    else
                        Just Saved


{-| The save a row shows, with the row's id: none without `saves` or `rowId`. A row
that was saved and has typed text again (`edited`: a cell whose text differs from the
row) shows no "saved", which would say the opposite of its "changed" marks.
-}
shownSave : Config id row msg -> Bool -> row -> Maybe ( id, RowSave )
shownSave config edited row =
    case ( config.saves, config.toId ) of
        ( Just saveOf, Just toId ) ->
            let
                id =
                    toId row
            in
            case rowSaveOf (saveOf id) of
                Just Saved ->
                    if edited then
                        Nothing

                    else
                        Just ( id, Saved )

                other ->
                    Maybe.map (Tuple.pair id) other

        _ ->
            Nothing



-- IDS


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
        NoOp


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
    Internal.focusFirst [ idAfterRemoval ids state rowIds removed, proxyDomId (stateId state), stateId state ] NoOp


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


{-| The element with the grid role, which scrolls in a `virtual` grid. The id given
to `init` is on the root, which is there in every state of the data.
-}
gridDomId : String -> String
gridDomId id =
    id ++ "-grid"


{-| The DOM id of a cell: the grid id, `-c-`, the row key and the column id, each
made safe for an id.
-}
cellDomId : String -> String -> String -> String
cellDomId gridId row column =
    -- sanitizeId escapes every "_" of a key ("_" becomes "_5f_"), so a key that holds
    -- the separator cannot end early; the tests check keys that hold it
    gridId ++ "_-_c_-_" ++ Internal.sanitizeId row ++ "_-_" ++ Internal.sanitizeId column


{-| The DOM id of the text box of a cell being edited.
-}
inputDomId : String -> String -> String -> String
inputDomId gridId row column =
    cellDomId gridId row column ++ "_-_input"


{-| The DOM id of the clipboard box: there is one, in the focused cell (not while it is
being edited), so its id is the grid's.
-}
proxyDomId : String -> String
proxyDomId gridId =
    gridId ++ "_-_clipboard"



-- VIEW


pageSize : Int
pageSize =
    10


{-| The height of a row of a `virtual` grid in pixels (`--klar-row`), and of its box
(30rem, the header included).
-}
rowPx : Int
rowPx =
    36


boxPx : Int
boxPx =
    480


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
view toMsg attributes (State s) =
    let
        config =
            configure attributes

        -- the rows with their keys, worked out once per view
        rows =
            keyed config

        keys =
            List.map Tuple.first rows

        columnIds =
            List.map columnKey config.columns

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
            if config.virtual then
                Just { rowHeight = rowPx, viewport = boxPx - rowPx, count = rowCount }

            else
                Nothing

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
            { toMsg = toMsg
            , state = s
            , keys = Array.fromList keys
            , columnIds = Array.fromList columnIds
            , editable = Array.fromList (List.map (\(Column c) -> c.editable) config.columns)
            , lastRow = rowCount - 1
            , lastCol = colCount - 1
            , stop = stop
            , geometry = geometry
            , pageRows = Maybe.map Window.rowsPerScreen geometry |> Maybe.withDefault pageSize
            , changedText = Locale.pick config.locale { en = "changed", nb = "endret" }
            , locale = config.locale
            , today = config.today
            , range = selected
            , ownAt = ownAt
            , seriesAt = \c texts -> Array.get c columnArray |> Maybe.andThen (\(Column col) -> seriesOf config col texts)
            , rangeText = rangeTsv config s
            , fill = Nothing
            }

        selected =
            selectedRange s keys columnIds

        rowArray =
            Array.fromList (List.map Tuple.second rows)

        columnArray =
            Array.fromList config.columns

        ownAt r c =
            case ( Array.get r rowArray, Array.get c columnArray ) of
                ( Just row, Just (Column col) ) ->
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
        [ Internal.cls [ "klar-data-grid" ] ]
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
            ++ [ viewStatus config s.said problemCount
               , viewSaveStatus config tally
               ]
        )


fresh : Config id row msg -> Freshness.Freshness -> List (Html msg) -> Html msg
fresh config freshness content =
    Freshness.wrap
        { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = False }
        [ Internal.cls [ "klar-data-grid__fresh" ] ]
        freshness
        content


viewEmpty : Config id row msg -> Html msg
viewEmpty config =
    Html.p [ Internal.cls [ "klar-data-grid__empty" ] ]
        [ Html.text (Locale.pick config.locale { en = "No rows", nb = "Ingen rader" }) ]


{-| A few placeholder rows, one line per row, hidden from screen readers and marked
`aria-busy` (the status of the root says "Loading", which `aria-busy` on the root would hold back).
-}
viewSkeleton : Config id row msg -> Html msg
viewSkeleton config =
    Html.div [ Internal.cls [ "klar-data-grid__skeleton" ], Attr.attribute "aria-hidden" "true", Attr.attribute "aria-busy" "true" ]
        (List.map
            (\i -> Html.div [ Internal.cls [ "klar-data-grid__skeleton-row" ] ] [ Skeleton.line (60 + modBy 4 (i * 7) * 10) ])
            (List.range 1 (max 3 (min 5 (List.length config.columns))))
        )


viewStatus : Config id row msg -> Maybe Said -> Int -> Html msg
viewStatus config said problemCount =
    -- always drawn, so it speaks when the count changes (never per keystroke: the count
    -- changes when a cell becomes valid or invalid)
    Html.div [ Internal.cls [ "klar-data-grid__status" ], Attr.attribute "role" "status" ]
        [ Html.text (saidText config said)
        , if problemCount == 0 then
            Html.text ""

          else
            Html.text
                (Locale.pick config.locale
                    { en =
                        String.fromInt problemCount
                            ++ (if problemCount == 1 then
                                    " cell needs attention"

                                else
                                    " cells need attention"
                               )
                    , nb =
                        String.fromInt problemCount
                            ++ (if problemCount == 1 then
                                    " celle må rettes"

                                else
                                    " celler må rettes"
                               )
                    }
                )
        ]


{-| The polite line that counts the rows' saves (`saves`): "Saving 2 rows. 1 row not
saved." Always drawn (empty without saves), so a change of its text is announced. A
failed row sent again counts as saving. The saved rows are counted only when nothing
is saving: while a batch of rows comes back one by one the line only counts down
("Saving 3 rows"), and "Saved 10 rows" is said once, at the end.
-}
viewSaveStatus : Config id row msg -> { a | saving : Int, failed : Int, saved : Int } -> Html msg
viewSaveStatus config { saving, failed, saved } =
    let
        part n words =
            if n == 0 then
                Nothing

            else
                Just (Locale.pick config.locale (words (String.fromInt n) (n == 1)))

        rows one many isOne =
            if isOne then
                one

            else
                many

        parts =
            List.filterMap identity
                [ part saving (\n isOne -> { en = "Saving " ++ n ++ rows " row" " rows" isOne, nb = "Lagrer " ++ n ++ rows " rad" " rader" isOne })
                , part failed (\n isOne -> { en = n ++ rows " row" " rows" isOne ++ " not saved", nb = n ++ rows " rad" " rader" isOne ++ " ikke lagret" })
                , part
                    (if saving > 0 then
                        0

                     else
                        saved
                    )
                    (\n isOne -> { en = "Saved " ++ n ++ rows " row" " rows" isOne, nb = "Lagret " ++ n ++ rows " rad" " rader" isOne })
                ]
    in
    Html.div [ Internal.cls [ "klar-data-grid__save-status" ], Attr.attribute "role" "status" ]
        [ Html.text
            (if List.isEmpty parts then
                ""

             else
                String.join ". " parts ++ "."
            )
        ]


{-| The rows that were not saved, under the grid: each names its row and the problem
(the description of the row's first cell) and has "Try again" when `onRetrySave` is
given and the problem is retryable. Not a live region (the status line counts).

Try again sends two messages: the button's own click is the application's
`onRetrySave`, and the click bubbles to the line, whose handler (only for a click on
the button, and not while it is busy) sends the grid's `Moved` to the row's first cell.
So the focus goes to the row at once, and is not lost when the line goes away after a
successful save. The grid's `update` cannot send the application's message (it has no
`msg`), and `Msg` holds no functions, so the bubbling click is the way to send both.

-}
viewSaveProblems : Env msg -> Config id row msg -> List { key : String, id : id, row : row, index : Int, problem : Remote.Problem, retrying : Bool } -> Html msg
viewSaveProblems env config failed =
    let
        gridId =
            env.state.id

        item f =
            let
                buttonId =
                    saveDomId gridId f.key ++ "_-_retry"

                rowName =
                    rowNameOf config f.key f.row

                -- the click on the button, or on its label or icon inside it
                -- (every element has an id, "" when it has none, so each level is read)
                idAt path =
                    Decode.oneOf [ Decode.at (path ++ [ "id" ]) Decode.string, Decode.succeed "" ]

                onButton =
                    Decode.map3 (\a b c -> List.member buttonId [ a, b, c ])
                        (idAt [ "target" ])
                        (idAt [ "target", "parentElement" ])
                        (idAt [ "target", "parentElement", "parentElement" ])
                        |> Decode.andThen
                            (\clicked ->
                                case ( clicked, target env f.index 0 ) of
                                    ( True, Just t ) ->
                                        Decode.succeed (env.toMsg (Moved t))

                                    _ ->
                                        Decode.fail "not the button"
                            )

                retry =
                    case ( config.onRetrySave, Remote.isRetryable f.problem ) of
                        ( Just toMsg, True ) ->
                            Just toMsg

                        _ ->
                            Nothing
            in
            ( f.key
            , Html.li
                [ Internal.cls [ "klar-data-grid__save-problem" ]
                , case retry of
                    Just _ ->
                        Internal.attrIf (not f.retrying) (Event.on "click" onButton)

                    Nothing ->
                        Internal.attrIf False (Event.on "click" onButton)
                ]
                [ Icon.view Icon.errorCircle
                , Html.span [ Internal.cls [ "klar-data-grid__save-text" ], Attr.id (saveDomId gridId f.key) ] [ Html.text (saveProblemText config f.key f.row f.problem) ]
                , case retry of
                    Just toMsg ->
                        Button.view
                            [ Button.small
                            , Button.secondary
                            , Button.id buttonId
                            , Button.loading f.retrying
                            , Button.onClick (toMsg f.id)

                            -- the buttons of several rows are told apart by name
                            , Button.ariaLabel (Locale.pick config.locale { en = "Try again: ", nb = "Prøv igjen: " } ++ rowName)
                            , Button.htmlAttrs [ Attr.attribute "aria-describedby" (saveDomId gridId f.key) ]
                            ]
                            (Locale.pick config.locale { en = "Try again", nb = "Prøv igjen" })

                    Nothing ->
                        Html.text ""
                ]
            )
    in
    if List.isEmpty failed then
        Html.text ""

    else
        Keyed.ul
            [ Internal.cls [ "klar-data-grid__save-problems" ]
            , Attr.attribute "aria-label" (Locale.pick config.locale { en = "Rows not saved", nb = "Rader som ikke er lagret" })
            ]
            (List.map item failed)


{-| "Hammer: not saved. Something went wrong on our side. The server hit an internal
error ...": the row, then the problem's title and detail.
-}
saveProblemText : Config id row msg -> String -> row -> Remote.Problem -> String
saveProblemText config key row problem =
    let
        sentence words =
            if List.any (\end -> String.endsWith end words) [ ".", "!", "?" ] then
                words

            else
                words ++ "."
    in
    [ rowNameOf config key row ++ ":"
    , Locale.pick config.locale { en = "not saved.", nb = "ikke lagret." }
    , sentence (Remote.title config.locale problem)
    , Maybe.withDefault "" (Remote.detail config.locale problem)
    ]
        |> List.filter (\words -> words /= "" && words /= ".")
        |> String.join " "


{-| The DOM id of the line that says why a row was not saved (`viewSaveProblems`).
-}
saveDomId : String -> String -> String
saveDomId gridId key =
    gridId ++ "_-_save_-_" ++ Internal.sanitizeId key


{-| A row named for the user: the text of its first column, else its key.
-}
rowNameOf : Config id row msg -> String -> row -> String
rowNameOf config key row =
    case config.columns of
        (Column firstColumn) :: _ ->
            let
                shown =
                    shownOf config.locale firstColumn row
            in
            if shown == "" then
                key

            else
                shown

        [] ->
            key


{-| "Undone: Price of Hammer": the row is named by the text of its first column. A
trailing no-break space on every other announcement makes the same words new to a
screen reader.
-}
saidText : Config id row msg -> Maybe Said -> String
saidText config said =
    case said of
        Nothing ->
            ""

        Just { what, flip } ->
            (case what of
                SaidStep step ->
                    stepText config step

                SaidWrite how counts ->
                    writeText config.locale how counts

                SaidCopy count ->
                    Locale.pick config.locale { en = "Copied ", nb = "Kopierte " } ++ cellCount config.locale count

                SaidTooMany count ->
                    let
                        limit =
                            String.fromInt copyLimit
                    in
                    Locale.pick config.locale
                        { en = "Nothing copied: " ++ String.fromInt count ++ " cells are more than the limit of " ++ limit
                        , nb = "Ingenting kopiert: " ++ String.fromInt count ++ " celler er mer enn grensen på " ++ limit
                        }

                SaidReadOnly column ->
                    headerOf config column ++ Locale.pick config.locale { en = " is read-only", nb = " er skrivebeskyttet" }

                SaidSelected count ->
                    cellCount config.locale count ++ Locale.pick config.locale { en = " selected", nb = " valgt" }
            )
                ++ "."
                ++ (if flip then
                        "\u{00A0}"

                    else
                        " "
                   )


{-| "3 cells", "1 celle": the number and the word.
-}
cellCount : Locale -> Int -> String
cellCount locale count =
    String.fromInt count
        ++ Locale.pick locale
            { en =
                if count == 1 then
                    " cell"

                else
                    " cells"
            , nb =
                if count == 1 then
                    " celle"

                else
                    " celler"
            }


{-| "Pasted 6 cells", or "Pasted 4 of 6 cells" when some were read-only or beyond the
grid; a cut copies every cell and empties the editable ones. When no cell could change
(every cell of the block inside the grid is read-only: the first one always is inside),
it says so.
-}
writeText : Locale -> Write -> { done : Int, total : Int } -> String
writeText locale how { done, total } =
    let
        all =
            done == total

        n =
            String.fromInt done

        readOnlyText =
            if total == 1 then
                Locale.pick locale { en = "Nothing changed: the cell is read-only", nb = "Ingenting ble endret: cellen er skrivebeskyttet" }

            else
                Locale.pick locale { en = "Nothing changed: the cells are read-only", nb = "Ingenting ble endret: cellene er skrivebeskyttet" }
    in
    case ( how, done ) of
        ( Cut, 0 ) ->
            Locale.pick locale { en = "Copied ", nb = "Kopierte " } ++ cellCount locale total ++ ". " ++ readOnlyText

        ( _, 0 ) ->
            readOnlyText

        _ ->
            writeCount locale how { total = total, all = all, n = n }


writeCount : Locale -> Write -> { total : Int, all : Bool, n : String } -> String
writeCount locale how { total, all, n } =
    case how of
        Paste ->
            if all then
                Locale.pick locale { en = "Pasted ", nb = "Limte inn " } ++ cellCount locale total

            else
                Locale.pick locale { en = "Pasted " ++ n ++ " of ", nb = "Limte inn " ++ n ++ " av " } ++ cellCount locale total

        Cut ->
            if all then
                Locale.pick locale { en = "Cut ", nb = "Klippet ut " } ++ cellCount locale total

            else
                Locale.pick locale { en = "Copied ", nb = "Kopierte " }
                    ++ cellCount locale total
                    ++ Locale.pick locale { en = ", emptied " ++ n, nb = ", tømte " ++ n }

        Clear ->
            if all then
                Locale.pick locale { en = "Emptied ", nb = "Tømte " } ++ cellCount locale total

            else
                Locale.pick locale { en = "Emptied " ++ n ++ " of ", nb = "Tømte " ++ n ++ " av " } ++ cellCount locale total

        Fill ->
            if all then
                Locale.pick locale { en = "Filled ", nb = "Fylte ut " } ++ cellCount locale total

            else
                Locale.pick locale { en = "Filled " ++ n ++ " of ", nb = "Fylte ut " ++ n ++ " av " } ++ cellCount locale total


{-| "Undone: Price of Hammer", "Redone: paste of 6 cells".
-}
stepText : Config id row msg -> { undone : Bool, cell : Cell, scope : Scope } -> String
stepText config { undone, cell, scope } =
    let
        header =
            headerOf config cell.column

        rowName =
            case List.filter (\( k, _ ) -> k == cell.row) (keyed config) of
                ( _, row ) :: _ ->
                    rowNameOf config cell.row row

                [] ->
                    cell.row

        what =
            case scope of
                WholeRow ->
                    Locale.pick config.locale { en = "revert of ", nb = "tilbakestilling av " } ++ rowName

                OneCell ->
                    header ++ Locale.pick config.locale { en = " of ", nb = " i " } ++ rowName

                Cells Paste count ->
                    Locale.pick config.locale { en = "paste of ", nb = "innliming av " } ++ cellCount config.locale count

                Cells Cut count ->
                    Locale.pick config.locale { en = "cut of ", nb = "utklipp av " } ++ cellCount config.locale count

                Cells Clear count ->
                    Locale.pick config.locale { en = "emptying of ", nb = "tømming av " } ++ cellCount config.locale count

                Cells Fill count ->
                    Locale.pick config.locale { en = "fill of ", nb = "utfylling av " } ++ cellCount config.locale count
    in
    (if undone then
        Locale.pick config.locale { en = "Undone: ", nb = "Angret: " }

     else
        Locale.pick config.locale { en = "Redone: ", nb = "Gjort om igjen: " }
    )
        ++ what


{-| The header of a column, by its id (the id itself when the column is gone).
-}
headerOf : Config id row msg -> String -> String
headerOf config column =
    config.columns
        |> List.filterMap
            (\(Column c) ->
                if c.id == column then
                    Just c.header

                else
                    Nothing
            )
        |> List.head
        |> Maybe.withDefault column


isErr : Result e a -> Bool
isErr result =
    case result of
        Err _ ->
            True

        Ok _ ->
            False


viewTable : Env msg -> Config id row msg -> Array ( String, row ) -> Chunks.Layout -> Int -> Int -> Html msg
viewTable env config rows layout rowCount colCount =
    let
        noRowId =
            case config.toId of
                Nothing ->
                    True

                Just _ ->
                    False

        s =
            env.state
    in
    Html.div
        [ Internal.cls
            [ "klar-data-grid__table"
            , if config.virtual then
                "klar-data-grid__table--virtual"

              else
                ""
            , if s.drag /= Nothing || s.fill /= Nothing then
                "klar-data-grid__table--dragging"

              else
                ""
            , if s.fill /= Nothing then
                "klar-data-grid__table--filling"

              else
                ""
            ]

        -- a drag ends where the button is let go (outside the grid: at the next cell the
        -- pointer enters, which sees no button held); a fill drag fills there (a touch's
        -- `pointerup` comes from the handle, which holds the pointer, and bubbles here)
        -- (always attached: a fast click lets go before the view that follows the press)
        , Event.on "pointerup"
            (if s.fill /= Nothing then
                fillRelease env

             else
                Decode.succeed (env.toMsg Released)
            )

        -- a mouse dragging a range near the edge of the grid's scroll area (or of the
        -- window) scrolls it, as long as the pointer moves (`edgeScroll`)
        , Internal.attrIf (s.drag /= Nothing) (Event.on "pointermove" (dragMove env))

        -- a touch that became a scroll sends no click: its tap mark goes too
        , Event.on "pointercancel" (Decode.succeed (env.toMsg (Pressed { drag = Nothing, tap = Nothing })))

        -- the focus leaving the grid ends a drag or a fill drag going on (a button let go
        -- outside the grid is never heard; no cell entered later may then select or fill).
        -- A range drag moves the clipboard box to the cell it enters: Chromium blurs the
        -- box it takes out with no `relatedTarget`, so during a range drag a focusout to
        -- nowhere is not the focus leaving (the button is held, so nothing outside the
        -- grid was clicked); without this the drag ended at the first cell it entered
        , Internal.attrIf (s.drag /= Nothing || s.fill /= Nothing)
            (Event.on "focusout"
                (Decode.oneOf
                    [ Decode.field "relatedTarget" (Decode.nullable (Decode.oneOf [ Decode.field "id" Decode.string, Decode.succeed "" ]))
                    , Decode.succeed (Just "")
                    ]
                    |> Decode.andThen
                        (\next ->
                            case next of
                                Nothing ->
                                    if s.fill == Nothing then
                                        Decode.fail "the clipboard box moved with the range drag"

                                    else
                                        Decode.succeed (env.toMsg (Pressed { drag = Nothing, tap = Nothing }))

                                Just id ->
                                    if String.startsWith (s.id ++ "_-_") id then
                                        Decode.fail "the focus stays in the grid"

                                    else
                                        Decode.succeed (env.toMsg (Pressed { drag = Nothing, tap = Nothing }))
                        )
                )
            )
        , Internal.attrIf config.virtual (Event.on "scroll" (Decode.map (env.toMsg << Scrolled) (Decode.at [ "target", "scrollTop" ] Decode.float)))
        , Attr.id (gridDomId s.id)
        , Attr.attribute "role" "grid"
        , Internal.attrIf (config.ariaLabel /= "") (Attr.attribute "aria-label" config.ariaLabel)
        , Attr.attribute "aria-rowcount" (String.fromInt (rowCount + 1))
        , Attr.attribute "aria-colcount" (String.fromInt colCount)
        , Attr.attribute "aria-multiselectable" "true"
        , Internal.attrIf noRowId (Attr.attribute "aria-readonly" "true")
        , Internal.attrIf noRowId (Attr.attribute "data-klar-problem" "no-row-id")
        ]
        [ Html.div [ Internal.cls [ "klar-data-grid__head" ], Attr.attribute "role" "rowgroup" ]
            [ Html.div [ Internal.cls [ "klar-data-grid__row" ], Attr.attribute "role" "row", Attr.attribute "aria-rowindex" "1" ]
                (List.indexedMap
                    (\ci (Column c) ->
                        Html.div
                            [ Internal.cls [ "klar-data-grid__header" ]
                            , Attr.attribute "role" "columnheader"
                            , Attr.attribute "aria-colindex" (String.fromInt (ci + 1))

                            -- a grid with no cell keeps a Tab stop on its first header
                            , Internal.attrIf (env.stop == Nothing && ci == 0) (Attr.tabindex 0)
                            ]
                            (if c.editable then
                                [ Html.text c.header ]

                             else
                                -- a lock, a shape and not a colour alone; screen readers hear
                                -- "read only" from the cells' aria-readonly, so the header
                                -- has no hidden word of its own (it would be said twice). The
                                -- lock stays on the line of the header's last word.
                                let
                                    ( leading, lastWord ) =
                                        case List.head (List.reverse (String.indexes " " c.header)) of
                                            Just at ->
                                                ( String.left (at + 1) c.header, String.dropLeft (at + 1) c.header )

                                            Nothing ->
                                                ( "", c.header )
                                in
                                [ Html.text leading
                                , Html.span [ Internal.cls [ "klar-data-grid__header-end" ] ]
                                    [ Html.text lastWord
                                    , Html.span [ Internal.cls [ "klar-data-grid__read-only-mark" ] ] [ Icon.sized Icon.Small Icon.lock ]
                                    ]
                                ]
                            )
                    )
                    config.columns
                )
            ]
        , Keyed.node "div"
            [ Internal.cls [ "klar-data-grid__body" ], Attr.attribute "role" "rowgroup" ]
            (let
                all =
                    rows

                -- a row, or (outside the window, in the chunk of the Tab stop's row) its
                -- room; keyed by the row either way, so a room the window reaches is
                -- filled in place
                viewSlot ( ri, drawn ) =
                    case Array.get ri all of
                        Just ( key, row ) ->
                            if drawn then
                                ( key
                                , Html.div
                                    [ Internal.cls
                                        [ "klar-data-grid__row"
                                        , if ri == rowCount - 1 then
                                            "klar-data-grid__row--last"

                                          else
                                            ""
                                        ]
                                    , Attr.attribute "role" "row"
                                    , Attr.attribute "aria-rowindex" (String.fromInt (ri + 2))
                                    ]
                                    -- the row's save is read for drawn rows only
                                    (List.indexedMap
                                        (viewCell env
                                            ri
                                            key
                                            row
                                            (shownSave config (not (List.isEmpty (editedCells config env.state key row))) row |> Maybe.map Tuple.second)
                                        )
                                        config.columns
                                    )
                                )

                            else
                                ( key, room rowPx )

                        Nothing ->
                            ( String.fromInt ri, Html.text "" )

                viewChunk chunk =
                    ( "chunk-" ++ String.fromInt chunk.number
                    , Keyed.node "div" presentation (List.map viewSlot chunk.rows)
                    )

                presentation =
                    [ Internal.cls [ "klar-data-grid__chunk" ], Attr.attribute "role" "presentation" ]
             in
             -- fixed keys around the stop's chunk: however far the window moves, the
             -- focused row is not taken out of the page (Klar.DataGrid.Chunks)
             [ spacer "top" (layout.top * rowPx)
             , ( "above", Keyed.node "div" presentation (List.map viewChunk layout.above) )
             , spacer "gap-above" (layout.gapAbove * rowPx)
             ]
                ++ (case layout.stop of
                        Just chunk ->
                            [ viewChunk chunk ]

                        Nothing ->
                            []
                   )
                ++ [ spacer "gap-below" (layout.gapBelow * rowPx)
                   , ( "below", Keyed.node "div" presentation (List.map viewChunk layout.below) )
                   , spacer "end" (layout.end * rowPx)
                   ]
            )
        ]


{-| The room of the rows that are not drawn, above or below the drawn ones.
-}
spacer : String -> Int -> ( String, Html msg )
spacer name height =
    ( "spacer-" ++ name
    , if height > 0 then
        room height

      else
        Html.text ""
    )


room : Int -> Html msg
room height =
    Html.div [ Internal.cls [ "klar-data-grid__spacer" ], Attr.attribute "aria-hidden" "true", Attr.style "height" (String.fromInt height ++ "px") ] []


{-| The rows to draw, in keyed chunks (`Klar.DataGrid.Chunks`): the window, and the row
of the Tab stop (the focused cell, or the one being edited), which is drawn also when it
is scrolled out of the window: its cell keeps the focus and its text box, and Tab comes
back to it.
-}
bodyLayout : Window.Window -> Maybe ( String, String ) -> List String -> Int -> Chunks.Layout
bodyLayout drawn stop keys rowCount =
    Chunks.layout
        { chunk = chunkRows
        , count = rowCount
        , first = drawn.first
        , end = drawn.end
        , stop =
            stop
                |> Maybe.map (\( key, _ ) -> indexOf key keys)
                |> Maybe.andThen
                    (\index ->
                        if index >= 0 then
                            Just index

                        else
                            Nothing
                    )
        }


{-| The rows in a chunk of the body; the window of a `virtual` grid moves this many rows
at a time.
-}
chunkRows : Int
chunkRows =
    16


indexOf : String -> List String -> Int
indexOf key list =
    indexFrom 0 key list


indexFrom : Int -> String -> List String -> Int
indexFrom n key list =
    case list of
        [] ->
            -1

        k :: rest ->
            if k == key then
                n

            else
                indexFrom (n + 1) key rest


{-| The box of selected cells, as indexes of rows and columns (from 0), ends included.
-}
type alias Range =
    { top : Int
    , bottom : Int
    , start : Int
    , end : Int
    }


{-| The selected box, worked out once per view. No box when the range is gone (its
row or column is not there any more) or is one cell.
-}
selectedRange : StateData -> List String -> List String -> Maybe Range
selectedRange s keys columnIds =
    case ( s.anchor, farCorner s ) of
        ( Just a, Just f ) ->
            let
                ar =
                    indexOf a.row keys

                fr =
                    indexOf f.row keys

                ac =
                    indexOf a.column columnIds

                fc =
                    indexOf f.column columnIds
            in
            if min (min ar fr) (min ac fc) < 0 || (ar == fr && ac == fc) then
                Nothing

            else
                Just { top = min ar fr, bottom = max ar fr, start = min ac fc, end = max ac fc }

        _ ->
            Nothing


{-| The cells of the range as a spreadsheet puts them on the clipboard: each cell's text as
it is shown (typed, else the row's own), tab-separated (`Klar.Internal.Tsv`).
-}
rangeTsv : Config id row msg -> StateData -> Range -> String
rangeTsv config s r =
    let
        cols =
            config.columns |> List.drop r.start |> List.take (r.end - r.start + 1)
    in
    keyed config
        |> List.drop r.top
        |> List.take (r.bottom - r.top + 1)
        |> List.map
            (\( key, row ) ->
                List.map (\(Column c) -> typedText key c.id s.typed |> Maybe.withDefault (shownOf config.locale c row)) cols
            )
        |> Tsv.toTsv


{-| The text of one cell for the clipboard: as it is, unless it holds a tab or a line
break, which would make it several cells (then it is quoted as a spreadsheet does).
-}
cellTsv : String -> String
cellTsv shown =
    if String.any (\ch -> ch == '\t' || ch == '\n' || ch == '\u{000D}') shown then
        Tsv.toTsv [ [ shown ] ]

    else
        shown


{-| The cells a key or a clipboard event works on: the range, else the cell itself, as
row and column indexes.
-}
targetCells : Env msg -> Int -> Int -> List ( Int, Int )
targetCells env ri ci =
    case env.range of
        Just r ->
            List.concatMap (\row -> List.map (\col -> ( row, col )) (List.range r.start r.end)) (List.range r.top r.bottom)

        Nothing ->
            [ ( ri, ci ) ]


{-| A text for the cell at a row and a column index: nothing for a read-only cell or one
beyond the grid; no typed text when it is the row's own.
-}
writeAt : Env msg -> Int -> Int -> String -> Maybe { row : String, column : String, text : Maybe String }
writeAt env r c pasted =
    let
        -- every cell edits in a one-line text box: a quoted field with line breaks (a
        -- spreadsheet cell of several lines) becomes one line, its breaks spaces
        value =
            if String.any (\ch -> ch == '\n' || ch == '\u{000D}') pasted then
                pasted |> String.replace "\u{000D}\n" " " |> String.replace "\u{000D}" " " |> String.replace "\n" " "

            else
                pasted
    in
    if Array.get c env.editable == Just True then
        Maybe.map2
            (\key column ->
                { row = key
                , column = column
                , text =
                    if value == env.ownAt r c then
                        Nothing

                    else
                        Just value
                }
            )
            (Array.get r env.keys)
            (Array.get c env.columnIds)

    else
        Nothing


{-| The block of writes for these cells and texts, and the cell the block starts at.
-}
writesOf : Env msg -> ( Int, Int ) -> List ( ( Int, Int ), String ) -> Writes
writesOf env ( top, left ) cells =
    let
        written =
            List.filterMap (\( ( r, c ), value ) -> writeAt env r c value) cells
    in
    { cells = written
    , at = { row = Array.get top env.keys |> Maybe.withDefault "", column = columnAt left env }
    , done = List.length written
    , total = List.length cells
    }


{-| Empty the range (or the cell): Delete and Backspace on a range, and a cut.
-}
clearing : Env msg -> Int -> Int -> Writes
clearing env ri ci =
    let
        cells =
            targetCells env ri ci
    in
    writesOf env (List.head cells |> Maybe.withDefault ( ri, ci )) (List.map (\cell -> ( cell, "" )) cells)


{-| Fill down (`True`, Mod+D) or right (Mod+R), as a spreadsheet does: the first row (or
column) of the range is written into the other rows (columns) of the range; a range of
one row (column), or a cell alone, takes the row above (the column to the left). The text
written is each source cell's as it is shown (the typed text where there is one), checked
as typed, as a paste is. `Nothing` when there is nothing to fill from (the first row or
column of the grid).
-}
filling : Env msg -> Bool -> Int -> Int -> Maybe Writes
filling env down ri ci =
    let
        r =
            Maybe.withDefault { top = ri, bottom = ri, start = ci, end = ci } env.range

        -- ( the source line, the lines written ): rows going down, columns going right
        ( source, written ) =
            if down then
                if r.top == r.bottom then
                    ( r.top - 1, [ r.top ] )

                else
                    ( r.top, List.range (r.top + 1) r.bottom )

            else if r.start == r.end then
                ( r.start - 1, [ r.start ] )

            else
                ( r.start, List.range (r.start + 1) r.end )

        cells =
            if down then
                List.concatMap (\row -> List.map (\c -> ( ( row, c ), shownAt env source c )) (List.range r.start r.end)) written

            else
                List.concatMap (\row -> List.map (\c -> ( ( row, c ), shownAt env row source )) written) (List.range r.top r.bottom)
    in
    case cells of
        ( first_, _ ) :: _ ->
            if source < 0 then
                Nothing

            else
                Just (writesOf env first_ cells)

        [] ->
            Nothing


{-| What a drag of the fill handle to the cell `over` would fill: the cells beyond the
source box (the range, else the focused cell) toward the pointer, along one axis only, the
one it moved further along (rows on a tie), as far as the pointer's row (column). Nothing
while the pointer is inside the source box.
-}
fillPlan : Env msg -> Cell -> Maybe { source : Range, box : Range }
fillPlan env over =
    Maybe.map2 Tuple.pair (fillSource env) (positionOf env over)
        |> Maybe.andThen
            (\( r, ( tr, tc ) ) ->
                let
                    down =
                        if tr > r.bottom then
                            tr - r.bottom

                        else if tr < r.top then
                            r.top - tr

                        else
                            0

                    across =
                        if tc > r.end then
                            tc - r.end

                        else if tc < r.start then
                            r.start - tc

                        else
                            0
                in
                if down == 0 && across == 0 then
                    Nothing

                else if down >= across then
                    Just
                        { source = r
                        , box =
                            if tr > r.bottom then
                                { r | top = r.bottom + 1, bottom = tr }

                            else
                                { r | top = tr, bottom = r.top - 1 }
                        }

                else
                    Just
                        { source = r
                        , box =
                            if tc > r.end then
                                { r | start = r.end + 1, end = tc }

                            else
                                { r | start = tc, end = r.start - 1 }
                        }
            )


{-| The box a fill drag fills from: the range, else the focused cell.
-}
fillSource : Env msg -> Maybe Range
fillSource env =
    case env.range of
        Just r ->
            Just r

        Nothing ->
            env.stop
                |> Maybe.andThen (\( row, column ) -> positionOf env { row = row, column = column })
                |> Maybe.map (\( r, c ) -> { top = r, bottom = r, start = c, end = c })


{-| A fill drag let go: the cells the drag reached are filled from the source box (see
`fillOf`). Worked out only when the pointer is let go, from the cell it is let go on where
the event knows it (`fillReleaseAt`), so a release in the same frame as the last move
fills to where the pointer is, not to the cell of the last view. Mod (Ctrl, or Cmd on a
Mac) held as the pointer is let go repeats the values instead of extending a series.
-}
fillRelease : Env msg -> Decoder msg
fillRelease env =
    Decode.map (\repeat -> env.toMsg (Filled (Maybe.map (fillOf env repeat) env.fill))) modHeld


{-| A fill drag let go over this cell.
-}
fillReleaseAt : Env msg -> Cell -> Decoder msg
fillReleaseAt env over =
    Decode.map (\repeat -> env.toMsg (Filled (Maybe.map (fillOf env repeat) (fillPlan env over)))) modHeld


{-| Mod (Ctrl or Meta) held during a pointer event.
-}
modHeld : Decoder Bool
modHeld =
    Decode.oneOf
        [ Decode.map2 (||) (Decode.field "ctrlKey" Decode.bool) (Decode.field "metaKey" Decode.bool)
        , Decode.succeed False
        ]


{-| What a fill from the source box over the cells of `box` (beyond it on one axis) writes:
each line along the fill (a column filling down or up, a row filling left or right) whose
source cells read as a series of two or more numbers, amounts or dates with one step
(1, 2; 10, 20; two dates a week apart) goes on with that series, read and written by the
column of the line's first source cell (`seriesAt`); every other line repeats its source
cells (a, b, a, b ...; up or left, the cell next to the source takes its last value).
`repeat` repeats every line. Each text is checked as typed: a value of a series that
breaks the column's rules is written and shows its problem. As a keyboard fill:
read-only cells are skipped and counted, one undo step. The range becomes the source and
the filled cells together.
-}
fillOf : Env msg -> Bool -> { source : Range, box : Range } -> Filling
fillOf env repeat { source, box } =
    let
        height =
            source.bottom - source.top + 1

        width =
            source.end - source.start + 1

        down =
            box.top > source.bottom || box.bottom < source.top

        -- the series of each line, by its column (down or up) or row (left or right)
        series =
            if repeat then
                Dict.empty

            else if down then
                List.range source.start source.end
                    |> List.filterMap (\c -> env.seriesAt c (List.map (\r -> shownAt env r c) (List.range source.top source.bottom)) |> Maybe.map (Tuple.pair c))
                    |> Dict.fromList

            else
                List.range source.top source.bottom
                    |> List.filterMap (\r -> env.seriesAt source.start (List.map (\c -> shownAt env r c) (List.range source.start source.end)) |> Maybe.map (Tuple.pair r))
                    |> Dict.fromList

        repeated r c =
            shownAt env (source.top + modBy height (r - source.top)) (source.start + modBy width (c - source.start))

        textAt r c =
            let
                ( line, place ) =
                    if down then
                        ( c, r - source.top )

                    else
                        ( r, c - source.start )
            in
            Dict.get line series
                |> Maybe.andThen (\at -> at place)
                |> Maybe.withDefault (repeated r c)

        cells =
            List.concatMap
                (\r -> List.map (\c -> ( ( r, c ), textAt r c )) (List.range box.start box.end))
                (List.range box.top box.bottom)

        cellAt r c =
            { row = Array.get r env.keys |> Maybe.withDefault "", column = columnAt c env }
    in
    { writes = writesOf env ( box.top, box.start ) cells
    , anchor = cellAt (min source.top box.top) (min source.start box.start)
    , corner = cellAt (max source.bottom box.bottom) (max source.end box.end)
    }


{-| A double click on the fill handle: the source box fills down as far as the block of
filled cells beside it goes, as in a spreadsheet. The column beside the source (the one
before it, else the one after it) is read from the row below the source down to its
first blank cell; the source fills down to that row. `Nothing` when the cell beside the
row below the source is blank on both sides, or the source is on the last row.
-}
fillToBlockEnd : Env msg -> Bool -> Maybe Filling
fillToBlockEnd env repeat =
    fillSource env
        |> Maybe.andThen
            (\source ->
                let
                    filledAt r c =
                        c >= 0 && c <= env.lastCol && String.trim (shownAt env r c) /= ""

                    -- the last row of the block in this column, from the row below the source
                    lastFilled c r =
                        if r <= env.lastRow && filledAt r c then
                            lastFilled c (r + 1)

                        else
                            r - 1

                    beside =
                        List.filter (\c -> filledAt (source.bottom + 1) c) [ source.start - 1, source.end + 1 ]
                in
                case beside of
                    c :: _ ->
                        Just (fillOf env repeat { source = source, box = { source | top = source.bottom + 1, bottom = lastFilled c (source.bottom + 1) } })

                    [] ->
                        Nothing
            )


{-| The pointer of a fill drag entered a cell (a mouse; see `fillMove` for a touch): the
fill reaches it. With no button held (it was let go outside the grid, where the grid
cannot hear it) the drag is cancelled, as Escape does: nothing is filled.
-}
fillOver : Env msg -> Int -> Int -> Decoder msg
fillOver env ri ci =
    Decode.oneOf [ Decode.field "buttons" Decode.int, Decode.succeed 1 ]
        |> Decode.map
            (\buttons ->
                if modBy 2 buttons == 1 then
                    env.toMsg (FillOver { row = Array.get ri env.keys |> Maybe.withDefault "", column = columnAt ci env })

                else
                    env.toMsg (Filled Nothing)
            )


{-| A `pointermove` of a fill drag on the handle itself: the fill reaches the cell under
the pointer (`fillCell`). A move inside the same cell sends nothing.
-}
fillMove : Env msg -> Int -> Int -> Decoder msg
fillMove env ri ci =
    fillCell env ri ci
        |> Decode.andThen
            (\over ->
                -- a move inside the same cell changes nothing: no message, no view
                if env.state.fill == Just over then
                    Decode.fail "the fill reaches this cell already"

                else
                    Decode.succeed (env.toMsg (FillOver over))
            )


{-| The cell under the pointer of an event on the handle. A touch (or a pen) holds the
pointer on the element it pressed (implicit pointer capture), so no other cell hears it:
the cell is worked out from the handle's own geometry, read from the event. `offsetX` and
`offsetY` are the pointer's place from the handle's corner, the handle's and its cell's
`offsetLeft` and `offsetTop` place it in its row, and the row's cells (`children`) give
each column's left edge and width. The rows are taken to be of equal height (true of a
`virtual` grid, whose rows are exactly `rowPx`, and of one-line rows elsewhere): the row
pitch is the distance from the handle's row to the next (or the previous) row, border
included, else the row's own height. A mouse over the handle reaches the handle's own
cell, inside the source: nothing is filled.
-}
fillCell : Env msg -> Int -> Int -> Decoder Cell
fillCell env ri ci =
    let
        measure path =
            Decode.at path Decode.float

        rowPath =
            [ "target", "parentElement", "parentElement" ]

        columnEdge i =
            Decode.map2 (\left w -> { left = left, width = w })
                (measure (rowPath ++ [ "children", String.fromInt i, "offsetLeft" ]))
                (measure (rowPath ++ [ "children", String.fromInt i, "offsetWidth" ]))

        edges =
            List.foldr (Decode.map2 (::)) (Decode.succeed []) (List.map columnEdge (List.range 0 env.lastCol))

        place =
            Decode.map5 (\x y handleLeft handleTop cellLeft -> { x = cellLeft + handleLeft + x, y = handleTop + y })
                (measure [ "offsetX" ])
                (measure [ "offsetY" ])
                (measure [ "target", "offsetLeft" ])
                (measure [ "target", "offsetTop" ])
                (measure [ "target", "parentElement", "offsetLeft" ])

        pitchTo sibling =
            Decode.map2 (\other own -> abs (other - own))
                (measure (rowPath ++ [ sibling, "offsetTop" ]))
                (measure (rowPath ++ [ "offsetTop" ]))
                |> Decode.andThen
                    (\pitch ->
                        if pitch > 0 then
                            Decode.succeed pitch

                        else
                            Decode.fail "no distance between the rows"
                    )

        rowPitch =
            Decode.oneOf [ pitchTo "nextElementSibling", pitchTo "previousElementSibling", measure (rowPath ++ [ "offsetHeight" ]) ]
    in
    Decode.map3
        (\at rowHeight columnEdges ->
            let
                r =
                    clamp 0 env.lastRow (ri + floor (at.y / max 1 rowHeight))

                -- the column under the pointer, else the nearest (offsetLeft is the
                -- screen's left in either direction, so this holds right to left too)
                c =
                    columnEdges
                        |> List.indexedMap
                            (\i e ->
                                ( if at.x < e.left then
                                    e.left - at.x

                                  else if at.x >= e.left + e.width then
                                    at.x - (e.left + e.width) + 1

                                  else
                                    0
                                , i
                                )
                            )
                        |> List.minimum
                        |> Maybe.map Tuple.second
                        |> Maybe.withDefault ci
            in
            { row = Array.get r env.keys |> Maybe.withDefault "", column = columnAt c env }
        )
        place
        rowPitch
        edges


{-| The fill handle: a small square at the corner of the source box (as in a spreadsheet),
the pointer's way to fill down, up, left or right (Mod+D and Mod+R are the keys' way). It
is hidden from assistive technology and is no Tab stop. Its press starts a fill drag and
neither focuses a cell nor starts a range drag (its `mousedown` and `click` stop there);
the clipboard box keeps the focus, so Escape cancels the drag. A double click reaches the
cell and edits it, as anywhere else in the cell. `touch-action: none` (in the stylesheet)
keeps a finger on it from scrolling the page. A finger's `pointerup` comes to the handle
(it holds the pointer), which fills to the cell under the finger at that moment.
-}
fillHandle : Env msg -> Int -> Int -> Cell -> Html msg
fillHandle env ri ci at =
    Html.span
        [ Internal.cls [ "klar-data-grid__fill-handle" ]
        , Attr.attribute "aria-hidden" "true"
        , Event.custom "pointerdown"
            (Decode.oneOf [ Decode.field "button" Decode.int, Decode.succeed 0 ]
                |> Decode.andThen
                    (\button ->
                        if button == 0 then
                            Decode.succeed { message = env.toMsg (FillPressed at), stopPropagation = True, preventDefault = True }

                        else
                            Decode.fail "not the main button: the cell's own press"
                    )
            )
        , Event.custom "mousedown" (Decode.succeed { message = env.toMsg NoOp, stopPropagation = True, preventDefault = True })
        , Event.stopPropagationOn "click" (Decode.succeed ( env.toMsg NoOp, True ))
        , Internal.attrIf (env.state.fill /= Nothing) (Event.on "pointermove" (fillMove env ri ci))
        , Internal.attrIf (env.state.fill /= Nothing)
            (Event.stopPropagationOn "pointerup"
                (Decode.oneOf
                    [ fillCell env ri ci |> Decode.andThen (fillReleaseAt env)
                    , fillRelease env
                    ]
                    |> Decode.map (\message -> ( message, True ))
                )
            )

        -- a double click on the square itself fills down to the end of the block beside
        -- the source; one on the press area around it (a negative offset) is the cell's
        -- own double click, which edits
        , Event.custom "dblclick"
            (Decode.map3 (\x y repeat -> { x = x, y = y, repeat = repeat })
                (Decode.field "offsetX" Decode.float)
                (Decode.field "offsetY" Decode.float)
                modHeld
                |> Decode.andThen
                    (\click ->
                        if click.x < -1 || click.y < -1 then
                            Decode.fail "the press area around the square: the cell edits"

                        else
                            Decode.succeed
                                { message = env.toMsg (FilledDown (fillToBlockEnd env click.repeat))
                                , stopPropagation = True
                                , preventDefault = True
                                }
                    )
            )
        ]
        []


{-| The text a cell shows: what was typed in it, else the row's own text.
-}
shownAt : Env msg -> Int -> Int -> String
shownAt env r c =
    Maybe.map2 (\key column -> typedText key column env.state.typed) (Array.get r env.keys) (Array.get c env.columnIds)
        |> Maybe.andThen identity
        |> Maybe.withDefault (env.ownAt r c)


{-| A pasted text, read as tab-separated rows, written from the top left cell of the range
(else from the cell). One value pasted on a range fills the range. Cells beyond the last
row or column and read-only cells are skipped (not shifted: the columns stay aligned), and
counted in `total`. `Nothing` for an empty text.
-}
pasting : Env msg -> Int -> Int -> String -> Maybe Writes
pasting env ri ci pasted =
    let
        block =
            Tsv.parseTsv pasted

        origin =
            case env.range of
                Just r ->
                    ( r.top, r.start )

                Nothing ->
                    ( ri, ci )

        ( top, left ) =
            origin
    in
    case ( block, env.range ) of
        ( [], _ ) ->
            Nothing

        ( [ [ single ] ], Just _ ) ->
            Just (writesOf env origin (List.map (\cell -> ( cell, single )) (targetCells env ri ci)))

        _ ->
            Just
                (writesOf env
                    origin
                    (List.concat (List.indexedMap (\i fields -> List.indexedMap (\j value -> ( ( top + i, left + j ), value )) fields) block))
                )


type alias Env msg =
    { toMsg : Msg -> msg
    , state : StateData
    , keys : Array String
    , columnIds : Array String
    , editable : Array Bool
    , lastRow : Int
    , lastCol : Int
    , stop : Maybe ( String, String )
    , range : Maybe Range

    -- the row's own text of the cell at a row and a column index (for a paste or a clear,
    -- which leave nothing typed where the text is the row's own)
    , ownAt : Int -> Int -> String

    -- the series a fill drag extends: the source texts of one line read by the column at
    -- this index (`seriesOf`); called only when a fill is let go, never by the view itself
    , seriesAt : Int -> List String -> Maybe (Int -> Maybe String)

    -- a range as tab-separated text, for the clipboard: called only by the decoder of a
    -- copy or cut (never by the view itself), so a large range costs nothing per view
    , rangeText : Range -> String

    -- a fill drag going on: the box it fills from (`source`) and the cells it would fill
    -- (`box`, drawn with a dashed outline)
    , fill : Maybe { source : Range, box : Range }
    , geometry : Maybe Window.Geometry
    , pageRows : Int
    , changedText : String
    , locale : Locale
    , today : Maybe Date
    }


first : List String -> List String -> Maybe ( String, String )
first keys columnIds =
    Maybe.map2 Tuple.pair (List.head keys) (List.head columnIds)


viewCell : Env msg -> Int -> String -> row -> Maybe RowSave -> Int -> Column row -> Html msg
viewCell env ri key row shownRowSave ci (Column c) =
    let
        s =
            env.state

        here =
            env.stop == Just ( key, c.id )

        own =
            shownOf env.locale c row

        typed =
            typedText key c.id s.typed

        shown =
            Maybe.withDefault own typed

        changed =
            c.editable && typed /= Nothing && typed /= Just own

        isEditing =
            c.editable
                && (case s.editing of
                        Just e ->
                            e.row == key && e.column == c.id

                        Nothing ->
                            False
                   )

        domId =
            cellDomId s.id key c.id

        selected =
            case env.range of
                Just r ->
                    ri >= r.top && ri <= r.bottom && ci >= r.start && ci <= r.end

                Nothing ->
                    False

        edge name on =
            if selected && on then
                "klar-data-grid__cell--selected-" ++ name

            else
                ""

        problem =
            case typed of
                Just value ->
                    if changed then
                        case verdict env c value of
                            Err text_ ->
                                Just text_

                            Ok _ ->
                                Nothing

                    else
                        Nothing

                Nothing ->
                    Nothing

        problemId =
            domId ++ "_-_problem"

        changedId =
            domId ++ "_-_changed"

        rangeHintId =
            proxyDomId s.id ++ "_-_range"

        choices =
            case c.kind of
                ChoiceKind k ->
                    Just k.labels

                _ ->
                    Nothing

        problemView =
            case problem of
                Just text_ ->
                    -- hidden from the cell's content: it is read once, as the description
                    Html.span [ Internal.cls [ "klar-data-grid__problem" ], Attr.id problemId, Attr.attribute "aria-hidden" "true" ] [ Html.text text_ ]

                Nothing ->
                    Html.text ""

        -- the row's save, marked on its first cell: an icon, a hidden word and, when it
        -- was not saved, the line under the grid that says why as its description
        rowSave =
            if ci == 0 then
                shownRowSave

            else
                Nothing

        saveMarkId =
            domId ++ "_-_save"

        saveWhy =
            case rowSave of
                Just (NotSaved _) ->
                    [ saveDomId s.id key ]

                _ ->
                    []

        saveMark =
            case rowSave of
                Just save ->
                    let
                        ( modifier, icon, word ) =
                            case save of
                                Saving ->
                                    ( "saving", Icon.clock, { en = "saving", nb = "lagrer" } )

                                Saved ->
                                    ( "saved", Icon.checkCircle, { en = "saved", nb = "lagret" } )

                                NotSaved _ ->
                                    ( "not-saved", Icon.errorCircle, { en = "not saved", nb = "ikke lagret" } )
                    in
                    { icon = [ Html.span [ Internal.cls [ "klar-data-grid__save-mark", "klar-data-grid__save-mark--" ++ modifier ] ] [ Icon.view icon ] ]
                    , word = Html.span [ Internal.cls [ "klar-sr-only" ], Attr.id saveMarkId, Internal.attrIf here (Attr.attribute "aria-hidden" "true") ] [ Html.text (" (" ++ Locale.pick env.locale word ++ ")") ]
                    , ids = saveMarkId :: saveWhy
                    }

                Nothing ->
                    { icon = [], word = Html.text "", ids = [] }

        -- the cells a fill drag would fill: a dashed line on the outer edges of their box
        fillTarget =
            case env.fill of
                Just { box } ->
                    if ri >= box.top && ri <= box.bottom && ci >= box.start && ci <= box.end then
                        Html.span
                            [ Internal.cls
                                [ "klar-data-grid__fill-target"
                                , edgeIf "top" (ri == box.top)
                                , edgeIf "bottom" (ri == box.bottom)
                                , edgeIf "start" (ci == box.start)
                                , edgeIf "end" (ci == box.end)
                                ]
                            , Attr.attribute "aria-hidden" "true"
                            ]
                            []

                    else
                        Html.text ""

                Nothing ->
                    Html.text ""

        edgeIf name on =
            if on then
                "klar-data-grid__fill-target--" ++ name

            else
                ""

        -- the fill handle, on the last cell of the source box (the range's, else the
        -- focused cell's), while no cell is being edited and the box has an editable cell
        hasHandle =
            s.editing
                == Nothing
                && (case env.range of
                        Just r ->
                            ri == r.bottom && ci == r.end && List.any (\i -> Array.get i env.editable == Just True) (List.range r.start r.end)

                        Nothing ->
                            here && c.editable
                   )

        describedBy =
            List.filterMap identity [ Maybe.map (\_ -> problemId) problem ] ++ saveWhy

        invalidAttributes =
            Internal.attrIf (problem /= Nothing) (Attr.attribute "aria-invalid" "true")
                :: (if List.isEmpty describedBy then
                        []

                    else
                        [ Attr.attribute "aria-describedby" (String.join " " describedBy) ]
                   )
    in
    Html.div
        ([ Internal.cls
            [ "klar-data-grid__cell"
            , if changed then
                "klar-data-grid__cell--changed"

              else
                ""
            , if isEditing then
                "klar-data-grid__cell--editing"

              else
                ""
            , if problem /= Nothing then
                "klar-data-grid__cell--invalid"

              else
                ""
            , if isNumeric c then
                "klar-data-grid__cell--numeric"

              else
                ""
            , if c.editable then
                ""

              else
                "klar-data-grid__cell--read-only"
            , if selected then
                "klar-data-grid__cell--selected"

              else
                ""
            , edge "top" (Maybe.map .top env.range == Just ri)
            , edge "bottom" (Maybe.map .bottom env.range == Just ri)
            , edge "start" (Maybe.map .start env.range == Just ci)
            , edge "end" (Maybe.map .end env.range == Just ci)
            ]
         , Attr.id domId
         , Attr.attribute "role" "gridcell"
         , Attr.attribute "aria-colindex" (String.fromInt (ci + 1))
         , Attr.attribute "aria-selected"
            (if selected then
                "true"

             else
                "false"
            )
         , Internal.attrIf (not c.editable) (Attr.attribute "aria-readonly" "true")

         -- the Tab stop is the clipboard box inside the focused cell (viewProxy)
         , Attr.tabindex -1
         , Event.on "focus" (Decode.succeed (env.toMsg (Focused key c.id)))
         , Internal.attrIf (c.editable && not isEditing) (Event.on "dblclick" (Decode.succeed (env.toMsg (Started WithText { row = key, column = c.id, text = shown, own = own }))))
         , Internal.attrIf (not isEditing)
            (Event.preventDefaultOn "mousedown"
                (shiftClick env
                    ri
                    ci
                    key
                    (if c.editable then
                        Just (env.toMsg (Started WithText { row = key, column = c.id, text = shown, own = own }))

                     else
                        Nothing
                    )
                )
            )
         , Internal.attrIf (not isEditing) (Event.on "pointerdown" (pressing env ri ci key here))
         , if isEditing then
            Internal.noAttr

           else if s.fill /= Nothing then
            Event.on "pointerenter" (fillOver env ri ci)

           else
            Internal.attrIf (s.drag /= Nothing) (Event.on "pointerenter" (dragOver env ri ci))

         -- a mouse let go on a cell fills to that cell (not to the cell of the last view,
         -- which a release in the same frame as the last move has not drawn yet)
         , Internal.attrIf (s.fill /= Nothing && not isEditing)
            (Event.stopPropagationOn "pointerup" (Decode.map (\message -> ( message, True )) (fillReleaseAt env { row = key, column = c.id })))

         -- a second tap on the focused cell (`tap`, from its touch `pointerdown`) edits it
         , Internal.attrIf (s.tap == Just { row = key, column = c.id } && not isEditing)
            (Event.on "click"
                (Decode.succeed
                    (env.toMsg
                        (if c.editable then
                            Started WithText { row = key, column = c.id, text = shown, own = own }

                         else
                            Refused c.id
                        )
                    )
                )
            )
         , Internal.attrIf (not isEditing) (Event.custom "keydown" (cellKeys env ri ci key c.editable { shown = shown, own = own }))
         ]
            -- the problem is on one element: the text box while editing, the clipboard box
            -- in the focused cell, else the cell
            ++ (if isEditing || here then
                    []

                else
                    invalidAttributes
               )
        )
        (if isEditing then
            [ Html.input
                ([ Internal.cls [ "klar-data-grid__input" ]
                 , Attr.id (inputDomId s.id key c.id)
                 , Attr.type_ "text"
                 , Attr.value shown
                 , Attr.attribute "aria-label" c.header
                 , Event.on "input" (Decode.map (env.toMsg << Typed) (Decode.at [ "target", "value" ] Decode.string))
                 , Event.on "blur" (blurDecoder (env.toMsg (Committed Nothing)) (inputDomId s.id key c.id))
                 , Event.preventDefaultOn "keydown" (editKeys env ri ci)
                 ]
                    ++ invalidAttributes
                    ++ (case choices of
                            Just _ ->
                                [ Attr.list (inputDomId s.id key c.id ++ "_-_options") ]

                            Nothing ->
                                []
                       )
                )
                []
            , case choices of
                Just labels ->
                    Html.datalist [ Attr.id (inputDomId s.id key c.id ++ "_-_options") ]
                        (List.map (\label -> Html.option [ Attr.value label ] []) labels)

                Nothing ->
                    Html.text ""
            , problemView
            ]

         else
            -- the save mark comes first only when there is one: the cell's first child is
            -- its text otherwise
            saveMark.icon
                ++ [ -- in the focused cell the clipboard box speaks for the cell (its value
                     -- is the text, its description the changed mark, the problem and the
                     -- row's save), so they are read once
                     if here then
                        Html.span [ Attr.attribute "aria-hidden" "true" ] [ Html.text shown ]

                     else
                        Html.text shown
                   , if changed then
                        Html.span [ Internal.cls [ "klar-sr-only" ], Attr.id changedId, Internal.attrIf here (Attr.attribute "aria-hidden" "true") ] [ Html.text (" (" ++ env.changedText ++ ")") ]

                     else
                        Html.text ""
                   , saveMark.word
                   , problemView
                   , if here then
                        viewProxy env
                            ri
                            ci
                            key
                            (Column c)
                            { shown = shown
                            , own = own
                            , described =
                                List.filterMap identity
                                    [ if changed then
                                        Just changedId

                                      else
                                        Nothing
                                    , Maybe.map (\_ -> problemId) problem
                                    ]
                                    ++ saveMark.ids
                                    ++ (if env.range /= Nothing then
                                            [ rangeHintId ]

                                        else
                                            []
                                       )
                            , invalid = problem /= Nothing
                            }

                     else
                        Html.text ""

                   -- with a range Tab stays inside it: the box's description says how out
                   , if here && env.range /= Nothing then
                        Html.span [ Internal.cls [ "klar-sr-only" ], Attr.id rangeHintId, Attr.attribute "aria-hidden" "true" ]
                            [ Html.text (Locale.pick env.locale { en = "Escape ends the range.", nb = "Escape avslutter utvalget." }) ]

                     else
                        Html.text ""
                   , fillTarget
                   , if hasHandle then
                        fillHandle env ri ci { row = key, column = c.id }

                     else
                        Html.text ""
                   ]
        )


{-| The clipboard box: a hidden text box in the focused cell (while it is not edited)
that holds the focus, because Elm can neither read nor write the clipboard (no ports).

  - **Paste**: the browser pastes into the focused box (Mod+V, Shift+Insert, the menu) and
    its `input` event (`insertFromPaste`) gives the whole text, which `pasting` reads as
    tab-separated cells.
  - **Text that no key sent** (a dead key such as ´ then e, an input method, Option+key on a
    Mac, a keyboard that sends `Unidentified`): on an editable cell it starts editing with
    that text, from `insertText` or, for a composition, from `compositionend` (the
    composition's own `input` events are left alone, or putting the box back would break
    it). On a read-only cell, and for any other change (a cut), the box is put back.
  - **Copy and cut**: the box holds the text of the focused cell, all of it selected, so the
    browser's own copy takes it. For a range the text of the range is worked out only when
    a copy or cut comes: Mod+C, Mod+X, Mod+Insert and Shift+Delete on the cell, and
    `beforecopy` and `beforecut` (the Edit menu, in Chromium and Safari), send `Copying` with
    it and stop the event's propagation, which makes Elm draw the view at once
    (virtual-dom draws synchronously when a handler stops propagation), so the box holds
    the range, selected, before the browser copies. The next message drops it (`clip`).
    A range over `copyLimit` cells is refused at `copy` and `cut` (the default is
    prevented: the clipboard keeps what it had) and the status line says why.
  - **Keys** bubble to the cell's `keydown` (`cellKeys`), which prevents every key it
    handles, so typing never reaches the box.

The selection is set with the properties `selectionEnd` and `selectionStart`, after
`value` (virtual-dom applies them in this order). Setting the value moves the caret to the
end, so `selectionStart` must be set again whenever the value is set: Elm sets a
property only when it differs from the last view, and `value` is always compared with the
box itself. `selectionStart` is therefore given a text that changes with the value (the
short text of the cell, or only "clip" and `rounds` for the range, which is never compared)
and with `rounds` (a paste or cut changed the box behind Elm's back): the browser reads a
text that is not a number as 0 (WebIDL `unsigned long`).

What a screen reader says: the box is named by the column header and, with a range, the
number of cells in it ("Price, 6 cells selected"); its value is the focused cell's text
(short, never the range); the changed mark, the problem of the cell and, with a range,
"Escape ends the range." (Tab stays inside a range) describe it, and
`viewCell` hides them and the text from the cell around it, so each is read once. The
cells of the range keep `aria-selected`.

On a touch screen the box asks for no keyboard (`inputmode="none"`: a tap only selects a
cell; a second tap starts editing, whose text box has the keyboard, see `pressing`), and its font is at least 16px so that iOS does not zoom.

-}
viewProxy : Env msg -> Int -> Int -> String -> Column row -> { shown : String, own : String, described : List String, invalid : Bool } -> Html msg
viewProxy env ri ci key (Column c) { shown, own, described, invalid } =
    let
        count =
            Maybe.map rangeSize env.range |> Maybe.withDefault 1

        ( value, signature ) =
            case env.state.clip of
                Just text_ ->
                    ( text_, "clip" )

                Nothing ->
                    let
                        short =
                            boxText (cellTsv shown)
                    in
                    ( short, short )

        label =
            case env.range of
                Just _ ->
                    c.header
                        ++ ", "
                        ++ cellCount env.locale count
                        ++ Locale.pick env.locale { en = " selected", nb = " valgt" }

                Nothing ->
                    c.header

        startWith text_ =
            if c.editable then
                env.toMsg (Started WithKey { row = key, column = c.id, text = text_, own = own })

            else
                env.toMsg Restored
    in
    Html.textarea
        [ Internal.cls [ "klar-data-grid__clipboard" ]
        , Attr.id (proxyDomId env.state.id)
        , Attr.tabindex 0
        , Attr.attribute "aria-label" label
        , Internal.attrIf (not c.editable) (Attr.attribute "aria-readonly" "true")
        , Internal.attrIf invalid (Attr.attribute "aria-invalid" "true")
        , Internal.attrIf (described /= []) (Attr.attribute "aria-describedby" (String.join " " described))
        , Attr.attribute "autocomplete" "off"
        , Attr.attribute "autocapitalize" "off"
        , Attr.attribute "inputmode" "none"
        , Attr.spellcheck False
        , Attr.rows 1
        , Attr.value value
        , Attr.property "selectionEnd" (Encode.int (String.length value))
        , Attr.property "selectionStart" (Encode.string ("start " ++ String.fromInt env.state.rounds ++ " " ++ signature))
        , Event.on "focus" (Decode.succeed (env.toMsg (Focused key c.id)))
        , Event.on "input" (proxyInput env ri ci startWith)
        , Event.on "compositionend"
            (Decode.oneOf [ Decode.field "data" Decode.string, Decode.succeed "" ]
                |> Decode.map
                    (\data ->
                        if data == "" then
                            env.toMsg Restored

                        else
                            startWith data
                    )
            )
        , Event.custom "beforecopy" (clipping env)
        , Event.custom "beforecut" (clipping env)
        , Event.preventDefaultOn "copy"
            (Decode.succeed
                (if count > copyLimit then
                    ( env.toMsg (TooMany count), True )

                 else
                    ( env.toMsg (Copied count), False )
                )
            )
        , Event.preventDefaultOn "cut"
            (Decode.lazy
                (\_ ->
                    Decode.succeed
                        (if count > copyLimit then
                            ( env.toMsg (TooMany count), True )

                         else
                            ( env.toMsg (Wrote Cut (clearing env ri ci)), False )
                        )
                )
            )
        ]
        []


{-| The most cells a copy or cut takes (a range over it is refused, and the status line
says so): the text of 100 000 cells is a few megabytes, built in one go when the copy
comes.
-}
copyLimit : Int
copyLimit =
    100000


rangeSize : Range -> Int
rangeSize r =
    (r.bottom - r.top + 1) * (r.end - r.start + 1)


{-| A text as the box holds it: a text box keeps its line breaks as \\n, and any other
value would differ from the box's own on every view and be set again (losing the
selection).
-}
boxText : String -> String
boxText raw =
    if String.any (\ch -> ch == '\u{000D}') raw then
        raw |> String.replace "\u{000D}\n" "\n" |> String.replace "\u{000D}" "\n"

    else
        raw


{-| Put the text of the range in the box just before a copy or a cut (see `viewProxy`):
propagation is stopped, so Elm draws the box at once, before the browser copies. It sends
nothing without a range (the box already holds the cell), for a range over `copyLimit`
(the `copy` event refuses it) or when the box already holds the range.
-}
clipping : Env msg -> Decoder { message : msg, stopPropagation : Bool, preventDefault : Bool }
clipping env =
    case ( env.range, env.state.clip ) of
        ( Just r, Nothing ) ->
            if rangeSize r > copyLimit then
                Decode.fail "too many cells to copy"

            else
                Decode.lazy (\_ -> Decode.succeed { message = env.toMsg (Copying (boxText (env.rangeText r))), stopPropagation = True, preventDefault = False })

        _ ->
            Decode.fail "the box holds what a copy takes"


{-| The `input` event of the clipboard box: a paste is written into the cells; a text
typed without a key the grid saw (`insertText`) starts editing; the `input` events of a
composition are left alone (`compositionend` decides); anything else that changed the
box is put back. A browser that gives no `inputType` pastes.
-}
proxyInput : Env msg -> Int -> Int -> (String -> msg) -> Decoder msg
proxyInput env ri ci startWith =
    Decode.map3 (\kind data composing -> { kind = kind, data = data, composing = composing })
        (Decode.oneOf [ Decode.field "inputType" Decode.string, Decode.succeed "insertFromPaste" ])
        (Decode.oneOf [ Decode.field "data" (Decode.nullable Decode.string) |> Decode.map (Maybe.withDefault ""), Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "isComposing" Decode.bool, Decode.succeed False ])
        |> Decode.andThen
            (\event ->
                if event.composing || String.contains "Composition" event.kind then
                    Decode.fail "a composition: compositionend starts the edit"

                else if event.kind == "insertFromPaste" then
                    Decode.at [ "target", "value" ] Decode.string
                        |> Decode.map
                            (\pasted ->
                                case pasting env ri ci pasted of
                                    Just writes ->
                                        env.toMsg (Wrote Paste writes)

                                    Nothing ->
                                        env.toMsg Restored
                            )

                else if event.kind == "insertText" && event.data /= "" then
                    Decode.succeed (startWith event.data)

                else
                    Decode.succeed (env.toMsg Restored)
            )


{-| Shift+click extends the range to the cell. The browser's own default (focus, and
selecting the text between the two clicks) is prevented: the message moves the focus.

The second press of a double click (`detail` 2 or more) on an editable cell starts
editing it (`edit`), as its `dblclick` does. The `dblclick` alone is not enough: the
first click can move the cell's row to another chunk of the body (`bodyLayout`), which
draws the cell anew, and when that draw comes between the second press and its release
the browser sends no `click` and no `dblclick` (the press's cell is gone).

-}
shiftClick : Env msg -> Int -> Int -> String -> Maybe msg -> Decoder ( msg, Bool )
shiftClick env ri ci key edit =
    Decode.map3 (\shift button detail -> { shift = shift, button = button, detail = detail })
        (Decode.field "shiftKey" Decode.bool)
        (Decode.oneOf [ Decode.field "button" Decode.int, Decode.succeed 0 ])
        (Decode.oneOf [ Decode.field "detail" Decode.int, Decode.succeed 1 ])
        |> Decode.andThen
            (\{ shift, button, detail } ->
                case ( shift && button == 0, target env ri ci, edit ) of
                    ( False, _, Just started ) ->
                        if button == 0 && detail >= 2 then
                            Decode.succeed ( started, True )

                        else
                            plainPress env shift button

                    ( True, Just t, _ ) ->
                        let
                            here =
                                stopCell env key (columnAt ci env)
                        in
                        Decode.succeed
                            ( env.toMsg (Extended (rangeStart env here) { t | top = Nothing }), True )

                    _ ->
                        plainPress env shift button
            )


plainPress : Env msg -> Bool -> Int -> Decoder ( msg, Bool )
plainPress env shift button =
    if button == 0 && not shift && env.range /= Nothing then
        -- a plain click on the focused cell sends no focus event: end the range here
        Decode.succeed ( env.toMsg Collapsed, False )

    else
        Decode.fail "not a primary click with Shift: the focus event selects the cell"


{-| A pointer pressed on a cell. A mouse with its main button starts a drag that
extends a range (from the cell, or with Shift from where the range starts, as
Shift+click); the focus and Shift+click are still the `focus` and `mousedown` events'.
A touch or a pen (which pans the page as a finger does) on the cell that already has the
focus (the clipboard box in it is the page's active element) marks it for its `click`,
which starts editing: a first tap only focuses, and a touch that becomes a scroll sends
`pointercancel`, which drops the mark. A touch or a pen starts no drag.
-}
pressing : Env msg -> Int -> Int -> String -> Bool -> Decoder msg
pressing env ri ci key here =
    Decode.map4
        (\pointer button shift active ->
            let
                cell =
                    { row = key, column = columnAt ci env }
            in
            if button /= 0 then
                env.toMsg (Pressed { drag = Nothing, tap = Nothing })

            else if pointer /= "mouse" then
                env.toMsg
                    (Pressed
                        { drag = Nothing
                        , tap =
                            if here && active == proxyDomId env.state.id then
                                Just cell

                            else
                                Nothing
                        }
                    )

            else
                env.toMsg
                    (Pressed
                        { drag =
                            if shift then
                                Just (rangeStart env (stopCell env key (columnAt ci env)))

                            else
                                Just cell
                        , tap = Nothing
                        }
                    )
        )
        (Decode.oneOf [ Decode.field "pointerType" Decode.string, Decode.succeed "mouse" ])
        (Decode.oneOf [ Decode.field "button" Decode.int, Decode.succeed 0 ])
        (Decode.oneOf [ Decode.field "shiftKey" Decode.bool, Decode.succeed False ])
        (Decode.oneOf [ Decode.at [ "target", "ownerDocument", "activeElement", "id" ] Decode.string, Decode.succeed "" ])


{-| The pointer of a drag entered a cell: the range goes from where the drag started to
this cell (the focus follows, as with Shift+click, without scrolling a `virtual` grid).
A pointer with no button held (it was let go outside the grid), or a grid that does not
hold the focus (the button was pressed outside it, selecting text on the page), ends
the drag instead.
-}
dragOver : Env msg -> Int -> Int -> Decoder msg
dragOver env ri ci =
    Decode.map2 Tuple.pair
        (Decode.oneOf [ Decode.field "buttons" Decode.int, Decode.succeed 1 ])
        (Decode.oneOf [ Decode.at [ "target", "ownerDocument", "activeElement", "id" ] Decode.string, Decode.succeed "" ])
        |> Decode.map
            (\( buttons, active ) ->
                case ( env.state.drag, target env ri ci ) of
                    ( Just from, Just t ) ->
                        -- the clipboard box, or a cell just pressed (the box takes the
                        -- focus a frame later)
                        if modBy 2 buttons == 1 && (active == proxyDomId env.state.id || String.startsWith (env.state.id ++ "_-_c_-_") active) then
                            env.toMsg (Extended from { t | top = Nothing })

                        else
                            env.toMsg Released

                    _ ->
                        env.toMsg Released
            )


{-| A mouse moving with its main button held during a range drag: where it is, for
`edgeScroll`. Only a mouse drags a range (a touch or a pen pans the page).
-}
dragMove : Env msg -> Decoder msg
dragMove env =
    Decode.map4
        (\pointer pageX pageY clientY ->
            if pointer == "mouse" then
                Decode.succeed (env.toMsg (DragNearEdge { pageX = pageX, pageY = pageY, clientY = clientY }))

            else
                Decode.fail "only a mouse drags a range"
        )
        (Decode.oneOf [ Decode.field "pointerType" Decode.string, Decode.succeed "mouse" ])
        (Decode.field "pageX" Decode.float)
        (Decode.field "pageY" Decode.float)
        (Decode.field "clientY" Decode.float)
        |> Decode.andThen identity


{-| The width of the strip along each side of the grid's scroll area (and the top and
bottom of the window) where a range drag scrolls, in pixels; the step of one pointer move
grows from 1 pixel at the strip's inner border to `edgeStepMax` at the edge, as a header
drag in [Klar.Table](Klar-Table) scrolls.
-}
edgeZone : Float
edgeZone =
    40


edgeStepMax : Float
edgeStepMax =
    28


{-| How far to scroll for a pointer at `at` in a stretch from `start` of length `size`:
negative near its start, positive near its end, 0 in the middle (and further out, past
the edge, the largest step).
-}
edgeStep : Float -> Float -> Float -> Float
edgeStep start size at =
    let
        zone =
            min edgeZone (size / 3)

        strength distance =
            1 + (edgeStepMax - 1) * clamp 0 1 ((zone - distance) / zone)
    in
    if zone <= 0 then
        0

    else if at - start < zone then
        -(strength (at - start))

    else if start + size - at < zone then
        strength (start + size - at)

    else
        0


{-| Scroll the grid's own scroll area (both ways) and the window (up and down) when the
pointer of a range drag is near their edges. There is no timer: it scrolls a step per
pointer move, so holding the mouse still stops it, and a `virtual` grid draws the rows
that come into view from its own `scroll` event. The next cell the pointer enters
extends the range as any drag does. An area that cannot move further is left alone.
-}
edgeScroll : String -> Pointer -> Cmd Msg
edgeScroll gridId pointer =
    let
        areaId =
            gridDomId gridId

        area =
            Task.map2 Tuple.pair (Dom.getElement areaId) (Dom.getViewportOf areaId)
                |> Task.andThen
                    (\( el, vp ) ->
                        let
                            x =
                                clamp 0 (max 0 (vp.scene.width - vp.viewport.width)) (vp.viewport.x + edgeStep el.element.x el.element.width pointer.pageX)

                            y =
                                clamp 0 (max 0 (vp.scene.height - vp.viewport.height)) (vp.viewport.y + edgeStep el.element.y el.element.height pointer.pageY)
                        in
                        if x == vp.viewport.x && y == vp.viewport.y then
                            Task.succeed ()

                        else
                            Dom.setViewportOf areaId x y
                    )
                |> Task.attempt (\_ -> NoOp)

        page =
            Dom.getViewport
                |> Task.andThen
                    (\vp ->
                        let
                            y =
                                clamp 0 (max 0 (vp.scene.height - vp.viewport.height)) (vp.viewport.y + edgeStep 0 vp.viewport.height pointer.clientY)
                        in
                        if y == vp.viewport.y then
                            Task.succeed ()

                        else
                            Dom.setViewport vp.viewport.x y
                    )
                |> Task.perform (\_ -> NoOp)
    in
    Cmd.batch [ area, page ]


{-| A cell's row and column index in the grid as drawn, if it is there (read when a key
comes, never on a view).
-}
positionOf : Env msg -> Cell -> Maybe ( Int, Int )
positionOf env cell =
    let
        r =
            indexOf cell.row (Array.toList env.keys)

        c =
            indexOf cell.column (Array.toList env.columnIds)
    in
    if r < 0 || c < 0 then
        Nothing

    else
        Just ( r, c )


{-| The cell a range starts from: the anchor the view drew the range from, else the cell
that has the focus (a stale anchor, whose row or column is gone, is dropped).
-}
rangeStart : Env msg -> Cell -> Cell
rangeStart env here =
    case ( env.range, env.state.anchor ) of
        ( Just _, Just a ) ->
            a

        _ ->
            here


{-| The cell with the focus, else the given one.
-}
stopCell : Env msg -> String -> String -> Cell
stopCell env key column =
    case env.stop of
        Just ( row, c ) ->
            { row = row, column = c }

        Nothing ->
            { row = key, column = column }


{-| A blur of the text box commits the edit, unless the window lost the focus.
-}
blurDecoder : msg -> String -> Decoder msg
blurDecoder commit boxId =
    -- When the window loses focus (the user switches to another application) the
    -- text box gets a blur but stays the document's active element: editing goes on.
    Decode.oneOf [ Decode.at [ "target", "ownerDocument", "activeElement", "id" ] Decode.string, Decode.succeed "" ]
        |> Decode.andThen
            (\active ->
                if active == boxId then
                    Decode.fail "the window lost focus, not the text box"

                else
                    Decode.succeed commit
            )


{-| The name of a key press as the bindings below spell it: `Mod+` for Ctrl or Meta,
then `Shift+`, then the key. A key with Alt is not bound.
-}
keyName : Internal.KeyEvent -> Maybe String
keyName event =
    if event.alt then
        Nothing

    else
        Just
            ((if event.ctrl || event.meta then
                "Mod+"

              else
                ""
             )
                ++ (if event.shift then
                        "Shift+"

                    else
                        ""
                   )
                ++ event.key
            )


{-| The cell at row `r` and column `c` (from 0), if there is one.
-}
target : Env msg -> Int -> Int -> Maybe Target
target env r c =
    Maybe.map2
        (\key column ->
            { row = key
            , column = column

            -- the focus goes to the clipboard box, which the view draws in the target cell
            , domId = proxyDomId env.state.id
            , top = Maybe.map (\g -> { index = r, offset = Window.scrollToRow g env.state.scroll r }) env.geometry
            }
        )
        (Array.get r env.keys)
        (Array.get c env.columnIds)


{-| The keys of a cell that is not being edited: moves (each with the cell it goes
to; a key that would go nowhere is left to the browser) and the keys that start
editing.
-}
cellKeys : Env msg -> Int -> Int -> String -> Bool -> { shown : String, own : String } -> Decoder { message : msg, stopPropagation : Bool, preventDefault : Bool }
cellKeys env ri ci key editable texts =
    -- The targets are worked out when a key is pressed, not on every view: a view
    -- of 10 000 rows draws each cell with this decoder.
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                let
                    otherKeys =
                        cellKey env ri ci key editable texts event
                            |> Decode.map (\( msg, prevent ) -> { message = msg, stopPropagation = False, preventDefault = prevent })
                in
                -- a copy or cut key on a range puts the range in the clipboard box first
                -- (`clipping`); the browser then copies (its default is not prevented)
                if List.member (keyName event) (List.map Just [ "Mod+c", "Mod+C", "Mod+x", "Mod+X", "Mod+Insert", "Shift+Delete" ]) then
                    Decode.oneOf [ clipping env, otherKeys ]

                else
                    otherKeys
            )


cellKey : Env msg -> Int -> Int -> String -> Bool -> { shown : String, own : String } -> Internal.KeyEvent -> Decoder ( msg, Bool )
cellKey env ri ci key editable texts event =
    let
        lastRow =
            env.lastRow

        lastCol =
            env.lastCol

        go name r c =
            if r == ri && c == ci then
                Nothing

            else
                target env r c |> Maybe.map (\t -> ( name, Moved t ))

        here =
            { row = key, column = columnAt ci env }

        -- With the focus inside the range (Tab or Enter put it there) the Shift moves start
        -- from the range's far corner: the anchor's and the corner's row and column.
        inside =
            case ( env.range, env.state.anchor, env.state.corner ) of
                ( Just _, Just a, Just far ) ->
                    Maybe.map2 (\( ar, ac ) ( fr, fc ) -> { ar = ar, ac = ac, fr = fr, fc = fc }) (positionOf env a) (positionOf env far)

                _ ->
                    Nothing

        ( br, bc ) =
            case inside of
                Just p ->
                    ( p.fr, p.fc )

                Nothing ->
                    ( ri, ci )

        -- the same move, extending the range; from inside it the far corner moves and the
        -- focus stays, while the new box still holds the focused cell
        extend name r c =
            if r == br && c == bc then
                Nothing

            else
                target env r c
                    |> Maybe.map
                        (\t ->
                            case inside of
                                Just p ->
                                    if ri >= min p.ar r && ri <= max p.ar r && ci >= min p.ac c && ci <= max p.ac c then
                                        ( name, Stretched { row = t.row, column = t.column } )

                                    else
                                        ( name, Extended (rangeStart env here) t )

                                Nothing ->
                                    ( name, Extended (rangeStart env here) t )
                        )

        -- a whole box by one key: the focus stays on its cell, which is inside the box
        box name r1 c1 r2 c2 =
            Maybe.map2
                (\a far ->
                    ( name
                    , Boxed
                        { anchor = { row = a.row, column = a.column }
                        , far = { row = far.row, column = far.column }
                        , at = here
                        , count = (r2 - r1 + 1) * (c2 - c1 + 1)
                        }
                    )
                )
                (target env r1 c1)
                (target env r2 c2)

        -- Mod+A selects every cell
        selectAll name =
            box name 0 0 lastRow lastCol

        -- a key that would edit a read-only cell says why nothing happens
        start name value =
            if editable then
                Just ( name, Started WithText { row = key, column = columnAt ci env, text = value, own = texts.own } )

            else
                Just ( name, Refused (columnAt ci env) )

        -- Shift+Space selects the row, Mod+Space the column
        selectRow name =
            box name ri 0 ri lastCol

        selectColumn name =
            box name 0 ci lastRow ci

        bindings =
            List.filterMap identity
                [ go "ArrowUp" (ri - 1) ci
                , go "ArrowDown" (ri + 1) ci
                , go "ArrowLeft" ri (ci - 1)
                , go "ArrowRight" ri (ci + 1)
                , go "Home" ri 0
                , go "End" ri lastCol
                , go "Mod+Home" 0 0
                , go "Mod+End" lastRow lastCol
                , go "PageUp" (max 0 (ri - env.pageRows)) ci
                , go "PageDown" (min lastRow (ri + env.pageRows)) ci
                , go "Mod+ArrowUp" 0 ci
                , go "Mod+ArrowDown" lastRow ci
                , go "Mod+ArrowLeft" ri 0
                , go "Mod+ArrowRight" ri lastCol
                , extend "Shift+ArrowUp" (br - 1) bc
                , extend "Shift+ArrowDown" (br + 1) bc
                , extend "Shift+ArrowLeft" br (bc - 1)
                , extend "Shift+ArrowRight" br (bc + 1)
                , extend "Shift+Home" br 0
                , extend "Shift+End" br lastCol
                , extend "Mod+Shift+Home" 0 0
                , extend "Mod+Shift+End" lastRow lastCol
                , extend "Shift+PageUp" (max 0 (br - env.pageRows)) bc
                , extend "Shift+PageDown" (min lastRow (br + env.pageRows)) bc
                , extend "Mod+Shift+ArrowUp" 0 bc
                , extend "Mod+Shift+ArrowDown" lastRow bc
                , extend "Mod+Shift+ArrowLeft" br 0
                , extend "Mod+Shift+ArrowRight" br lastCol
                , selectAll "Mod+a"
                , selectAll "Mod+A"
                , selectAll "Mod+Shift+ "
                , selectRow "Shift+ "
                , selectColumn "Mod+ "
                , if env.state.fill /= Nothing then
                    -- Escape cancels a fill drag; the range stays
                    Just ( "Escape", Filled Nothing )

                  else if env.state.anchor /= Nothing || env.state.drag /= Nothing then
                    Just ( "Escape", Escaped )

                  else
                    Nothing

                -- with a range Tab and Shift+Tab move inside it, row by row (without one,
                -- Tab leaves the grid: one Tab stop)
                , env.range |> Maybe.andThen (\r -> cycleIn env r False 1 ri ci) |> Maybe.map (\t -> ( "Tab", Cycled t ))
                , env.range |> Maybe.andThen (\r -> cycleIn env r False -1 ri ci) |> Maybe.map (\t -> ( "Shift+Tab", Cycled t ))

                -- with a range Enter and Shift+Enter move inside it too, down the columns
                -- (F2 or typing edits the focused cell); without one Enter edits
                , env.range |> Maybe.andThen (\r -> cycleIn env r True 1 ri ci) |> Maybe.map (\t -> ( "Enter", Cycled t ))
                , env.range |> Maybe.andThen (\r -> cycleIn env r True -1 ri ci) |> Maybe.map (\t -> ( "Shift+Enter", Cycled t ))
                , start "Enter" texts.shown
                , start "F2" texts.shown

                -- on a range they empty the range (below)
                , if env.range /= Nothing then
                    Nothing

                  else
                    start "Backspace" ""
                , if env.range /= Nothing then
                    Nothing

                  else if editable then
                    Just ( "Delete", Cleared { row = key, column = columnAt ci env, own = texts.own } )

                  else
                    Just ( "Delete", Refused (columnAt ci env) )
                ]

        pressed =
            keyName event
    in
    case pressed |> Maybe.andThen (\n -> lookup n bindings) of
        Just msg ->
            Decode.succeed ( env.toMsg msg, True )

        Nothing ->
            -- Delete and Backspace on a range empty it (its cells are worked out only when the
            -- key comes); Mod+Z, Mod+Y and Mod+Shift+Z are always the grid's on a cell (never
            -- the browser's), also when there is nothing to undo
            if env.range /= Nothing && (pressed == Just "Delete" || pressed == Just "Backspace") then
                Decode.succeed ( env.toMsg (Wrote Clear (clearing env ri ci)), True )

            else if List.member pressed [ Just "Mod+d", Just "Mod+D", Just "Mod+r", Just "Mod+R" ] then
                -- fill down or right; always the grid's on a cell (never the browser's
                -- bookmark or reload), also when there is nothing to fill from
                Decode.succeed
                    ( case filling env (pressed == Just "Mod+d" || pressed == Just "Mod+D") ri ci of
                        Just writes ->
                            env.toMsg (Wrote Fill writes)

                        Nothing ->
                            env.toMsg NoOp
                    , True
                    )

            else if List.member pressed [ Just "Mod+z", Just "Mod+Z" ] then
                Decode.succeed ( env.toMsg (Undid (hopFor env True)), True )

            else if List.member pressed [ Just "Mod+y", Just "Mod+Y", Just "Mod+Shift+z", Just "Mod+Shift+Z" ] then
                Decode.succeed ( env.toMsg (Redid (hopFor env False)), True )

            else if event.alt && not (event.ctrl || event.meta) then
                -- Alt alone is the browser's and the system's (Alt+ArrowLeft goes back, Alt+D
                -- to the address bar). A character typed with Option on a Mac reaches the
                -- clipboard box and starts editing from its `input` event (`proxyInput`).
                Decode.fail "an Alt key the grid leaves alone"

            else if String.length event.key == 1 && not ((event.ctrl || event.meta) && not event.alt) then
                if editable then
                    -- a printable key starts editing with that key as the text
                    Decode.succeed ( env.toMsg (Started WithKey { row = key, column = columnAt ci env, text = event.key, own = texts.own }), True )

                else
                    -- the focus is in the clipboard box: no key may type into it; the
                    -- status line says why the cell does not edit
                    Decode.succeed ( env.toMsg (Refused (columnAt ci env)), True )

            else if pressed /= Nothing && pressed /= Just "Shift+Delete" && List.member event.key [ "Enter", "Backspace", "Delete", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown" ] then
                -- a key that goes nowhere, or does nothing on a read-only cell: in the clipboard
                -- box it would type or move the caret (and lose the selection a copy takes)
                Decode.succeed ( env.toMsg NoOp, True )

            else
                Decode.fail "a key the grid leaves alone"


{-| The first undo (or redo) step whose row is still in the grid, with the cell to focus: the
step's own cell, or for a reverted row the first column (in the grid's order) the step
changes. Steps before it are for rows that are gone and are dropped.
-}
hopFor : Env msg -> Bool -> Maybe Hop
hopFor env undoing =
    let
        keys =
            Array.toList env.keys

        columnList =
            Array.toList env.columnIds

        steps =
            if undoing then
                env.state.past

            else
                env.state.future

        column step =
            if step.scope == WholeRow then
                List.indexedMap Tuple.pair columnList
                    |> List.filter (\( _, c ) -> typedText step.cell.row c step.typed /= typedText step.cell.row c env.state.typed)
                    |> List.head
                    |> Maybe.map Tuple.first
                    |> Maybe.withDefault 0

            else
                max 0 (indexOf step.cell.column columnList)

        go n list =
            case list of
                [] ->
                    Nothing

                step :: rest ->
                    let
                        r =
                            indexOf step.cell.row keys
                    in
                    if r < 0 then
                        go (n + 1) rest

                    else
                        case target env r (column step) of
                            Just t ->
                                Just { skip = n, target = t }

                            Nothing ->
                                go (n + 1) rest
    in
    go 0 steps


{-| The keys of the text box of a cell being edited. With a range (the edit began in
it), Enter and Tab keep the text and move inside the range (`cycleIn`): Enter down the
column, wrapping to the top of the next column, Tab along the row, wrapping to the next
row, the last cell to the first; Shift goes back. Otherwise see `editKeysOutsideRange`.
-}
editKeys : Env msg -> Int -> Int -> Decoder ( msg, Bool )
editKeys env ri ci =
    let
        -- a range with no other cell to go to ends the edit on its own cell
        inRange maybeTarget =
            case maybeTarget of
                Just t ->
                    ( env.toMsg (Cycled t), True )

                Nothing ->
                    ( env.toMsg (Committed Nothing), True )

        noRange =
            editKeysOutsideRange env ri ci
    in
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                case ( env.range, keyName event ) of
                    ( Just r, Just "Enter" ) ->
                        Decode.succeed (inRange (cycleIn env r True 1 ri ci))

                    ( Just r, Just "Shift+Enter" ) ->
                        Decode.succeed (inRange (cycleIn env r True -1 ri ci))

                    ( Just r, Just "Tab" ) ->
                        Decode.succeed (inRange (cycleIn env r False 1 ri ci))

                    ( Just r, Just "Shift+Tab" ) ->
                        Decode.succeed (inRange (cycleIn env r False -1 ri ci))

                    ( _, pressed ) ->
                        noRange pressed
            )


{-| The keys of the text box of a cell being edited. Tab and Shift+Tab at the ends
of the grid keep the text and leave the grid (the browser's Tab is not prevented).
With a range, Enter, Tab and their Shift keys keep the text and move inside the range
(`editKeys`).
-}
editKeysOutsideRange : Env msg -> Int -> Int -> Maybe String -> Decoder ( msg, Bool )
editKeysOutsideRange env ri ci pressed =
    let
        lastCol =
            env.lastCol

        -- at the edge of the grid the edit ends on its own cell, which keeps the focus
        orHere maybeTarget =
            case maybeTarget of
                Just t ->
                    Just t

                Nothing ->
                    target env ri ci

        commitTo maybeTarget =
            case maybeTarget of
                Just t ->
                    ( env.toMsg (Committed (Just t)), True )

                Nothing ->
                    ( env.toMsg (Committed Nothing), True )

        next =
            editableFrom env 1 (ri * (lastCol + 1) + ci + 1)

        previous =
            editableFrom env -1 (ri * (lastCol + 1) + ci - 1)
    in
    case pressed of
        Just "Enter" ->
            Decode.succeed (commitTo (orHere (target env (ri + 1) ci)))

        Just "Shift+Enter" ->
            Decode.succeed (commitTo (orHere (target env (ri - 1) ci)))

        Just "Tab" ->
            Decode.succeed
                (case next of
                    Just t ->
                        ( env.toMsg (Committed (Just t)), True )

                    Nothing ->
                        ( env.toMsg (Committed Nothing), False )
                )

        Just "Shift+Tab" ->
            Decode.succeed
                (case previous of
                    Just t ->
                        ( env.toMsg (Committed (Just t)), True )

                    Nothing ->
                        ( env.toMsg (Committed Nothing), False )
                )

        Just "Escape" ->
            Decode.succeed ( env.toMsg Cancelled, True )

        _ ->
            Decode.fail "a key the text box keeps"


{-| The next cell inside the range from the cell at row `ri` and column `ci`, as Excel
moves in a selection: along the rows (`byColumn` False: Tab) or down the columns (True:
Enter), `step` 1 forward or -1 back, wrapping at the range's ends. Read-only cells are
passed over when the range has another editable cell (the cycle is for typing); when it
has none, the next cell is taken. `Nothing` when there is no other cell.
-}
cycleIn : Env msg -> Range -> Bool -> Int -> Int -> Int -> Maybe Target
cycleIn env r byColumn step ri ci =
    let
        width =
            r.end - r.start + 1

        height =
            r.bottom - r.top + 1

        size =
            width * height

        position =
            if byColumn then
                (ci - r.start) * height + (ri - r.top)

            else
                (ri - r.top) * width + (ci - r.start)

        at k =
            let
                p =
                    modBy size k
            in
            if byColumn then
                ( r.top + modBy height p, r.start + p // height )

            else
                ( r.top + p // width, r.start + modBy width p )

        editableAt ( _, col ) =
            Array.get col env.editable == Just True

        -- the next editable cell, looking at every other cell once
        search tries k =
            if tries >= size then
                Nothing

            else if editableAt (at k) then
                Just (at k)

            else
                search (tries + 1) (k + step)
    in
    if size < 2 then
        Nothing

    else
        (case search 1 (position + step) of
            Just found ->
                Just found

            Nothing ->
                Just (at (position + step))
        )
            |> Maybe.andThen
                (\( row, col ) ->
                    if row == ri && col == ci then
                        Nothing

                    else
                        target env row col
                )


{-| The first editable cell from position `at` (counted row by row) in the direction
`step`, for Tab: read-only cells are passed over. The editing cell's own column is
editable, so this looks at most one row of cells.
-}
editableFrom : Env msg -> Int -> Int -> Maybe Target
editableFrom env step at =
    let
        width =
            env.lastCol + 1

        r =
            at // width

        c =
            modBy width at
    in
    if at < 0 || r > env.lastRow then
        Nothing

    else if Array.get c env.editable == Just True then
        target env r c

    else
        editableFrom env step (at + step)


columnAt : Int -> Env msg -> String
columnAt ci env =
    Array.get ci env.columnIds |> Maybe.withDefault ""


lookup : String -> List ( String, a ) -> Maybe a
lookup name bindings =
    case bindings of
        [] ->
            Nothing

        ( key, value ) :: rest ->
            if key == name then
                Just value

            else
                lookup name rest
