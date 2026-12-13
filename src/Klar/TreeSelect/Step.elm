module Klar.TreeSelect.Step exposing (step)

{-| What each message of a field does to its data.
-}

import Array
import Dict
import Klar.Internal as Internal
import Klar.Picking as Picking
import Klar.Picking.Cover as Cover
import Klar.Picking.Index as Index exposing (Kids(..), Row(..))
import Klar.TreeSelect.Data as Data
import Klar.TreeSelect.Highlight as Highlight
import Klar.TreeSelect.Types exposing (Action(..), Data, Env, Move(..), searchId)
import Klar.VirtualList as VirtualList
import Set


step : Action id -> Data id -> ( Data id, Cmd (Action id) )
step msg data =
    case msg of
        Open env text ->
            if data.open then
                -- characters typed on the field before focus reached the search box
                if text == "" then
                    ( data, Cmd.none )

                else
                    step (QueryChanged env (data.query ++ text)) data

            else
                openWith env text data

        Backspace env ->
            if not data.open then
                ( data, Cmd.none )

            else if data.query == "" && data.multiple then
                step RemoveLast data

            else
                step (QueryChanged env (String.dropRight 1 data.query)) data

        Close ->
            closeWith data

        Dismiss ->
            ( { data | open = False, query = "", highlighted = Nothing, flips = Set.empty }, Cmd.none )

        QueryChanged env text ->
            let
                changed =
                    Data.refreshWith env.nodes { data | query = text, flips = Set.empty, highlighted = Nothing }

                ( list, scroll ) =
                    VirtualList.scrollTo 0 changed.list
            in
            ( { changed | list = list }, Cmd.map ListMsg scroll )

        Key env move ->
            if data.open then
                moveBy env move (Data.refreshWith env.nodes data)

            else
                ( data, Cmd.none )

        Hover env pos ->
            -- the view hands over the nodes, so that after they changed the next
            -- draw uses a cache that is up to date and not a new one for every row
            ( { data | highlighted = Just pos } |> Data.refreshFor env.nodes, Cmd.none )

        Choose env key ->
            choose key (Data.refreshWith env.nodes data)

        ToggleOpen env key ->
            ( Data.setOpen (not (Data.isOpenNow data key)) key (Data.refreshWith env.nodes data) |> Data.refreshCached, Cmd.none )

        Remove key ->
            ( Data.remove key data
            , if data.open then
                Cmd.none

              else
                Internal.focus data.id NoOp
            )

        RemoveLast ->
            case List.reverse (Dict.toList data.chosen |> List.sortBy (Tuple.second >> .order)) of
                ( key, _ ) :: _ ->
                    ( Data.remove key data, Cmd.none )

                [] ->
                    ( data, Cmd.none )

        Clear ->
            ( Data.refreshCached (Data.replaceChosen [] data)
            , if data.open then
                Internal.focus (searchId data.id) NoOp

              else
                Internal.focus data.id NoOp
            )

        FocusSearch ->
            ( data, Internal.focus (searchId data.id) NoOp )

        SearchFocused env ->
            -- the popup has its nodes from the first moment, also when it was
            -- opened with `open` (so that `loadRequests` can name what waits)
            if data.open then
                let
                    refreshed =
                        Data.refreshWith env.nodes data
                in
                -- the value was revealed just now: bring it into view, as when the
                -- user opens the field
                case ( not data.revealed && refreshed.revealed, Highlight.highlightIndex env.canRetry refreshed ) of
                    ( True, Just i ) ->
                        let
                            ( list, scroll ) =
                                VirtualList.center (Highlight.geometry env.visibleRows refreshed) i refreshed.list
                        in
                        ( { refreshed | list = list }, Cmd.map ListMsg scroll )

                    _ ->
                        ( refreshed, Cmd.none )

            else
                ( data, Cmd.none )

        ListMsg inner ->
            let
                ( list, cmd ) =
                    VirtualList.update inner data.list
            in
            ( { data | list = list }, Cmd.map ListMsg cmd )

        NoOp ->
            ( data, Cmd.none )


closeWith : Data id -> ( Data id, Cmd (Action id) )
closeWith data =
    ( { data | open = False, query = "", highlighted = Nothing, flips = Set.empty }
    , if data.open then
        Internal.focus data.id NoOp

      else
        Cmd.none
    )


openWith : Env id -> String -> Data id -> ( Data id, Cmd (Action id) )
openWith env text data =
    let
        prepared =
            Data.refreshWith env.nodes
                { data
                    | open = True
                    , query = text
                    , flips = Set.empty
                    , highlighted = Nothing
                    , list = VirtualList.reset data.list
                    , revealed = text /= ""
                }

        final =
            prepared

        ( list, scroll ) =
            case Highlight.highlightIndex env.canRetry final of
                Just i ->
                    VirtualList.center (Highlight.geometry env.visibleRows final) i final.list

                Nothing ->
                    ( final.list, Cmd.none )
    in
    ( { final | list = list }
    , Cmd.batch [ Internal.focus (searchId data.id) NoOp, Cmd.map ListMsg scroll ]
    )


highlightAt : Env id -> Int -> Data id -> ( Data id, Cmd (Action id) )
highlightAt env i data =
    case data.cache |> Maybe.andThen (\cache -> Index.rowAt i cache.rows) |> Maybe.andThen Highlight.posOfRow of
        Just pos ->
            let
                ( list, scroll ) =
                    VirtualList.ensureVisible (Highlight.geometry env.visibleRows data) i data.list
            in
            ( { data | highlighted = Just pos, list = list }, Cmd.map ListMsg scroll )

        Nothing ->
            ( data, Cmd.none )


moveBy : Env id -> Move -> Data id -> ( Data id, Cmd (Action id) )
moveBy env move data =
    case ( data.cache, Highlight.highlightIndex env.canRetry data ) of
        ( Just cache, Just current ) ->
            let
                rows =
                    cache.rows

                accept =
                    Highlight.navigable env.canRetry

                stay =
                    ( data, Cmd.none )

                go target =
                    case target of
                        Just i ->
                            highlightAt env i data

                        Nothing ->
                            stay

                currentRow =
                    Index.rowAt current rows

                page =
                    max 1 (env.visibleRows - 1)
            in
            case move of
                Down ->
                    go (Index.nextRow accept current rows |> Highlight.orElse current)

                Up ->
                    go (Index.previousRow accept current rows |> Highlight.orElse current)

                PageDown ->
                    go (Highlight.nearest accept 1 (min (Array.length rows.rows - 1) (current + page)) rows |> Highlight.orElse current)

                PageUp ->
                    go (Highlight.nearest accept -1 (max 0 (current - page)) rows |> Highlight.orElse current)

                First ->
                    go (Highlight.firstWhere accept rows |> Highlight.orElse current)

                Last ->
                    go (Index.lastRow accept rows |> Highlight.orElse current)

                Right ->
                    case currentRow of
                        Just (NodeRow item) ->
                            if item.open then
                                case Index.rowAt (current + 1) rows of
                                    Just next ->
                                        if accept next then
                                            highlightAt env (current + 1) data

                                        else
                                            stay

                                    Nothing ->
                                        stay

                            else if item.expandable then
                                ( Data.refreshCached (Data.setOpen True item.entry.key data), Cmd.none )

                            else
                                stay

                        _ ->
                            stay

                Left ->
                    case currentRow of
                        Just (NodeRow item) ->
                            if item.open then
                                ( Data.refreshCached (Data.setOpen False item.entry.key data), Cmd.none )

                            else
                                go (Index.parentRow current rows)

                        Just _ ->
                            go (Index.parentRow current rows)

                        Nothing ->
                            stay

                Star ->
                    case currentRow of
                        Just (NodeRow item) ->
                            let
                                siblings =
                                    rows.rows
                                        |> Array.toList
                                        |> List.filterMap
                                            (\row ->
                                                case row of
                                                    NodeRow other ->
                                                        if other.entry.parent == item.entry.parent && other.expandable && not other.open then
                                                            Just other.entry.key

                                                        else
                                                            Nothing

                                                    _ ->
                                                        Nothing
                                            )
                            in
                            ( Data.refreshCached (List.foldl (Data.setOpen True) data siblings), Cmd.none )

                        _ ->
                            stay

                Enter ->
                    chooseRow current data

                Space ->
                    chooseRow current data

        _ ->
            ( data, Cmd.none )


{-| Enter or Space on the highlighted row.
-}
chooseRow : Int -> Data id -> ( Data id, Cmd (Action id) )
chooseRow current data =
    case data.cache |> Maybe.andThen (\cache -> Index.rowAt current cache.rows) of
        Just (NodeRow item) ->
            choose item.entry.key data

        _ ->
            ( data, Cmd.none )


{-| A node was picked, with the pointer or the keyboard. A node that is disabled
cannot be chosen, but it can be opened or closed.
-}
choose : String -> Data id -> ( Data id, Cmd (Action id) )
choose key data =
    case data.cache |> Maybe.andThen (\cache -> Index.get key cache.index |> Maybe.map (Tuple.pair cache)) of
        Just ( cache, entry ) ->
            if entry.disabled then
                case entry.kids of
                    NoKids ->
                        ( data, Cmd.none )

                    _ ->
                        ( Data.refreshCached (Data.setOpen (not (Data.isOpenNow data key)) key data), Cmd.none )

            else if data.multiple then
                ( Data.setCover cache.index (Cover.toggle cache.index data.cover cache.derived key) data |> Data.refreshCached
                , Cmd.none
                )

            else
                ( { data
                    | chosen = Dict.singleton key { id = Picking.id entry.node, order = data.next, label = Just entry.label }
                    , cover = Set.singleton key
                    , next = data.next + 1
                    , open = False
                    , query = ""
                    , highlighted = Nothing
                    , flips = Set.empty
                  }
                    |> Data.refreshCached
                , Internal.focus data.id NoOp
                )

        Nothing ->
            ( data, Cmd.none )
