module Klar.Transfer.Moves exposing (cursorIndex, cursorTo, enabledKeys, ensure, extendRange, firstEnabled, geometry, keyMove, markAll, markItem, orElse, positionsOf, rebuild, rowIsEnabled, rowsOf, seek, shownMarked, transfer)

{-| Marking, moving the highlight and moving items between the lists.

Not for application code.

-}

import Array exposing (Array)
import Dict exposing (Dict)
import Klar.Picking.Texts as Texts exposing (Texts)
import Klar.Picking.View as View
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Select exposing (Option)
import Klar.Select.Option as Option
import Klar.Transfer.Lists as Lists exposing (Chosen, PaneRow, Source)
import Klar.Transfer.Types exposing (Action(..), Data, Env, Move(..), Side(..), other, pick, put)
import Klar.VirtualList as VirtualList
import Set exposing (Set)


{-| Works out the rows of both lists from the source, the chosen ids and the
filters. The chosen ids are put in order.
-}
rebuild : Env id -> Data id -> Data id
rebuild env data =
    let
        source =
            case data.cache of
                Just cache ->
                    if cache.options == env.options then
                        cache.source

                    else
                        env.source

                Nothing ->
                    env.source

        -- the order of the chosen ids changes only when the user moves items (or
        -- when ids are set from the code and the items are known): looking at the
        -- lists, marking and filtering never change the value
        remembered =
            List.map
                (\c ->
                    case Dict.get c.key source.byKey of
                        Just item ->
                            { c | label = Just (Option.label item.option) }

                        Nothing ->
                            c
                )
                data.chosen

        keys =
            Set.fromList (List.map .key remembered)

        availableRows =
            Lists.availableRows source
                keys
                (if env.serverSearch then
                    []

                 else
                    Lists.filterWords data.queries.available
                )

        chosenRows =
            Lists.chosenRows env.serverSearch source remembered (Lists.filterWords data.queries.chosen)

        positions rows =
            rows
                |> Array.toList
                |> List.indexedMap (\i row -> ( row.key, i ))
                |> Dict.fromList
    in
    { data
        | chosen = remembered
        , chosenKeys = keys
        , cache =
            Just
                { options = env.options
                , order = env.order
                , serverSearch = env.serverSearch
                , source = source
                , rows = { available = availableRows, chosen = chosenRows }
                , positions = { available = positions availableRows, chosen = positions chosenRows }
                }
    }


ensure : Env id -> Data id -> Data id
ensure env data =
    case data.cache of
        Just cache ->
            if cache.options == env.options && cache.order == env.order && cache.serverSearch == env.serverSearch then
                data

            else
                rebuild env data

        Nothing ->
            rebuild env data


rowsOf : Side -> Data id -> Array (PaneRow id)
rowsOf side data =
    case data.cache of
        Just cache ->
            pick side cache.rows

        Nothing ->
            Array.empty


rowIsEnabled : PaneRow id -> Bool
rowIsEnabled row =
    not (Option.isDisabled row.option)


{-| The keys of the rows of a list that can be marked and moved.
-}
enabledKeys : Side -> Data id -> List String
enabledKeys side data =
    rowsOf side data |> Array.toList |> List.filter rowIsEnabled |> List.map .key


{-| The marked keys that are on screen (the filter hides the others, which stay
marked).
-}
shownMarked : Side -> Data id -> List String
shownMarked side data =
    let
        marks =
            pick side data.marks
    in
    rowsOf side data
        |> Array.toList
        |> List.filter (\row -> rowIsEnabled row && Set.member row.key marks)
        |> List.map .key


markItem : Side -> String -> Bool -> Data id -> Data id
markItem side key extend data =
    case Dict.get key (positionsOf side data) of
        Nothing ->
            data

        Just index ->
            let
                enabled =
                    Array.get index (rowsOf side data) |> Maybe.map rowIsEnabled |> Maybe.withDefault False

                marks =
                    pick side data.marks
            in
            if not enabled then
                data

            else if extend && pick side data.anchors /= Nothing then
                extendRange side key data

            else
                { data
                    | marks =
                        put side
                            (if Set.member key marks then
                                Set.remove key marks

                             else
                                Set.insert key marks
                            )
                            data.marks
                    , cursors = put side (Just key) data.cursors
                    , anchors = put side (Just key) data.anchors
                    , ranges = put side Set.empty data.ranges
                }


{-| Marks the range from the anchor to a row (Shift+click, Shift+arrow). The range
is the only thing that grows or shrinks while the user goes on: what was marked
before it started stays marked, and what the previous step of the range marked
and this one does not is unmarked.
-}
extendRange : Side -> String -> Data id -> Data id
extendRange side key data =
    let
        positions =
            positionsOf side data

        rows =
            rowsOf side data

        marks =
            pick side data.marks

        previous =
            pick side data.ranges

        from =
            pick side data.anchors |> Maybe.andThen (\anchor -> Dict.get anchor positions)

        to =
            Dict.get key positions
    in
    case ( from, to ) of
        ( Just a, Just b ) ->
            let
                inRange =
                    rows
                        |> Array.toList
                        |> List.indexedMap Tuple.pair
                        |> List.filter (\( i, row ) -> i >= min a b && i <= max a b && rowIsEnabled row)
                        |> List.map (Tuple.second >> .key)
                        |> Set.fromList

                before =
                    Set.diff marks previous
            in
            { data
                | marks = put side (Set.union before inRange) data.marks
                , ranges = put side (Set.diff inRange before) data.ranges
                , cursors = put side (Just key) data.cursors
            }

        _ ->
            data


markAll : Side -> Bool -> Data id -> Data id
markAll side on data =
    let
        keys =
            enabledKeys side data

        marks =
            pick side data.marks
    in
    { data
        | marks =
            put side
                (if on then
                    List.foldl Set.insert marks keys

                 else
                    List.foldl Set.remove marks keys
                )
                data.marks
        , ranges = put side Set.empty data.ranges
    }


positionsOf : Side -> Data id -> Dict String Int
positionsOf side data =
    case data.cache of
        Just cache ->
            pick side cache.positions

        Nothing ->
            Dict.empty


{-| The row that the highlight is on: the one the user moved to, or the first one
that can be reached.
-}
cursorIndex : Side -> Data id -> Maybe Int
cursorIndex side data =
    case pick side data.cursors |> Maybe.andThen (\key -> Dict.get key (positionsOf side data)) of
        Just i ->
            Just i

        Nothing ->
            firstEnabled (rowsOf side data)


firstEnabled : Array (PaneRow id) -> Maybe Int
firstEnabled rows =
    seek 1 0 rows


seek : Int -> Int -> Array (PaneRow id) -> Maybe Int
seek direction from rows =
    case Array.get from rows of
        Nothing ->
            Nothing

        Just row ->
            if rowIsEnabled row then
                Just from

            else
                seek direction (from + direction) rows


geometry : Int -> Int -> VirtualList.Geometry
geometry rowsVisible count =
    { rowHeight = View.rowHeight, height = rowsVisible * View.rowHeight, count = count, inset = 0 }


cursorTo : Env id -> Side -> Int -> Data id -> ( Data id, Cmd (Action id) )
cursorTo env side i data =
    case Array.get i (rowsOf side data) of
        Just row ->
            let
                ( list, scroll ) =
                    VirtualList.ensureVisible (geometry env.visibleRows (Array.length (rowsOf side data))) i (pick side data.lists)
            in
            ( { data | cursors = put side (Just row.key) data.cursors, lists = put side list data.lists }
            , Cmd.map (ListMsg side) scroll
            )

        Nothing ->
            ( data, Cmd.none )


keyMove : Side -> Env id -> Move -> Data id -> ( Data id, Cmd (Action id) )
keyMove side env move data =
    let
        rows =
            rowsOf side data

        count =
            Array.length rows

        current =
            cursorIndex side data

        page =
            max 1 (env.visibleRows - 1)

        stay =
            ( data, Cmd.none )

        toward direction from =
            seek direction from rows

        goTo target =
            case target of
                Just i ->
                    let
                        ( moved, scroll ) =
                            cursorTo env side i data
                    in
                    ( { moved
                        | anchors = put side (pick side moved.cursors) moved.anchors
                        , ranges = put side Set.empty moved.ranges
                      }
                    , scroll
                    )

                Nothing ->
                    stay

        near direction start =
            case toward direction start of
                Just i ->
                    Just i

                Nothing ->
                    toward (negate direction) start

        extendTo target =
            case target of
                Just i ->
                    case Array.get i rows of
                        Just row ->
                            let
                                anchored =
                                    if pick side data.anchors == Nothing then
                                        { data | anchors = put side (current |> Maybe.andThen (\c -> Array.get c rows) |> Maybe.map .key) data.anchors }

                                    else
                                        data

                                marked =
                                    markItem side row.key True anchored
                            in
                            cursorTo env side i marked

                        Nothing ->
                            stay

                Nothing ->
                    stay
    in
    if count == 0 then
        stay

    else
        case move of
            Down ->
                goTo (current |> Maybe.andThen (\c -> toward 1 (c + 1)) |> orElse current)

            Up ->
                goTo (current |> Maybe.andThen (\c -> toward -1 (c - 1)) |> orElse current)

            PageDown ->
                goTo (near 1 (min (count - 1) (Maybe.withDefault 0 current + page)))

            PageUp ->
                goTo (near -1 (max 0 (Maybe.withDefault 0 current - page)))

            First ->
                goTo (toward 1 0)

            Last ->
                goTo (toward -1 (count - 1))

            ExtendDown ->
                extendTo (current |> Maybe.andThen (\c -> toward 1 (c + 1)) |> orElse current)

            ExtendUp ->
                extendTo (current |> Maybe.andThen (\c -> toward -1 (c - 1)) |> orElse current)

            ToggleMark ->
                case current |> Maybe.andThen (\c -> Array.get c rows) of
                    Just row ->
                        ( markItem side row.key False data, Cmd.none )

                    Nothing ->
                        stay

            MarkEverything ->
                ( markAll side True data, Cmd.none )

            Enter ->
                case shownMarked side data of
                    [] ->
                        case current |> Maybe.andThen (\c -> Array.get c rows) of
                            Just row ->
                                ( transfer env side [ row.key ] data, Cmd.none )

                            Nothing ->
                                stay

                    keys ->
                        ( transfer env side keys data, Cmd.none )

            Transfer ->
                ( transfer env side (shownMarked side data) data, Cmd.none )

            TransferAll ->
                ( transfer env side (enabledKeys side data) data, Cmd.none )


orElse : Maybe Int -> Maybe Int -> Maybe Int
orElse fallback maybe =
    case maybe of
        Just i ->
            Just i

        Nothing ->
            fallback


{-| Moves the items with these keys out of a list into the other one, announces it,
and puts the highlight on the row that took the place of the first one that left.
-}
transfer : Env id -> Side -> List String -> Data id -> Data id
transfer env side keys data =
    let
        source =
            data.cache |> Maybe.map .source |> Maybe.withDefault env.source

        t =
            Texts.texts env.locale

        before =
            rowsOf side data

        firstGone =
            keys
                |> List.filterMap (\key -> Dict.get key (positionsOf side data))
                |> List.minimum
                |> Maybe.withDefault 0

        ( chosen, moved ) =
            case side of
                Available ->
                    let
                        items =
                            keys |> List.filterMap (\key -> Dict.get key source.byKey)

                        next =
                            Lists.moveIn env.order source items data.chosen
                    in
                    ( next, List.filter (\item -> not (Option.isDisabled item.option)) items |> List.map .key |> Set.fromList |> Set.size )

                ChosenSide ->
                    let
                        ( next, removed ) =
                            Lists.removeFrom source (Set.fromList keys) data.chosen
                    in
                    ( next, List.length removed )

        keyset =
            Set.fromList keys

        rebuilt =
            rebuild env
                { data
                    | chosen = chosen
                    , chosenKeys = Set.fromList (List.map .key chosen)
                    , marks =
                        { available = Set.diff data.marks.available keyset
                        , chosen = Set.diff data.marks.chosen keyset
                        }
                    , ranges = { available = Set.empty, chosen = Set.empty }
                }

        after =
            rowsOf side rebuilt

        landing =
            Array.get (min firstGone (Array.length after - 1)) after
                |> Maybe.map .key
    in
    if moved == 0 || Array.isEmpty before then
        data

    else
        { rebuilt
            | cursors = put side landing rebuilt.cursors
            , ticks = rebuilt.ticks + 1
            , announcement =
                Just
                    { text = t.movedTo moved (pick (other side) env.titles)
                    , tick = rebuilt.ticks + 1
                    }
        }
