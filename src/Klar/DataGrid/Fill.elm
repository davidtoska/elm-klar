module Klar.DataGrid.Fill exposing (dataPart, fillCell, fillHandle, fillMove, fillOf, fillOver, fillPlan, fillRelease, fillReleaseAt, fillSource, fillToBlockEnd, filling, modHeld)

{-| The fill handle and Mod+D and Mod+R: the cells a fill writes.
-}

import Array
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode exposing (Decoder)
import Klar.DataGrid.Clipboard exposing (writesOf)
import Klar.DataGrid.Selection exposing (columnAt, positionOf, shownAt)
import Klar.DataGrid.Types exposing (Action(..), Cell, Env, Filling, Range, Writes)
import Klar.Internal as Internal
import Klar.Internal.Event as Event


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
            (\( r, ( tr, tc0 ) ) ->
                let
                    -- the column of Remove buttons (`onRemove`, last) is never filled: the
                    -- pointer over it is over the last column of data
                    tc =
                        min tc0 (env.dataCols - 1)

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
    (case env.range of
        Just r ->
            Just r

        Nothing ->
            env.stop
                |> Maybe.andThen (\( row, column ) -> positionOf env { row = row, column = column })
                |> Maybe.map (\( r, c ) -> { top = r, bottom = r, start = c, end = c })
    )
        |> Maybe.andThen (dataPart env)


{-| The part of a box in the columns of data: without the column of Remove buttons
(`onRemove`, the grid's last), which holds nothing to fill from or into. A box of Remove
cells alone has none (`Nothing`). The fill handle sits on this part's last cell, so a
range that ends in the Remove column (Shift+End) still has one.
-}
dataPart : Env msg -> Range -> Maybe Range
dataPart env r =
    if r.start > env.dataCols - 1 then
        Nothing

    else
        Just { r | end = min r.end (env.dataCols - 1) }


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
                    |> List.filterMap (\c -> env.seriesAt c (List.map (\r -> ( r, shownAt env r c )) (List.range source.top source.bottom)) |> Maybe.map (Tuple.pair c))
                    |> Dict.fromList

            else
                List.range source.top source.bottom
                    |> List.filterMap (\r -> env.seriesAt source.start (List.map (\c -> ( r, shownAt env r c )) (List.range source.start source.end)) |> Maybe.map (Tuple.pair r))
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
