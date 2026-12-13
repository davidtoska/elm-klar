module Klar.DataGrid exposing
    ( Attribute
    , Column
    , Msg
    , State
    , ariaLabel
    , cellDomId
    , columns
    , focusedCell
    , init
    , rowId
    , rows
    , text
    , update
    , view
    )

{-| An editable grid of typed cells (design: `website/GRID.md`).

Slice 1, not exposed yet: the frame of the grid. Read-only text columns, the
WAI-ARIA data grid roles, one Tab stop (a roving `tabindex` on the focused cell)
and the navigation keys: the arrows, Home and End (in the row), Mod+Home and
Mod+End (the first and the last cell), PageUp and PageDown (ten rows). Editing,
the typed columns and their rules come in the next slices.

The state holds only strings: the DOM id of the grid and the focused cell (row key
and column id). The key handlers in `view` know the neighbouring cell and put it in
the message, so `update` needs neither rows nor columns, as in `Klar.Table`.

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Json.Decode as Decode
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Event as Event



-- STATE


{-| What the grid remembers: which cell has the Tab stop. The type variable is the
application's row id type, as in `Grid.rowId`.
-}
type State id
    = State StateData


type alias StateData =
    { id : String
    , cell : Maybe Cell
    }


type alias Cell =
    { row : String
    , column : String
    }


{-| A grid message: give it to `update`.
-}
type Msg
    = Focused String String
    | Moved String String String
    | NoOp


{-| A grid with this DOM id (unique on the page).
-}
init : String -> State id
init id =
    State { id = id, cell = Nothing }


{-| Keep the focused cell, and move the focus when a key asked for another cell.
-}
update : Msg -> State id -> ( State id, Cmd Msg )
update msg (State s) =
    case msg of
        Focused row column ->
            ( State { s | cell = Just { row = row, column = column } }, Cmd.none )

        Moved row column domId ->
            ( State { s | cell = Just { row = row, column = column } }, Internal.focus domId NoOp )

        NoOp ->
            ( State s, Cmd.none )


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



-- ATTRIBUTES


{-| An attribute of `view`.
-}
type Attribute id row msg
    = Attribute (Config row -> Config row)


type alias Config row =
    { rowKey : row -> String
    , rows : List row
    , columns : List (Column row)
    , ariaLabel : String
    }


defaults : Config row
defaults =
    { rowKey = \_ -> ""
    , rows = []
    , columns = []
    , ariaLabel = ""
    }


configure : List (Attribute id row msg) -> Config row
configure attributes =
    List.foldl (\(Attribute f) config -> f config) defaults attributes


{-| How a row is known: its id, with the `Ids` of the id type. Every row needs one,
unique in the grid; the focused cell follows its row when the rows are sorted.
-}
rowId : Ids id -> (row -> id) -> Attribute id row msg
rowId ids toId =
    Attribute (\config -> { config | rowKey = \row -> Ids.toKey ids (toId row) })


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



-- COLUMNS


{-| A column: an id (unique in the grid), a header, and how a cell shows its row.
-}
type Column row
    = Column
        { id : String
        , header : String
        , show : row -> String
        }


{-| A text column. In slice 1 it is read-only.
-}
text : String -> { header : String, get : row -> String } -> Column row
text id spec =
    Column { id = id, header = spec.header, show = spec.get }


columnId : Column row -> String
columnId (Column c) =
    c.id



-- IDS


{-| The DOM id of a cell: the grid id, `-c-`, the row key and the column id, each
made safe for an id.
-}
cellDomId : String -> String -> String -> String
cellDomId gridId row column =
    gridId ++ "-c-" ++ Internal.sanitizeId row ++ "-" ++ Internal.sanitizeId column



-- VIEW


pageSize : Int
pageSize =
    10


{-| The grid. Draw it with the rows and the columns as attributes:

    Grid.view GridMsg
        [ Grid.ariaLabel "Price list"
        , Grid.rowId Ids.string .sku
        , Grid.rows model.products
        , Grid.columns [ Grid.text "name" { header = "Product", get = .name } ]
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
            , gridId = s.id
            , keys = keys
            , columnIds = columnIds
            , stop = stop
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
    , gridId : String
    , keys : List String
    , columnIds : List String
    , stop : Maybe ( String, String )
    }


first : List String -> List String -> Maybe ( String, String )
first keys columnIds =
    Maybe.map2 Tuple.pair (List.head keys) (List.head columnIds)


viewCell : Env msg -> Int -> String -> row -> Int -> Column row -> Html msg
viewCell env ri key row ci (Column c) =
    let
        here =
            env.stop == Just ( key, c.id )
    in
    Html.div
        [ Internal.cls [ "klar-data-grid__cell" ]
        , Attr.id (cellDomId env.gridId key c.id)
        , Attr.attribute "role" "gridcell"
        , Attr.attribute "aria-colindex" (String.fromInt (ci + 1))
        , Attr.attribute "aria-readonly" "true"
        , Attr.tabindex
            (if here then
                0

             else
                -1
            )
        , Event.on "focus" (Decode.succeed (env.toMsg (Focused key c.id)))
        , Internal.onKeys (keyBindings env ri ci)
        ]
        [ Html.text (c.show row) ]


{-| The keys of the cell in row `ri` and column `ci` (from 0), each with the cell
it goes to. A key that would go nowhere is left out, so the browser keeps it (and
the page scrolls at the edge as it would).
-}
keyBindings : Env msg -> Int -> Int -> List ( String, msg )
keyBindings env ri ci =
    let
        lastRow =
            List.length env.keys - 1

        lastCol =
            List.length env.columnIds - 1

        go name r c =
            if (r == ri && c == ci) || r < 0 || c < 0 || r > lastRow || c > lastCol then
                Nothing

            else
                Maybe.map2
                    (\key column -> ( name, env.toMsg (Moved key column (cellDomId env.gridId key column)) ))
                    (at r env.keys)
                    (at c env.columnIds)
    in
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
        ]


at : Int -> List a -> Maybe a
at index list =
    List.head (List.drop index list)
