module Klar.Table exposing
    ( view
    , State, init, Msg, update, focus
    , ColumnId, columnId, columnName
    , Query, Direction(..), Filter(..), query, setQuery, encodeQuery, queryDecoder, sort, setSort, page, setPage, pageSize, setPageSize, search, setSearch, filters, setFilter, clearFilters
    , Selection(..), selection, selectedIds, selectedCount, isSelected, select, deselect, setSelectedIds, clearSelection, dropAllMatching
    , expandedIds, isExpanded, expand, collapse, toggle, setExpandedIds, collapseAll, isColumnVisible, setColumnVisible, columnOrder, setColumnOrder, Pin(..), columnPin, setColumnPin, columnWidth, setColumnWidth, density, setDensity
    , Layout, layout, setLayout, encodeLayout, layoutDecoder
    , Attribute, columns, remote, rowId, rowLabel, server, ariaLabel, settings
    , searchable, searchPlaceholder, searchDebounce, rowFilter, activeExternalFilters, onResetFilters, multiSort, sortableColumns
    , selectable, maxSelection, bulkActions, rowActions, rowActionsId, onRowClick, onKey, currentRow, expandedRow, rowTone, rowDisabled
    , onRefresh, onRetry, emptyState, noMatchState
    , toolbarActions, exportCsv, csvSeparator, columnChooser, densityToggle
    , pageSizes, rangeText, unpaged, virtual, groupBy, groupOrder, groupSubtotals, resizable, columnMenu, zebra, maxHeight, fillHeight
    , Rows, prepareRows, rowsArray, remotePrepared
    , Blocks, emptyBlocks, serverScroll, BlockRequest, blockRequests, gotBlock, retryBlocks, refreshBlocks, resetBlocks, blocksTotal
    , Column, text, link, int, maybeInt, float, money, date, maybeDate, dateTime, badge, status, bool, progress, trend, custom, actions
    , ColumnAttribute, width, minWidth, alignRight, alignCenter, pinned, pinnedEnd, hiddenByDefault, alwaysVisible, wrap, noTooltip, cell, hint
    , sortText, sortNumber, sortMaybeNumber, sortDate, sortWith, unsortable
    , notSearchable, includeInSearch, exportAs, notExported
    , filterText, filterSelect, filterOptions, filterValue, filterRange
    , footer, footerSum, footerAverage, footerCount, footerMin, footerMax
    )

{-| A data table for records: search, column filters, sorting, selection with
bulk actions, row actions, expandable rows, CSV export and pagination.

Use when: people have to find, compare and act on many rows of the same kind: orders, customers, shipments.
Do not use when: you show a short list of things to open (as `Klar.ListItem`) or a long, plain list of equal rows (as `Klar.VirtualList`).
Quick path: `init`, `update`, `view`, `columns`, `remote`, `rowId`, `ariaLabel`; in server mode also `server`, `query`, `searchable`, `onRowClick`, `selectable`, `bulkActions` (read `selection`), `exportCsv`, `onRetry`

**Quick path: a client table.** All rows are in the browser; the table searches,
filters, sorts and pages them. In this order:

  - `init "orders"` in your `init` (the string is the DOM id), a `Table.State String` in the model;
  - `update` for a `TableMsg Table.Msg`, mapped back with `Cmd.map TableMsg` (the `Cmd`
    moves focus and saves the CSV export);
  - `Table.view TableMsg [ ... ] model.table` with the attributes `columns` (made with
    `Table.text`, `int`, `float`, `money`, `date`, each with a `Table.columnId` named once),
    `remote` (a `Remote (List row)`, which draws the skeleton, the failure and the empty
    state), `rowId` (a [Klar.Ids](Klar-Ids): `Ids.string`, `Ids.int`, or `Ids.make` for your
    own id type) and `ariaLabel` (the name screen readers hear);
  - when you need them: `searchable`, `selectable`, `bulkActions`, `rowActions`, `onRetry`;
  - a row that opens its detail: `onRowClick (\row -> OpenOrder row.id)`, and in that
    branch `Drawer.open ""` (see `onRowClick`); a row with a page of its own: a `Table.link`
    column (`{ text = .id, target = \order -> Link.internal ("/orders/" ++ order.id) }`), not a row click;
  - in client mode the selection is simply `Table.selectedIds Ids.string model.table` (a
    `List String`); read it in the bulk action's branch of your `update`. Only a server
    table needs `Table.selection` (below).

The view of the whole table is one function:

    import Html exposing (Html)
    import Klar.Ids as Ids
    import Klar.Money exposing (Money)
    import Klar.Remote exposing (Remote)
    import Klar.Table as Table

    type alias Order =
        { id : String, customer : String, total : Money }

    ordersTable : (Table.Msg -> msg) -> msg -> Remote (List Order) -> Table.State String -> Html msg
    ordersTable toMsg retry orders state =
        Table.view toMsg
            [ Table.columns
                [ Table.text (Table.columnId "id") "Order" .id [ Table.pinned ]
                , Table.text (Table.columnId "customer") "Customer" .customer [ Table.filterText ]
                , Table.money (Table.columnId "total") "Total" .total [ Table.filterRange, Table.footerSum ]
                ]
            , Table.remote orders
            , Table.rowId Ids.string .id
            , Table.ariaLabel "Orders"
            , Table.searchable
            , Table.onRetry retry
            ]
            state

The type variables are always in this order and mean the same everywhere: `id` is the type of
a row's id (`String` with `Ids.string`, see `rowId`), `row` is your record and `msg` is your
application's message; so `Column row msg` (and `ColumnAttribute row msg`) is a column of `row`
records whose cells may send your `msg` (`Table.Column Order Msg`; only `custom`, `actions`
and `cell` draw HTML that sends it, the other columns fit any message type), `Attribute id row msg`
adds the row's id, and `State id` needs only the id.

**Quick path: a server table.** The rows live on the server; you give the table one page
of them and the number of matches, and it only records what the user asked for. A server list
with a filter bar or saved views is [Klar.ServerList](Klar-ServerList), which does every step
below for you (see `apps/kitchen-sink/`). A server table on its own needs, in order:

  - `Table.server { total = model.total }` (a `Maybe Int`: `Nothing` from a server that does
    not count) and `Table.remote model.page` (a `Remote` of the current page only);
  - `Table.query` before and after `update`: when it differs, ask the server. The search
    box and the filter fields already wait 350 ms (`searchDebounce`); a sort click and a page change
    arrive at once, so **write no debounce of your own**. Give each request a ticket and drop an
    answer that is not for the latest one;
  - `searchable` for the search box, `onRowClick` for the row that opens a drawer or a page
    (`Drawer.open ""`, and `currentRow` to mark it), `selectable` and `bulkActions` for
    "assign these 12", `exportCsv` for the download, `sortableColumns` naming the columns
    your backend can sort by;
  - a select filter (`filterSelect`) needs `filterOptions` on the column, and `filterValue`
    for stable codes: the table sees one page, so it cannot find the values itself;
  - a footer total over all matches: the column gets
    `Table.footer (\_ -> model.amountTotal)`, with the total the backend computed for the
    current query (a `ColumnAttribute`, so it goes inside the column's list);
  - in the bulk action's branch of your `update`, read `Table.selection`, not `selectedIds`:
    after "Select all N matching" it is `AllMatching { except }`, every row of the query but
    the exceptions, and `selectedIds` is `[]`. Send the query and the exceptions to the server;
  - `onRetry` for a failure with no rows to keep, and `Table.setPage 1` whenever the filter that
    you keep outside the table (a `FilterBar` rule) changed.

The view with all of it, the comparison that decides whether to ask, and the bulk action:

    import Html exposing (Html)
    import Klar.Button as Button
    import Klar.Ids as Ids
    import Klar.Remote exposing (Remote)
    import Klar.Table as Table

    type alias Order =
        { id : String, customer : String }

    inbox : (Table.Msg -> msg) -> { retry : msg, open : Order -> msg, assign : msg } -> Maybe Int -> Remote (List Order) -> Table.State String -> Html msg
    inbox toMsg on total page state =
        Table.view toMsg
            [ Table.columns
                [ Table.text (Table.columnId "id") "Order" .id [ Table.pinned ]
                , Table.text (Table.columnId "customer") "Customer" .customer [ Table.filterText ]
                ]
            , Table.server { total = total }
            , Table.remote page
            , Table.rowId Ids.string .id
            , Table.ariaLabel "Orders"
            , Table.searchable
            , Table.onRowClick on.open
            , Table.selectable
            , Table.bulkActions [ Button.view [ Button.small, Button.onClick on.assign ] "Assign" ]
            , Table.exportCsv "orders.csv"
            , Table.onRetry on.retry
            ]
            state

    -- the third part is True when the user asked for something new: ask the server
    asked : Table.Msg -> Table.State String -> ( Table.State String, Cmd Table.Msg, Bool )
    asked msg before =
        let
            ( after, cmd ) =
                Table.update msg before
        in
        ( after, cmd, Table.query after /= Table.query before )

    -- what "Assign" acts on: some ids, or every row of the query but some
    assignTarget : Table.State String -> { query : Table.Query, ids : List String, allBut : Maybe (List String) }
    assignTarget state =
        case Table.selection Ids.string state of
            Table.Selected ids ->
                { query = Table.query state, ids = ids, allBut = Nothing }

            Table.AllMatching { except } ->
                { query = Table.query state, ids = [], allBut = Just except }

**Quick path: many rows.** Tens of thousands of rows in client mode: prepare them once,
when they arrive, with `prepareRows`, keep the `Rows` in the model and give them to
`remotePrepared` instead of `remote`; add `virtual` when people read the table by scrolling.

The columns are given twice, once to `prepareRows` and once to the view:

    import Array
    import Html exposing (Html)
    import Klar.Ids as Ids
    import Klar.Locale as Locale
    import Klar.Remote exposing (Remote)
    import Klar.Table as Table

    type alias Order =
        { id : String, customer : String }

    columns : List (Table.Column Order msg)
    columns =
        [ Table.text (Table.columnId "id") "Order" .id []
        , Table.text (Table.columnId "customer") "Customer" .customer []
        ]

    prepare : List Order -> Table.Rows Order
    prepare orders =
        Table.prepareRows Locale.default columns (Array.fromList orders)

    bigTable : (Table.Msg -> msg) -> Remote (Table.Rows Order) -> Table.State String -> Html msg
    bigTable toMsg rows state =
        Table.view toMsg
            [ Table.columns columns
            , Table.remotePrepared rows
            , Table.rowId Ids.string .id
            , Table.ariaLabel "Orders"
            , Table.searchable
            , Table.virtual
            ]
            state

With 50 000 prepared rows of 7 columns and two footer sums, measured in the optimized build in
headless Chrome, from the event to two animation frames later (about 33 ms of each number is
those frames): a sort click or a page change about 40 ms, a keystroke 30 to 55 ms. When the
search keeps 37 000 of the rows, a page change or a sort click is 60 to 75 ms and a keystroke
about 55 ms, because every message goes through the matching rows once (the sums of the footers
read numbers kept per row, not the rows); with a selection in a result that large add up to 25 ms.
Everything stays under 100 ms on a desktop; a phone is several times slower. The rest of this
page is the reference.

See also [Klar.ListItem](Klar-ListItem) and
[Klar.VirtualList](Klar-VirtualList). The page controls in the footer are
[Klar.Pagination](Klar-Pagination).

A table works in one of two modes. In **client mode** you give it all the rows
and it searches, filters, sorts and paginates them itself. Only the current page
is turned into HTML. Thousands of rows are fine, and tens of thousands are too once
the rows are prepared (see "Many rows" below).

    import Klar.Button as Button
    import Klar.Ids as Ids exposing (Ids)
    import Klar.Menu as Menu
    import Klar.Remote exposing (Remote)
    import Klar.Table as Table

    -- model
    { orders : Remote (List Order)
    , table : Table.State OrderId -- Table.init "orders"
    }

    orderIds : Ids OrderId
    orderIds =
        Ids.make { toKey = OrderId.toString, fromKey = OrderId.fromString }

    customer : Table.ColumnId
    customer =
        Table.columnId "customer"

    -- update
    TableMsg m ->
        let
            ( table, cmd ) =
                Table.update m model.table
        in
        ( { model | table = table }, Cmd.map TableMsg cmd )

    -- view
    Table.view TableMsg
        [ Table.columns
            [ Table.text customer "Customer" .customer [ Table.pinned, Table.filterText ]
            , Table.text (Table.columnId "city") "City" .city [ Table.width 140, Table.filterSelect ]
            , Table.int (Table.columnId "items") "Items" .items [ Table.filterRange, Table.footerSum ]
            ]
        , Table.remote model.orders
        , Table.rowId orderIds .id
        , Table.searchable
        , Table.selectable
        , Table.bulkActions [ Button.view [ Button.small, Button.onClick DeleteSelected ] "Delete" ]
        , Table.rowActions (\order -> [ Menu.item "Open" (OpenOrder order.id) ])
        ]
        model.table

In **server mode** you give it the current page of rows and the number of rows
that match, and the table only records what the user asks for. Compare
`Table.query` before and after `update`, and fetch when it changed:

    TableMsg m ->
        let
            ( table, cmd ) =
                Table.update m model.table

            fetch =
                if Table.query table /= Table.query model.table then
                    Backend.searchOrders (Table.query table)

                else
                    Cmd.none
        in
        ( { model | table = table }, Cmd.batch [ Cmd.map TableMsg cmd, fetch ] )

    Table.view TableMsg
        [ Table.columns columns
        , Table.server { total = model.total }
        , Table.remote model.page -- Remote (List Order): the current page only
        , Table.onRetry Retry
        ]
        model.table

Text typed into the search box and the filter fields reaches `query` after a
short pause in server mode (`searchDebounce`, 350 ms by default) and at once in
client mode.

**Focusing the search box** (a "press / to search" shortcut): the box has the DOM
id `<tableId>-search`, the `init` id plus `-search`. Move focus to it with
`Klar.focus (tableId ++ "-search") NoOp`; `Table.focus` goes to the rows (the
scroll area), not to the search box.

**State.** The `State` holds what the user can change: sort, page, page size,
search, filters, selection, expanded rows, hidden columns and density. Read it
with the accessors (`query`, `selectedIds` ...) and compare before and after
`update` to react to a change; there are no out-messages. Columns, rows and
options are not part of the state, `view` gets them on every call. What is not a
state change (a row click, a row action, a bulk action, refresh, retry) is a
message of your own.

**Remote data.** `remote` takes a `Remote` ([Klar.Remote](Klar-Remote)). The table
draws the loading skeleton, the failure with a retry button and the empty state
itself; you give it the current value and the message for the retry button
(`onRetry`).

**Columns** are data: an id (unique in the table), a title and a function that
reads the cell's value from a row. The value is shown in the default cell and
used for search, sorting, CSV export and the filters. Helpers set sensible
defaults for common kinds: `text`, `link`, `int`, `maybeInt`, `float`, `date`, `maybeDate`, `dateTime`, `badge`,
`status`, `bool`, `custom` and `actions`. Column attributes such as `width`,
`pinned` or `filterText` refine them.

**Locale.** The built-in text (the search placeholder, the filter popovers, the
labels read by screen readers, the Yes and No of `bool` columns) comes from the
language of the table's `settings`: English by default, Norwegian with
`Locale.nb` ([Klar.Locale](Klar-Locale)). The locale also decides number and date formats,
the alphabetical order of text columns and the default CSV separator. Titles and
everything else you pass in are your own text.

**Layout.** The header and the totals row stay in view while the rows scroll
(`maxHeight`, `fillHeight`), the leading columns can be `pinned` and the trailing
ones `pinnedEnd` while the rest scrolls sideways, and columns keep their widths while the user pages (the layout
is fixed: `width` sets a column's width and the other columns share the rest).
Rows are single-line: long values are cut with an ellipsis and a tooltip, unless
the column is set to `wrap`.

**Keyboard.** Header buttons sort with Enter or Space (with Shift for a
multi-column sort, see `multiSort`). The header row is one tab stop too: Tab reaches
the header that last had focus (the first at the start, and again when that column
is hidden), ArrowLeft, ArrowRight, Home and End move between the visible headers in
the order they are drawn, and the filter button and resize handle of the current
header are reached by Tab from its sort button. The menu button of `columnMenu` stays
a tab stop in every header. With `columnMenu`, Alt+Shift+ArrowLeft and
Alt+Shift+ArrowRight on a header button move its column one place (as the menu's
Move items do); the button keeps the focus and the live region says where the
column is now. The rows are one tab stop, not fifty: when
rows are clickable, selectable, expandable or have a menu, Tab reaches the row
that last had focus, and from it that row's checkbox and menu button. ArrowUp,
ArrowDown, PageUp, PageDown, Home and End (also with Ctrl or Cmd, as in a grid) move
to other rows (which then get the
tab stops of their own controls), also from the row's checkbox and menu button (where
ArrowDown opens the menu), Enter opens the row (or its menu, when the row
does nothing else), Space selects it (Shift+Space, or Shift and a click on a
checkbox, the rows from the one picked last; Shift+ArrowUp and Shift+ArrowDown move
and take the next row into the selection, from the row picked last when the row with
the focus is selected, and a step back shrinks the range; Shift+Home, Shift+End,
Shift+PageUp and Shift+PageDown select the rows from there to the first row, the
last row or a screenful away, also in a table that scrolls; Ctrl+A or Cmd+A every row
of the page), ArrowRight and ArrowLeft expand and collapse it, and Shift+F10 or the menu key opens its menu; a `rowDisabled` row
only takes part in the movement. Your own keys on the focused row (`e` edits it,
Delete deletes it) are `onKey`. Controls you put in an `actions` column stay tab
stops in every row. Filter popovers and menus close with Escape, and Escape in
the search box clears it. Both use the key up (its default is prevented), so a
dialog or drawer that closes only on an Escape that nothing inside took stays open;
an Escape in the empty box is left to it. When an action removes the control that had focus (a
bulk action that deletes the selected rows takes the bulk bar with it), give the
table focus again with `focus`.

**Accessibility.** Sortable headers carry `aria-sort`, the table has
`aria-rowcount`, `aria-colcount` and, while it loads, `aria-busy`, and a polite
live region announces loading, refreshing, the range shown and the sort order (every
column of a `multiSort`: "Sorted by City, ascending, then by Total, descending.").
A table stays a plain `table`, also when its rows take focus, so that a screen
reader can read it cell by cell; a selectable row says `aria-selected`, and its
checkbox whether it is checked. With `expandedRow` the table is a `treegrid` (focus
on rows, ArrowRight and ArrowLeft expand and collapse, as in the ARIA pattern):
screen readers leave the arrow keys to the rows, the first cell of a row is its row
header, a selectable tree grid is `aria-multiselectable`, a row that can open its
details says `aria-expanded`, and the details are a row one level down.
Name the table with `ariaLabel`; the page controls in its footer are named after it
too ("Pages of Orders"), so that two tables on a page can be told apart.
`rowLabel` names a row for screen readers ("Select Ada Lovelace" on its checkbox).
In Windows high contrast the focused, selected, current and toned rows are drawn
with system colors.

**Many rows.** Client mode searches, filters and sorts inside `view`: sort keys
are made once per row, a missing sort or filter costs nothing, and only the
current page is turned into HTML. That is quick for a few thousand rows and slow
for tens of thousands, because every value is turned into text again each time. So
for many rows, make the work once, when the rows arrive, and keep the result in your
model instead of the `List`:

    import Klar.Remote as Remote

    type Msg
        = Loaded (List Order)
        | LoadFailed

    -- in update
    Loaded orders ->
        { model | orders = Remote.Loaded (Table.prepareRows locale columns (Array.fromList orders)) }

    Table.remotePrepared model.orders

The table then has, for every row, the text that the search looks in and, for every
sortable column, the rows in order, and for the columns with a footer sum their numbers.
With 50 000 rows (numbers in the head of this page) a sort click, a page change and a
keystroke stay under 100 ms including two frames, also when the search keeps most of the
rows; a page change does not sort again, but it does go through the matching rows once. Search and sorting need no other rows than
these; `rowsArray` gives the `Array` to the other parts of the page that want the
rows, such as [Klar.VirtualList](Klar-VirtualList), so that the page keeps one
collection. If the rows change (an order is edited), prepare them again.

**Paging or scrolling.** Use pages (the default) when people search, filter and
sort to find a few rows, and when a row can hold anything: details that expand, text
that wraps, a menu. Use `virtual` when people read a long table by scrolling, jump to
its end or go through it with the keyboard: only the rows in view are drawn, every
row is the height of the density, and the header and the totals stay in view. A
table pages 25 rows by default; a table that must show every row at once (a matrix of
60 people by day, a dozen warehouses) takes `unpaged`: no pages, no pagination footer,
whatever `pageSize` says. Not a large `setPageSize`, which still draws the footer. Do
not use `unpaged` for many rows (hundreds and up): it turns every row into HTML.

**A short, fixed table.** A table always has a `State` and a `Msg`, also for a handful
of rows that never change: the state holds the sort, which row and header have the tab
stop, and the column widths, so a state made in `view` would forget every click. Make
it once in `init`, keep it in the model, and route the messages of several tables
through one message of yours with one helper, so each table costs a field, not a branch:

    -- type Msg = HomeTable HomeTable Table.Msg
    type HomeTable
        = Latest
        | Overdue

    -- init: { latest = Table.init "home-latest", overdue = Table.init "home-overdue" }
    -- update:
    HomeTable which m ->
        case which of
            Latest ->
                stepTable (HomeTable Latest) m model.latest (\t -> { model | latest = t })

            Overdue ->
                stepTable (HomeTable Overdue) m model.overdue (\t -> { model | overdue = t })

    stepTable : (Table.Msg -> msg) -> Table.Msg -> Table.State id -> (Table.State id -> model) -> ( model, Cmd msg )
    stepTable toMsg m state put =
        let
            ( next, cmd ) =
                Table.update m state
        in
        ( put next, Cmd.map toMsg cmd )

    -- view: unpaged, and unsortable columns when order does not matter
    Table.view (HomeTable Latest) [ Table.columns latestColumns, Table.remote model.orders, Table.rowId Ids.string .id, Table.ariaLabel "Latest orders", Table.unpaged ] model.latest

A few things to open, with no columns to compare, are a list of
[Klar.ListItem](Klar-ListItem); the facts of one record are a
[Klar.DescriptionList](Klar-DescriptionList).

**Narrow places.** A table in a narrow card scrolls sideways, and a shadow at the
edge shows that columns are cut off. Put the columns that matter first (they can
be `pinned`), give the others a `width`, and leave out what people rarely need
with `hiddenByDefault`; with `columnChooser` they can add it.

**How many columns fit.** A column with a `width` keeps it (numbers, dates, money and
badges have one from the start, 104 to 176 pixels). The columns without one (`text`,
`link`, `custom`, and any column given a `minWidth`) share what is left in equal parts, so
the largest `minWidth` among them counts for every one: `minWidth` 180, 320 and 160 on
three columns need three times 320, not 660. When the parts would be smaller than that,
the table scrolls sideways. So give one column, the one with the long text, a `minWidth`
and every other column a `width`:

    [ Table.text (Table.columnId "title") "Title" .title [ Table.minWidth 280 ]
    , Table.text (Table.columnId "customer") "Customer" .customer [ Table.width 180 ]
    , Table.text (Table.columnId "city") "City" .city [ Table.width 120 ]
    , Table.money (Table.columnId "total") "Total" .total [ Table.footerSum ]
    ]

Next to a 232 pixel sidebar a 1280 pixel window leaves about 1000 pixels, and a table that
scrolls down (`maxHeight`, `virtual`) uses 10 of them for its scrollbar. Add up the widths
and the one `minWidth`, with 40 for `selectable`, 36 for `expandedRow` and 48 for
`rowActions`, and stay below that; put what people rarely need behind `hiddenByDefault`.
The shadow at the edge is the only hint the table gives; it does not count columns for
you.

**Resizing columns.** Add `resizable` and every column gets a handle at the right edge of
its header. People drag it with the mouse, a finger or a pen, or focus it with Tab (only
the handle of the current header is a tab stop) and use the keyboard: Left and Right change the width by 16 pixels (64 with Shift), Home
and End give the narrowest (the column's `minWidth`, or what its header needs for a
column declared narrower than that) and the widest (960 pixels) width, and Enter or a double click bring back the declared `width`. Escape during a
drag puts the width back. Dragging does not sort. The widths live in the table's
`State`, so the page can keep them with `columnWidth` and `setColumnWidth`, for
example together with the other choices of the user. A column that has no `width`
gets its first width from what it has on screen.

**The column menu.** Add `columnMenu` and every header gets a "more" button with a
menu (arrow keys, type-ahead and Escape as in any [Klar.Menu](Klar-Menu)): sort the
column ascending or descending, move it one place left or right among the visible
columns, or hide it (when it can be hidden and is not the last one shown). Only what
can be done is offered. Alt+Shift+ArrowLeft and Alt+Shift+ArrowRight on the sort or
filter button of a header move the column the same way without opening the menu.
With the mouse, a header can also be pressed and dragged to its new place (a line
shows where it lands, Escape cancels); near the left or right edge of a table wider
than its box the table scrolls sideways while the pointer stays there, so a column can
go to a place out of view (this scrolling assumes a left-to-right page; pinned columns
are physical left and right). Moving changes `columnOrder` and hiding `isColumnVisible`, so
a kept `Layout` holds both; after a hide the focus goes to the menu of the next
column.


# View

@docs view


# State

@docs State, init, Msg, update, focus

The `id` of `State id` is the type of your row ids (`State OrderId`). Declare how
it is written as a key once, as a [Klar.Ids](Klar-Ids) (`Ids.make`, or `Ids.string` and
`Ids.int`), and the selection and the expanded rows come back in your own type, with no
converting to text and back. The same `Ids` serves every other component that holds that type.

A table that never needs its row ids (no `selectable`, no `expandedRow`) can use
any type for `id`, for example `Table.State ()`.


# Sort, page, search and filters

Read these after `update` to see what the user asked for, or set them to restore
a saved view.

@docs ColumnId, columnId, columnName

@docs Query, Direction, Filter, query, setQuery, encodeQuery, queryDecoder, sort, setSort, page, setPage, pageSize, setPageSize, search, setSearch, filters, setFilter, clearFilters


# Selection

@docs Selection, selection, selectedIds, selectedCount, isSelected, select, deselect, setSelectedIds, clearSelection, dropAllMatching


# Expanded rows, columns and density

@docs expandedIds, isExpanded, expand, collapse, toggle, setExpandedIds, collapseAll, isColumnVisible, setColumnVisible, columnOrder, setColumnOrder, Pin, columnPin, setColumnPin, columnWidth, setColumnWidth, density, setDensity


# Keeping the layout

What the user made of the columns (which are shown, in what order, their widths) and the
density, as one value to keep between visits or in a saved view. The query (sort,
search, filters, page) is kept apart, with `query`.

@docs Layout, layout, setLayout, encodeLayout, layoutDecoder


# Basic attributes

@docs Attribute, columns, remote, rowId, rowLabel, server, ariaLabel, settings


# Search, filters and sorting

@docs searchable, searchPlaceholder, searchDebounce, rowFilter, activeExternalFilters, onResetFilters, multiSort, sortableColumns


# Selection and rows

@docs selectable, maxSelection, bulkActions, rowActions, rowActionsId, onRowClick, onKey, currentRow, expandedRow, rowTone, rowDisabled


# Loading and empty states

@docs onRefresh, onRetry, emptyState, noMatchState


# Toolbar and export

@docs toolbarActions, exportCsv, csvSeparator, columnChooser, densityToggle


# Pagination and layout

@docs pageSizes, rangeText, unpaged, virtual, groupBy, groupOrder, groupSubtotals, resizable, columnMenu, zebra, maxHeight, fillHeight


# Many rows

Prepared rows are made once for a list of rows that arrives or changes (see "Many
rows" at the top).

@docs Rows, prepareRows, rowsArray, remotePrepared


# Server rows as you scroll

A table over more rows than a page can hold, on a server: the table scrolls, and
asks for blocks of rows where scrolling comes to rest. Up to a million rows and
beyond (the scroll room is scaled above ten million pixels).

@docs Blocks, emptyBlocks, serverScroll, BlockRequest, blockRequests, gotBlock, retryBlocks, refreshBlocks, resetBlocks, blocksTotal


# Columns

@docs Column, text, link, int, maybeInt, float, money, date, maybeDate, dateTime, badge, status, bool, progress, trend, custom, actions


# Column layout and content

@docs ColumnAttribute, width, minWidth, alignRight, alignCenter, pinned, pinnedEnd, hiddenByDefault, alwaysVisible, wrap, noTooltip, cell, hint


# Column sorting

@docs sortText, sortNumber, sortMaybeNumber, sortDate, sortWith, unsortable


# Column search and export

@docs notSearchable, includeInSearch, exportAs, notExported


# Column filters

@docs filterText, filterSelect, filterOptions, filterValue, filterRange


# Column footers

@docs footer, footerSum, footerAverage, footerCount, footerMin, footerMax

-}

import Array exposing (Array)
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids exposing (Ids)
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Table.Blocks as Blocks
import Klar.Table.Columns as Columns
import Klar.Table.Config as Config
import Klar.Table.DomIds as DomIds
import Klar.Table.Index as Index exposing (Index)
import Klar.Table.Query as Query
import Klar.Table.Rows as Rows
import Klar.Table.Saved as Saved
import Klar.Table.Scrolling as Scrolling
import Klar.Table.Selection as Selection
import Klar.Table.State as State
import Klar.Table.Types as Types
import Klar.Table.Update as Update
import Klar.Table.View as View
import Klar.Theme as Theme exposing (Density(..), Tone)
import Time


{-| The direction of a sort: `Ascending` (A to Z, smallest or earliest first)
or `Descending`. Used in `Query` and `setSort`.
-}
type Direction
    = Ascending
    | Descending


{-| A column filter, as the user set it in the header or as you restore it with
`setFilter`.

  - `Contains text` - the column text contains `text` as one piece, ignoring case
    and accents (the search box, in contrast, looks for each word separately)
  - `OneOf values` - the value the column keeps for the row is exactly one of
    `values`, case included: its `filterValue` (a stable code) when it has one,
    otherwise its text (`"true"` or `"false"` for a `bool` column)
  - `Between from to` - the column number is within the bounds (inclusive); a
    `Nothing` bound is open. A row without a number does not match, and on a
    column that has no numbers at all every row matches. The column number is the
    one its sorting and footers use, in the unit of the column: the number of an
    `int` or `float`, whole units for `money`, the percentage from 0 to 100 for
    `progress`. A server receives the bounds in that unit.

A server-side select filter: give the column `filterOptions` (the table sees one
page only) and read the chosen codes from the `Query` to send to the backend:

    statusCodes : Table.Query -> List String
    statusCodes query =
        query.filters
            |> List.filterMap
                (\( column, filter ) ->
                    case filter of
                        Table.OneOf codes ->
                            if Table.columnName column == "status" then
                                Just codes

                            else
                                Nothing

                        _ ->
                            Nothing
                )
            |> List.concat

-}
type Filter
    = Contains String
    | OneOf (List String)
    | Between (Maybe Float) (Maybe Float)


{-| The id of a column, which sort, filters, column choices and a `Query` refer to.
Make it once with `columnId`, keep it as a value of your own, and give it to the
column and to the functions that talk about the column, so that a misspelled id
cannot happen:

    customer : Table.ColumnId
    customer =
        Table.columnId "customer"

    Table.text customer "Customer" .customer []

    Table.setSort [ ( customer, Table.Ascending ) ] state

-}
type ColumnId
    = ColumnId String


{-| Names a column. The text has to be unique in the table and has to stay the
same: a saved sort, a saved filter and a hidden column refer to it. It is also
what you send to a backend for the column (see `columnName`).
-}
columnId : String -> ColumnId
columnId arg1 =
    fromCoreColumnId (State.columnId arg1)


{-| The text a column id was made from, for a backend that sorts or filters by a
name, or for a URL.

    Table.query state |> .sort |> List.map (Tuple.first >> Table.columnName)

-}
columnName : ColumnId -> String
columnName arg1 =
    State.columnName (unwrapColumnId arg1)


{-| Everything a backend needs to produce the rows the user asked for: the
search text, the sort levels (primary first), the column filters (ordered by
column id), the page (1-based: the first page is 1, so the offset is
`(page - 1) * pageSize`) and the page size. It is plain data, so
you can compare two queries with `==` and fetch only when it changed, or keep
one in the URL or in a saved view (see `setQuery`).

On the backend, find one column's filter by its name:

    Table.query state
        |> .filters
        |> List.filter (\( column, _ ) -> Table.columnName column == "kind")
        |> List.head
        -- Just ( _, Table.OneOf codes ): the `filterValue` codes to match

-}
type alias Query =
    { search : String
    , sort : List ( ColumnId, Direction )
    , filters : List ( ColumnId, Filter )
    , page : Int
    , pageSize : Int
    }


{-| What is selected: `Selected ids`, a list of row ids, or
`AllMatching { except }`. The second only happens in server mode, after the user
chose "Select all N matching": every row that matches the current `query` is
selected, except the ids in `except` (the table cannot list rows it never
received). A new search or filter drops it, because it would then mean other
rows.

A bulk action on a server-paged table sends the selection as it is, never a
list of ids gathered page by page: `Selected ids` as the ids, `AllMatching
{ except }` as the current `query` (`encodeQuery`) with `except`, and the server
acts on every row its own filter for that query finds, minus `except`. In a
[Klar.ServerList](Klar-ServerList), `ServerList.target` gives the same two
cases with the filter bar's rule added.

-}
type Selection id
    = Selected (List id)
    | AllMatching { except : List id }


{-| What the table remembers: sort, page, page size, search, filters, selection,
expanded rows, hidden columns and density, and which popup and row are open or
focused. Make one with `init`, keep it in your model, change it with `update`
(or the setters in this module) and pass it to `view`.
-}
type State id
    = State Types.Model


{-| A table with nothing sorted, filtered or selected, on page 1 with 25 rows
per page and normal density. The `String` is a DOM id and must be unique on
the page. It is the id of the table's element and the prefix of the ids inside
it (`"orders"` gives `"orders-search"` for the search box and `"orders-bulk"` for the bulk
bar, for example), so give no dialog or field of your own such an id.
-}
init : String -> State id
init arg1 =
    fromCoreState (State.init arg1)


{-| The current request as plain data: search text, sort, filters, page and page
size. In server mode, fetch whenever it changed; in client mode you only need it
to save the table's view (see `setQuery`). The search text and the filters are
the ones in effect, so text still waiting for the debounce is not in it.
-}
query : State id -> Query
query arg1 =
    fromCoreQuery (State.query (unwrapState arg1))


{-| A query as JSON, to keep it where the application keeps its things (a saved
view, the address, a setting): `Encode.encode 0 (Table.encodeQuery q)`. The library
stores nothing itself. The object has a version, `"v": 1`, and the columns are
written by their name (`columnName`):

    {"v":1,"search":"acme","sort":[{"column":"total","descending":true}],
     "filters":[{"column":"status","oneOf":["open","late"]}],"page":1,"pageSize":25}

A filter is written as `contains` (text), `oneOf` (a list of texts) or `between`
(`[from, to]`, a missing bound is `null`).

-}
encodeQuery : Query -> Encode.Value
encodeQuery arg1 =
    Query.encodeQuery (toCoreQuery arg1)


{-| Reads what `encodeQuery` wrote. It is made for text that has been kept for a long
time or written by another version: a field that is missing takes the value of an
empty query (no search, no sort, no filters, page 1, 25 rows), a field it does not
know is ignored, a filter it does not know is left out (a restored view is better with
one filter less than not at all), and a version newer than 1 is refused, because
reading it as version 1 could be wrong. A page or page size below 1 becomes 1.

    Decode.decodeString Table.queryDecoder text

-}
queryDecoder : Decoder Query
queryDecoder =
    Decode.map fromCoreQuery Query.queryDecoder


{-| Sets the search, sort, filters, page and page size from a query, for example
one restored from the URL or a saved view. The search box and the filter
popovers show the new values; a page or page size below 1 becomes 1. Selected
rows stay selected, but an "all matching" selection (see `Selection`) is dropped
when the search or the filters change.
-}
setQuery : Query -> State id -> State id
setQuery arg1 arg2 =
    fromCoreState (State.setQuery (toCoreQuery arg1) (unwrapState arg2))


{-| The columns the table is sorted by, primary first, as column ids with a
direction. Empty when nothing is sorted.
-}
sort : State id -> List ( ColumnId, Direction )
sort arg1 =
    List.map (\( id, direction ) -> ( fromCoreColumnId id, fromCoreDirection direction )) (State.sort (unwrapState arg1))


{-| Sorts by these columns (ids and directions), primary first, and goes back to
page 1. In client mode, ids that match no column, or a column that is
`unsortable`, are ignored.
-}
setSort : List ( ColumnId, Direction ) -> State id -> State id
setSort arg1 arg2 =
    fromCoreState (State.setSort (List.map (\( id, direction ) -> ( unwrapColumnId id, toCoreDirection direction )) arg1) (unwrapState arg2))


{-| The page the user asked for, counted from 1. A page past the last one is
drawn as the last page (the footer says so, and in client mode the rows are those
of the last page), but this keeps returning the number that was asked for.
-}
page : State id -> Int
page arg1 =
    State.page (unwrapState arg1)


{-| Goes to this page. The first page is 1; smaller numbers count as 1.
-}
setPage : Int -> State id -> State id
setPage arg1 arg2 =
    fromCoreState (State.setPage arg1 (unwrapState arg2))


{-| How many rows are on a page: 25 until the user picks another size in the
footer (see `pageSizes`) or you call `setPageSize`. An `unpaged` table shows every
row whatever this says.
-}
pageSize : State id -> Int
pageSize arg1 =
    State.pageSize (unwrapState arg1)


{-| Sets how many rows are on a page (at least 1) and goes back to page 1. A size
that is not in `pageSizes` is still used and shown in the footer. To show every row
with no pages and no footer, give the view `unpaged` instead of a large size.
-}
setPageSize : Int -> State id -> State id
setPageSize arg1 arg2 =
    fromCoreState (State.setPageSize arg1 (unwrapState arg2))


{-| The search text in effect: what the user typed, trimmed, once any
`searchDebounce` has passed. Empty when there is no search.
-}
search : State id -> String
search arg1 =
    State.search (unwrapState arg1)


{-| Sets the search text. It shows in the search box, takes effect at once
(without the debounce) and goes back to page 1. A changed search drops an "all
matching" selection (see `Selection`).
-}
setSearch : String -> State id -> State id
setSearch arg1 arg2 =
    fromCoreState (State.setSearch arg1 (unwrapState arg2))


{-| The column filters in effect, as column ids with their filter, ordered by
column id. Typed text still waiting for the debounce is not included.
-}
filters : State id -> List ( ColumnId, Filter )
filters arg1 =
    List.map (\( id, filter ) -> ( fromCoreColumnId id, fromCoreFilter filter )) (State.filters (unwrapState arg1))


{-| Sets (`Just`) or removes (`Nothing`) the filter of the column with this id,
and goes back to page 1. The column's filter popover shows the new value.
-}
setFilter : ColumnId -> Maybe Filter -> State id -> State id
setFilter arg1 arg2 arg3 =
    fromCoreState (State.setFilter (unwrapColumnId arg1) (Maybe.map toCoreFilter arg2) (unwrapState arg3))


{-| Removes the search and every column filter, and goes back to page 1. Filters
that live outside the table (see `rowFilter`) are yours to clear.
-}
clearFilters : State id -> State id
clearFilters arg1 =
    fromCoreState (State.clearFilters (unwrapState arg1))


{-| The row density: `Compact`, `Normal` (the default) or `Comfortable`, from
[Klar.Theme](Klar-Theme). The user changes it with the buttons of `densityToggle`.
A table whose density was not set (or is `Normal`) follows the density of the
application (`Klar.Settings`); a `Compact` or `Comfortable` table keeps its own.
-}
density : State id -> Density
density arg1 =
    State.density (unwrapState arg1)


{-| Sets the row density, for example from a saved preference. It works whether
or not `densityToggle` is shown.
-}
setDensity : Density -> State id -> State id
setDensity arg1 arg2 =
    fromCoreState (State.setDensity arg1 (unwrapState arg2))


{-| The layout of a table: which columns the user showed or hid, their order, the
widths they gave them, the pins they chose (`columnPin`) and the density. Opaque; keep it with `encodeLayout`, put it back with
`setLayout`.
-}
type Layout
    = Layout Saved.Layout


{-| The layout the table has now.
-}
layout : State id -> Layout
layout (State model) =
    Layout (Saved.fromModel model)


{-| Puts a kept layout back. It replaces the one the table has: a column the
layout does not mention (one added since it was kept) is shown or hidden as
declared (`hiddenByDefault`), comes after the ordered ones and has its declared
width, and a column the layout
mentions but the table no longer has is ignored. The query, the selection and
the page are left alone.

    Table.setLayout saved model.table

-}
setLayout : Layout -> State id -> State id
setLayout (Layout saved) (State model) =
    State (Saved.apply saved model)


{-| A layout as JSON, to keep where the application keeps its things. The object
has a version, `"v": 1`, and the columns are written by their name
(`columnName`):

    {"v":1,"visibility":{"email":false},"order":["customer","id"],"widths":{"customer":260},"density":"compact"}

-}
encodeLayout : Layout -> Encode.Value
encodeLayout (Layout saved) =
    Saved.encode saved


{-| Reads what `encodeLayout` wrote. Like `queryDecoder` it is made for text kept a
long time: a missing field takes the table's default (every column as declared,
normal density), a field it does not know is ignored, an entry of the wrong type is
left out, a width is kept between 24 and 960 pixels, and a version newer than 1 is
refused.

    Decode.decodeString Table.layoutDecoder text

-}
layoutDecoder : Decoder Layout
layoutDecoder =
    Decode.map Layout Saved.decoder


{-| What is selected, as a `Selection`. In client mode `selectedIds` is enough; in
server mode check this one for `AllMatching`.
-}
selection : Ids id -> State id -> Selection id
selection arg1 arg2 =
    fromCoreSelection (Selection.selection arg1 (unwrapState arg2))


{-| The ids (see `rowId`) of the selected rows. After "Select all N matching" in
server mode this is empty: check `selection` for `AllMatching`.
-}
selectedIds : Ids id -> State id -> List id
selectedIds arg1 arg2 =
    Selection.selectedIds arg1 (unwrapState arg2)


{-| How many rows are selected. Pass the number of rows that match the current
query (the `total` you give to `server` when the server counts; with `serverScroll`, `blocksTotal`). It
is only used after "Select all N matching", where the count is that number minus
the exceptions, so in client mode any number will do. Without a count (`server
{ total = Nothing }`) there is no number after "Select all matching": the table
says "All matching selected", and your bulk endpoint knows how many it acted on.
-}
selectedCount : Int -> State id -> Int
selectedCount arg1 arg2 =
    Selection.selectedCount arg1 (unwrapState arg2)


{-| Is the row with this id selected? After "Select all N matching" every id
counts as selected except the exceptions.
-}
isSelected : Ids id -> id -> State id -> Bool
isSelected arg1 arg2 arg3 =
    Selection.isSelected arg1 arg2 (unwrapState arg3)


{-| Selects the rows with these ids, as their checkboxes do, and keeps the rest of
the selection. After "Select all N matching" it takes them out of the exceptions.

    Table.select orderIds failedIds model.table

-}
select : Ids id -> List id -> State id -> State id
select arg1 arg2 arg3 =
    fromCoreState (Selection.select arg1 arg2 (unwrapState arg3))


{-| Deselects the rows with these ids and keeps the rest of the selection, for
example the rows a bulk action has done its work on. After "Select all N
matching" it adds them to the exceptions.
-}
deselect : Ids id -> List id -> State id -> State id
deselect arg1 arg2 arg3 =
    fromCoreState (Selection.deselect arg1 arg2 (unwrapState arg3))


{-| Makes the selection exactly these rows, as a whole: to restore a selection, or
to keep only the rows that are still there. It also ends an "all matching"
selection. To deselect everything use `clearSelection`.
-}
setSelectedIds : Ids id -> List id -> State id -> State id
setSelectedIds arg1 arg2 arg3 =
    fromCoreState (Selection.setSelectedIds arg1 arg2 (unwrapState arg3))


{-| Deselects everything, including an "all matching" selection. Call it when a
bulk action has done its work.
-}
clearSelection : State id -> State id
clearSelection arg1 =
    fromCoreState (Selection.clearSelection (unwrapState arg1))


{-| Drops an "all matching" selection (see `Selection`) and keeps the rows that were
picked one by one. The table does it by itself when its own search or filters change; call
it when something else changes what "all matching" means, such as a filter bar next to
the table.
-}
dropAllMatching : State id -> State id
dropAllMatching arg1 =
    fromCoreState (Selection.dropAllMatching (unwrapState arg1))


{-| Moves keyboard focus to the table (its scroll area; Tab goes on to the
header from there). Use it when whatever had focus is gone: a bulk action that
removed the selected rows takes the bulk bar and its buttons with it, and focus
would fall back to the page. It does not focus the search box: for that use
`Klar.focus (tableId ++ "-search") NoOp`, where `tableId` is the id given to
`init` (`"orders"` gives `"orders-search"`).

    DeleteSelected ->
        ( { model
            | orders = withoutOrders (Table.selectedIds orderIds model.table) model.orders
            , table = Table.clearSelection model.table
          }
        , Cmd.map TableMsg (Table.focus model.table)
        )

-}
focus : State id -> Cmd Msg
focus arg1 =
    focusOf (unwrapState arg1)


{-| The ids (see `rowId`) of the rows that are expanded. Rows only expand when you
give the table an `expandedRow`.
-}
expandedIds : Ids id -> State id -> List id
expandedIds arg1 arg2 =
    State.expandedIds arg1 (unwrapState arg2)


{-| Is the row with this id expanded?
-}
isExpanded : Ids id -> id -> State id -> Bool
isExpanded arg1 arg2 arg3 =
    State.isExpanded arg1 arg2 (unwrapState arg3)


{-| Expands the row with this id, for example to open the first row when the table
appears.

    Table.expand orderIds firstOrder.id model.table

-}
expand : Ids id -> id -> State id -> State id
expand arg1 arg2 arg3 =
    fromCoreState (State.expand arg1 arg2 (unwrapState arg3))


{-| Collapses the row with this id.
-}
collapse : Ids id -> id -> State id -> State id
collapse arg1 arg2 arg3 =
    fromCoreState (State.collapse arg1 arg2 (unwrapState arg3))


{-| Toggles the details of a row (`expandedRow`), not its selection: expands the
row with this id when it is collapsed, and collapses it when it is expanded, as its
arrow button does. To toggle a selection use `select` and `deselect`.
-}
toggle : Ids id -> id -> State id -> State id
toggle arg1 arg2 arg3 =
    fromCoreState (State.toggle arg1 arg2 (unwrapState arg3))


{-| Makes these rows, and no others, the expanded ones: to restore the rows that
were open, or to expand every row (`setExpandedIds orderIds (List.map .id orders)`).
To collapse every row use `collapseAll`.
-}
setExpandedIds : Ids id -> List id -> State id -> State id
setExpandedIds arg1 arg2 arg3 =
    fromCoreState (State.setExpandedIds arg1 arg2 (unwrapState arg3))


{-| Collapses every row.
-}
collapseAll : State id -> State id
collapseAll arg1 =
    fromCoreState (State.collapseAll (unwrapState arg1))


{-| Whether the user chose to show (`Just True`) or hide (`Just False`) the
column with this id. `Nothing` means no choice yet: the column follows its
default, shown unless it is `hiddenByDefault` or the column of `groupBy`. With `setColumnVisible` this lets
you remember the user's column choices.
-}
isColumnVisible : ColumnId -> State id -> Maybe Bool
isColumnVisible arg1 arg2 =
    State.isColumnVisible (unwrapColumnId arg1) (unwrapState arg2)


{-| Records that the column with this id is shown (`True`) or hidden (`False`),
as if the user had ticked it in the column chooser. Columns that are
`alwaysVisible` ignore it, and the table always keeps at least one column on
screen.
-}
setColumnVisible : ColumnId -> Bool -> State id -> State id
setColumnVisible arg1 arg2 arg3 =
    fromCoreState (State.setColumnVisible (unwrapColumnId arg1) arg2 (unwrapState arg3))


{-| The order of the columns that was set with `setColumnOrder` (or came with a
`Layout`), by id; empty while the columns are in the order they are declared.
-}
columnOrder : State id -> List ColumnId
columnOrder arg1 =
    List.map fromCoreColumnId (State.columnOrder (unwrapState arg1))


{-| Puts the columns in this order. The columns it names come first, in its order,
and the ones it does not name follow in the order they are declared (so a column
added later shows up at the end); ids the table does not have are ignored, and an
empty list goes back to the declared order. The column chooser and the CSV export
follow the same order. Pinned columns stay pinned only while they lead (or trail)
in it.

    model.table
        |> Table.setColumnOrder [ Table.columnId "total", Table.columnId "customer" ]

-}
setColumnOrder : List ColumnId -> State id -> State id
setColumnOrder arg1 arg2 =
    fromCoreState (State.setColumnOrder (List.map unwrapColumnId arg1) (unwrapState arg2))


{-| Where the user pinned a column: `PinStart` (it stays in view at the start while the
rest scrolls), `PinEnd` (at the end) or `Unpinned` (it scrolls, even if it was declared
`pinned`). `Unpinned` exists only to override a declared `pinned` or `pinnedEnd`; the
column menu stores no pin that equals the declared one. Set by the column menu (see `columnMenu`), which also moves the column to the
edge of its group in `columnOrder`.
-}
type Pin
    = PinStart
    | PinEnd
    | Unpinned


{-| The pin the user chose for the column with this id, or `Nothing` when its declared
`pinned` or `pinnedEnd` applies. Keep it with `setColumnPin`, or with a `Layout`.
-}
columnPin : ColumnId -> State id -> Maybe Pin
columnPin arg1 arg2 =
    Maybe.map fromCorePin (State.columnPin (unwrapColumnId arg1) (unwrapState arg2))


{-| Pins a column over what it declared (`Just PinStart`, `Just PinEnd`; `Just Unpinned`
lets a declared pin scroll) or goes back to the declared pin (`Nothing`). It only sets
the pin: a column that is pinned and does not lead (or trail) the visible columns is
drawn at the edge of its group all the same.
-}
setColumnPin : ColumnId -> Maybe Pin -> State id -> State id
setColumnPin arg1 arg2 arg3 =
    fromCoreState (State.setColumnPin (unwrapColumnId arg1) (Maybe.map toCorePin arg2) (unwrapState arg3))


{-| The width in pixels that the user gave the column with this id by resizing it
(see `resizable`), or `Nothing` when it has its declared width. Keep it with
`setColumnWidth` to remember the user's column widths.
-}
columnWidth : ColumnId -> State id -> Maybe Int
columnWidth arg1 arg2 =
    State.columnWidth (unwrapColumnId arg1) (unwrapState arg2)


{-| Sets the width of the column with this id, as if the user had resized it, or
brings back its declared width with `Nothing`. The width is kept between 24 and
960 pixels, and the table draws a column no narrower than its `minWidth` (or, for
a column declared narrower, what its header needs).
-}
setColumnWidth : ColumnId -> Maybe Int -> State id -> State id
setColumnWidth arg1 arg2 arg3 =
    fromCoreState (State.setColumnWidth (unwrapColumnId arg1) arg2 (unwrapState arg3))


{-| A message from the table's own controls: sorting, paging, typing in a filter,
opening a popup and so on. You never make one. Give `view` a constructor of your
own that wraps it (`TableMsg`), and hand the `m` in `TableMsg m` to `update`.

A message carries the id of the table that sent it, and `update` ignores one for
another id: a message of an older table on the same page (a timer, a popup's
focus) leaves a new one with another id alone.

-}
type Msg
    = Msg Types.Addressed


{-| Applies a message from the table to its state. The `Cmd` moves keyboard
focus (into a popup, back to its button), runs the timer behind the search
debounce and saves the file of the CSV export, so map it back with your own
constructor: `Cmd.map TableMsg cmd`.
-}
update : Msg -> State id -> ( State id, Cmd Msg )
update arg1 arg2 =
    Tuple.mapBoth fromCoreState (Cmd.map Msg) (Update.receive (unwrapMsg arg1) (unwrapState arg2))


{-| One column of the table. Make it with `text`, `int`, `maybeInt`, `float`, `date`,
`maybeDate`, `dateTime`, `badge`, `status`, `bool`, `custom` or `actions`, and give a list of
them to `columns`.
-}
type Column row msg
    = Column (Types.ColumnConfig row msg)


{-| A setting of one column. Make them with the functions below and pass a list
as the last argument of `text`, `int` and the other column helpers; later
attributes win over earlier ones.
-}
type ColumnAttribute row msg
    = ColumnAttribute (Types.ColumnConfig row msg -> Types.ColumnConfig row msg)


{-| A text column: `Table.text (Table.columnId "customer") "Customer" .customer []` takes the
column id (unique in the table), the title for the header and a function that
reads the text from a row.

The text is searched, sorted alphabetically (in the order of the language of
the table's `settings`), exported to CSV and highlighted where it matches the search. A long
text is cut with an ellipsis and a tooltip, a blank one is shown as a dash and
sorts last, and the column is at least 120 pixels wide (see `minWidth`).

-}
text : ColumnId -> String -> (row -> String) -> List (ColumnAttribute row msg) -> Column row msg
text arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.text (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| A text column whose cell is a link: a real `<a href>`, so it opens in a new tab
with Ctrl or Cmd and a middle click, shows its address on hover and is announced as
a link. `text` is what the cell shows; `target` is where it leads, a `Link.Target`
made with `Link.internal`, `Link.external` or `Link.download`
([Klar.Link](Klar-Link)), so an address from the data cannot lead somewhere else.

    import Klar.Link as Link
    import Klar.Table as Table

    type alias Order =
        { id : String, customer : String }

    orderColumn : Table.Column Order msg
    orderColumn =
        Table.link (Table.columnId "id")
            "Order"
            { text = .id, target = \order -> Link.internal ("/orders/" ++ order.id) }
            [ Table.pinned ]

The link is drawn as `Link.view [ Link.standalone ]` draws it (underlined under the
pointer, no visited color); a page on another site opens in a new tab, with the
arrow icon and "(opens in a new tab)" for screen readers in the language of the
table's `settings`.

Apart from the cell it is a `text` column: the text is searched (and highlighted
in the link), sorted alphabetically, filtered with `filterText` or `filterSelect`
and exported to CSV, with no `sortText` or `exportAs` of your own. A blank text is
a dash with no link. `cell` replaces the link with your own HTML: for a cell of
your own that is also a link, use `text` with `cell`. A `rowDisabled` row keeps
its link: following it changes nothing.

**A row that opens a page.** Give the table a link column instead of an
`onRowClick` that pushes a URL: the link is what keyboard and screen reader users
reach and what the browser can open in a new tab. The link is a control of its row:
a click on it never sends `onRowClick` (keep `onRowClick` for a row that opens a
drawer). When the rows take focus (they are clickable, selectable or have a menu),
the link of the row with the focus is a tab stop, as its checkbox and menu button
are: ArrowUp, ArrowDown, Home, End, PageUp and PageDown on it move to another row
(with Shift in a selectable table they also select), Enter follows the link, and
Space and the menu key are left to the browser (the menu key opens the browser's
menu of the link, not the row's). Otherwise every link is a tab stop, as on any page.

-}
link : ColumnId -> String -> { text : row -> String, target : row -> Link.Target } -> List (ColumnAttribute row msg) -> Column row msg
link arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.link (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| A whole number: `Table.int (Table.columnId "items") "Items" .items []`. It is right-aligned
with tabular digits and thousands separators (`1,234` in English), sorted
numerically, exported as a plain number and 104 pixels wide (see `width`). It
supports `filterRange`, `footerSum` and `footerAverage`, and the search box
skips it unless you add `includeInSearch`. For a number that may be missing use
`maybeInt`.
-}
int : ColumnId -> String -> (row -> Int) -> List (ColumnAttribute row msg) -> Column row msg
int arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.int (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| Like `int`, for a whole number that may be missing: a score not given yet, a stock not
counted. `Nothing` is shown as a dash and sorts last, whichever way the column is sorted;
it is an empty field in the CSV export, no `filterRange` finds it, and the footer leaves it
out (`footerAverage` divides by the rows that have a number).

    import Klar.Table as Table

    type alias Applicant =
        { name : String, score : Maybe Int }

    scoreColumn : Table.Column Applicant msg
    scoreColumn =
        Table.maybeInt (Table.columnId "score") "Score" .score [ Table.filterRange, Table.footerAverage ]

There is no such form of `float` and `money`. For a missing decimal number, or a number
with a unit, use `text` with the text you want (empty for none, which is shown as a dash)
and the number to sort, filter and add up by:

    import Klar.Format as Format
    import Klar.Locale exposing (Locale)
    import Klar.Table as Table

    weightColumn : Locale -> Table.Column { a | weight : Maybe Float } msg
    weightColumn locale =
        Table.text (Table.columnId "weight")
            "Weight (kg)"
            (.weight >> Maybe.map (Format.decimal locale 1) >> Maybe.withDefault "")
            [ Table.alignRight, Table.sortMaybeNumber .weight, Table.notSearchable ]

-}
maybeInt : ColumnId -> String -> (row -> Maybe Int) -> List (ColumnAttribute row msg) -> Column row msg
maybeInt arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.maybeInt (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| A decimal number with a fixed count of decimals:
`Table.float (Table.columnId "weight") "Weight (kg)" 1 .weight []`. The `Int` is the number of
decimals shown (also in filter hints and footers). It is like `int` otherwise,
but 112 pixels wide, and the CSV export keeps the decimals with the locale's
decimal separator and no thousands separator, so a spreadsheet reads a number.
-}
float : ColumnId -> String -> Int -> (row -> Float) -> List (ColumnAttribute row msg) -> Column row msg
float arg1 arg2 arg3 arg4 arg5 =
    fromCoreColumn (Columns.float (unwrapColumnId arg1) arg2 arg3 arg4 (List.map unwrapColumnAttribute arg5))


{-| An amount of money ([Klar.Money](Klar-Money)), exact to the minor unit:
`Table.money (Table.columnId "total") "Total" .total []`. It is shown with its
currency code in the format of the locale of the table's `settings` (`NOK 1,234.50` in English,
`1 234,50 NOK` in Norwegian), right-aligned with tabular digits and 144 pixels wide,
which holds seven digits before the decimals (`−NOK 6,952,620.35`); give larger amounts a `width`.

It sorts by amount, `filterRange` filters by the amount in whole units of the
currency (100 is 100 kroner), and the CSV export writes the plain amount with the
locale's decimal separator (`1234.50`, `1234,50`). Sorting and the range filter
compare the amounts without their currency, so they are meant for a column of one
currency: in a column of several, 100 EUR and 100 NOK sort as equal. `footerSum`
and `footerAverage` add the amounts exactly, as `Money` and not as `Float`, with one
total for each currency in the order of their codes when the column holds several
(`EUR 300.00 · NOK 1,250.00`); prepared rows (`remotePrepared`) work them out once.
The search box skips it unless you add `includeInSearch`. Use it instead of `float`
for every amount of money.

**An amount that arrives as minor units** (`"balance": 123450`) becomes a `Money` where
the row is decoded, never per row in the column: decode it with
`Money.minorDecoder`, keep the `Money` in the row and give the column the field. The
decoder fails on a number outside the exact range, so there is no `Maybe` left to
handle, and `Money.encodeMinor` writes it back.

    import Json.Decode as Decode exposing (Decoder)
    import Klar.Money as Money exposing (Money)
    import Klar.Table as Table

    type alias Account =
        { code : String, balance : Money }

    accountDecoder : Decoder Account
    accountDecoder =
        Decode.map2 Account
            (Decode.field "code" Decode.string)
            (Decode.field "balance" (Money.minorDecoder Money.nok))

    balanceColumn : Table.Column Account msg
    balanceColumn =
        Table.money (Table.columnId "balance") "Balance" .balance [ Table.footerSum ]

    -- when each row carries its own currency code, read the code first
    amountIn : String -> Decoder Money
    amountIn field =
        Decode.field "currency" Decode.string
            |> Decode.andThen
                (\code ->
                    case Money.currency code of
                        Just cur ->
                            Decode.field field (Money.minorDecoder cur)

                        Nothing ->
                            Decode.fail ("Unknown currency: " ++ code)
                )

Never show amounts with `Table.text` and a formatted string: that column sorts as text
(`900.00` after `1,000.00`), is not right-aligned, has no footer sums and exports the
formatted text instead of a number.

-}
money : ColumnId -> String -> (row -> Money) -> List (ColumnAttribute row msg) -> Column row msg
money arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.money (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| A calendar date ([Klar.Date](Klar-Date)), sorted by date and shown as
`2026-10-20` in English or `20.10.2026` in Norwegian. The language is the one of
`Table.settings`: without that attribute the table is English, so a Norwegian
application must pass `Table.settings model.settings` (as for `dateTime`). For a date
that may be missing use `maybeDate`.

    Table.date (Table.columnId "shipped") "Shipped" .shippedOn []

This is the short form, for a column of dates. `InlineEdit.date` shows `20 October 2026`:
in a table where one date column is edited in place, show the others in the same form
with `cell`, and give the column room:

    Table.date (Table.columnId "created")
        "Created"
        .createdOn
        [ Table.cell (\order -> Html.text (Format.dateLong (Settings.locale model.settings) order.createdOn))
        , Table.width 160
        ]

-}
date : ColumnId -> String -> (row -> Date) -> List (ColumnAttribute row msg) -> Column row msg
date arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.date (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| Like `date`, for a date that may be missing: `Nothing` is shown as a dash
and sorts last, whichever way the column is sorted. The date is in the short form (see
`date` for the long one).
-}
maybeDate : ColumnId -> String -> (row -> Maybe Date) -> List (ColumnAttribute row msg) -> Column row msg
maybeDate arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.maybeDate (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| A moment (a `Time.Posix`), such as when an order was placed, shown with its
date and time in the language and the time zone of the table's `settings`, as
`Settings.dateTime` writes it: `2026-10-20 16:05` in English, `20.10.2026 16:05` in
Norwegian. Until the settings have a zone (`Settings.withZone`) the time is in UTC
and ends in " UTC", so a missing zone is seen at once.

    Table.dateTime (Table.columnId "placed") "Placed" .placedAt []

It sorts by the moment itself, not by its text, and the CSV export writes it as
ISO 8601 in UTC to the millisecond (`2026-10-20T14:05:00.000Z`, `Date.posixToIso`),
which a spreadsheet or `Date.posixFromIso` reads back whatever the zone. The search
box and `filterText` look in the text shown, so "16:05" or "20.10" finds it. It has
no number, so `filterRange`, `footerMin` and `footerMax` do nothing on it (as on `date`):
filter it with `filterText`. The column is 176 pixels wide, with tabular digits.

A timestamp that arrives as text becomes a `Time.Posix` where the row is decoded,
with `Date.posixFromIso` ([Klar.Date](Klar-Date)). For a day without a time, use
`date`. There is no "5 minutes ago" form: a table of records shows the exact moment,
which stays the same while the page is open and sorts, searches and exports as it reads.

-}
dateTime : ColumnId -> String -> (row -> Time.Posix) -> List (ColumnAttribute row msg) -> Column row msg
dateTime arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.dateTime (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| A tone ([Klar.Theme](Klar-Theme)) and a label, shown as a
[Klar.Badge](Klar-Badge). The label is the text used for search, sorting, export
and `filterSelect`; the column is 124 pixels wide. Same arguments as `status`: `badge`
draws a pill, `status` a quieter dot and text.

    Table.badge (Table.columnId "status")
        "Status"
        (\order -> ( statusTone order.status, statusLabel order.status ))
        [ Table.filterSelect ]

-}
badge : ColumnId -> String -> (row -> ( Tone, String )) -> List (ColumnAttribute row msg) -> Column row msg
badge arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.badge (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| Like `badge`, but drawn as a colored dot and text (`Badge.status` in
[Klar.Badge](Klar-Badge)), which is quieter in dense tables.
-}
status : ColumnId -> String -> (row -> ( Tone, String )) -> List (ColumnAttribute row msg) -> Column row msg
status arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.status (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| A yes / no column: a check mark for yes and a dash for no. The words ("Yes"
and "No" in English) are what screen readers hear and what search, sorting,
export and `filterSelect` use.

When the user picks values in the `filterSelect` of this column, the table
stores them as the words `"true"` and `"false"` whatever the locale, so that a
saved filter still matches when the language changes, and so that a backend can
read a server-mode `Query` without knowing the language. A `Filter` you read from
`filters` or `query` therefore holds those words, while `setFilter` also accepts
the words of either language ("Yes", "Ja").

-}
bool : ColumnId -> String -> (row -> Bool) -> List (ColumnAttribute row msg) -> Column row msg
bool arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.bool (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| A percentage from 0 to 100 (a task done, a fill rate, a stock level), the
same unit as `Progress.value`, drawn as a small [Klar.Progress](Klar-Progress)
bar with its text beside it: `Table.progress (Table.columnId "fill") "Fill rate" .fillPercent []`.
A share from 0 to 1 is multiplied by 100 where the row is made.

A number below 0 or above 100 is clamped (an infinity too), and NaN is no value: a
dash that sorts last whichever way the column is sorted. The text is rounded down
as `Klar.Progress` rounds it (99.6 reads "99%"), in the format of the language of
the table's `settings` ("62%", "62 %"). The bar is hidden from screen readers,
which read the text, and keeps an outline in Windows high contrast.

The column is 160 pixels wide (see `width`) and sorts by the number. That same
percentage is the column's number for `filterRange` (bounds shown with the percent
sign) and the footers, and the value of the CSV export, a plain number with up to
two decimals (`62.5` in English, `62,5` in Norwegian). `footerMin` and `footerMax`
are rounded down like the cells, `footerAverage` has one decimal ("Average 61.3%"),
and `footerSum` is ignored (a sum of percentages means nothing). The search box
skips the column unless you add `includeInSearch`. For a number that is not a
percentage of a whole, use `float`.

-}
progress : ColumnId -> String -> (row -> Float) -> List (ColumnAttribute row msg) -> Column row msg
progress arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.progress (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| A small trend line of each row's numbers, drawn by `Chart.sparkline`
([Klar.Chart](Klar-Chart)): `Table.trend (Table.columnId "orders7d") "Orders, 7 days" .ordersPerDay []`.
It is meant for a short series, about 7 to 30 numbers a row; thin a longer one
before it goes into the row.

Screen readers hear "Trend" and a summary of the numbers ("Trend: 7 points, low
3, high 12, from 3 to 12") in the language of the table's `settings`, after the
column header that says what it shows. NaN and infinities are left out, and a row
with fewer than two numbers shows a dash (as `Stat.trend` draws no line). The cell
is drawn again only when the row's list changes, so keep the list in the row
rather than building it in `view`.

The column is 120 pixels wide, is neither sorted nor searched (sort it by a number
of your own with `sortNumber`), and the CSV export writes the numbers separated by
spaces (`3 5 4 8`, with the locale's decimal separator).

-}
trend : ColumnId -> String -> (row -> List Float) -> List (ColumnAttribute row msg) -> Column row msg
trend arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.trend (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| A column with your own HTML and no text: `render` draws the cell. Without
text the column is not searched, sorted or exported; turn sorting back on with
`sortText`, `sortNumber`, `sortMaybeNumber`, `sortDate` or `sortWith`, and export
with `exportAs`. For a custom look with a text behind it, use `text` with `cell`
instead.

    Table.custom (Table.columnId "progress") "Progress" viewProgress [ Table.sortNumber .progress ]

-}
custom : ColumnId -> String -> (row -> Html msg) -> List (ColumnAttribute row msg) -> Column row msg
custom arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.custom (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| Inline controls for each row, such as small icon buttons or links: `render`
returns the elements of one cell. Clicks inside never trigger `onRowClick`, and
the title is only read by screen readers. For a "more" menu use `rowActions`
instead: its button is one tab stop for the whole table, while controls you draw
here are a tab stop in every row (keep them few).

The column is 96 pixels wide, room for one short text button or two icon buttons, and
what does not fit is cut off. Two or more text buttons need a `width` of their own:
about 220 for two small ones ("Approve", "Send back").

    Table.actions (Table.columnId "decide")
        "Decide"
        (\order ->
            [ Button.view [ Button.small, Button.onClick (Approve order.id) ] "Approve"
            , Button.view [ Button.small, Button.onClick (SendBack order.id) ] "Send back"
            ]
        )
        [ Table.width 220 ]

One icon button:

    Table.actions (Table.columnId "open")
        "Open"
        (\order ->
            [ Button.iconOnly
                [ Button.ghost, Button.small, Button.onClick (OpenOrder order.id) ]
                Icon.externalLink
                "Open order"
            ]
        )
        []

-}
actions : ColumnId -> String -> (row -> List (Html msg)) -> List (ColumnAttribute row msg) -> Column row msg
actions arg1 arg2 arg3 arg4 =
    fromCoreColumn (Columns.actions (unwrapColumnId arg1) arg2 arg3 (List.map unwrapColumnAttribute arg4))


{-| A fixed width in pixels (at least 24). Columns without a width share the
space that is left in equal parts (see "How many columns fit" at the top). A fixed
column is never narrower than its header needs, so the title is not cut.
-}
width : Int -> ColumnAttribute row msg
width arg1 =
    fromCoreColumnAttribute (Columns.width arg1)


{-| The column shares the remaining space but never gets narrower than this many
pixels (at least 24); the table scrolls sideways instead. The default is 120.
The columns that share get equal parts, so the largest `minWidth` counts for all of
them: use it on one column and give the others a `width`.
It also replaces a fixed width, such as the one `int`, `date` and `badge`
columns start with.
-}
minWidth : Int -> ColumnAttribute row msg
minWidth arg1 =
    fromCoreColumnAttribute (Columns.minWidth arg1)


{-| Aligns the header and the cells of the column to the right, as numbers
should be. Columns start left-aligned, except `int`, `float` and `actions`,
which are right-aligned.
-}
alignRight : ColumnAttribute row msg
alignRight =
    fromCoreColumnAttribute Columns.alignRight


{-| Centers the header and the cells of the column. A `bool` column starts
centered.
-}
alignCenter : ColumnAttribute row msg
alignCenter =
    fromCoreColumnAttribute Columns.alignCenter


{-| Keeps the column at the start while the table scrolls sideways. The
leading visible columns that are `pinned` stay, and the selection and expand
columns, if there are any, stay with them; a pinned column after one that
scrolls scrolls too. When more than one column is pinned, every one but the
last keeps its `width` (or its minimum) instead of sharing the free space,
so that they sit exactly side by side. At least one column is always left to
scroll: if every visible column is pinned, the last one scrolls.

In a narrow table (a phone, a side panel) pinned columns scroll with the rest,
or there would be no room left for the others.

-}
pinned : ColumnAttribute row msg
pinned =
    fromCoreColumnAttribute Columns.pinned


{-| Keeps the column at the end while the table scrolls sideways, next to the
row menu if there is one: a status or a total people need beside every row.
The trailing visible columns that are `pinnedEnd` stay, as with [`pinned`](#pinned)
at the start (every one but the first keeps its width), and at least one column is
always left to scroll between the two: if the run would take every column that is
not pinned at the start, its first column scrolls.
A column is either `pinned` or `pinnedEnd`: the last one given wins.

    Table.view TableMsg
        [ Table.columns
            [ Table.text customer "Customer" .customer [ Table.pinned ]
            , Table.text city "City" .city []
            , Table.money total "Total" .total [ Table.pinnedEnd ]
            ]
        ]
        model.table

-}
pinnedEnd : ColumnAttribute row msg
pinnedEnd =
    fromCoreColumnAttribute Columns.pinnedEnd


{-| The column starts hidden. The user can show it in the column chooser (see
`columnChooser`), and you can with `setColumnVisible`. The column of `groupBy`
does not need it: it is hidden while the table is grouped by it.
-}
hiddenByDefault : ColumnAttribute row msg
hiddenByDefault =
    fromCoreColumnAttribute Columns.hiddenByDefault


{-| The user cannot hide the column: its checkbox in the column chooser is
disabled. It also cancels `hiddenByDefault`.
-}
alwaysVisible : ColumnAttribute row msg
alwaysVisible =
    fromCoreColumnAttribute Columns.alwaysVisible


{-| Long values wrap onto more lines instead of being cut, so the row grows. There
is no tooltip then, as the whole value is visible. A cell with an editor in it
([Klar.InlineEdit](Klar-InlineEdit)) needs it too: without it the message under the field
is cut.
-}
wrap : ColumnAttribute row msg
wrap =
    fromCoreColumnAttribute Columns.wrap


{-| Turns off the tooltip (the `title` attribute) that shows the full value of a
cell whose text is cut off.
-}
noTooltip : ColumnAttribute row msg
noTooltip =
    fromCoreColumnAttribute Columns.noTooltip


{-| Draws the cell yourself. The text accessor of the column is still used for
search, sorting, export and filters, but a match is no longer highlighted in the
cell, and there is no tooltip.

    Table.text (Table.columnId "customer") "Customer" .customer [ Table.cell viewCustomer ]

For a cell that is a link to the row's page, use `link`.

-}
cell : (row -> Html msg) -> ColumnAttribute row msg
cell arg1 =
    fromCoreColumnAttribute (Columns.cell arg1)


{-| A short explanation of the column, shown as a tooltip on the header. It
replaces the default tooltip ("Click to sort").
-}
hint : String -> ColumnAttribute row msg
hint arg1 =
    fromCoreColumnAttribute (Columns.hint arg1)


{-| Sorts alphabetically (in the order of the language of the table's `settings`) by another text
than the one shown.
-}
sortText : (row -> String) -> ColumnAttribute row msg
sortText arg1 =
    fromCoreColumnAttribute (Columns.sortText arg1)


{-| Sorts by a number instead of the text. The number also makes `filterRange`,
`footerSum` and `footerAverage` work on a column that shows text.
-}
sortNumber : (row -> Float) -> ColumnAttribute row msg
sortNumber arg1 =
    fromCoreColumnAttribute (Columns.sortNumber arg1)


{-| Like `sortNumber`, for a number that may be missing: rows with `Nothing` go
last, whichever way the column is sorted.
-}
sortMaybeNumber : (row -> Maybe Float) -> ColumnAttribute row msg
sortMaybeNumber arg1 =
    fromCoreColumnAttribute (Columns.sortMaybeNumber arg1)


{-| Sorts by a date instead of the text, for example when the column shows a
date in your own format.

    Table.text (Table.columnId "due") "Due" .dueText [ Table.sortDate .dueDate ]

-}
sortDate : (row -> Date) -> ColumnAttribute row msg
sortDate arg1 =
    fromCoreColumnAttribute (Columns.sortDate arg1)


{-| Sorts with your own comparison, written for the ascending order; the table
reverses it for `Descending`. Rows that compare equal keep their order.

    Table.text (Table.columnId "size") "Size" .sizeLabel [ Table.sortWith (\a b -> compare a.sizeRank b.sizeRank) ]

-}
sortWith : (row -> row -> Order) -> ColumnAttribute row msg
sortWith arg1 =
    fromCoreColumnAttribute (Columns.sortWith arg1)


{-| Turns sorting off for the column: its header is a plain title instead of a
button, and a sort on it given with `setQuery` or `setSort` is not applied and is
dropped from the state by the table's next message (see `sortableColumns`). When only a
few columns sort (a backend with a short list of sort keys), name those with the
table's `sortableColumns` instead of marking every other one. Where both are given,
`unsortable` wins: a column named in `sortableColumns` and marked `unsortable` does not
sort.
-}
unsortable : ColumnAttribute row msg
unsortable =
    fromCoreColumnAttribute Columns.unsortable


{-| The search box skips this column.
-}
notSearchable : ColumnAttribute row msg
notSearchable =
    fromCoreColumnAttribute Columns.notSearchable


{-| The search box looks in this column. Text, date, date and time, badge, status and yes / no
columns are searched by default; number columns are not (searching "42" rarely
means an item count). Only visible columns are searched, except the column
the table is grouped by (`groupBy`, client mode), which is hidden while grouped and
still searched.
-}
includeInSearch : ColumnAttribute row msg
includeInSearch =
    fromCoreColumnAttribute Columns.includeInSearch


{-| The value written to the CSV export, when it should differ from the text
shown. It also puts a column in the export that would be left out otherwise,
such as a `custom` column.
-}
exportAs : (row -> String) -> ColumnAttribute row msg
exportAs arg1 =
    fromCoreColumnAttribute (Columns.exportAs arg1)


{-| Leaves the column out of the CSV export (see `exportCsv`).
-}
notExported : ColumnAttribute row msg
notExported =
    fromCoreColumnAttribute Columns.notExported


{-| Adds a "contains" text filter to the column: a filter button in the header
opens a popover with an input. Case and accents are ignored.
-}
filterText : ColumnAttribute row msg
filterText =
    fromCoreColumnAttribute Columns.filterText


{-| Adds a filter in the header where the user picks values with checkboxes. In
client mode the values are the distinct, non-blank texts of the column in all
rows, in the alphabetical order of the locale, each with the number of rows it
would add given the other filters and the search. In server mode the table only
sees one page, so without `filterOptions` it offers just the values on the
current page, with no counts. A search box appears above the values when there
are more than eight.
-}
filterSelect : ColumnAttribute row msg
filterSelect =
    fromCoreColumnAttribute Columns.filterSelect


{-| The values offered by `filterSelect`, in this order, instead of the ones found
in the rows (client mode still counts the rows of each), each with the label the
user sees. The `value` is what the filter keeps and what a `Query` carries: the
column's `filterValue` of the rows it should match, or the column's text when the
column has none. A chosen value that is not in the list stays in it. It also
turns the select filter on, so `filterSelect` is not needed next to it. In server
mode, give the options: the table only sees one page.

    Table.badge (Table.columnId "status")
        "Status"
        statusBadge
        [ Table.filterValue (.status >> statusCode)
        , Table.filterOptions (List.map (\s -> { value = statusCode s, label = statusLabel s }) allStatuses)
        ]

-}
filterOptions : List { value : String, label : String } -> ColumnAttribute row msg
filterOptions arg1 =
    fromCoreColumnAttribute (Columns.filterOptions arg1)


{-| The stable value that a select filter keeps for a row, instead of the text the
column shows: a code such as `"shipped"` for a row shown as "Shipped" in English
and "Sendt" in Norwegian. The filter, a saved view and the `Query` you send to a
backend then hold codes, which stay right when the language or a label changes and
tell two values with the same label apart. The filter popover still shows the
labels (the column's text, or the labels of `filterOptions`). Without it a select
filter keeps the column's text, and a yes / no column keeps `"true"` and
`"false"`.

    Table.filterValue (.status >> statusCode)

-}
filterValue : (row -> String) -> ColumnAttribute row msg
filterValue arg1 =
    fromCoreColumnAttribute (Columns.filterValue arg1)


{-| Adds a from / to number filter to the column; either bound can be left
empty. It needs a number column (`int`, `float`) or `sortNumber`; on a column
without numbers there is no filter button. The bounds are read in the table's
locale, as `NumberInput.parse` reads them: Norwegian `10.000` (ten, or ten
thousand?) is refused with a text that says how to write it, and a bound set with
`setQuery` or `setFilter` is shown with the locale's decimal separator. The
bounds are the column's number, the one its sorting and footers use (see `Between`):
the percentage from 0 to 100 on a `progress` column, shown with the percent sign.
-}
filterRange : ColumnAttribute row msg
filterRange =
    fromCoreColumnAttribute Columns.filterRange


{-| A footer value computed from the rows: all rows that match the search and
filters in client mode, the current page in server mode. The footer row shows
when any visible column has a footer value and there are rows.

    Table.int (Table.columnId "items") "Items" .items [ Table.footer (\orders -> String.fromInt (List.length orders) ++ " orders") ]

In server mode the function only ever gets the rows of the page, but it may ignore
them: keep the total over all matching rows (as the backend computed it for the
current query) in your model and return it, as in `Table.footer (\_ -> model.amountTotal)`.
With `ServerList` use `ServerList.setTotals` and `ServerList.totals` (recipe 20 in
`website/RECIPES.md`).

-}
footer : (List row -> String) -> ColumnAttribute row msg
footer arg1 =
    fromCoreColumnAttribute (Columns.footer arg1)


{-| The sum of a number column in the footer, as in "Sum 12,345". It adds up the
same rows as `footer`.

A total is never cut. When the word and the value do not fit beside each other, the
footer puts the word on a line above the value. A group or subtotal row (`groupBy`,
`groupSubtotals`) always shows the value alone (a screen reader still reads the word). A value
wider than the column goes over more lines: give the column a `width` then. This holds for
every footer.

The one exception is a group or subtotal row of a table with `virtual`, where every row has
the same height: a value that needs more than two lines there (three currencies in a narrow
column, a long text of `footer`) ends in "…". Set a `width` that holds it in two lines.

-}
footerSum : ColumnAttribute row msg
footerSum =
    fromCoreColumnAttribute Columns.footerSum


{-| The average of a number column in the footer, as in "Avg 51.2". It is written
with the decimals of the column (one at least, so an average of whole numbers is
not rounded to a whole number): cents stay cents in a money column. It averages
the same rows as `footer`; a dash is shown when there is nothing to average.
-}
footerAverage : ColumnAttribute row msg
footerAverage =
    fromCoreColumnAttribute Columns.footerAverage


{-| The number of rows that have a value in this column, as in "Count 42". In a
number or money column that is the rows with a number or an amount, in a text
column the rows whose text is not empty. It counts the same rows as `footer`.
-}
footerCount : ColumnAttribute row msg
footerCount =
    fromCoreColumnAttribute Columns.footerCount


{-| The smallest value of a number or money column in the footer, as in "Min 3".
A money column shows the smallest amount of each currency, compared exactly as
`Money` and not as `Float`, as `EUR 1.00 · NOK 5.00`. It uses the same rows as
`footer`. It applies to number and money columns only: a text column shows a dash.
-}
footerMin : ColumnAttribute row msg
footerMin =
    fromCoreColumnAttribute Columns.footerMin


{-| The largest value of a number or money column in the footer, as in "Max 90".
It works like `footerMin`: exact per currency for money, and a dash in a text
column.
-}
footerMax : ColumnAttribute row msg
footerMax =
    fromCoreColumnAttribute Columns.footerMax


{-| A setting of the table as a whole (`columns`, `remote`, `searchable` ...). Make
them with the functions below and pass a list to `view`; later attributes win
over earlier ones.
-}
type Attribute id row msg
    = Attribute (Types.Config row msg -> Types.Config row msg)


{-| The columns of the table, left to right. Make them with `text`, `int`, `maybeInt`,
`float`, `date`, `maybeDate`, `dateTime`, `badge`, `status`, `bool`, `custom` and `actions`.
Column ids must be unique and stay the same: sort, filters, hidden columns and
the `Query` refer to them.
-}
columns : List (Column row msg) -> Attribute id row msg
columns arg1 =
    fromCoreAttribute (Config.columns (List.map unwrapColumn arg1))


{-| The rows, as [Klar.Remote](Klar-Remote) data. `Loading` (and `NotAsked`)
shows skeleton rows under the header, `Failed` shows the error with a retry
button (see `onRetry`), and `Loaded []` shows the empty state (see
`emptyState`). In server mode these are the rows of the current page only.
Without `remote` the table shows the loading skeleton.

Rows that are `Kept` stay on the screen. While they are refreshed (the next page
in server mode, a refresh button: `Remote.refresh`) they are dimmed, with a
progress line under the header, and screen readers hear "Refreshing ...". When the
last refresh failed they carry the marker "Old data from 14:05" with a retry
button (`onRetry`).

    Table.remote model.orders

-}
remote : Remote (List row) -> Attribute id row msg
remote arg1 =
    fromCoreAttribute (Config.remote arg1)


{-| The rows of a client-mode table that has thousands of them, as `Rows` made
once with `prepareRows` (see "Many rows" at the top), instead of `remote`. It
does what `remote` does, and the search and a sort by one column no longer format
every value again on each message.

    Table.remotePrepared model.orders -- Remote (Table.Rows Order)

-}
remotePrepared : Remote (Rows row) -> Attribute id row msg
remotePrepared arg1 =
    fromCoreAttribute (Config.remotePrepared (Remote.map unwrapRows arg1))


{-| The rows of a server table that scrolls, as far as they have arrived: kept by
the application beside the table's `State`. It holds the blocks of rows that
came back, which ones are asked for and the total when the server gave one. It
is opaque: make one with `emptyBlocks`.
-}
type alias Blocks row =
    Blocks.Blocks row


{-| No rows yet, for blocks of `blockSize` rows (kept from 10 to 500; 100 is a
good size: a block is asked when a row of it comes near the view).
-}
emptyBlocks : { blockSize : Int } -> Blocks row
emptyBlocks =
    Blocks.empty


{-| A table over millions of rows on a server, loaded as the user scrolls. The
table scrolls (as `virtual`, without pagination), draws a skeleton row for a row
that has not arrived, a row that says which rows failed with Try again
(`onRetry`) for a block that failed, and "at least" in its texts while the
total is not known. `remote` is not used and `server` is turned off.

The application asks `blockRequests` at the start and after every `update` of
the table and every answer, sends each request to its server and gives the
answer to `gotBlock`:

    init =
        let
            table =
                Table.init "events"

            ( rows, requests ) =
                Table.blockRequests table (Table.emptyBlocks { blockSize = 100 })
        in
        ( { table = table, rows = rows }, Cmd.batch (List.map fetchBlock requests) )

    -- in update:
    TableMsg tableMsg ->
        let
            ( table, tableCmd ) =
                Table.update tableMsg model.table

            ( rows, requests ) =
                Table.blockRequests table model.rows
        in
        ( { model | table = table, rows = rows }
        , Cmd.batch (Cmd.map TableMsg tableCmd :: List.map fetchBlock requests)
        )

    GotBlock request result ->
        let
            ( rows, requests ) =
                Table.blockRequests model.table (Table.gotBlock request result model.rows)
        in
        ( { model | rows = rows }, Cmd.batch (List.map fetchBlock requests) )

    Retry ->
        -- from `Table.onRetry Retry`
        let
            ( rows, requests ) =
                Table.blockRequests model.table (Table.retryBlocks model.rows)
        in
        ( { model | rows = rows }, Cmd.batch (List.map fetchBlock requests) )

A changed search, sort or filter drops the rows and starts over; an answer to a
request for an older query changes nothing. To load the same rows again (a refresh
button, after an edit) use `refreshBlocks`: the rows stay on the screen, dimmed,
until their answers come, and a refresh that fails keeps them as old data with
Try again (`onRetry`, then `retryBlocks`). Only when a rule outside the table
changed are the rows other rows: then use `resetBlocks`. Selection
works as in server mode: "Select all" picks `AllMatching`; pass `blocksTotal`
to `selectedCount`.

-}
serverScroll : Blocks row -> Attribute id row msg
serverScroll arg1 =
    fromCoreAttribute (Config.serverScroll arg1)


{-| A block of rows to ask the server for: the query of the table (search, sort
and filters, with the block as a page for a backend that pages: `page` is
`offset // limit + 1` and `pageSize` is `limit`), the first row of the block,
counting from 0, and how many rows. Hand the request back unchanged, ticket and
all, with the answer to `gotBlock`.
-}
type alias BlockRequest =
    { query : Query
    , offset : Int
    , limit : Int
    , ticket : Int
    }


{-| The blocks to ask for now: those with rows where scrolling came to rest that
are not asked, loaded or failed yet, at most three at a time. Keep the `Blocks` it
gives back: it records what was asked.
-}
blockRequests : State id -> Blocks row -> ( Blocks row, List BlockRequest )
blockRequests state rows =
    Scrolling.blockRequests (unwrapState state) rows
        |> Tuple.mapSecond
            (List.map (\r -> { query = fromCoreQuery r.query, offset = r.offset, limit = r.limit, ticket = r.ticket }))


{-| The server's answer to a request: the rows of the block (in the order of the
query) and the total number of rows that match, when the server counts them
(`Nothing` until the last block, which says the total by being short).
-}
gotBlock : BlockRequest -> Result Remote.Problem { rows : List row, total : Maybe Int } -> Blocks row -> Blocks row
gotBlock request result rows =
    Blocks.received { offset = request.offset, limit = request.limit, ticket = request.ticket } result rows


{-| Asks the blocks that failed again (from `onRetry`), and the ones whose refresh
failed; call `blockRequests` after it.
-}
retryBlocks : Blocks row -> Blocks row
retryBlocks =
    Blocks.retry


{-| Asks for the same rows again, for the same query, keeping them on the screen.
Use it when the query is the same but the rows on the server may have changed: a
refresh button, or after an edit (yours or another user's) was saved. When the
query itself changed outside the table (a rule of a filter bar), use `resetBlocks`.
The rows in view are asked again by the next `blockRequests` and are drawn
refreshing (dimmed, busy) until their answers come; rows out of view are asked
when they come into view. A refresh that fails keeps the rows, marked old, with
Try again (`onRetry`). Answers to the requests made before are dropped. Call
`blockRequests` after it.
-}
refreshBlocks : Blocks row -> Blocks row
refreshBlocks =
    Blocks.refresh


{-| Forgets every row and the total, to ask again from the first rows, and gives
the command that scrolls the table back to the top. Use it only when the query
changed outside the table, so that the rows are other rows: a rule of a filter bar
or another filter the table does not know of. After an edit, or for a refresh
button, use `refreshBlocks`, which keeps the rows on the screen until their answers
come. A search, sort or filter of the table's own needs neither: it starts over
by itself, at the top. Answers to the requests made before are dropped (do not make
new `emptyBlocks` for this: answers to the old requests would be taken). Call
`blockRequests` after it: the blocks it asks are the first ones, also while the
scroll area is still on its way to the top.

    RuleChanged rule ->
        let
            ( reset, scroll ) =
                Table.resetBlocks model.table model.rows

            ( rows, requests ) =
                Table.blockRequests model.table reset
        in
        ( { model | rule = rule, rows = rows }
        , Cmd.batch (Cmd.map TableMsg scroll :: List.map (fetchBlock rule) requests)
        )

-}
resetBlocks : State id -> Blocks row -> ( Blocks row, Cmd Msg )
resetBlocks (State model) rows =
    ( Blocks.resetToTop rows
    , Cmd.map Msg (Update.address model.id (Update.scrollTo model.id 0))
    )


{-| The number of rows that match, once the server has said it (or the last
block has arrived).
-}
blocksTotal : Blocks row -> Maybe Int
blocksTotal =
    Blocks.total


{-| Rows that the table has worked on in advance: for each row the text the search
looks in, and for each sortable column the rows in order. Make them once, when the
rows arrive or change, and keep them in your model instead of the `Array`; give
them to the table with `remotePrepared`.

    import Klar.Remote as Remote

    type Msg
        = Loaded (List Order)
        | LoadFailed

    -- in update
    Loaded orders ->
        { model | orders = Remote.Loaded (Table.prepareRows locale columns (Array.fromList orders)) }

They are made for one locale and one list of columns. A table that is given other
columns or another locale shows the right rows all the same, but works them out
again on every message, as `remote` does.

-}
type Rows row
    = Rows
        { array : Array row
        , locale : Locale
        , columnIds : List String
        , searchIds : List String
        , index : Index

        -- the exact totals of the money columns with a footer, over every row
        , moneyTotals : Dict String (List Types.MoneyTotal)

        -- the texts of the searched columns as numbers, for `groupBy`
        , groupTexts : Dict String Types.GroupTexts
        }


{-| Prepares the rows for a table with these columns in this locale (the one of the
`settings` you give to the table, `Settings.locale`). Take the same columns you give to `columns`. Every sortable
column is sorted once here, so this takes about as long as sorting by each column
would, a few hundred milliseconds for 50 000 rows. A table given the result reads
a sort by one column from it and does not sort again; a sort by several columns
(`multiSort`) and a `sortWith` column are still sorted on every message.
A `dateTime` column is sorted here too, but its text depends on the zone, which a
locale does not have: the search uses the prepared text of the other columns and
writes the `dateTime` text of a row only when a word is not found there.
-}
prepareRows : Locale -> List (Column row msg) -> Array row -> Rows row
prepareRows arg1 arg2 arg3 =
    fromCoreRows (Rows.prepareRows arg1 (List.map unwrapColumn arg2) arg3)


{-| The rows of prepared rows, to give to other parts of the page that want an
`Array` too, such as [Klar.VirtualList](Klar-VirtualList). It costs nothing.
-}
rowsArray : Rows row -> Array row
rowsArray arg1 =
    Rows.rowsArray (unwrapRows arg1)


{-| A stable, unique id for each row, such as a database id. Selection, expanded
rows and keyed rendering depend on it; without it rows are identified by their
position in the current (filtered and sorted) result, so a selection or an open
row does not follow its row when the order changes, and `selectable` needs it.

The first argument says how your id type is written as a key and read back
(a [Klar.Ids](Klar-Ids)); the `State` of the table then speaks your id type:

    Table.rowId orderIds .id

-}
rowId : Ids id -> (row -> id) -> Attribute id row msg
rowId arg1 arg2 =
    fromCoreAttribute (Config.rowId arg1 arg2)


{-| How screen readers name a row, for example in the label of its checkbox
("Select Ada Lovelace"), its expand button and its actions menu. The default is
the text of the first visible column.
-}
rowLabel : (row -> String) -> Attribute id row msg
rowLabel arg1 =
    fromCoreAttribute (Config.rowLabel arg1)


{-| Switches to server mode: `remote` is the current page and `total` the number
of rows that match the query. The table does not search, filter, sort or slice
the rows itself; it shows the pagination for `total` and records what the user
asks for, which you read with `query`. Without this attribute the table is in
client mode.

`total` is `Just n` from a server that counts and `Nothing` from one that does not.
`Nothing` means the server does not count, not "not loaded yet"; while the first
page loads pass `Nothing` (or the last count you know): either is fine. From a
server that never counts, always pass `Nothing`. Without a count the table counts the rows up to its page:
a page shorter than the page size is the last one, and after a full page the next
one can be reached, with the range "1–50 of more than 50" (the same words for
screen readers). No page is called the last one then: "Last page" is disabled, the
page numbers end in a gap after the next page, and "Go to page" takes any page (one
past the end comes back empty, as below). While a page loads the count is not said
as exact. After "Select
all matching" the bulk bar says "All matching selected" with no number: the count
comes from your bulk endpoint. With exactly a multiple of the page size, the next
page is empty when opened: ask for the page before it again, **and from then on pass
`Just` the count you learned** (while the query stays the same and no full page goes
past it), or the next page is offered again. `ServerList` does this for you.

    Table.server { total = Just 1240 }

    Table.server { total = Nothing }

-}
server : { total : Maybe Int } -> Attribute id row msg
server arg1 =
    fromCoreAttribute (Config.server arg1)


{-| The name of the table that screen readers hear, such as "Orders" (it is not
shown: a visible title is a heading of your own above the table). It also makes
the scrolling area a labelled region and names the page controls in the footer
("Pages of Orders"), so that two tables on a page can be told apart. Give every
table one.
-}
ariaLabel : String -> Attribute id row msg
ariaLabel arg1 =
    fromCoreAttribute (Config.ariaLabel arg1)


{-| The settings of the application (`Klar.Settings`): the language of the built-in text
and the conventions that go with it (number and date formats, the alphabetical order of
text columns and the default CSV separator; English by default, see
[Klar.Locale](Klar-Locale)), and the time zone of the time in "Old data from 14:05"
and of the `dateTime` columns. Without it the time is written in UTC and ends in "UTC".

    Table.settings model.settings

-}
settings : Settings -> Attribute id row msg
settings arg1 =
    fromCoreAttribute (Config.settings arg1)


{-| Adds a search box to the toolbar. Every word the user types must be found in
one of the visible, searchable columns (case and accents are ignored), and the
match is highlighted. Escape clears the box and is used up (its default is
prevented, so a dialog that closes only on an Escape nothing inside took stays
open); an Escape in the empty box is left to the dialog. In server mode the table
only records the text (see `query`).

The box has the DOM id `<tableId>-search` (the `init` id plus `-search`), so a
"press / to search" shortcut ([Klar.Shortcut](Klar-Shortcut)) focuses it with
`Klar.focus (tableId ++ "-search") NoOp`.

-}
searchable : Attribute id row msg
searchable =
    fromCoreAttribute Config.searchable


{-| The placeholder of the search box. It also turns the search box on. The
default tells how many rows can be searched, as in "Search 120 rows ...", and is
just "Search ..." in server mode.
-}
searchPlaceholder : String -> Attribute id row msg
searchPlaceholder arg1 =
    fromCoreAttribute (Config.searchPlaceholder arg1)


{-| Milliseconds to wait after typing before what was typed in the search box,
the text filters and the number range filters takes effect (checkbox filters
always apply at once). The default is 0 in client mode and 350 in server mode,
so that a server is not asked on every key press.
-}
searchDebounce : Int -> Attribute id row msg
searchDebounce arg1 =
    fromCoreAttribute (Config.searchDebounce arg1)


{-| Client mode: an extra filter from outside the table, such as a
[Klar.FilterBar](Klar-FilterBar) or a [Klar.RuleBuilder](Klar-RuleBuilder). Rows
for which it returns `False` are left out, on top of the table's own search and
filters. Tell the table how many outside filters are active with
`activeExternalFilters`; server mode ignores this one, as your backend filters.
-}
rowFilter : (row -> Bool) -> Attribute id row msg
rowFilter arg1 =
    fromCoreAttribute (Config.rowFilter arg1)


{-| How many filters outside the table are active (the ones behind `rowFilter`,
or the ones you send to your backend). The table uses the number to tell "no
matches" (a filter hides the rows) from "no data". It draws nothing for them: the
"N filters active" button counts the column filters of the table only, because
outside filters have a display of their own (the chips of a
[FilterBar](Klar-FilterBar)), and a second summary of the same filters only repeats
it. Wire `onResetFilters` once, to clear both.
-}
activeExternalFilters : Int -> Attribute id row msg
activeExternalFilters arg1 =
    fromCoreAttribute (Config.activeExternalFilters arg1)


{-| The message to send when the user clicks one of the table's reset buttons: the
cross and "Reset filters" in the filter summary, which clear the column filters
and keep the search text, and "Clear search and filters" in the "No matches"
state, which clears both. When your message arrives the table has cleared its own
filters (and maybe the search), so clear your outside filters too (see
`rowFilter`) and fetch or filter again.
-}
onResetFilters : msg -> Attribute id row msg
onResetFilters arg1 =
    fromCoreAttribute (Config.onResetFilters arg1)


{-| Adds a checkbox column, a "select all on this page" checkbox in the header,
and a bar that covers the toolbar while something is selected (see
`bulkActions`). Needs `rowId`: without it there are no checkboxes at all, because a
selection kept by position would point at other rows after a sort. Space selects the focused row, and rows that are
`rowDisabled` cannot be selected. Shift and a click on a checkbox, or Shift+Space,
give the rows from the one picked last to this one the state this one gets (as in a
mail client), and Ctrl+A (Cmd+A) on a row selects every row of the page (of all
matching rows in a `virtual` client table). When a whole page is selected and more
rows match, the bar offers "Select all N matching". Screen readers hear the number
of selected rows when it changes.
-}
selectable : Attribute id row msg
selectable =
    fromCoreAttribute Config.selectable


{-| The most rows the selection may hold (at least 1); it also turns on
`selectable`. A tick that would take the selection past it is refused as a whole,
whichever way it comes (a checkbox, Space, a Shift range, Ctrl+A, the header
checkbox): nothing changes, and the live region says "At most 4 rows can be
selected." after the count. While the limit is reached, the checkboxes of the
other rows (and the header checkbox, when ticking it would go past the limit) are
read only, not disabled: they keep the focus and Tab, a click on one changes
nothing and says the same sentence, and the bar shows it as a note. There is no
"Select all N matching" with a limit. Deselecting always works. Your update needs
no check of its own: `selectedIds` never holds more than this many rows, unless
you set more yourself with `setSelectedIds` or `select`.

    Table.maxSelection 4

-}
maxSelection : Int -> Attribute id row msg
maxSelection arg1 =
    fromCoreAttribute (Config.maxSelection arg1)


{-| Controls for the bar that covers the toolbar while rows are selected, next to
the count, the export menu and the button "Clear selection". Any
small control fits: a `Button.small`, a [Klar.Select](Klar-Select) with
`Select.size Small` for an action that takes a value (a tag, a status), a
[Klar.Menu](Klar-Menu) with `Menu.trigger [ Button.small ]`, or a
[Klar.SplitButton](Klar-SplitButton) with `SplitButton.small`. Their lists open
over the table, and Escape closes the list only: the selection and the bar stay.
The controls send plain messages: read `selection` in your update, which is
`AllMatching { except }` after "Select all N matching" in server mode (then
`selectedIds` is `[]`). It also turns on `selectable`, and like it needs `rowId`:
without it the table draws no checkboxes and no bar. When the bar wraps in a
narrow table, the actions go to a line of their own.

    Table.bulkActions [ Button.view [ Button.small, Button.onClick DeleteSelected ] "Delete" ]

"Tag selected" as a Select (the `Small` of [Klar.Theme](Klar-Theme)): when its
value changes, tag the selected rows and empty it again, ready for the next tag.
Focus stays on the field.

    -- view
    Table.bulkActions
        [ Select.view TagMsg
            [ Select.label "Tag selected"
            , Select.labelHidden
            , Select.placeholder "Tag selected"
            , Select.size Small
            , Select.options (List.map (\tag -> Select.option tag tag) tags)
            ]
            model.tagPicker
        ]

    -- update
    TagMsg inner ->
        let
            ( picker, cmd ) =
                Select.update inner model.tagPicker
        in
        case Select.value picker of
            Just tag ->
                ( { model | tagPicker = Select.setValue Nothing picker }
                , Cmd.batch
                    [ Cmd.map TagMsg cmd
                    , Backend.tagOrders tag (Table.selection orderIds model.table)
                    ]
                )

            Nothing ->
                ( { model | tagPicker = picker }, Cmd.map TagMsg cmd )

-}
bulkActions : List (Html msg) -> Attribute id row msg
bulkActions arg1 =
    fromCoreAttribute (Config.bulkActions arg1)


{-| A "more" menu at the end of every row, made of [Klar.Menu](Klar-Menu) items.
Return `[]` for rows without actions. The menu buttons are one tab stop for the
whole table (the arrow keys move between rows), and Shift+F10 or the menu key
on a row opens its menu. On a `rowDisabled` row the button is disabled and no
key opens the menu. When an item opens a dialog, its opener is the row's button:
`rowActionsId`. The language of the "(opens in a new tab)" text of a `Menu.link`
comes from the table's `settings`.

    Table.rowActions
        (\order ->
            [ Menu.item "Open" (OpenOrder order.id)
            , Menu.item "Cancel order" (CancelOrder order.id) |> Menu.danger
            ]
        )

-}
rowActions : (row -> List (Menu.Item msg)) -> Attribute id row msg
rowActions arg1 =
    fromCoreAttribute (Config.rowActions arg1)


{-| The DOM id of the "more" button of the row with this id (needs `rowId`). Give
it to `Modal.open` (or `Drawer.open`, `ConfirmDialog.open`) when a `rowActions`
item opens a dialog: focus goes back to that row's button when the dialog closes.
The id follows the row, not its place, so it still names the same button after a
sort or a refresh; when the row is gone by then (the action deleted it), the
dialog gives focus to the element that had it before, as with `""`. A drawer
opened only by a row click (`onRowClick`) needs no id: it opens with `""`.

    CancelOrderClicked orderId ->
        let
            ( dialog, cmd ) =
                Modal.open (Table.rowActionsId Ids.string orderId model.orders) model.cancelDialog
        in
        ( { model | cancelDialog = dialog }, Cmd.map CancelDialogMsg cmd )

-}
rowActionsId : Ids id -> id -> State id -> String
rowActionsId ids rowIdValue tableState =
    Menu.triggerId (Menu.init (DomIds.rowMenuDomId (stateId tableState) (Ids.toKey ids rowIdValue)))


{-| The message to send for a row, when the user clicks it (outside its own
controls) or presses Enter on it. The function gets the row. A row that is
`rowDisabled` does not send it.

A row that opens a [Klar.Drawer](Klar-Drawer) or a dialog opens it with
`Drawer.open ""`: the row has the focus (a click and Enter both give it, since a row
with `onRowClick` is focusable and has an id), and the drawer gives it back to the
row when it closes. That `""` is the opener a row needs, and there is no function
for a row's id: the DOM id of a row is positional and not part of the API, so do not
pass the table's id or a row key. `klar-lint` accepts `""` in the branch of a message
given to `onRowClick`. When the same message is also sent by a `rowActions` item,
give `rowActionsId` instead: focus then goes back to that row's "more" button, which
keeps its id after a sort. Mark the row whose details are open with `currentRow`.

    Table.onRowClick (\order -> OpenOrder order.id)

    -- update
    OpenOrder orderId ->
        let
            ( drawer, cmd ) =
                Drawer.open "" model.orderDrawer
        in
        ( { model | orderDrawer = drawer, openOrder = Just orderId }, Cmd.map OrderDrawerMsg cmd )

A row that opens a page of its own (a new URL) is not an `onRowClick` that pushes
the URL: give the table a `link` column, a real link that the keyboard reaches and
that opens in a new tab. A click on that link does not send `onRowClick`.

-}
onRowClick : (row -> msg) -> Attribute id row msg
onRowClick arg1 =
    fromCoreAttribute (Config.onRowClick arg1)


{-| Keys of the application on the row that has the keyboard focus, each with a short
label and the message for that row: `e` edits, Delete deletes. The same keys and
record as `WorkQueue.onKey`; the message gets the row, as `onRowClick` does.

    Table.onKey
        [ { keys = Shortcut.char 'e', label = "Edit", onPress = \order -> EditOrder order.id }
        , { keys = Shortcut.delete, label = "Delete", onPress = \order -> AskToDelete order.id }
        , { keys = Shortcut.backspace, label = "Delete", onPress = \order -> AskToDelete order.id } -- the delete key of a Mac
        ]

The keys are matched as [`Klar.Shortcut`](Klar-Shortcut) matches them: letters
whatever Caps Lock says, `shift` for capitals and named keys, `mod` for Ctrl or Cmd,
and with Ctrl, Alt or Cmd held a letter by the place of its key.

They work while a data row itself has the focus (the row the arrow keys moved to or
that was clicked), and only there: not on its checkbox or menu button, not in a
control of an `actions` column, not on a group or subtotal row, and not on a
`rowDisabled` row. With `onKey` the rows take the focus even when they do nothing
else. The row that has the tab stop names them in `aria-keyshortcuts` (as the
selected row of `WorkQueue` does), so screen readers announce them. The table does not
show the labels: list them yourself, for example in
[`Klar.ShortcutHelp`](Klar-ShortcutHelp) through `ShortcutHelp.extra`, with the same
keys and labels and a group name of your own.

Reserved, and ignored here: the keys of the rows (see "Keyboard" at the top): the
arrows, Home, End, PageUp, PageDown, Enter (that is `onRowClick`), Space, Tab, Escape,
the menu key, each of them with Shift, Shift+F10, and Ctrl+A, Ctrl+Home and Ctrl+End,
also with Shift. Unlike `WorkQueue.onKey`, Enter cannot be bound here.
A `Shortcut.sequence` of two or more keys is ignored too, and of two bindings for the
same keys the first wins. A bound key no longer does what the browser does with it,
so leave the browser's own keys alone (`mod (char 'c')` copies). Holding a key down
sends its message once. None by default.

**Shortcuts of two keys** of the application (`g` then `d` for the dashboard) go before a
binding for their last key: when a character that is not bound here (`g`) was pressed on
the row, a bound character within 1.2 seconds after it is left to the page, so `g d` does
not run the row's `d`. After a pause, or on its own, `d` is the row's key again; keys
with Ctrl, Alt or Cmd and named keys (Delete) always work. A letter bound here cannot
start a sequence while a row has the focus.

-}
onKey : List { keys : Shortcut.Keys, label : String, onPress : row -> msg } -> Attribute id row msg
onKey arg1 =
    fromCoreAttribute (Config.onKey arg1)


{-| Marks the row whose details are shown elsewhere, such as the order open in a
drawer next to the table: it gets a bar at its start and a darker background, and
screen readers hear it as the current row (`aria-current`). Return `True` for at
most one row; without this attribute no row is marked.

    Table.currentRow (\order -> Just order.id == model.openOrder)

-}
currentRow : (row -> Bool) -> Attribute id row msg
currentRow arg1 =
    fromCoreAttribute (Config.currentRow arg1)


{-| Lets rows expand to show more under them: adds an arrow button at the start
of each row and draws `render row` in a full-width cell below an open row.
ArrowRight and ArrowLeft expand and collapse the focused row, and without
`onRowClick` a click on the row toggles it too; a `rowDisabled` row does none of
this. Which rows are open is part of the state (see `expandedIds` and
`expand`). Needs `rowId`: without it no row expands.
-}
expandedRow : (row -> Html msg) -> Attribute id row msg
expandedRow arg1 =
    fromCoreAttribute (Config.expandedRow arg1)


{-| A colored accent at the start of some rows: return a `Tone` (from
[Klar.Theme](Klar-Theme)) for the rows that need one and `Nothing` for the rest.
-}
rowTone : (row -> Maybe Tone) -> Attribute id row msg
rowTone arg1 =
    fromCoreAttribute (Config.rowTone arg1)


{-| Rows that are shown but cannot be operated. A disabled row is dimmed and
marked `aria-disabled`; its checkbox, expand button and actions button are
disabled, so Tab skips them, and it is left out of "select all". A click, Enter,
Space, ArrowRight, ArrowLeft, Shift+F10 or the menu key on the row does nothing,
but the keys that move between rows (ArrowUp, ArrowDown, PageUp, PageDown, Home,
End) still reach it, so that its text can be read. Selection and expansion that a
row already has stay until you change them with `deselect` or `collapse`,
and controls you draw yourself (`actions`, `cell`, `custom`) are yours to
disable.
-}
rowDisabled : (row -> Bool) -> Attribute id row msg
rowDisabled arg1 =
    fromCoreAttribute (Config.rowDisabled arg1)


{-| Your own buttons at the right end of the toolbar, next to the table's own
tools.
-}
toolbarActions : List (Html msg) -> Attribute id row msg
toolbarActions arg1 =
    fromCoreAttribute (Config.toolbarActions arg1)


{-| Adds a refresh button to the toolbar that sends this message. The button
shows a spinner while the rows are refreshing (`Remote.refresh`) or loading.
-}
onRefresh : msg -> Attribute id row msg
onRefresh arg1 =
    fromCoreAttribute (Config.onRefresh arg1)


{-| The message to send when the user clicks "Try again" in the error state, which
shows when `remote` is a `Failed`. Without it there is no button, and the button
only appears for problems worth retrying (see `Remote.isRetryable` in
[Klar.Remote](Klar-Remote)). Keyboard focus stays in the table while the new rows
load.
-}
onRetry : msg -> Attribute id row msg
onRetry arg1 =
    fromCoreAttribute (Config.onRetry arg1)


{-| Adds an "Export" menu to the toolbar (and to the bar that shows while rows are
selected) that downloads the visible columns as a CSV file (and, first, the hidden
column of `groupBy`). The `String` is the
file name, used as given (`"orders.csv"`).

The menu offers all matching rows (client mode), the selected rows and the
current page, the last two with a suffix in the file name (`orders-selected.csv`,
`orders-page-2.csv`). In server mode only the current page is known (all of it,
also in a `virtual` table that draws part of it), so the selected rows are
offered only while every selected row is on the page; when some are selected on
other pages the menu says how many and offers the page only. Build that file from
your backend (read `selection`, which can be `AllMatching`). Hidden columns (except the column
of `groupBy`, which is hidden while grouped and comes first) and
`notExported` columns are left out, and so are `custom` and `actions` columns
unless they have `exportAs`. Text that a spreadsheet could run as a formula is
made safe. See `csvSeparator` for the field separator.

The file is written when the user picks a choice, not while the menu is drawn, and
`update` saves it with `File.Download.string` (a UTF-8 file with a byte order mark,
so that Excel reads æ, ø and å). There is no size limit, so 50 000 rows are one
file: map the `Cmd` of `update` back, as always.

-}
exportCsv : String -> Attribute id row msg
exportCsv arg1 =
    fromCoreAttribute (Config.exportCsv arg1)


{-| The field separator of the CSV export. The default is a comma in English and
a semicolon in Norwegian, where spreadsheets use the comma as the decimal
separator.
-}
csvSeparator : Char -> Attribute id row msg
csvSeparator arg1 =
    fromCoreAttribute (Config.csvSeparator arg1)


{-| Adds a "Columns" button to the toolbar that opens a list of checkboxes to
hide and show columns, with Reset and Done buttons. Columns that are
`alwaysVisible`, and the last visible column, cannot be hidden. The choices are
part of the state (see `isColumnVisible` and `setColumnVisible`).
-}
columnChooser : Attribute id row msg
columnChooser =
    fromCoreAttribute Config.columnChooser


{-| Adds three buttons to the toolbar to choose the row height: compact, normal
or comfortable. The choice is part of the state (see `density` and
`setDensity`).
-}
densityToggle : Attribute id row msg
densityToggle =
    fromCoreAttribute Config.densityToggle


{-| The choices of the "Rows per page" selector in the footer. The default is
`[ 10, 25, 50, 100 ]`. The page size itself is part of the state (25 from
`init`, whatever the first or last choice is: `pageSizes [ 10, 25 ]` still opens with
25; start with 10 by `Table.setPageSize 10` on the state; see `pageSize`). For no
pages at all, see `unpaged`.
-}
pageSizes : List Int -> Attribute id row msg
pageSizes arg1 =
    fromCoreAttribute (Config.pageSizes arg1)


{-| Words the range in the footer yourself ("1–25 of 200" is the default): the first
and last row shown and the number of matching rows in, the text out. Format the
numbers with [Klar.Format](Klar-Format). It is also the range of a `virtual` table
("1 to 24 of 50,000"); the announcement for screen readers keeps its own words.
Works the same in `ServerList.viewTable`. Without a count (`server { total =
Nothing }`) the table uses its own "of more than" words instead.

    Table.rangeText
        (\first last total ->
            Format.int locale first ++ " to " ++ Format.int locale last ++ " of " ++ Format.int locale total
        )

-}
rangeText : (Int -> Int -> Int -> String) -> Attribute id row msg
rangeText arg1 =
    fromCoreAttribute (Config.rangeText arg1)


{-| Turns paging off: every matching row on one page, no pagination footer and no
range, whatever `pageSize` and `pageSizes` say. A table pages 25 rows without it.
Use it for a table that must show all its rows at once, such as a matrix of 60
people by day or a short fixed list; search, filters and sorting still work. Every
matching row is turned into HTML, so keep it for tens of rows, not thousands (those
are `virtual`). In server mode the table shows the rows you give it.

    Table.view AbsenceMsg
        [ Table.columns columns
        , Table.remote model.people
        , Table.rowId Ids.int .id
        , Table.ariaLabel "Absence"
        , Table.unpaged
        ]
        model.absenceTable

-}
unpaged : Attribute id row msg
unpaged =
    fromCoreAttribute Config.unpaged


{-| Shows the rows in one long list that scrolls, instead of in pages, and draws
only the rows that are in view. Use it for tables with thousands of rows that people
read by scrolling; a table that people page through, or whose rows differ in
height, is better with pages (see "Paging or scrolling" at the top).

All rows are one height, the one of the table's `density`. A row that is `wrap`ped
or `expandedRow`s do not make it taller: the cell is cut with an ellipsis, and the
details are not available. The table is as high as `maxHeight` (480 pixels without
it) and the header and the totals row stay in view. The keyboard works as in a
paged table, and PageUp and PageDown move by a screenful. In server mode the
pagination stays, and `virtual` only draws the rows of the current page that are
in view, so a page can be a few hundred rows.

-}
virtual : Attribute id row msg
virtual =
    fromCoreAttribute Config.virtual


{-| Groups the rows by the text of a column (orders by status): each group gets a
row of its own with its name and its number of rows, and a button that collapses
and opens it. One level. The groups come in the order
of the user's sort when it is on that column, otherwise in the order of
`groupOrder` when there is one, otherwise by name; the rows of a group keep the
user's sort. Filters and the search apply first, so a group with
no matching row is not shown.

A page holds `pageSize` rows of the open groups and the group rows among them; a
page that starts inside a group shows its group row again. The pagination and the
"Showing 1-50 of 980 rows" text count those rows. The table is a tree grid: a
group row is at level 1 and says whether it is expanded, its rows are at level 2,
and ArrowRight, ArrowLeft, Enter and Space open and collapse the focused group;
ArrowRight on an open group goes to its first row, and ArrowLeft on a row of a group
goes to the row of its group. A Shift range (Shift+Space, Shift and a click) runs
over the rows as they are drawn, so in a table that scrolls the rows of a collapsed
group are left out of it; Ctrl+A still selects every matching row.
A column with a footer (`footerSum`, `footerAverage` and the others) shows the same
aggregate for the rows of each group on its group row (for the first column at
the end of the cell that holds the group's name); with `groupSubtotals` an open
group says them on a subtotal row at its end instead. Which groups are collapsed is
kept in the `State`.

Client mode only (without `server`); a table in server mode ignores it, and so
does a table that has no column with this id: either way the rows are shown
ungrouped, with no error. Works with `virtual`.

**The group column is hidden while grouped.** The group row already names the
value, so the column you group by is left out of the header and the rows, as if it
were `hiddenByDefault`, for as long as the table is grouped by it; when the grouping
ends or moves to another column (a grouping the user switches: pass `groupBy` only
for the chosen column), it comes back. It still groups, filters and is searched (its
value is on the group rows). The user's own choice wins: ticking it in the column
chooser (`columnChooser`, where it is unticked while hidden) or `setColumnVisible`
shows it beside the group rows, and a column they hid stays hidden after the
grouping ends. An `alwaysVisible` column is never hidden. The CSV export
(`exportCsv`) puts it first while it is hidden, since a file has no group rows.
When the header that held the Tab stop is hidden, the Tab stop moves to the first
header of the row (focus itself is not moved).

    Table.view TableMsg
        [ Table.columns
            [ Table.text (Table.columnId "status") "Status" .status []
            , Table.text (Table.columnId "id") "Order" .id []
            , Table.money (Table.columnId "total") "Total" .total [ Table.footerSum ]
            ]
        , Table.remote model.orders
        , Table.rowId Ids.string .id
        , Table.groupBy (Table.columnId "status")
        ]
        model.table

-}
groupBy : ColumnId -> Attribute id row msg
groupBy arg1 =
    fromCoreAttribute (Config.groupBy (unwrapColumnId arg1))


{-| The order of the groups of `groupBy`, when it is not by name: the rank of a
group is the rank of its first row, lower first, and groups of the same rank go by
name. Give every row of a group the same rank, as a function of the value the rows
are grouped by (the status order of a workflow, not the alphabet):

    type Status
        = New
        | Picking
        | Shipped

    type alias Order =
        { status : Status }

    statusRank : Order -> Int
    statusRank order =
        case order.status of
            New ->
                0

            Picking ->
                1

            Shipped ->
                2

    Table.groupOrder statusRank

A sort the user chooses on the group column still orders the groups (give that
column `sortNumber (statusRank >> toFloat)` and the user's sort follows the same order).
Without `groupBy` it does nothing. By name by default.

-}
groupOrder : (row -> Int) -> Attribute id row msg
groupOrder arg1 =
    fromCoreAttribute (Config.groupOrder arg1)


{-| Ends each open group of `groupBy` with a subtotal row: "Subtotal:" and the name of
the group ("Delsum:" in Norwegian), then the aggregates of the column footers
(`footerSum`, `footerAverage`, `footerCount`, `footerMin`, `footerMax`, `footer`) for
the rows of that group, under their columns. The group row then shows them only while
the group is collapsed, so each total is said once. The footer of the table still
shows the grand total.

The subtotal row is a row of level 2 in the tree grid, like the rows of its group: the
keys move over it, ArrowLeft goes to its group row, and it cannot be selected or
opened. It stays on the page of the group's last row; it is not counted in the
"Showing 1-50 of 980 rows" text nor in `pageSize`. A table with no visible column with
a footer draws no subtotal rows.

Like `groupBy`, client mode only: a server table only has its page of rows, so it
cannot add up a group beyond that page; there the footers sum the page. Off by default.

    Table.view TableMsg
        [ Table.columns
            [ Table.text (Table.columnId "id") "Order" .id []
            , Table.text (Table.columnId "status") "Status" .status []
            , Table.money (Table.columnId "total") "Total" .total [ Table.footerSum ]
            ]
        , Table.remote model.orders
        , Table.rowId Ids.string .id
        , Table.groupBy (Table.columnId "status")
        , Table.groupSubtotals
        ]
        model.table

-}
groupSubtotals : Attribute id row msg
groupSubtotals =
    fromCoreAttribute Config.groupSubtotals


{-| Lets the user change the width of a column: every column gets a handle at the
right edge of its header. See "Resizing columns" at the top.
-}
resizable : Attribute id row msg
resizable =
    fromCoreAttribute Config.resizable


{-| Gives every header a menu to sort, move and hide the column, and the
Alt+Shift+ArrowLeft and Alt+Shift+ArrowRight keys that move a column from its
header. See "The column menu" at the top.
-}
columnMenu : Attribute id row msg
columnMenu =
    fromCoreAttribute Config.columnMenu


{-| Lets the user sort by several columns: Shift-clicking a header adds that
column as the next sort level (or cycles its direction in place), and the
headers show the order as small numbers. A plain click sorts by that column
only; without `multiSort`, Shift changes nothing.
-}
multiSort : Attribute id row msg
multiSort =
    fromCoreAttribute Config.multiSort


{-| Names the only columns the user can sort by; every other column has a plain title
for a header, as with `unsortable`. Without it (the default) every column sorts except
`custom`, `actions` and those marked `unsortable`. For a server table whose backend
sorts by a few keys: name those, and add nothing to the other columns.

    Table.sortableColumns [ Table.columnId "number", Table.columnId "createdAt" ]

A named column sorts by its own sort attribute (`sortNumber`, `sortDate` ...) or its
value; a named `custom`, `actions` or `unsortable` column still does not sort (the two
combine: a column sorts when it is named and not `unsortable`). An unknown id in the list
is ignored. A column that does not sort never sorts, in either mode: a sort on it that
came in through `setQuery`, `setSort` or `setLayout` (an address, a saved view) is never
drawn, announced or applied to the rows, and the table's next message (any click, key or
scroll in it) drops it from the state, so the `query` you compare after `update` no longer
has it. Until that first message `query` still returns what you gave it, and when the
message drops it, `query` changes: a server table then asks again, and a table over
`serverScroll` blocks loads its rows again. So drop sort keys you do not know before
`setQuery` or `setSort` (when you read an address or a saved view); a backend checks its
sort keys anyway.

Per column, `unsortable` does the same for one column; use whichever list is shorter.
Where both are given, a column sorts only when both allow it (`unsortable` wins).

-}
sortableColumns : List ColumnId -> Attribute id row msg
sortableColumns arg1 =
    fromCoreAttribute (Config.sortableColumns (List.map unwrapColumnId arg1))


{-| Gives every second row a light gray background.
-}
zebra : Attribute id row msg
zebra =
    fromCoreAttribute Config.zebra


{-| The rows scroll inside this height in pixels, under a header that stays in
view. Without it the table is as tall as its rows.
-}
maxHeight : Int -> Attribute id row msg
maxHeight arg1 =
    fromCoreAttribute (Config.maxHeight arg1)


{-| The table fills the height of its parent, which must have a height of its
own, and the rows scroll inside under the header. For the rest of the page under
a heading, put the table in a `Layout.stack [ Layout.fillRest ]` (inside an
`AppShell` that is the height of the window under the top bar).
-}
fillHeight : Attribute id row msg
fillHeight =
    fromCoreAttribute Config.fillHeight


{-| Changes the empty state shown when there are no rows and no search or filter
is active (titled "No data" by default). The attributes are those of
[Klar.EmptyState](Klar-EmptyState), applied after the built-in ones, so yours win.

Which state is drawn, the same in client and server mode: with a search or
filter active (the search box, a column filter, `rowFilter`, or
`activeExternalFilters` above 0) a table with no rows draws its no-match state,
worded by `noMatchState` or else the built-in "No matches", never by this
`emptyState`; only with nothing filtered is this one drawn. Word what a search
that finds nothing says with `noMatchState`.

    Table.emptyState [ EmptyState.title "No orders yet", EmptyState.actions [ addButton ] ]

-}
emptyState : List (EmptyState.Attribute msg) -> Attribute id row msg
emptyState arg1 =
    fromCoreAttribute (Config.emptyState arg1)


{-| Changes the state shown when the search, a column filter or an outside filter
(`rowFilter` in client mode, or any counted by `activeExternalFilters`) hides
every row (titled "No matches" by default; `emptyState` never words it). It is
drawn whenever a search or filter is active and there are no rows, in client and
server mode. The attributes are those of
[Klar.EmptyState](Klar-EmptyState), applied after the built-in ones, so your
title, description and icon win. The action is
always the table's "Clear search and filters" button, which clears the search
and the column filters and sends your `onResetFilters` message: an
`EmptyState.actions` given here is not drawn.

    Table.noMatchState
        [ EmptyState.title "No orders match"
        , EmptyState.description "Try another customer name, or clear the filters."
        ]

-}
noMatchState : List (EmptyState.Attribute msg) -> Attribute id row msg
noMatchState arg1 =
    fromCoreAttribute (Config.noMatchState arg1)


{-| Draws the table: toolbar, header, rows, totals row and pagination. `toMsg`
wraps the table's own messages, usually the constructor you handle in `update`.
The attributes describe the table (columns, rows, options) and are given on every
call; the `State` only holds what the user changed.

    Table.view TableMsg [ Table.columns columns, Table.remote model.orders ] model.table

-}
view : (Msg -> msg) -> List (Attribute id row msg) -> State id -> Html msg
view arg1 arg2 arg3 =
    View.view (Types.Addressed (stateId arg3) >> Msg >> arg1) (List.map unwrapAttribute arg2) (unwrapState arg3)


unwrapState : State id -> Types.State id
unwrapState (State value) =
    Types.State value


fromCoreState : Types.State id -> State id
fromCoreState (Types.State value) =
    State value


unwrapColumnId : ColumnId -> Types.ColumnId
unwrapColumnId (ColumnId value) =
    Types.ColumnId value


fromCoreColumnId : Types.ColumnId -> ColumnId
fromCoreColumnId (Types.ColumnId value) =
    ColumnId value


unwrapAttribute : Attribute id row msg -> Types.Attribute id row msg
unwrapAttribute (Attribute value) =
    Types.Attribute value


fromCoreAttribute : Types.Attribute id row msg -> Attribute id row msg
fromCoreAttribute (Types.Attribute value) =
    Attribute value


unwrapRows : Rows row -> Types.Rows row
unwrapRows (Rows value) =
    Types.Rows value


fromCoreRows : Types.Rows row -> Rows row
fromCoreRows (Types.Rows value) =
    Rows value


unwrapColumn : Column row msg -> Types.Column row msg
unwrapColumn (Column value) =
    Types.Column value


fromCoreColumn : Types.Column row msg -> Column row msg
fromCoreColumn (Types.Column value) =
    Column value


unwrapColumnAttribute : ColumnAttribute row msg -> Types.ColumnAttribute row msg
unwrapColumnAttribute (ColumnAttribute value) =
    Types.ColumnAttribute value


fromCoreColumnAttribute : Types.ColumnAttribute row msg -> ColumnAttribute row msg
fromCoreColumnAttribute (Types.ColumnAttribute value) =
    ColumnAttribute value


toCorePin : Pin -> Types.Pin
toCorePin pin =
    case pin of
        PinStart ->
            Types.PinStart

        PinEnd ->
            Types.PinEnd

        Unpinned ->
            Types.Unpinned


fromCorePin : Types.Pin -> Pin
fromCorePin pin =
    case pin of
        Types.PinStart ->
            PinStart

        Types.PinEnd ->
            PinEnd

        Types.Unpinned ->
            Unpinned


toCoreDirection : Direction -> Types.Direction
toCoreDirection direction =
    case direction of
        Ascending ->
            Types.Ascending

        Descending ->
            Types.Descending


fromCoreDirection : Types.Direction -> Direction
fromCoreDirection direction =
    case direction of
        Types.Ascending ->
            Ascending

        Types.Descending ->
            Descending


toCoreFilter : Filter -> Types.Filter
toCoreFilter filter =
    case filter of
        Contains value ->
            Types.Contains value

        OneOf values ->
            Types.OneOf values

        Between low high ->
            Types.Between low high


fromCoreFilter : Types.Filter -> Filter
fromCoreFilter filter =
    case filter of
        Types.Contains value ->
            Contains value

        Types.OneOf values ->
            OneOf values

        Types.Between low high ->
            Between low high


toCoreQuery : Query -> Types.Query
toCoreQuery q =
    { search = q.search
    , sort = List.map (\( id, direction ) -> ( unwrapColumnId id, toCoreDirection direction )) q.sort
    , filters = List.map (\( id, filter ) -> ( unwrapColumnId id, toCoreFilter filter )) q.filters
    , page = q.page
    , pageSize = q.pageSize
    }


fromCoreQuery : Types.Query -> Query
fromCoreQuery q =
    { search = q.search
    , sort = List.map (\( id, direction ) -> ( fromCoreColumnId id, fromCoreDirection direction )) q.sort
    , filters = List.map (\( id, filter ) -> ( fromCoreColumnId id, fromCoreFilter filter )) q.filters
    , page = q.page
    , pageSize = q.pageSize
    }


fromCoreSelection : Types.Selection id -> Selection id
fromCoreSelection selected =
    case selected of
        Types.Selected ids ->
            Selected ids

        Types.AllMatching except ->
            AllMatching except


unwrapMsg : Msg -> Types.Addressed
unwrapMsg (Msg msg) =
    msg


stateId : State id -> String
stateId (State model) =
    model.id


focusOf : Types.State id -> Cmd Msg
focusOf ((Types.State model) as state) =
    Cmd.map Msg (Update.address model.id (Update.focus state))
