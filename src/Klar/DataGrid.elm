module Klar.DataGrid exposing
    ( view
    , State, init, Msg, update, focusedCell, selection, editing, revertRow, revertAll
    , undo, redo, canUndo, canRedo
    , Attribute, rowId, remote, onRetry, columns, virtual, ariaLabel, settings
    , Column, text, number, money, date, choice, readOnly, required, range, whole
    , changes, Change, problems, Problem, canSave, accept
    , cellId, inputId, focusAfterRemoval
    )

{-| An editable grid of typed cells: rows of text, numbers, amounts, dates and choices
that the user edits in place with the keyboard, like a spreadsheet.

Use when: the user edits many typed values in rows (a price list, stock counts) and saves them together.
Do not use when: the data is read-only; use [Klar.Table](Klar-Table). One record with labelled fields is [Klar.Form](Klar-Form).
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

The rows are [Klar.Remote](Klar-Remote) data (`remote`): the grid draws every state (loading,
failed with `onRetry`, empty, data, refreshing, old), and the grid's DOM id (the one given to
`init`) is on its root in every state, so `Klar.focus id` after Try again lands on it.
What the user typed is kept as typed until `revertRow`, `revertAll` or `accept`.

The state holds only strings: the DOM id of the grid, the focused cell (row key and
column id), the typed text per cell and the cell being edited. The key handlers in
`view` know the neighbouring cell and put it in the message, so `update` needs neither
rows nor columns, as in [Klar.Table](Klar-Table). The grid has the WAI-ARIA data grid roles and one Tab
stop (a roving `tabindex` on the focused cell).

@docs view


# State

@docs State, init, Msg, update, focusedCell, selection, editing, revertRow, revertAll


## Undo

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

@docs undo, redo, canUndo, canRedo


# Attributes

@docs Attribute, rowId, remote, onRetry, columns, virtual, ariaLabel, settings


# Columns

`text`, `number`, `money` (exact, one currency), `date` and `choice` (one of a few
[Klar.Select](Klar-Select) options) read and write a cell as a typed value. The rules
`required`, `range` and `whole` make a typed text invalid, and `readOnly` makes a column
not editable.

@docs Column, text, number, money, date, choice, readOnly, required, range, whole


# Saving

The application reads the edited rows with `changes`: each with the row as it was and the
row with the typed values written in by the columns' `set`. Text that cannot be read is
listed by `problems` and left out of `after`.

@docs changes, Change, problems, Problem, canSave, accept


# Focus

@docs cellId, inputId, focusAfterRemoval


# Keys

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

-}

import Array exposing (Array)
import Browser.Dom as Dom
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Json.Decode as Decode exposing (Decoder)
import Klar.Calendar.Parse as Parse
import Klar.Date exposing (Date)
import Klar.ErrorState as ErrorState
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness
import Klar.Internal.Number as Number
import Klar.Internal.Removal as Removal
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
    , typed : Dict String (Dict String String)
    , editing : Maybe Editing

    -- undo: the typed text before each step (newest first), the text to come back to and
    -- the cell each step changed; `said` is what the status line announces
    , past : List Step
    , future : List Step
    , said : Maybe Said

    -- the scroll offset of a `virtual` grid, in pixels
    , scroll : Float
    }


type alias Step =
    { typed : Dict String (Dict String String)
    , cell : Cell

    -- a `revertRow` step changed the whole row (its cell has no column)
    , wholeRow : Bool
    }


type alias Said =
    { undone : Bool
    , cell : Cell
    , wholeRow : Bool

    -- flips with each announcement, so the same words are announced again
    , flip : Bool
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
    | SelectedAll Target Target
    | Collapsed
    | Scrolled Float
    | Started Start { row : String, column : String, text : String, own : String }
    | Typed String
    | Committed (Maybe Target)
    | Cancelled
    | Cleared { row : String, column : String, own : String }
    | Undid (Maybe Hop)
    | Redid (Maybe Hop)
    | NoOp


{-| How a key started editing: with the cell's text (Enter, F2, a double click) or
an empty text (Backspace, Delete), or with a printable key, which a fast typist's
next key adds to while the text box is not focused yet.
-}
type Start
    = WithText
    | WithKey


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
    State { id = id, cell = Nothing, anchor = Nothing, typed = Dict.empty, editing = Nothing, past = [], future = [], said = Nothing, scroll = 0 }


{-| Keep the focused cell and the typed text, and move the focus where a key asked.
-}
update : Msg -> State id -> ( State id, Cmd Msg )
update msg (State s) =
    case msg of
        Focused row column ->
            -- Another cell taking the focus ends an edit whose text box is gone (its
            -- row was filtered away; not every browser sends a blur for a removed box).
            case s.editing of
                Just e ->
                    if e.row == row && e.column == column then
                        ( State { s | cell = Just { row = row, column = column } }, Cmd.none )

                    else
                        ( State (record False e.row e.column (before e s.typed) (settle e s.typed) { s | cell = Just { row = row, column = column }, anchor = Nothing, editing = Nothing }), Cmd.none )

                Nothing ->
                    -- the focus that follows a Shift key or click already is the cell: the range stays
                    if s.cell == Just { row = row, column = column } then
                        ( State s, Cmd.none )

                    else
                        ( State { s | cell = Just { row = row, column = column }, anchor = Nothing, said = Nothing }, Cmd.none )

        Moved t ->
            ( State { s | cell = Just { row = t.row, column = t.column }, anchor = Nothing, said = Nothing, scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top) }, moveFocus s.id t )

        Extended from t ->
            ( State
                { s
                    | cell = Just { row = t.row, column = t.column }
                    , anchor = Just from
                    , said = Nothing
                    , scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top)
                }
            , moveFocus s.id t
            )

        SelectedAll top bottom ->
            ( State
                { s
                    | cell = Just { row = bottom.row, column = bottom.column }
                    , anchor = Just { row = top.row, column = top.column }
                    , said = Nothing
                    , scroll = Maybe.withDefault s.scroll (Maybe.map .offset bottom.top)
                }
            , moveFocus s.id bottom
            )

        Collapsed ->
            ( State { s | anchor = Nothing }, Cmd.none )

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
                        beginEdit row column start.text own s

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
                    ( State (record False e.row e.column (before e s.typed) (settle e s.typed) { s | editing = Nothing, anchor = Nothing, cell = Just { row = t.row, column = t.column }, scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top) })
                    , moveFocus s.id t
                    )

                ( Just e, Nothing ) ->
                    ( State (record False e.row e.column (before e s.typed) (settle e s.typed) { s | editing = Nothing }), Cmd.none )

        Cancelled ->
            case s.editing of
                Just e ->
                    ( State { s | editing = Nothing, typed = setTyped e.row e.column e.before s.typed }
                    , Internal.focus (cellDomId s.id e.row e.column) NoOp
                    )

                Nothing ->
                    ( State s, Cmd.none )

        Cleared cell ->
            ( State
                (record False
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

        NoOp ->
            ( State s, Cmd.none )


{-| The typed text as it was when the edit began.
-}
before : Editing -> Dict String (Dict String String) -> Dict String (Dict String String)
before e typed =
    setTyped e.row e.column e.before typed


{-| Write `next` as the typed text and, if it differs from `previous`, keep `previous` as a
step that touched this cell. A new step forgets what could be redone.
-}
record : Bool -> String -> String -> Dict String (Dict String String) -> Dict String (Dict String String) -> StateData -> StateData
record wholeRow row column previous next s =
    if previous == next then
        { s | typed = next }

    else
        { s | typed = next, past = List.take historyLimit ({ typed = previous, cell = { row = row, column = column }, wholeRow = wholeRow } :: s.past), future = [], said = Nothing }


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
                    { typed = s.typed, cell = step.cell, wholeRow = step.wholeRow }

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
                    , said = Just { undone = undoing, cell = cell, wholeRow = step.wholeRow, flip = not (Maybe.map .flip s.said |> Maybe.withDefault False) }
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
                |> Task.andThen (\_ -> Dom.focus t.domId)
                |> Task.attempt (\_ -> NoOp)

        Nothing ->
            Internal.focus t.domId NoOp


beginEdit : String -> String -> String -> String -> StateData -> ( State id, Cmd Msg )
beginEdit row column startText own s =
    ( State
        { s
            | cell = Just { row = row, column = column }
            , anchor = Nothing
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
focusedCell : Ids id -> State id -> Maybe { row : id, column : String }
focusedCell ids (State s) =
    s.cell
        |> Maybe.andThen
            (\cell ->
                Ids.fromKey ids cell.row |> Maybe.map (\row -> { row = row, column = cell.column })
            )


{-| The range of cells the user has selected with Shift+Arrow, Shift+click or Mod+A:
`from` is the cell where the selection started, `to` the cell that has the focus (the
range is the box between them, in the grid's row and column order). `Nothing` when
at most one cell is selected: the focused cell alone is `focusedCell`. Escape, a
plain arrow, a plain click and editing end the range.

It is the box in the order of the rows and columns last given to `view`, and is only
meaningful against them: `Nothing` when its anchor or corner is not in the ids given here.

-}
selection : Ids id -> State id -> Maybe { from : { row : id, column : String }, to : { row : id, column : String } }
selection ids (State s) =
    case ( s.anchor, s.cell ) of
        ( Just a, Just f ) ->
            if a == f then
                Nothing

            else
                Maybe.map2 (\from to -> { from = { row = from, column = a.column }, to = { row = to, column = f.column } })
                    (Ids.fromKey ids a.row)
                    (Ids.fromKey ids f.row)

        _ ->
            Nothing


{-| The cell being edited, if any.
-}
editing : Ids id -> State id -> Maybe { row : id, column : String }
editing ids (State s) =
    s.editing
        |> Maybe.andThen
            (\e ->
                Ids.fromKey ids e.row |> Maybe.map (\row -> { row = row, column = e.column })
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
    State (record True key cell s.typed removed { s | editing = forgetBefore (\e -> e.row == key) s.editing })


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
    }


defaults : Config id row msg
defaults =
    { rowKey = \index _ -> String.fromInt index
    , toId = Nothing
    , remote = Remote.Loading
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


{-| How a row is known: its id, with the `Ids` of the id type. Every row needs one,
unique in the grid; the focused cell and the typed text follow their row when the
rows are sorted. Without it a row is known by its position (as in `Klar.Table`)
and every column is read-only: `changes` could not name the rows, and typed text
would stay at its place when the order changes.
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


plain : String -> String -> Kind row -> Column row
plain id header kind =
    Column { id = id, header = header, kind = kind, editable = True, required = False, range = Nothing, whole = False }


{-| A text column: what the cell shows (`get`) and how a typed text goes into a
copy of the row (`set`). The text is kept and written exactly as typed.

    Grid.text "name" { header = "Product", get = .name, set = \value product -> { product | name = value } }

-}
text : String -> { header : String, get : row -> String, set : String -> row -> row } -> Column row
text id spec =
    plain id spec.header (TextKind { get = spec.get, set = spec.set })


{-| A number column. The cell shows the number as the language writes it, and a
typed text is read in that language (`1 234,5` in Norwegian, `1,234.5` in English;
the unclear `10.000` is refused, as in every number field of Klar). An empty cell
is `Nothing`. Add `required`, `range` or `whole`.

    Grid.number "price" { header = "Price", get = .price, set = \value product -> { product | price = value } }
        |> Grid.required
        |> Grid.range 0 100000

-}
number : String -> { header : String, get : row -> Maybe Float, set : Maybe Float -> row -> row } -> Column row
number id spec =
    plain id spec.header (NumberKind { get = spec.get, set = spec.set })


{-| An amount of money in one currency, exact (never a `Float`). The cell shows the
amount as the language writes it, without the currency (put it in the header), and a
typed text is read like `Money.parse` reads it: `1 234,50` in Norwegian, `1,234.50`
in English, the currency's code or symbol around it allowed, more decimals than the
currency has refused. An empty cell is `Nothing`; add `required`.

    Grid.money "price" { header = "Price (NOK)", currency = Money.nok, get = .price, set = \value product -> { product | price = value } }

-}
money : String -> { header : String, currency : Currency, get : row -> Maybe Money, set : Maybe Money -> row -> row } -> Column row
money id spec =
    plain id spec.header (MoneyKind { currency = spec.currency, get = spec.get, set = spec.set })


{-| A date. The cell shows it in the short form of the language (`20.10.2026` in
Norwegian, `2026-10-20` in English) and reads a typed date the way `Klar.DatePicker`
does (`20.10`, `2026-10-20`, `today`, `+3` with today from `settings`). An empty cell is
`Nothing`; add `required`.

    Grid.date "due" { header = "Due", get = .due, set = \value order -> { order | due = value } }

-}
date : String -> { header : String, get : row -> Maybe Date, set : Maybe Date -> row -> row } -> Column row
date id spec =
    plain id spec.header (DateKind { get = spec.get, set = spec.set })


{-| One of a few options (`Select.option value label`). The cell shows the label of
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

-}
choice : String -> Ids value -> { header : String, options : List (Select.Option value), get : row -> Maybe value, set : Maybe value -> row -> row } -> Column row
choice id ids spec =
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


columnId : Column row -> String
columnId (Column c) =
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
    , columns : List String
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
                            , columns = List.map Tuple.first valid
                            }
                )
                (keyed config)


{-| A cell whose typed text cannot be saved: the row id, the column id, the text as
typed and the problem, in the language of `settings`.
-}
type alias Problem id =
    { id : id
    , column : String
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
                                        Just { id = toId row, column = e.column.id, typed = e.typed, problem = problem }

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



-- IDS


{-| The DOM id of a cell, for `Klar.focus` (after a save, or to bring the user to a
problem): the row id and the column id.

    Klar.focus (Grid.cellId Ids.string model.grid "sku-17" "price") NoOp

-}
cellId : Ids id -> State id -> id -> String -> String
cellId ids (State s) row column =
    cellDomId s.id (Ids.toKey ids row) column


{-| The DOM id of the text box of the cell being edited, for `Klar.focus`.
-}
inputId : Ids id -> State id -> id -> String -> String
inputId ids (State s) row column =
    inputDomId s.id (Ids.toKey ids row) column


{-| Moves focus after your application removes a row, because the cell that had it is
gone. Focus goes to the cell in the same column as the grid's focused cell, in the next
row, else in the row before it, else to the grid itself (the id given to `init`). Give it
the row ids as they were **before** you removed the row, and the id that goes. Use it
after your update has taken the row out of the rows; the last argument is the message
the focus task sends (usually a no-op).

    RemoveRow id ->
        ( { model | products = Remote.map (List.filter (\p -> p.sku /= id)) model.products }
        , Grid.focusAfterRemoval Ids.string model.grid (model.products |> Remote.toMaybe |> Maybe.withDefault [] |> List.map .sku) id NoOp
        )

-}
focusAfterRemoval : Ids id -> State id -> List id -> id -> msg -> Cmd msg
focusAfterRemoval ids state rowIds removed done =
    Internal.focusFirst [ idAfterRemoval ids state rowIds removed ] done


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
        , Grid.columns [ Grid.text "name" { header = "Product", get = .name, set = \v p -> { p | name = v } } ]
        ]
        model.grid

-}
view : (Msg -> msg) -> List (Attribute id row msg) -> State id -> Html msg
view toMsg attributes (State s) =
    let
        config =
            configure attributes

        keys =
            List.map Tuple.first (keyed config)

        columnIds =
            List.map columnId config.columns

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
                    Window.window { overscan = 4, chunk = 16 } g s.scroll

                Nothing ->
                    { first = 0, end = rowCount, before = 0, after = 0 }

        -- The row of the Tab stop (the focused cell, or the one being edited) is always
        -- drawn, also when it is scrolled out of the window: its cell keeps the focus
        -- and its text box, and Tab comes back to it.
        pinned =
            case ( stop, geometry ) of
                ( Just ( key, _ ), Just _ ) ->
                    let
                        index =
                            indexOf key keys
                    in
                    if index >= 0 && not (Window.isDrawn drawn index) then
                        Just index

                    else
                        Nothing

                _ ->
                    Nothing

        env =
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
            , range = selectedRange s keys columnIds
            }

        problemCount =
            List.foldl (\( key, row ) n -> n + List.length (List.filter (\e -> isErr e.verdict) (editedCells config s key row))) 0 (keyed config)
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
                    (viewTable env config (drawnRanges drawn pinned) rowCount colCount
                        :: (if List.isEmpty loaded then
                                [ viewEmpty config ]

                            else
                                []
                           )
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
            ++ [ viewStatus config s.said problemCount ]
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


{-| "Undone: Price of Hammer": the row is named by the text of its first column. A
trailing no-break space on every other announcement makes the same words new to a
screen reader.
-}
saidText : Config id row msg -> Maybe Said -> String
saidText config said =
    case said of
        Nothing ->
            ""

        Just { undone, cell, wholeRow, flip } ->
            let
                header =
                    config.columns
                        |> List.filterMap
                            (\(Column c) ->
                                if c.id == cell.column then
                                    Just c.header

                                else
                                    Nothing
                            )
                        |> List.head
                        |> Maybe.withDefault cell.column

                rowName =
                    case ( config.columns, List.filter (\( k, _ ) -> k == cell.row) (keyed config) ) of
                        ( (Column firstColumn) :: _, ( _, row ) :: _ ) ->
                            let
                                shown =
                                    shownOf config.locale firstColumn row
                            in
                            if shown == "" then
                                cell.row

                            else
                                shown

                        _ ->
                            cell.row

                what =
                    if wholeRow then
                        Locale.pick config.locale { en = "revert of ", nb = "tilbakestilling av " } ++ rowName

                    else
                        header ++ Locale.pick config.locale { en = " of ", nb = " i " } ++ rowName
            in
            (if undone then
                Locale.pick config.locale { en = "Undone: ", nb = "Angret: " }

             else
                Locale.pick config.locale { en = "Redone: ", nb = "Gjort om igjen: " }
            )
                ++ what
                ++ "."
                ++ (if flip then
                        "\u{00A0}"

                    else
                        " "
                   )


isErr : Result e a -> Bool
isErr result =
    case result of
        Err _ ->
            True

        Ok _ ->
            False


viewTable : Env msg -> Config id row msg -> List ( Int, Int ) -> Int -> Int -> Html msg
viewTable env config ranges rowCount colCount =
    let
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
            ]
        , Internal.attrIf config.virtual (Event.on "scroll" (Decode.map (env.toMsg << Scrolled) (Decode.at [ "target", "scrollTop" ] Decode.float)))
        , Attr.id (gridDomId s.id)
        , Attr.attribute "role" "grid"
        , Internal.attrIf (config.ariaLabel /= "") (Attr.attribute "aria-label" config.ariaLabel)
        , Attr.attribute "aria-rowcount" (String.fromInt (rowCount + 1))
        , Attr.attribute "aria-colcount" (String.fromInt colCount)
        , Attr.attribute "aria-multiselectable" "true"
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
                            [ Html.text c.header ]
                    )
                    config.columns
                )
            ]
        , Keyed.node "div"
            [ Internal.cls [ "klar-data-grid__body" ], Attr.attribute "role" "rowgroup" ]
            (let
                all =
                    keyed config

                viewRow ri ( key, row ) =
                    ( key
                    , Html.div
                        [ Internal.cls [ "klar-data-grid__row" ]
                        , Attr.attribute "role" "row"
                        , Attr.attribute "aria-rowindex" (String.fromInt (ri + 2))
                        ]
                        (List.indexedMap (viewCell env ri key row) config.columns)
                    )

                -- each range of drawn rows, with the room of the rows before it that are not
                step ( from, to ) ( at, acc ) =
                    ( to
                    , acc
                        ++ (spacer (String.fromInt from) ((from - at) * rowPx)
                                :: List.indexedMap (\i pair -> viewRow (from + i) pair) (all |> List.drop from |> List.take (to - from))
                           )
                    )

                ( last, drawnRows ) =
                    List.foldl step ( 0, [] ) ranges
             in
             drawnRows ++ [ spacer "end" ((rowCount - last) * rowPx) ]
            )
        ]


{-| The room of the rows that are not drawn, above or below the drawn ones.
-}
spacer : String -> Int -> ( String, Html msg )
spacer name height =
    ( "spacer-" ++ name
    , if height > 0 then
        Html.div [ Internal.cls [ "klar-data-grid__spacer" ], Attr.attribute "aria-hidden" "true", Attr.style "height" (String.fromInt height ++ "px") ] []

      else
        Html.text ""
    )


{-| The ranges of rows to draw, in order: the window, and the pinned row when it is
outside it.
-}
drawnRanges : Window.Window -> Maybe Int -> List ( Int, Int )
drawnRanges drawn pinned =
    case pinned of
        Just index ->
            if index < drawn.first then
                [ ( index, index + 1 ), ( drawn.first, drawn.end ) ]

            else
                [ ( drawn.first, drawn.end ), ( index, index + 1 ) ]

        Nothing ->
            [ ( drawn.first, drawn.end ) ]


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
    case ( s.anchor, s.cell ) of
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
    , geometry : Maybe Window.Geometry
    , pageRows : Int
    , changedText : String
    , locale : Locale
    , today : Maybe Date
    }


first : List String -> List String -> Maybe ( String, String )
first keys columnIds =
    Maybe.map2 Tuple.pair (List.head keys) (List.head columnIds)


viewCell : Env msg -> Int -> String -> row -> Int -> Column row -> Html msg
viewCell env ri key row ci (Column c) =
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

        invalidAttributes =
            if problem /= Nothing then
                [ Attr.attribute "aria-invalid" "true", Attr.attribute "aria-describedby" problemId ]

            else
                []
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
         , Attr.tabindex
            (if here && not isEditing then
                0

             else
                -1
            )
         , Event.on "focus" (Decode.succeed (env.toMsg (Focused key c.id)))
         , Internal.attrIf (c.editable && not isEditing) (Event.on "dblclick" (Decode.succeed (env.toMsg (Started WithText { row = key, column = c.id, text = shown, own = own }))))
         , Internal.attrIf (not isEditing) (Event.preventDefaultOn "mousedown" (shiftClick env ri ci key))
         , Internal.attrIf (not isEditing) (Event.preventDefaultOn "keydown" (cellKeys env ri ci key c.editable { shown = shown, own = own }))
         ]
            ++ (if isEditing then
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
            [ Html.text shown
            , if changed then
                Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (" (" ++ env.changedText ++ ")") ]

              else
                Html.text ""
            , problemView
            ]
        )


{-| Shift+click extends the range to the cell. The browser's own default (focus, and
selecting the text between the two clicks) is prevented: the message moves the focus.
-}
shiftClick : Env msg -> Int -> Int -> String -> Decoder ( msg, Bool )
shiftClick env ri ci key =
    Decode.map2 Tuple.pair (Decode.field "shiftKey" Decode.bool) (Decode.oneOf [ Decode.field "button" Decode.int, Decode.succeed 0 ])
        |> Decode.andThen
            (\( shift, button ) ->
                case ( shift && button == 0, target env ri ci ) of
                    ( True, Just t ) ->
                        let
                            here =
                                stopCell env key (columnAt ci env)
                        in
                        Decode.succeed
                            ( env.toMsg (Extended (rangeStart env here) { t | top = Nothing }), True )

                    _ ->
                        if button == 0 && not shift && env.range /= Nothing then
                            -- a plain click on the focused cell sends no focus event: end the range here
                            Decode.succeed ( env.toMsg Collapsed, False )

                        else
                            Decode.fail "not a primary click with Shift: the focus event selects the cell"
            )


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
            , domId = cellDomId env.state.id key column
            , top = Maybe.map (\g -> { index = r, offset = Window.scrollToRow g env.state.scroll r }) env.geometry
            }
        )
        (Array.get r env.keys)
        (Array.get c env.columnIds)


{-| The keys of a cell that is not being edited: moves (each with the cell it goes
to; a key that would go nowhere is left to the browser) and the keys that start
editing.
-}
cellKeys : Env msg -> Int -> Int -> String -> Bool -> { shown : String, own : String } -> Decoder ( msg, Bool )
cellKeys env ri ci key editable texts =
    -- The targets are worked out when a key is pressed, not on every view: a view
    -- of 10 000 rows draws each cell with this decoder.
    Internal.keyEvent |> Decode.andThen (cellKey env ri ci key editable texts)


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

        -- the same move, extending the range
        extend name r c =
            if r == ri && c == ci then
                Nothing

            else
                target env r c |> Maybe.map (\t -> ( name, Extended (rangeStart env here) t ))

        selectAll name =
            Maybe.map2 (\corner far -> ( name, SelectedAll corner far )) (target env 0 0) (target env lastRow lastCol)

        start name value =
            if editable then
                Just ( name, Started WithText { row = key, column = columnAt ci env, text = value, own = texts.own } )

            else
                Nothing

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
                , extend "Shift+ArrowUp" (ri - 1) ci
                , extend "Shift+ArrowDown" (ri + 1) ci
                , extend "Shift+ArrowLeft" ri (ci - 1)
                , extend "Shift+ArrowRight" ri (ci + 1)
                , extend "Shift+Home" ri 0
                , extend "Shift+End" ri lastCol
                , extend "Mod+Shift+Home" 0 0
                , extend "Mod+Shift+End" lastRow lastCol
                , extend "Shift+PageUp" (max 0 (ri - env.pageRows)) ci
                , extend "Shift+PageDown" (min lastRow (ri + env.pageRows)) ci
                , extend "Mod+Shift+ArrowUp" 0 ci
                , extend "Mod+Shift+ArrowDown" lastRow ci
                , extend "Mod+Shift+ArrowLeft" ri 0
                , extend "Mod+Shift+ArrowRight" ri lastCol
                , selectAll "Mod+a"
                , selectAll "Mod+A"
                , if env.state.anchor /= Nothing then
                    Just ( "Escape", Collapsed )

                  else
                    Nothing
                , start "Enter" texts.shown
                , start "F2" texts.shown
                , if env.range /= Nothing then
                    Nothing

                  else
                    start "Backspace" ""
                , if editable && env.range == Nothing then
                    Just ( "Delete", Cleared { row = key, column = columnAt ci env, own = texts.own } )

                  else
                    Nothing
                ]
    in
    case keyName event |> Maybe.andThen (\name -> lookup name bindings) of
        Just msg ->
            Decode.succeed ( env.toMsg msg, True )

        Nothing ->
            -- Mod+Z, Mod+Y and Mod+Shift+Z are always the grid's on a cell (never the browser's),
            -- also when there is nothing to undo
            if List.member (keyName event) [ Just "Mod+z", Just "Mod+Z" ] then
                Decode.succeed ( env.toMsg (Undid (hopFor env True)), True )

            else if List.member (keyName event) [ Just "Mod+y", Just "Mod+Y", Just "Mod+Shift+z", Just "Mod+Shift+Z" ] then
                Decode.succeed ( env.toMsg (Redid (hopFor env False)), True )

            else if editable && String.length event.key == 1 && not ((event.ctrl || event.meta) && not event.alt) then
                -- a printable key starts editing with that key as the text
                Decode.succeed ( env.toMsg (Started WithKey { row = key, column = columnAt ci env, text = event.key, own = texts.own }), True )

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
            if step.wholeRow then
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


{-| The keys of the text box of a cell being edited. Tab and Shift+Tab at the ends
of the grid keep the text and leave the grid (the browser's Tab is not prevented).
-}
editKeys : Env msg -> Int -> Int -> Decoder ( msg, Bool )
editKeys env ri ci =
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
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                case keyName event of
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
