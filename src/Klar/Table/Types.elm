module Klar.Table.Types exposing (..)

{-| Internal data vocabulary shared by table logic and rendering; it has no table-view dependency.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Internal.KeyBindings as KeyBindings
import Klar.Internal.Keys as Notation
import Klar.Internal.Window as Window
import Klar.Link.Destination as Destination
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Sortable.Machine as Machine
import Klar.Table.Blocks exposing (Blocks, Slot)
import Klar.Table.Index as Index exposing (Index)
import Klar.Table.Texts as Texts exposing (Texts)
import Klar.Theme as Theme exposing (Density(..), Tone)
import Set exposing (Set)


type Direction
    = Ascending
    | Descending


type Pin
    = PinStart
    | PinEnd
    | Unpinned


type Filter
    = Contains String
    | OneOf (List String)
    | Between (Maybe Float) (Maybe Float)


type ColumnId
    = ColumnId String


type alias Query =
    { search : String
    , sort : List ( ColumnId, Direction )
    , filters : List ( ColumnId, Filter )
    , page : Int
    , pageSize : Int
    }


type Selection id
    = Selected (List id)
    | AllMatching { except : List id }


type State id
    = State Model


type alias Model =
    { id : String
    , sort : List ( String, Direction )
    , page : Int
    , pageSize : Int
    , searchInput : String
    , search : String
    , inputs : Dict String Draft
    , filters : Dict String Filter
    , debounce : Int
    , selection : Picked
    , expanded : Set String

    -- the keys of the groups the user has collapsed (empty: every group is open)
    , collapsedGroups : Set String
    , visibility : Dict String Bool
    , order : List String

    -- the column the user last moved with Alt+Shift+Arrow: the live region says where it is
    , movedColumn : Maybe String
    , density : Density
    , popup : Popup
    , optionQuery : String
    , rowMenu : Maybe ( String, Menu.State )
    , columnMenu : Maybe ( String, Menu.State )
    , activeRow : Int

    -- the key of the row that last got the focus, and the id of the element in it that lost
    -- the focus because the row was moved in the page, until `Focus.look` has answered
    , focusedKey : Maybe String
    , moved : Maybe String

    -- the column whose header controls are the Tab stop of the header row (Nothing: the first)
    , headStop : Maybe String
    , scroll : Float

    -- A table that scrolls over server blocks (Config.blocks): the height of the
    -- scrolling area at the last scroll (0 before one), the offset where scrolling
    -- last came to rest (the blocks are asked for the rows there), and the number
    -- of the newest rest timer (an older one is dropped).
    , viewport : Int
    , settled : Float
    , settleTimer : Int

    -- widths the user gave columns by resizing, in pixels
    , widths : Dict String Int

    -- pins the user chose, over the declared `pinned` and `pinnedEnd`
    , pins : Dict String Pin
    , resizing : Maybe Resizing

    -- A header dragged with the mouse to move its column (`Table.columnMenu`): the
    -- drag of `Klar.Sortable`, over the visible columns on the dragged one's side of
    -- the pins, and what the press knew (see ColumnDragStart).
    , columnDrag : Machine.State
    , dragStart : Maybe ColumnDragStart

    -- the serial of the drag session whose edge auto-scroll loop is running (a
    -- frame every 16 ms while the pointer is held near an edge), Nothing when none is
    , edgeLoop : Maybe Int

    -- how many frames of that loop have run since the last pointer sample of the
    -- drag: the loop ends after `Update.edgeIdleFrames` (about 2 s) with none, so a
    -- pointer that the page no longer hears from does not scroll to the end
    , edgeIdle : Int

    -- the row the user last selected or deselected by itself: where a Shift range starts
    , anchor : Maybe String

    -- `maxSelection` refused a tick (a click, Space, a range or "select all"):
    -- the selection it was refused against, and a count of refusals. The live
    -- region says why only while the selection is still that one, so the sentence
    -- cannot outlive it whatever changes the selection (a tick, `clearSelection`,
    -- `setSelectedIds`); the count alternates a no-break space so that a second
    -- refusal is announced again.
    , refusal : Maybe { against : Picked, round : Int }

    -- the last characters pressed on the row with the focus that `onKey` does not
    -- bind, so that the end of a shortcut of two keys (`g d`) is left to the page
    , recentKeys : KeyBindings.Recent
    }


{-| What a press on a header knew that a drop needs: the DOM id of the column's
header control (it keeps the focus when the column has moved, and takes it when the
drag begins, so that Escape reaches the table) and the ids of all the columns,
hidden ones too, in their order (the drop puts the column among them).

`scrolls` is True when the column is not pinned: only then does a drag near an edge
scroll the table sideways (pinned columns do not move with the scroll). `edges` says
where the part of the scroll area that scrolls begins and ends, inside the sticky
cells: the DOM id of the header cell of the innermost column pinned at the start
(the part begins at its end) and at the end (the part ends at its start), and the
width of the sticky row menu column, which bounds the end when no column is pinned
there. The auto-scroll strips lie inside these bounds.

-}
type alias ColumnDragStart =
    { control : String
    , columns : List String
    , scrolls : Bool
    , edges : { start : Maybe String, end : Maybe String, endInset : Float }
    }


{-| What the filter inputs show; becomes a `Filter` when it is not empty.
-}
type Draft
    = TextDraft String
    | ChoiceDraft (Set String)
    | RangeDraft Bound Bound


{-| One end of a range filter. What the user typed is kept as they typed it, with
the language of the table when they typed it, and read in that language; a bound
the application set (`setQuery`, `setFilter`) is kept as a number and written in
the language of the moment.
-}
type Bound
    = Typed Locale String
    | Stored Float


type Picked
    = Picked (Set String)
    | AllPicked (Set String)


{-| A resize drag in progress: the column, where the pointer was and how wide the
column was when it started, the column's minimum, whether a finger or pen drags
(not a mouse), whether the pointer has moved, and the width kept before the drag.
-}
type alias Resizing =
    { column : String
    , startX : Float
    , startWidth : Int
    , minWidth : Int
    , touch : Bool

    -- the handle is on the start edge (a column pinned at the end): moving left widens
    , fromStart : Bool
    , moved : Bool
    , before : Maybe Int
    }


type Popup
    = NoPopup
    | FilterPopup String
    | ColumnsPopup
    | ExportPopup
    | BulkExportPopup
    | FiltersPopup


type Msg
    = NoOp
      -- any message of a view whose state sorts by a column that does not sort: keep
      -- only the sorts on these (the sortable column ids), then the message itself
    | SortsPruned (List String) Msg
      -- any message of a view with `maxSelection`: the message itself, unless it
      -- would make the selection grow past this many rows (then it is refused)
    | SelectionLimited Int Msg
      -- a click on a box that `maxSelection` made read only: say why nothing changed
    | SelectionRefused
    | SortClicked String Bool
    | PageChanged Int
    | PageSizeChanged Int
    | SearchChanged String Int
    | FilterTextChanged String String Int
    | FilterRangeChanged String Bool Locale String Int
    | FilterChoiceToggled String String Bool
    | FilterChoicesSet String (List String)
    | OptionQueryChanged String
    | FilterCleared String
    | FiltersCleared
    | AllCleared
    | Debounced Int
    | PopupOpened Popup (List String)
    | PopupClosed
    | PopupLeft
    | RowMenu String String (List String) Menu.Msg
    | RowMenuOpened String String (List String)
    | RowSelected String Bool
    | RowsSelected (List String) Bool
    | RangeSelected (List String) Bool String
      -- Shift+ArrowUp/Down: select these rows, deselect those (the range shrinks),
      -- keep this anchor, then move the focus (a FocusRow or FocusVirtualRow)
    | SelectionExtended { select : List String, deselect : List String, anchor : String } Msg
    | MatchingSelected (List String)
    | AllMatchingPicked
    | SelectionCleared String
    | ExpandToggled String
    | GroupToggled String
      -- a group collapsed from the group row repeated at the top of a later page:
      -- go to the page that holds the group row and focus it there
    | GroupCollapsedAway { key : String, page : Int, row : Int }
    | DensityChanged Density
    | ColumnToggled String Bool
    | ColumnMenu String Menu.Msg
    | ColumnSorted String Direction
    | ColumnsOrdered (List String)
      -- Alt+Shift+Arrow on a header control: the column, the new order, the control to keep focused
    | ColumnShifted String (List String) String
    | ColumnPinned String (Maybe Pin) (List String)
      -- a mouse press on a header (the Press of the drag), and the rest of the drag
    | ColumnDragPressed ColumnDragStart Machine.Msg
    | ColumnDrag Machine.Msg
      -- the edge auto-scroll loop of a header drag (the session serial): a frame is
      -- due, and a frame has scrolled the area by so many pixels (Just, the offset
      -- it reads back after the scroll less the one before) or found nothing to do
      -- (Nothing)
    | ColumnEdgeTick Int
    | ColumnEdgeScrolled Int (Maybe Float)
    | ColumnHidden String (Maybe String)
    | ColumnsReset
    | ResizeStarted String Int Bool Bool Float Int
    | ResizeMoved Float
    | ResizeEnded
    | ResizeCancelled
    | ColumnResized String (Maybe Int)
    | RowFocused Int (Maybe String)
      -- a row was moved in the page with the focus in it: the id of the element that had it
    | FocusTaken String
      -- the answer to `Focus.look`: nothing has the focus, and the row is drawn at this id
    | FocusOnNothing (Maybe String)
      -- a character on a row that `onKey` does not take (`KeyBindings.hear`)
    | KeysHeard KeyBindings.Recent
    | HeadFocused String
    | HeadMoved String String
    | FocusRow Int String
    | FocusVirtualRow Int String Window.Geometry
    | Scrolled Float
    | BlockScrolled Float Int
    | ScrollSettled Int
    | RetryClicked
    | FirstPageClicked
    | ExportClicked String String


{-| A message with the DOM id of the table that sent it: the public `Table.Msg`.
`update` drops one whose id is not its state's (see `Update.receive`).

Two fields on purpose, as a best-effort guard. elm/virtual-dom can misroute a
message: when a patch removes a focused field (a form left by a save with Enter),
the field's blur fires during the patch, and its message goes through the
`Html.map` taggers the patch has already given the next page. It is the
application's own constructors that are misrouted (page A's `FormMsg` arrives
through page B's map, with the tag of page B's `TableMsg`), so the table gets the
payload of the app's constructor. With one field `--optimize` unboxes the wrapper,
and that payload lands in `step` as a table message: Klar.Form's `Left "city"` has
the tag of `SortsPruned` and no second field, so `step` read `undefined.$`. With
two fields the wrapper stays an object `{ $, a, b }`, and a foreign value has no
matching id in `a` (see `Update.receive` for the comparison order). The app's own
`update`, and other components whose `Msg` is a one-field wrapper, stay exposed.

-}
type Addressed
    = Addressed String Msg


type Column row msg
    = Column (ColumnConfig row msg)


type ColumnAttribute row msg
    = ColumnAttribute (ColumnConfig row msg -> ColumnConfig row msg)


type alias ColumnConfig row msg =
    { id : String
    , title : String
    , value : Locale -> row -> String
    , cell : Maybe (Locale -> row -> Html msg)
    , sortBy : SortBy row
    , number : Maybe (row -> Maybe Float)
    , decimals : Int
    , export : Maybe (Locale -> row -> String)
    , align : Align
    , width : Maybe Int
    , minWidth : Int
    , pinned : Bool
    , pinnedEnd : Bool
    , hiddenByDefault : Bool
    , hideable : Bool
    , wrap : Bool
    , tooltip : Bool
    , searchable : Bool
    , exported : Bool
    , filter : Maybe FilterKind
    , filterOptions : Maybe (List { value : String, label : String })
    , filterValue : Maybe (row -> String)
    , footer : Maybe (Footer row)
    , hint : Maybe String
    , controls : Bool
    , numeric : Bool
    , boolean : Bool

    -- a percentage column (`Table.progress`): its number is 0..100, and its
    -- footers, range filter hint and filter chip show it with the percent sign
    -- (footers rounded down like the cells, the bounds as typed)
    , percent : Bool

    -- a money column: its footers add the amounts exactly, per currency
    , money : Maybe (row -> Money)

    -- a column whose text needs the whole settings, not only the locale (the zone of
    -- `Table.dateTime`): `Config.finish` puts it in `value` with the table's
    -- settings, whatever the order of the attributes. Prepared rows, made with only a
    -- locale, leave such a column out of their search text and groups.
    , zoned : Maybe (Settings -> row -> String)

    -- a link column (`Table.link`): where each row's link leads; the text of
    -- the link is `value`, so it sorts, searches, filters and exports as a text
    , link : Maybe (row -> Destination.Target)
    }


type SortBy row
    = SortByValue
    | SortByText (row -> String)
    | SortByNumber (row -> Maybe Float)
    | SortByComparator (row -> row -> Order)
    | NotSortable


type Align
    = AlignLeft
    | AlignRight
    | AlignCenter


type FilterKind
    = TextFilter
    | SelectFilter
    | RangeFilter


type Footer row
    = FooterSum
    | FooterAverage
    | FooterCount
    | FooterMin
    | FooterMax
    | FooterCustom (List row -> String)


{-| The amounts of one currency in a money column added up exactly, with how many
there are. A total beyond the range of `Money` is `Nothing`.
-}
type alias MoneyTotal =
    { total : Maybe Money
    , count : Int
    }


type Attribute id row msg
    = Attribute (Config row msg -> Config row msg)


type alias Config row msg =
    { columns : List (Column row msg)
    , rows : Remote (Source row)

    -- a server table that scrolls over blocks of rows (T416, not exposed yet)
    , blocks : Maybe (Blocks row)
    , rowId : Maybe (row -> String)
    , rowLabel : Maybe (row -> String)
    , server : Maybe Int

    -- False when the server did not count (`server { total = Nothing }`): the
    -- table then counts the rows up to its page, and one more when the page is full
    , serverCounted : Bool
    , label : Maybe String
    , locale : Locale
    , settings : Settings
    , searchable : Bool
    , searchPlaceholder : Maybe String
    , searchDebounce : Maybe Int
    , rowFilter : Maybe (row -> Bool)
    , externalFilters : Int
    , onResetFilters : Maybe msg
    , selectable : Bool

    -- `maxSelection`: the most rows the selection may hold (`Nothing`: no limit)
    , maxSelection : Maybe Int
    , bulkActions : List (Html msg)
    , rowActions : Maybe (row -> List (Menu.Item msg))
    , onRowClick : Maybe (row -> msg)
    , expandedRow : Maybe (row -> Html msg)
    , rowTone : Maybe (row -> Maybe Tone)
    , rowDisabled : Maybe (row -> Bool)
    , currentRow : Maybe (row -> Bool)
    , toolbarActions : List (Html msg)
    , onRefresh : Maybe msg
    , refreshing : Bool
    , freshness : Freshness
    , onRetry : Maybe msg
    , export : Maybe String
    , csvSeparator : Maybe Char
    , columnChooser : Bool
    , densityToggle : Bool
    , pageSizes : List Int
    , rangeText : Maybe (Int -> Int -> Int -> String)
    , paged : Bool
    , virtual : Bool

    -- client mode: the column whose text groups the rows (one level)
    , groupBy : Maybe String

    -- `groupOrder`: the rank of a group, read from its first row (lower first)
    , groupOrder : Maybe (row -> Int)

    -- `groupSubtotals`: a subtotal row at the end of each open group
    , groupSubtotals : Bool

    -- `onKey`: the application's keys on the focused data row
    , rowKeys : List { keys : Notation.Keys, label : String, onPress : row -> msg }
    , resizable : Bool
    , columnMenu : Bool
    , multiSort : Bool

    -- `sortableColumns`: only these column ids sort (`Nothing`: every column that can)
    , sortableColumns : Maybe (List String)
    , zebra : Bool
    , maxHeight : Maybe Int
    , fillHeight : Bool
    , emptyState : List (EmptyState.Attribute msg)
    , noMatchState : List (EmptyState.Attribute msg)
    }


type Rows row
    = Rows
        { array : Array row
        , locale : Locale
        , columnIds : List String
        , searchIds : List String
        , index : Index

        -- the exact totals of the money columns with a footer, over every row
        , moneyTotals : Dict String (List MoneyTotal)

        -- the text of a searched column for every row, as a number per row and
        -- the texts by number, for `groupBy` (see `Klar.Table.Rows.maxGroupTexts`)
        , groupTexts : Dict String GroupTexts
        }


{-| The distinct texts of one column (`names`, by number) and the number of the
text of each row (`codes`, by position): two rows have the same number exactly
when they have the same text.
-}
type alias GroupTexts =
    { names : Array String
    , codes : Array Int
    }


type Source row
    = FromList (List row)
    | FromRows (Rows row)


type alias Data row =
    { status : DataStatus
    , pageRows : List row
    , pageAll : List row
    , first : Int
    , rowCount : Int
    , matchingRows : () -> List row

    -- How many matching rows pass a test that gets the place of the row among the
    -- matching rows and the row itself: a count that never builds the list of rows.
    , countMatching : (Int -> row -> Bool) -> Int
    , totals : String -> Maybe Index.Totals

    -- the exact totals of a money column, kept by prepared rows while no row is left out
    , moneyTotals : String -> Maybe (List MoneyTotal)
    , total : Int
    , available : Int
    , page : Int
    , pageCount : Int
    , offset : Int

    -- The rows the pages are counted over: `total`, except in a grouped table, where
    -- it is the data rows of the open groups (group rows and the rows of collapsed
    -- groups are not counted). The pagination and the range texts use it.
    , pagedTotal : Int

    -- In a grouped table: the number of data rows before a visual position (counted
    -- over all the visual rows, not only the drawn ones), so a range of visual rows
    -- can be said as a range of data rows. Without grouping the position itself.
    , dataBefore : Int -> Int

    -- The position a row without a `rowId` is known by, for a visual position: its
    -- place among all the matching rows in the order `matchingRows` gives them (in a
    -- grouped table group order, collapsed groups counted). Without grouping the
    -- position itself.
    , keyPosition : Int -> Int

    -- The visual position (among all the rows of the table, header not counted) of
    -- the row drawn at index 0 of the page; `offset` without grouping. A drawn row at
    -- index i is row `visualOffset + i + 2` for `aria-rowindex`.
    , visualOffset : Int

    -- The visual position of the row drawn first on a page (1-based page number)
    , pageStartOf : Int -> Int

    -- The rows of the table, group rows counted (header not): `total` without
    -- grouping. `aria-rowcount` is one more.
    , allRows : Int

    -- A table over server blocks (Config.blocks): what is at a row position, a row,
    -- a row still to come or a row of a failed block. Nothing for other tables.
    , blockSlot : Maybe (Int -> Slot row)

    -- the number of rows is known (False only for blocks whose total is not known yet)
    , totalKnown : Bool

    -- The rows of the page (or of the scrolled window) as the table draws them when
    -- it groups its rows: group rows between the data rows. Empty when the table
    -- does not group. The `DataRow` entries come in the order of `pageRows`, so
    -- the n-th `DataRow` is the n-th row of `pageRows`; the Int is the position of
    -- the row in the array of source rows.
    , visual : Array VisualRow

    -- The matching rows of a group, by its key, in the order of the sort (for the
    -- aggregates on its group row). Nothing for a table that does not group.
    , groupRows : String -> List row

    -- In a grouped table: the data rows of the open groups in the order they are
    -- drawn, each with its `keyPosition` (a Shift range runs over these). Empty for a
    -- table that does not group.
    , openRows : () -> List ( Int, row )

    -- In a grouped table: the visual position of the group row above the row at
    -- this visual position, among all the visual rows (not only the drawn ones: a
    -- virtual table draws a window of them). `Nothing` for a table that does not
    -- group.
    , groupRowAbove : Int -> Maybe Int
    }


{-| A row as drawn in a grouped table. `count` is the number of rows in the group
that match, also when the group is collapsed. `repeatedFrom` is set on the group
row drawn again at the top of a page that starts inside its group: the visual
position of the group row itself. A `SubtotalRow` (`groupSubtotals`) follows the
last data row of an open group: the aggregates of its footers for the group's rows.
It is counted among the visual rows (it takes the focus, `aria-rowindex`) but not
among the data rows the pages are counted over.
-}
type VisualRow
    = GroupRow { key : String, title : String, count : Int, collapsed : Bool, repeatedFrom : Maybe Int }
    | DataRow Int
    | SubtotalRow { key : String, title : String, count : Int }


type DataStatus
    = Waiting
    | Failed Problem
    | Ready


type alias Ctx row msg =
    { toMsg : Msg -> msg
    , config : Config row msg
    , model : Model
    , t : Texts
    , loc : Locale
    , allColumns : List (ColumnConfig row msg)
    , visible : List (ColumnConfig row msg)
    , data : Data row
    , keyOf : Int -> row -> String
    , labelOf : row -> String
    , delay : Int
    , hasSelect : Bool
    , hasExpand : Bool
    , hasMenu : Bool
    , pinStart : Int
    , pinEnd : Int
    , pinEndFrom : Int
    , pinOffsets : Array Int
    , colCount : Int
    , interactiveRows : Bool

    -- the rows are grouped (`Data.visual` holds group rows)
    , grouped : Bool

    -- the bindings of `onKey` that can fire (`Keyboard.reservedSteps` left out), and
    -- their `aria-keyshortcuts` for the row that has the tab stop
    , appKeys : List { step : String, binding : { keys : Notation.Keys, label : String, onPress : row -> msg } }
    , keyShortcuts : String
    , activeRow : Int
    , rowCount : Int
    , pageKeys : List String
    , geometry : Window.Geometry
    }


type alias RowInfo msg =
    { index : Int
    , key : String
    , domId : String
    , disabled : Bool
    , selected : Bool
    , expanded : Bool
    , click : Maybe msg
    , menu : Maybe msg
    , menuTrigger : String

    -- the application's keys (`onKey`) for this row, as steps of `Klar.Internal.Keys`
    , appKeys : List ( String, msg )
    }
