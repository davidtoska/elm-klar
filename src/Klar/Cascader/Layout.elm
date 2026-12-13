module Klar.Cascader.Layout exposing
    ( columnKey
    , commonLength
    , geometry
    , navigable
    , nearest
    , shorten
    )

{-| The pure helpers of `Klar.Cascader` for layout, text and moves: the geometry of a
column, the shortened path, the common part of two trails and the nearest row that
can take the highlight.

Not for application code.

-}

import Array
import Klar.Cascader.Columns exposing (Cell(..), Column)
import Klar.Picking.View as View
import Klar.Remote as Remote
import Klar.VirtualList as VirtualList


geometry : Int -> Int -> VirtualList.Geometry
geometry rowsVisible count =
    { rowHeight = View.rowHeight, height = rowsVisible * View.rowHeight, count = count, inset = 0 }


navigable : Bool -> Cell -> Bool
navigable canRetry cell =
    case cell of
        ItemCell _ _ _ ->
            True

        FailedCell _ problem ->
            canRetry && Remote.isRetryable problem

        StaleCell _ stale ->
            canRetry && Remote.isRetryable stale.problem

        PendingCell _ ->
            False


commonLength : List String -> List String -> Int
commonLength a b =
    case ( a, b ) of
        ( x :: xs, y :: ys ) ->
            if x == y then
                1 + commonLength xs ys

            else
                0

        _ ->
            0


nearest : (Cell -> Bool) -> Int -> Int -> Column -> Maybe Int
nearest accept direction from col =
    let
        search dir start =
            case Array.get start col.cells of
                Nothing ->
                    Nothing

                Just cell ->
                    if accept cell then
                        Just start

                    else
                        search dir (start + dir)
    in
    case search direction from of
        Just j ->
            Just j

        Nothing ->
            search (negate direction) from


columnKey : Column -> String
columnKey col =
    String.fromInt col.depth ++ ":" ++ Maybe.withDefault "" col.parent


{-| A long path with its middle left out: the top, "…", and the last label.
-}
shorten : String -> List String -> String
shorten separator_ labels =
    let
        full =
            String.join separator_ labels
    in
    case labels of
        first :: rest ->
            if String.length full <= 44 || List.length rest < 2 then
                full

            else
                String.join separator_ [ first, "…", List.reverse rest |> List.head |> Maybe.withDefault "" ]

        [] ->
            full
