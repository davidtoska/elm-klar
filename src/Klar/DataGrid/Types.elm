module Klar.DataGrid.Types exposing (Action(..), Amounts(..), Arrival(..), Box, Cell, ColumnData, Config, Edited, Editing, Env, Filling, Hop, KeyPress, Kind(..), Known, Outcome(..), Pointer, Range, RowSave(..), Said, Saying(..), Scope(..), Search, StateData, Step, Stroke(..), Target, Total(..), Write(..), Writes)

{-| What the parts of the data grid share: what the state keeps, the settings, the messages and the view's environment.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Klar.Date as Date exposing (Date)
import Klar.Internal as Internal
import Klar.Internal.Window as Window
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Currency, Money)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)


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

    -- the problems the server found (`rejected`), by row key and column id: the message
    -- and the cell's text in the row that was sent (`shownOf`); the problem shows while
    -- the cell holds that value (`serverProblem`)
    , server : Dict String (Dict String { problem : String, shown : String })

    -- the option each `serverChoice` cell was resolved to when it was written (a commit,
    -- a paste, a fill, `setCells`), by row key, then column id, with the text it was
    -- resolved for: while the cell holds that text it means that option, whatever the
    -- server answers later for other cells (`Klar.DataGrid.searching`)
    , pins : Dict String (Dict String { text : String, key : String, label : String })

    -- the cell whose text the application is to search for (`query`): the cell being
    -- edited (its text follows the typing after a pause), or a `serverChoice` cell
    -- committed with a text no option answered, until the next edit starts; `wait`
    -- counts the pauses, so an old one is dropped
    , searched : Maybe { row : String, column : String, text : String }
    , wait : Int

    -- counts the times what the keys do changed (a move, an edit that starts or ends,
    -- another range, a text written into a cell): every key carries the count of the
    -- view it was pressed on, so a key of an older view is known (`Struck`). Such keys wait here, oldest first, until the focus
    -- has arrived where they belong (`Resumed`)
    , turn : Int
    , held : List Stroke

    -- counts the reads of the held keys: two focus events in one view read them once
    , reads : Int

    -- some keys are drawn at once (`KeyPress.around`), before the focus can follow to a new
    -- cell: the cell that still holds it (it keeps a clipboard box meanwhile, whose keys are
    -- held), and the row the rows were laid out around in the view the key was pressed on
    -- (`bodyLayout`), so that drawing does not take the focused row out of the page
    , left : Maybe Cell
    , around : Maybe String

    -- unreadable cells imported/loaded outside typed/past undo history
    , unreadable : Dict String (Dict String { text : String, problem : String })
    }


{-| A key as pressed, or a text that came without one (an input method, a scanner that
sends no key names).
-}
type Stroke
    = Key Internal.KeyEvent
    | Text String


{-| A `serverChoice` option a written text was resolved to: the cell, the text and the
option's key and label.
-}
type alias Known =
    { row : String
    , column : String
    , text : String
    , key : String
    , label : String
    }


{-| How the searched cell (`searched`) stands when its edit ends or the next edit
starts, worked out by the view (which has the answer): not a `serverChoice` cell, its
text resolved to an option (kept as a pin), or no option answered it yet (the search
goes on, so the text is searched even when the edit ended before the pause).
-}
type Outcome
    = Plain
    | Picked Known
    | Unpicked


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


{-| How a block of cells was written (`Fill`: Mod+D or Mod+R; `Set`: the application's
`setCells`).
-}
type Write
    = Paste
    | Cut
    | Clear
    | Fill
    | Set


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

    -- the `serverChoice` cells among them whose text an option answered (kept as pins)
    , pins : List Known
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


{-| The messages of the grid: what its `Msg` wraps.
-}
type Action
    = Focused String String
      -- a key pressed on a cell or in its text box, with what it means in the view it was
      -- pressed on. When the state has changed since that view (`turn`), the meaning is
      -- out of date: the key is held and read again by the view of where the focus went
    | Struck KeyPress Action
      -- the focus has arrived and the view read the first of the held keys
    | Resumed Reading
      -- the view after a change that keeps the focus in its cell is drawn: no focus event comes
      -- to read the keys that may wait for it
    | Woke
      -- the focus is on its way to this cell: scroll it into view (`Arrival`), unless the
      -- keys have gone on to another cell meanwhile
    | Reveal Target Arrival
    | Moved Target
    | Extended Cell Target
    | Boxed Box
    | DragNearEdge Pointer
    | Collapsed
    | Escaped
    | Stretched Cell
    | Cycled Target Outcome
    | Pressed { drag : Maybe Cell, tap : Maybe Cell }
    | Released
    | FillPressed Cell
    | FillOver Cell
    | Filled (Maybe Filling)
    | FilledDown (Maybe Filling)
    | Scrolled Float
      -- the outcome of the searched cell, settled as the new edit starts
    | Started { row : String, column : String, text : String, own : String } Outcome
      -- the text of the cell being edited, whether its column is searched on the server
      -- (only then does a pause follow) and the `turn` of the view the text box is of
    | Typed { text : String, searched : Bool, turn : Int }
    | Committed (Maybe Target) Outcome
      -- a pause in the typing of the cell being edited: the search text follows it (`query`)
    | Settle Int
      -- the search of the cell being edited is asked for again (after a failed answer)
    | Retried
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
      -- the focus to a cell of the footer row of totals (its DOM id); the Tab stop stays
    | ToFoot String
    | NoOp


{-| The held keys the view read: which reading of them it is (`reads`), how many, what they
mean there, and `around` as in `KeyPress`.
-}
type alias Reading =
    { reads : Int
    , count : Int
    , actions : List Action
    , around : Maybe String
    }


{-| A key pressed on a cell, or in the text box of the cell (`inText`), of the view with
this `turn`; `repeats` for the repeats of a key held down. `around` when Elm draws the state
at once (the handler stops the propagation), so that the next key meets the new view: the row
that view's rows were laid out around.
-}
type alias KeyPress =
    { row : String
    , column : String
    , inText : Bool
    , turn : Int
    , stroke : Stroke
    , repeats : Bool
    , around : Maybe String
    }


{-| Whether the page shows all of the cell the focus goes to.
-}
type Arrival
    = InPage
    | OutOfPage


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
    -- view, worked out from the last scroll event (so the row is drawn at once), and the
    -- rows that stay in view over the scrolled ones (the header, and a footer of totals)
    , top : Maybe { index : Int, offset : Float, pinned : Int }

    -- the ids of the first and the last pinned column when the target is a column
    -- that scrolls: the cell is scrolled clear of them (`pinned`)
    , pin : Maybe { first : String, last : String }
    }


type alias Config id row msg =
    { rowKey : Int -> row -> String
    , toId : Maybe (row -> id)

    -- the key of a row id (`rowId`'s `Ids`), for the functions given ids (`setCells`)
    , idKey : Maybe (id -> String)
    , remote : Remote (List row)
    , onRetry : Maybe msg
    , columns : List (ColumnData row)
    , ariaLabel : String
    , locale : Locale
    , settings : Settings
    , today : Maybe Date
    , virtual : Bool
    , saves : Maybe (id -> Remote ())
    , onRetrySave : Maybe (id -> msg)

    -- a last column with a Remove button in each row (`onRemove`)
    , onRemove : Maybe (id -> msg)
    }


type alias ColumnData row =
    { id : String
    , header : String
    , kind : Kind row
    , editable : Bool
    , required : Bool
    , range : Maybe ( Float, Float )
    , whole : Bool

    -- the rows whose cell of this column is read-only (`readOnlyWhen`; `editable` is the
    -- whole column's)
    , lockedWhen : Maybe (row -> Bool)

    -- the footer cell of the column (`sum`, `average`, `count`)
    , total : Maybe Total

    -- the column stays in view while the grid scrolls sideways (`pinned`; only in the
    -- leading run of pinned columns, `Klar.DataGrid.Values.pinCount`)
    , pinned : Bool

    -- the width in pixels (`width`); Nothing shares the room left
    , width : Maybe Int

    -- a `serverChoice` column: what the server found, the row's own option and how a
    -- list of options makes the column's kind (`Klar.DataGrid.searching`)
    , search : Maybe (Search row)

    -- a `computed` or `computedMoney` column: drawn from the row with its valid typed values written in
    , live : Bool

    -- the grid's own last column of Remove buttons (`onRemove`): read-only, never copied
    , removes : Bool

    -- wrap long cell text across lines instead of clipping with ellipsis
    , wrap : Bool
    }


{-| The options of a `serverChoice` column, by key and label: the server's answer for
the searched text, the row's own option, the kind made from a list of them, and (set by
`Klar.DataGrid.configureFor`) the kind of the cell in the row with this key, which
reads its pin, or the answer when it is the searched cell.
-}
type alias Search row =
    { options : Remote (List { key : String, label : String })
    , own : row -> Maybe { key : String, label : String }
    , build : List { key : String, label : String } -> Kind row
    , at : String -> Kind row
    }


{-| What a column's footer cell shows over the rows' current values.
-}
type Total
    = Sum
    | Average
    | Count


type Kind row
    = TextKind { get : row -> String, set : String -> row -> row }
    | NumberKind { get : row -> Maybe Float, set : Maybe Float -> row -> row }
    | MoneyKind { amounts : Amounts row, get : row -> Maybe Money, set : Maybe Money -> row -> row }
    | DateKind { get : row -> Maybe Date, set : Maybe Date -> row -> row }
    | ChoiceKind { labels : List String, label : row -> String, pick : String -> { exact : List (Maybe (row -> row)), starting : List (row -> row) }, clear : row -> row }


{-| The currency of a money column: one for the column, one read from each row (as it is
being edited: `Klar.DataGrid.Values.seenIn`), or only that of each amount (`computedMoney`,
where nothing is typed).
-}
type Amounts row
    = InOne Currency
    | InRow (row -> Currency)
    | Carried


{-| A typed cell that differs from its row: the column, the typed text and what it
means. A read-only column has no typed cells that count.
-}
type alias Edited row =
    { column : ColumnData row
    , typed : String
    , verdict : Result String (row -> row)
    }


{-| Where a row's save stands, read from its `Remote ()` (see `saves`).
-}
type RowSave
    = Saving
    | Saved
    | NotSaved { problem : Remote.Problem, retrying : Bool }


{-| The box of selected cells, as indexes of rows and columns (from 0), ends included.
-}
type alias Range =
    { top : Int
    , bottom : Int
    , start : Int
    , end : Int
    }


type alias Env msg =
    { toMsg : Action -> msg
    , state : StateData
    , keys : Array String
    , columnIds : Array String

    -- how many leading columns are `pinned` (`Klar.DataGrid.Values.pinCount`)
    , pins : Int

    -- how far from the start each of them sticks (`Klar.DataGrid.Layout.pinOffsets`)
    , pinOffsets : Array String

    -- whether the cell at a row and a column index can be edited (`readOnly`, `readOnlyWhen`)
    , editable : Int -> Int -> Bool

    -- whether each column can be edited at all (not `readOnly`), by column index
    , columnsEditable : Array Bool
    , lastRow : Int
    , lastCol : Int

    -- how many columns hold data: all but the column of Remove buttons (`onRemove`), which
    -- is last; the cells counted and written in a range are among these
    , dataCols : Int
    , stop : Maybe ( String, String )

    -- the row the rows are laid out around: the Tab stop's, or `StateData.around`
    , around : Maybe String
    , range : Maybe Range

    -- the row's own text of the cell at a row and a column index (for a paste or a clear,
    -- which leave nothing typed where the text is the row's own)
    , ownAt : Int -> Int -> String

    -- the series a fill drag extends: the source texts of one line, each with the index of
    -- its row, read by the column at this index (`seriesOf`); called only when a fill is let
    -- go, never by the view itself
    , seriesAt : Int -> List ( Int, String ) -> Maybe (Int -> Maybe String)

    -- a range as tab-separated text, for the clipboard: called only by the decoder of a
    -- copy or cut (never by the view itself), so a large range costs nothing per view
    , rangeText : Range -> String

    -- a fill drag going on: the box it fills from (`source`) and the cells it would fill
    -- (`box`, drawn with a dashed outline)
    , fill : Maybe { source : Range, box : Range }
    , geometry : Maybe Window.Geometry

    -- a footer row of totals is drawn: ArrowDown from the last row and Mod+End reach it
    , footed : Bool
    , pageRows : Int
    , changedText : String

    -- how the searched cell stands (`Outcome`): a commit, a move inside a range and the
    -- next edit carry it, so the option its text names is kept as a pin
    , outcome : Outcome

    -- the option a text written into a cell (row key, column id, text) names, for a
    -- `serverChoice` cell; called only by the decoders of a paste, a cut or a fill
    , pinOf : String -> String -> String -> Maybe Known

    -- the search of the cell being edited failed: Alt+ArrowDown asks again (`Retried`)
    , searchFailed : Bool

    -- the answer for the cell being edited is on its way: its text is not called wrong yet
    , searchWaiting : Bool
    , locale : Locale
    , today : Maybe Date
    }
