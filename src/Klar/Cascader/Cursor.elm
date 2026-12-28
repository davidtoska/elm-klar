module Klar.Cascader.Cursor exposing (columnAt, cursorAt, cursorDepth, cursorKey, fromViewMove, listAt, posOfCell)

{-| Where the highlighted row is, and the columns and lists it lives in.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Klar.Cascader.Columns as Columns exposing (Cell(..), Column)
import Klar.Cascader.Ids exposing (columnId)
import Klar.Cascader.Layout exposing (navigable)
import Klar.Cascader.Types exposing (Data, Move(..), Pos(..))
import Klar.Picking.Index as Index exposing (Index)
import Klar.Picking.View as View
import Klar.VirtualList as VirtualList


listAt : Data id -> Int -> VirtualList.State
listAt data depth =
    Dict.get depth data.lists |> Maybe.withDefault (VirtualList.init (columnId data.id depth))


columnAt : Int -> Data id -> Maybe Column
columnAt depth data =
    data.cache |> Maybe.andThen (\cache -> List.drop depth cache.columns |> List.head)


posOfCell : Cell -> Maybe Pos
posOfCell cell =
    case cell of
        ItemCell key _ _ ->
            Just (AtNode key)

        FailedCell parent _ ->
            Just (AtRetry parent)

        StaleCell parent _ ->
            Just (AtRetry parent)

        PendingCell _ ->
            Nothing


{-| The depth of the column that holds the cursor.
-}
cursorDepth : Index id -> Pos -> Maybe Int
cursorDepth index pos =
    case pos of
        AtNode key ->
            Index.get key index |> Maybe.map .depth

        AtRetry parent ->
            Index.get parent index |> Maybe.map (\entry -> entry.depth + 1)


{-| Where the cursor is: its column and its place in it. Without a cursor of its
own, the first node that can be reached in the top level.
-}
cursorAt : Bool -> Data id -> Maybe ( Column, Int )
cursorAt canRetry data =
    case data.cache of
        Nothing ->
            Nothing

        Just cache ->
            let
                found =
                    data.cursor
                        |> Maybe.andThen
                            (\pos ->
                                cursorDepth cache.index pos
                                    |> Maybe.andThen (\depth -> List.drop depth cache.columns |> List.head)
                                    |> Maybe.andThen
                                        (\col ->
                                            (case pos of
                                                AtNode key ->
                                                    Columns.indexOfKey key col

                                                AtRetry parent ->
                                                    col.cells
                                                        |> Array.toList
                                                        |> List.indexedMap Tuple.pair
                                                        |> List.filter (\( _, cell ) -> posOfCell cell == Just (AtRetry parent))
                                                        |> List.head
                                                        |> Maybe.map Tuple.first
                                            )
                                                |> Maybe.map (Tuple.pair col)
                                        )
                            )

                -- a "Try again" row that went away (the children are loading
                -- again) hands the cursor to its branch, so the user keeps their place
                onBranch =
                    case data.cursor of
                        Just (AtRetry parent) ->
                            Index.get parent cache.index
                                |> Maybe.andThen (\entry -> List.drop entry.depth cache.columns |> List.head)
                                |> Maybe.andThen (\col -> Columns.indexOfKey parent col |> Maybe.map (Tuple.pair col))

                        _ ->
                            Nothing
            in
            case ( found, onBranch ) of
                ( Just here, _ ) ->
                    Just here

                ( Nothing, Just branch ) ->
                    Just branch

                ( Nothing, Nothing ) ->
                    List.head cache.columns
                        |> Maybe.andThen
                            (\col ->
                                Columns.firstItem (navigable canRetry) col |> Maybe.map (Tuple.pair col)
                            )


{-| The key of the node at the cursor, if it is a node.
-}
cursorKey : Bool -> Data id -> Maybe String
cursorKey canRetry data =
    case cursorAt canRetry data of
        Just ( col, i ) ->
            case Array.get i col.cells of
                Just (ItemCell key _ _) ->
                    Just key

                _ ->
                    Nothing

        Nothing ->
            Nothing


fromViewMove : View.Move -> Move
fromViewMove move =
    case move of
        View.MoveDown ->
            Down

        View.MoveUp ->
            Up

        View.MovePageDown ->
            PageDown

        View.MovePageUp ->
            PageUp

        View.MoveFirst ->
            First

        View.MoveLast ->
            Last

        View.MoveChoose ->
            Enter
