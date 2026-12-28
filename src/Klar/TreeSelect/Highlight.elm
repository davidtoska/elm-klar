module Klar.TreeSelect.Highlight exposing (firstWhere, geometry, highlightIndex, navigable, nearest, orElse, posOfRow, rowsOf)

{-| Which row of the open tree is highlighted, and which rows the keyboard can
move to.
-}

import Array
import Klar.Picking.Index as Index exposing (Row(..))
import Klar.Picking.View as View
import Klar.Remote as Remote
import Klar.TreeSelect.Types exposing (Data, Pos(..))
import Klar.VirtualList as VirtualList


rowsOf : Data id -> Maybe (Index.Rows id)
rowsOf data =
    Maybe.map .rows data.cache


geometry : Int -> Data id -> VirtualList.Geometry
geometry rowsVisible data =
    { rowHeight = View.rowHeight
    , height = rowsVisible * View.rowHeight
    , count = rowsOf data |> Maybe.map (.rows >> Array.length) |> Maybe.withDefault 0
    , inset = 0
    }


navigable : Bool -> Row id -> Bool
navigable canRetry row =
    case row of
        NodeRow _ ->
            True

        FailedRow r ->
            canRetry && Remote.isRetryable r.problem

        StaleRow r ->
            canRetry && Remote.isRetryable r.stale.problem

        LoadingRow _ ->
            False


indexOfPos : Pos -> Index.Rows id -> Maybe Int
indexOfPos pos rows =
    case pos of
        AtNode key ->
            Index.rowIndex key rows

        AtRetry key ->
            Index.failureIndex key rows


posOfRow : Row id -> Maybe Pos
posOfRow row =
    case row of
        NodeRow item ->
            Just (AtNode item.entry.key)

        FailedRow r ->
            Just (AtRetry r.parent)

        StaleRow r ->
            Just (AtRetry r.parent)

        LoadingRow _ ->
            Nothing


{-| The row that is highlighted: the one the user moved to, or while there is none
the first match (when filtering) or the first row. A "Try again" row that went
away (the children are loading again) hands the highlight to its node, so the
user keeps their place.
-}
highlightIndex : Bool -> Data id -> Maybe Int
highlightIndex canRetry data =
    case data.cache of
        Nothing ->
            Nothing

        Just cache ->
            let
                resolve pos =
                    case indexOfPos pos cache.rows of
                        Just i ->
                            Just i

                        Nothing ->
                            case pos of
                                AtRetry parent ->
                                    Index.rowIndex parent cache.rows

                                AtNode _ ->
                                    Nothing
            in
            case data.highlighted |> Maybe.andThen resolve of
                Just i ->
                    Just i

                Nothing ->
                    let
                        isMatch row =
                            case row of
                                NodeRow item ->
                                    item.matched

                                _ ->
                                    False
                    in
                    if cache.rows.filtering then
                        case firstWhere isMatch cache.rows of
                            Just i ->
                                Just i

                            Nothing ->
                                firstWhere (navigable canRetry) cache.rows

                    else
                        firstWhere (navigable canRetry) cache.rows


firstWhere : (Row id -> Bool) -> Index.Rows id -> Maybe Int
firstWhere accept rows =
    case Array.get 0 rows.rows of
        Just row ->
            if accept row then
                Just 0

            else
                Index.nextRow accept 0 rows

        Nothing ->
            Nothing


orElse : Int -> Maybe Int -> Maybe Int
orElse fallback maybe =
    case maybe of
        Just i ->
            Just i

        Nothing ->
            Just fallback


{-| The nearest row to `from` in a direction that the predicate accepts.
-}
nearest : (Row id -> Bool) -> Int -> Int -> Index.Rows id -> Maybe Int
nearest accept direction from rows =
    let
        forward =
            if direction > 0 then
                firstFrom accept 1 from rows

            else
                firstFrom accept -1 from rows
    in
    case forward of
        Just i ->
            Just i

        Nothing ->
            firstFrom accept (negate direction) from rows


firstFrom : (Row id -> Bool) -> Int -> Int -> Index.Rows id -> Maybe Int
firstFrom accept direction from rows =
    case Array.get from rows.rows of
        Nothing ->
            Nothing

        Just row ->
            if accept row then
                Just from

            else
                firstFrom accept direction (from + direction) rows
