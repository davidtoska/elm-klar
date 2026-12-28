module Klar.DataGrid.Focus exposing (edgeScroll, edgeStep, edgeStepMax, edgeZone, holdFocus, moveFocus, refocus, reveal)

{-| The commands that move the focus and scroll the grid.
-}

import Browser.Dom as Dom
import Klar.DataGrid.DomIds exposing (cellDomId, gridDomId, inputDomId, proxyDomId)
import Klar.DataGrid.Layout exposing (rowPx)
import Klar.DataGrid.Types exposing (Action(..), Arrival(..), Pointer, StateData, Target)
import Klar.DataGrid.Values exposing (removeColumnId)
import Klar.Internal as Internal
import Klar.Internal.Window as Window
import Task


{-| Give the focus to the clipboard box of the focused cell (it is drawn in the view
that follows the message, which `Internal.focus` waits for).
-}
holdFocus : String -> Cmd Action
holdFocus gridId =
    Internal.focus (proxyDomId gridId) NoOp


{-| A focus event for the focused cell, to read the keys that wait: the cell itself takes the
focus from its clipboard box (never the page, where a key would be lost), and `Focused` gives it
back. A cell being edited reads them when its text box takes the focus.
-}
refocus : StateData -> Cmd Action
refocus s =
    case ( s.editing, s.cell ) of
        ( Just e, _ ) ->
            Internal.focus (inputDomId s.id e.row e.column) NoOp

        ( Nothing, Just cell ) ->
            Internal.focus (cellDomId s.id cell.row cell.column) NoOp

        ( Nothing, Nothing ) ->
            Cmd.none


{-| Focus the cell a key moved to. The clipboard box takes the focus in the frame that
draws it (a `virtual` grid draws the row at once: the offset is in the state), so no key
typed on falls outside the grid. The grid and the page are scrolled in the frames after
that, which ends in `Reveal`: by then the keys may have gone on.
-}
moveFocus : String -> Target -> Cmd Action
moveFocus gridId t =
    let
        arrived =
            Task.attempt (Result.map (Reveal t) >> Result.withDefault NoOp)
    in
    Cmd.batch
        [ Internal.focus t.domId NoOp
        , case t.top of
            Just top ->
                -- the offset again from the box as it is (its real height, a sideways
                -- scroll bar, the size of the font), so the row is in view under the header
                -- and above a footer of totals (both sticky: `pinned` rows)
                Dom.getViewportOf (gridDomId gridId)
                    |> Task.andThen
                        (\viewport ->
                            Dom.setViewportOf (gridDomId gridId)
                                viewport.viewport.x
                                (Window.scrollToRow
                                    { rowHeight = rowPx, viewport = round viewport.viewport.height - rowPx * top.pinned, count = top.index + 1 }
                                    viewport.viewport.y
                                    top.index
                                )
                        )
                    |> Task.andThen (\_ -> arrival gridId t)
                    |> arrived

            Nothing ->
                arrival gridId t |> arrived
        ]


arrival : String -> Target -> Task.Task Dom.Error Arrival
arrival gridId t =
    Dom.getElement (cellDomId gridId t.row t.column)
        |> Task.map
            (\e ->
                if e.element.y < e.viewport.y || e.element.y + e.element.height > e.viewport.y + e.viewport.height then
                    OutOfPage

                else
                    InPage
            )


{-| Bring the target cell into the page's view when the page does not show all of it (the
grid runs below the window), and then into the grid's own (`revealColumn`). The focus goes to the clipboard box, whose text is
selected, and Chrome scrolls nothing for that focus (it would show only a caret); the
cell itself, focused first, is scrolled into view by the browser in whatever scrolls the
page (Elm can scroll only the window or an element it knows the id of). Its `focus`
event (`Focused`, the cell the state already has) changes nothing; the clipboard box, or
the text box (`input`) of an edit the user has started meanwhile, takes the focus right
after.
-}
reveal : String -> Maybe String -> Target -> Arrival -> Cmd Action
reveal gridId input t place =
    (case place of
        OutOfPage ->
            Dom.focus (cellDomId gridId t.row t.column)

        InPage ->
            Task.succeed ()
    )
        |> Task.andThen (\_ -> Dom.focus (Maybe.withDefault t.domId input))
        |> Task.onError (\_ -> Task.succeed ())
        |> Task.andThen (\_ -> revealColumn gridId t)
        |> Task.attempt (\_ -> NoOp)


{-| Scroll the box sideways so the target cell is in view. The focus is in the
clipboard box, a hidden text box, and Chrome does not scroll a focused text box
into view the way it does a focused cell, so the grid does it: the cell's place is
read from the box as it is after the focus (a scroll the browser did itself leaves
nothing to do). The cell is kept clear of the pinned columns at the start (`pinned`)
and of the column of Remove buttons pinned to the end (`onRemove`).
-}
revealColumn : String -> Target -> Task.Task Dom.Error ()
revealColumn gridId t =
    let
        -- the width of the pinned columns the cell must stay clear of (`pinned`): from
        -- the start of the first to the end of the last, which sit side by side
        pinWidth =
            case t.pin of
                Just pin ->
                    Task.map2 (\first last -> last.element.x + last.element.width - first.element.x)
                        (Dom.getElement (cellDomId gridId t.row pin.first))
                        (Dom.getElement (cellDomId gridId t.row pin.last))
                        |> Task.onError (\_ -> Task.succeed 0)

                Nothing ->
                    Task.succeed 0

        -- the width of the column of Remove buttons pinned to the end (`onRemove`), the
        -- row's own cell of it: 0 without one, and for a target in it
        endWidth =
            if t.column == removeColumnId then
                Task.succeed 0

            else
                Dom.getElement (cellDomId gridId t.row removeColumnId)
                    |> Task.map (\e -> e.element.width)
                    |> Task.onError (\_ -> Task.succeed 0)
    in
    Task.map5
        (\viewport box cell pinned pinnedEnd ->
            let
                -- the cell's left edge from the box's left edge (its 1px border is
                -- not worth reading: a cell is never hidden by it), less the pinned
                -- column over the start of the box, and the width of what the box
                -- shows (without a vertical scroll bar)
                left =
                    cell.element.x - box.element.x - pinned

                shown =
                    viewport.viewport.width - pinned - pinnedEnd

                x =
                    if left < 0 then
                        viewport.viewport.x + left

                    else if left + cell.element.width > shown then
                        -- a cell wider than the box shows its start
                        viewport.viewport.x + Basics.min left (left + cell.element.width - shown)

                    else
                        viewport.viewport.x
            in
            { from = viewport.viewport.x, to = x, y = viewport.viewport.y }
        )
        (Dom.getViewportOf (gridDomId gridId))
        (Dom.getElement (gridDomId gridId))
        (Dom.getElement (cellDomId gridId t.row t.column))
        pinWidth
        endWidth
        |> Task.andThen
            (\m ->
                if m.to == m.from then
                    Task.succeed ()

                else
                    Dom.setViewportOf (gridDomId gridId) m.to m.y
            )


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
edgeScroll : String -> Pointer -> Cmd Action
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
