module Klar.DataGrid.Selection exposing (columnAt, cycleIn, editableFrom, farCorner, lookup, positionOf, rangeSize, rangeStart, selectedRange, shownAt, stopCell, target, targetAt, targetCells)

{-| The range of cells, the cell positions and the moves inside a range.
-}

import Array
import Klar.DataGrid.DomIds exposing (proxyDomId)
import Klar.DataGrid.Layout exposing (indexOf)
import Klar.DataGrid.Types exposing (Cell, Env, Range, StateData, Target)
import Klar.DataGrid.Values exposing (typedText)
import Klar.Internal.Window as Window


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


{-| The cells a key or a clipboard event works on: the range, else the cell itself, as
row and column indexes.
-}
targetCells : Env msg -> Int -> Int -> List ( Int, Int )
targetCells env ri ci =
    case env.range of
        Just r ->
            -- the column of Remove buttons (`onRemove`) is no cell to write
            List.concatMap (\row -> List.map (\col -> ( row, col )) (List.range r.start (min r.end (env.dataCols - 1)))) (List.range r.top r.bottom)

        Nothing ->
            [ ( ri, ci ) ]


{-| The text a cell shows: what was typed in it (while it can be edited in its row),
else the row's own text.
-}
shownAt : Env msg -> Int -> Int -> String
shownAt env r c =
    if env.editable r c then
        Maybe.map2 (\key column -> typedText key column env.state.typed) (Array.get r env.keys) (Array.get c env.columnIds)
            |> Maybe.andThen identity
            |> Maybe.withDefault (env.ownAt r c)

    else
        env.ownAt r c


{-| The number of cells of data in a range: the column of Remove buttons (`onRemove`)
is not counted.
-}
rangeSize : Env msg -> Range -> Int
rangeSize env r =
    (r.bottom - r.top + 1) * max 0 (min r.end (env.dataCols - 1) - r.start + 1)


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


{-| The cell at row `r` and column `c` (from 0), if there is one.
-}
target : Env msg -> Int -> Int -> Maybe Target
target env =
    targetAt
        { gridId = env.state.id
        , scroll = env.state.scroll
        , keys = env.keys
        , columnIds = env.columnIds
        , pins = env.pins
        , geometry = env.geometry
        , footed = env.footed
        }


{-| The cell at row `r` and column `c` (from 0) of a grid as the view draws it: the one
way a `Target` is made, for the keys (`target`) and for `Klar.DataGrid.focusCell`.
-}
targetAt :
    { gridId : String
    , scroll : Float
    , keys : Array.Array String
    , columnIds : Array.Array String
    , pins : Int
    , geometry : Maybe Window.Geometry
    , footed : Bool
    }
    -> Int
    -> Int
    -> Maybe Target
targetAt grid r c =
    Maybe.map2
        (\key column ->
            { row = key
            , column = column

            -- the focus goes to the clipboard box, which the view draws in the target cell
            , domId = proxyDomId grid.gridId
            , top =
                Maybe.map
                    (\g ->
                        { index = r
                        , offset = Window.scrollToRow g grid.scroll r
                        , pinned =
                            if grid.footed then
                                2

                            else
                                1
                        }
                    )
                    grid.geometry
            , pin =
                if grid.pins > 0 && c >= grid.pins then
                    Maybe.map2 (\first last -> { first = first, last = last })
                        (Array.get 0 grid.columnIds)
                        (Array.get (grid.pins - 1) grid.columnIds)

                else
                    Nothing
            }
        )
        (Array.get r grid.keys)
        (Array.get c grid.columnIds)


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

        editableAt ( row, col ) =
            env.editable row col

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
`step`, for Tab: read-only cells are passed over. Rows that `readOnlyWhen` locks are
passed over too, so a run of locked rows is walked cell by cell (tail-recursive, only
when the key comes).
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

    else if env.editable r c then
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
