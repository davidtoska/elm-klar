module Klar.DataGrid exposing
    ( Attribute
    , Change
    , Column
    , Msg
    , State
    , ariaLabel
    , cellDomId
    , changes
    , columns
    , editing
    , focusedCell
    , init
    , inputDomId
    , readOnly
    , revertAll
    , revertRow
    , rowId
    , rows
    , settings
    , text
    , update
    , view
    )

{-| An editable grid of typed cells (design: `website/GRID.md`).

Not exposed yet. Slices 1 and 2: text columns, the WAI-ARIA data grid roles, one Tab
stop (a roving `tabindex` on the focused cell), the navigation keys, and editing.

Keys on a cell: the arrows, Home and End (in the row), Mod+Home and Mod+End (the
first and the last cell), PageUp and PageDown (ten rows). Enter or F2 starts editing
with the cell's text; a printable key starts editing with that key as the text;
Backspace and Delete start editing with an empty text. Read-only cells do not edit.

Keys while editing: Enter keeps the text and moves down (Shift+Enter up), Tab keeps it
and moves right (Shift+Tab left), wrapping to the next row and leaving the grid at
its first and last cell. Escape puts back the text the cell had when editing started
and keeps the focus on the cell. Leaving the text box with the pointer keeps the text.
The arrows belong to the text box.

What the user typed is kept as typed (AGENTS.md rule 7) until `revertRow` or
`revertAll`. The application reads the edited rows with `changes`: each with the row
as it was and the row with the typed values written in by the columns' `set`.

The state holds only strings: the DOM id of the grid, the focused cell (row key and
column id), the typed text per cell and the cell being edited. The key handlers in
`view` know the neighbouring cell and put it in the message, so `update` needs neither
rows nor columns, as in `Klar.Table`.

-}

import Array exposing (Array)
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Json.Decode as Decode exposing (Decoder)
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)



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
    , typed : Dict String (Dict String String)
    , editing : Maybe Editing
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
    }


{-| A grid message: give it to `update`.
-}
type Msg
    = Focused String String
    | Moved String String String
    | Started String String String
    | Typed String
    | Committed (Maybe Target)
    | Cancelled
    | NoOp


type alias Target =
    { row : String
    , column : String
    , domId : String
    }


{-| A grid with this DOM id (unique on the page).
-}
init : String -> State id
init id =
    State { id = id, cell = Nothing, typed = Dict.empty, editing = Nothing }


{-| Keep the focused cell and the typed text, and move the focus where a key asked.
-}
update : Msg -> State id -> ( State id, Cmd Msg )
update msg (State s) =
    case msg of
        Focused row column ->
            ( State { s | cell = Just { row = row, column = column } }, Cmd.none )

        Moved row column domId ->
            ( State { s | cell = Just { row = row, column = column } }, Internal.focus domId NoOp )

        Started row column startText ->
            ( State
                { s
                    | cell = Just { row = row, column = column }
                    , editing = Just { row = row, column = column, before = typedText row column s.typed }
                    , typed = setTyped row column (Just startText) s.typed
                }
            , Internal.focus (inputDomId s.id row column) NoOp
            )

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

                ( Just _, Just t ) ->
                    ( State { s | editing = Nothing, cell = Just { row = t.row, column = t.column } }
                    , Internal.focus t.domId NoOp
                    )

                ( Just _, Nothing ) ->
                    ( State { s | editing = Nothing }, Cmd.none )

        Cancelled ->
            case s.editing of
                Just e ->
                    ( State { s | editing = Nothing, typed = setTyped e.row e.column e.before s.typed }
                    , Internal.focus (cellDomId s.id e.row e.column) NoOp
                    )

                Nothing ->
                    ( State s, Cmd.none )

        NoOp ->
            ( State s, Cmd.none )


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
    State
        { s
            | typed = Dict.remove key s.typed
            , editing =
                case s.editing of
                    Just e ->
                        if e.row == key then
                            Nothing

                        else
                            Just e

                    Nothing ->
                        Nothing
        }


{-| Forget everything that was typed, after a save (the application's rows now hold
the values) or to throw the edits away.
-}
revertAll : State id -> State id
revertAll (State s) =
    State { s | typed = Dict.empty, editing = Nothing }



-- ATTRIBUTES


{-| An attribute of `view` (and of `changes`, which reads the same rows and columns).
-}
type Attribute id row msg
    = Attribute (Config id row -> Config id row)


type alias Config id row =
    { rowKey : row -> String
    , toId : Maybe (row -> id)
    , rows : List row
    , columns : List (Column row)
    , ariaLabel : String
    , locale : Locale
    }


defaults : Config id row
defaults =
    { rowKey = \_ -> ""
    , toId = Nothing
    , rows = []
    , columns = []
    , ariaLabel = ""
    , locale = Settings.locale Settings.default
    }


configure : List (Attribute id row msg) -> Config id row
configure attributes =
    List.foldl (\(Attribute f) config -> f config) defaults attributes


{-| How a row is known: its id, with the `Ids` of the id type. Every row needs one,
unique in the grid; the focused cell and the typed text follow their row when the
rows are sorted.
-}
rowId : Ids id -> (row -> id) -> Attribute id row msg
rowId ids toId =
    Attribute (\config -> { config | rowKey = \row -> Ids.toKey ids (toId row), toId = Just toId })


{-| The rows, in the order they are drawn.
-}
rows : List row -> Attribute id row msg
rows list =
    Attribute (\config -> { config | rows = list })


{-| The columns, in the order they are drawn.
-}
columns : List (Column row) -> Attribute id row msg
columns list =
    Attribute (\config -> { config | columns = list })


{-| The accessible name of the grid, for a grid with no visible heading.
-}
ariaLabel : String -> Attribute id row msg
ariaLabel name =
    Attribute (\config -> { config | ariaLabel = name })


{-| The language of the grid's own text, from the application's settings.
-}
settings : Settings -> Attribute id row msg
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })



-- COLUMNS


{-| A column: an id (unique in the grid), a header, how a cell shows its row and how
a typed text is written back into a copy of the row.
-}
type Column row
    = Column
        { id : String
        , header : String
        , get : row -> String
        , set : String -> row -> row
        , editable : Bool
        }


{-| A text column: what the cell shows (`get`) and how a typed text goes into a
copy of the row (`set`). The text is kept exactly as typed.

    Grid.text "name" { header = "Product", get = .name, set = \value product -> { product | name = value } }

-}
text : String -> { header : String, get : row -> String, set : String -> row -> row } -> Column row
text id spec =
    Column { id = id, header = spec.header, get = spec.get, set = spec.set, editable = True }


{-| A column that is shown but not edited (`aria-readonly`).
-}
readOnly : Column row -> Column row
readOnly (Column c) =
    Column { c | editable = False }


columnId : Column row -> String
columnId (Column c) =
    c.id



-- CHANGES


{-| An edited row: its id, the row as the application gave it, the row with the
typed values written in, and the ids of the columns whose text differs.
-}
type alias Change id row =
    { id : id
    , before : row
    , after : row
    , columns : List String
    }


{-| The rows with typed text that differs from the row's own values, in the order of
the rows. Give it the same attributes as `view` (it needs `rowId`, `rows` and
`columns`). A cell whose typed text equals the row's value is no change.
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
                (\row ->
                    let
                        key =
                            config.rowKey row

                        edited =
                            List.filterMap
                                (\(Column c) ->
                                    case typedText key c.id s.typed of
                                        Just value ->
                                            if c.editable && value /= c.get row then
                                                Just ( c, value )

                                            else
                                                Nothing

                                        Nothing ->
                                            Nothing
                                )
                                config.columns
                    in
                    if List.isEmpty edited then
                        Nothing

                    else
                        Just
                            { id = toId row
                            , before = row
                            , after = List.foldl (\( c, value ) acc -> c.set value acc) row edited
                            , columns = List.map (\( c, _ ) -> c.id) edited
                            }
                )
                config.rows



-- IDS


{-| The DOM id of a cell: the grid id, `-c-`, the row key and the column id, each
made safe for an id.
-}
cellDomId : String -> String -> String -> String
cellDomId gridId row column =
    gridId ++ "-c-" ++ Internal.sanitizeId row ++ "-" ++ Internal.sanitizeId column


{-| The DOM id of the text box of a cell being edited.
-}
inputDomId : String -> String -> String -> String
inputDomId gridId row column =
    cellDomId gridId row column ++ "-input"



-- VIEW


pageSize : Int
pageSize =
    10


{-| The grid. Draw it with the rows and the columns as attributes:

    Grid.view GridMsg
        [ Grid.ariaLabel "Price list"
        , Grid.rowId Ids.string .sku
        , Grid.rows model.products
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
            List.map config.rowKey config.rows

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

        env =
            { toMsg = toMsg
            , state = s
            , keys = Array.fromList keys
            , columnIds = Array.fromList columnIds
            , lastRow = rowCount - 1
            , lastCol = colCount - 1
            , stop = stop
            , changedText = Locale.pick config.locale { en = "changed", nb = "endret" }
            }
    in
    Html.div
        [ Internal.cls [ "klar-data-grid" ]
        , Attr.id s.id
        , Attr.attribute "role" "grid"
        , Internal.attrIf (config.ariaLabel /= "") (Attr.attribute "aria-label" config.ariaLabel)
        , Attr.attribute "aria-rowcount" (String.fromInt (rowCount + 1))
        , Attr.attribute "aria-colcount" (String.fromInt colCount)
        ]
        [ Html.div [ Internal.cls [ "klar-data-grid__head" ], Attr.attribute "role" "rowgroup" ]
            [ Html.div [ Internal.cls [ "klar-data-grid__row" ], Attr.attribute "role" "row", Attr.attribute "aria-rowindex" "1" ]
                (List.indexedMap
                    (\ci (Column c) ->
                        Html.div
                            [ Internal.cls [ "klar-data-grid__header" ]
                            , Attr.attribute "role" "columnheader"
                            , Attr.attribute "aria-colindex" (String.fromInt (ci + 1))
                            ]
                            [ Html.text c.header ]
                    )
                    config.columns
                )
            ]
        , Keyed.node "div"
            [ Internal.cls [ "klar-data-grid__body" ], Attr.attribute "role" "rowgroup" ]
            (List.indexedMap
                (\ri row ->
                    let
                        key =
                            config.rowKey row
                    in
                    ( key
                    , Html.div
                        [ Internal.cls [ "klar-data-grid__row" ]
                        , Attr.attribute "role" "row"
                        , Attr.attribute "aria-rowindex" (String.fromInt (ri + 2))
                        ]
                        (List.indexedMap (viewCell env ri key row) config.columns)
                    )
                )
                config.rows
            )
        ]


type alias Env msg =
    { toMsg : Msg -> msg
    , state : StateData
    , keys : Array String
    , columnIds : Array String
    , lastRow : Int
    , lastCol : Int
    , stop : Maybe ( String, String )
    , changedText : String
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
            c.get row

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
    in
    Html.div
        [ Internal.cls
            [ "klar-data-grid__cell"
            , if changed then
                "klar-data-grid__cell--changed"

              else
                ""
            , if isEditing then
                "klar-data-grid__cell--editing"

              else
                ""
            ]
        , Attr.id domId
        , Attr.attribute "role" "gridcell"
        , Attr.attribute "aria-colindex" (String.fromInt (ci + 1))
        , Internal.attrIf (not c.editable) (Attr.attribute "aria-readonly" "true")
        , Attr.tabindex
            (if here && not isEditing then
                0

             else
                -1
            )
        , Event.on "focus" (Decode.succeed (env.toMsg (Focused key c.id)))
        , Internal.attrIf (not isEditing) (Event.preventDefaultOn "keydown" (cellKeys env ri ci key c.editable shown))
        ]
        (if isEditing then
            [ Html.input
                [ Internal.cls [ "klar-data-grid__input" ]
                , Attr.id (inputDomId s.id key c.id)
                , Attr.type_ "text"
                , Attr.value shown
                , Attr.attribute "aria-label" c.header
                , Event.on "input" (Decode.map (env.toMsg << Typed) (Decode.at [ "target", "value" ] Decode.string))
                , Event.on "blur" (Decode.succeed (env.toMsg (Committed Nothing)))
                , Event.preventDefaultOn "keydown" (editKeys env ri ci)
                ]
                []
            ]

         else
            [ Html.text shown
            , if changed then
                Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (" (" ++ env.changedText ++ ")") ]

              else
                Html.text ""
            ]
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
    Maybe.map2 (\key column -> { row = key, column = column, domId = cellDomId env.state.id key column })
        (Array.get r env.keys)
        (Array.get c env.columnIds)


{-| The keys of a cell that is not being edited: moves (each with the cell it goes
to; a key that would go nowhere is left to the browser) and the keys that start
editing.
-}
cellKeys : Env msg -> Int -> Int -> String -> Bool -> String -> Decoder ( msg, Bool )
cellKeys env ri ci key editable shown =
    let
        lastRow =
            env.lastRow

        lastCol =
            env.lastCol

        go name r c =
            if r == ri && c == ci then
                Nothing

            else
                target env r c |> Maybe.map (\t -> ( name, Moved t.row t.column t.domId ))

        start name value =
            if editable then
                Just ( name, Started key (columnAt ci env) value )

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
                , go "PageUp" (max 0 (ri - pageSize)) ci
                , go "PageDown" (min lastRow (ri + pageSize)) ci
                , start "Enter" shown
                , start "F2" shown
                , start "Backspace" ""
                , start "Delete" ""
                ]
    in
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                case keyName event |> Maybe.andThen (\name -> lookup name bindings) of
                    Just msg ->
                        Decode.succeed ( env.toMsg msg, True )

                    Nothing ->
                        if editable && String.length event.key == 1 && not event.ctrl && not event.meta && not event.alt then
                            -- a printable key starts editing with that key as the text
                            Decode.succeed ( env.toMsg (Started key (columnAt ci env) event.key), True )

                        else
                            Decode.fail "a key the grid leaves alone"
            )


{-| The keys of the text box of a cell being edited. Tab and Shift+Tab at the ends
of the grid keep the text and leave the grid (the browser's Tab is not prevented).
-}
editKeys : Env msg -> Int -> Int -> Decoder ( msg, Bool )
editKeys env ri ci =
    let
        lastCol =
            env.lastCol

        commitTo maybeTarget =
            case maybeTarget of
                Just t ->
                    ( env.toMsg (Committed (Just t)), True )

                Nothing ->
                    ( env.toMsg (Committed Nothing), True )

        next =
            if ci < lastCol then
                target env ri (ci + 1)

            else
                target env (ri + 1) 0

        previous =
            if ci > 0 then
                target env ri (ci - 1)

            else
                target env (ri - 1) lastCol
    in
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                case keyName event of
                    Just "Enter" ->
                        Decode.succeed (commitTo (target env (ri + 1) ci))

                    Just "Shift+Enter" ->
                        Decode.succeed (commitTo (target env (ri - 1) ci))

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
