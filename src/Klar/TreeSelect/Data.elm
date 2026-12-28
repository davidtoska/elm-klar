module Klar.TreeSelect.Data exposing (chosenIds, forgetWaiting, fromNode, initial, isOpenNow, newlyWaiting, normalizeCover, notAChoice, openKeys, refreshCached, refreshFor, refreshKnown, refreshWith, remove, replaceChosen, replaceKeys, setCover, setOpen)

{-| What a field does with its own data: choosing nodes, working out the cache
from the nodes, and opening and closing nodes.
-}

import Dict
import Klar.Picking as Picking exposing (Node)
import Klar.Picking.Cover as Cover
import Klar.Picking.Index as Index exposing (Index, Kids(..))
import Klar.TreeSelect.Types exposing (Cache, Data, Pick, Pos(..), treeId)
import Klar.VirtualList as VirtualList
import Set exposing (Set)


{-| A closed field with nothing chosen.
-}
initial : String -> Bool -> Data id
initial domId isMultiple =
    { id = domId
    , multiple = isMultiple
    , open = False
    , query = ""
    , highlighted = Nothing
    , revealed = False
    , expanded = Set.empty
    , flips = Set.empty
    , chosen = Dict.empty
    , cover = Set.empty
    , next = 0
    , list = VirtualList.init (treeId domId)
    , cache = Nothing
    , requested = []
    , leavesOnly = False
    }


chosenIds : Data id -> List id
chosenIds data =
    data.chosen
        |> Dict.values
        |> List.sortBy .order
        |> List.map .id


{-| Puts the chosen nodes in their shortest form, when the field knows the nodes
(it does once its popup has been open). Without nodes the value is kept as it was
given, and the boxes are drawn right all the same.
-}
normalizeCover : Data id -> Data id
normalizeCover data =
    case data.cache of
        Just _ ->
            if data.leavesOnly then
                -- the value is leaves: `refreshWith` writes a branch out as them
                data

            else
                normalizeWith data

        Nothing ->
            data


normalizeWith : Data id -> Data id
normalizeWith data =
    case data.cache of
        Just cache ->
            let
                shortest =
                    Cover.normalize cache.index data.cover
            in
            if shortest == data.cover then
                data

            else
                setCover cache.index shortest data

        Nothing ->
            data


{-| A node that is no choice of its own: with `leavesOnly`, a node that has or may
have children (a lazy node that is not loaded too). It opens, closes and can be
highlighted, but it is never chosen and has no check box.
-}
notAChoice : Bool -> Index.Entry id -> Bool
notAChoice leavesOnly entry =
    leavesOnly
        && (case entry.kids of
                NoKids ->
                    False

                _ ->
                    True
           )


fromNode : Node id -> Pick id
fromNode node =
    { id = Picking.id node, key = Picking.key node, label = Just (Picking.label node) }


replaceChosen : List (Pick id) -> Data id -> Data id
replaceChosen picks data =
    let
        ( chosen, next ) =
            List.foldl
                (\pick ( dict, n ) ->
                    if Dict.member pick.key dict then
                        ( dict, n )

                    else
                        ( Dict.insert pick.key { id = pick.id, order = n, label = pick.label } dict, n + 1 )
                )
                ( Dict.empty, data.next )
                picks
    in
    { data | chosen = chosen, cover = Set.fromList (Dict.keys chosen), next = next }


forgetWaiting : Cache id -> Cache id
forgetWaiting cache =
    let
        rows =
            cache.rows
    in
    -- the rows are worked out again at the next refresh, which finds them waiting
    { cache | rows = { rows | waiting = [] }, rowsFor = Nothing }


{-| The keys of the open nodes of the open popup whose children are `NotAsked`.
-}
waitingKeys : Data id -> List String
waitingKeys data =
    case ( data.open, data.cache ) of
        ( True, Just cache ) ->
            cache.rows.waiting

        _ ->
            []


{-| The nodes that wait for their children after a message and did not before it.
-}
newlyWaiting : Data id -> Data id -> List id
newlyWaiting before after =
    case ( waitingKeys after, after.cache ) of
        ( [], _ ) ->
            []

        ( keys, Just cache ) ->
            let
                old =
                    waitingKeys before
            in
            keys
                |> List.filter (\key -> not (List.member key old))
                |> List.filterMap (\key -> Index.get key cache.index |> Maybe.map (.node >> Picking.id))

        ( _, Nothing ) ->
            []


{-| The keys of the nodes that are open now: what the user opened, or while a
filter is active the nodes with matches below, turned around by what the user
flipped.
-}
openKeys : Data id -> Set String
openKeys data =
    case data.cache |> Maybe.andThen .filter of
        Just f ->
            Set.union (Set.diff f.forced data.flips) (Set.diff data.flips f.forced)

        Nothing ->
            data.expanded


{-| Rebuilds what is worked out from the nodes, the open nodes, the search text
and the chosen nodes. The index is reused while the nodes are the same list.
-}
refreshWith : List (Node id) -> Data id -> Data id
refreshWith nodes_ data0 =
    let
        ( index, reusable ) =
            case data0.cache of
                Just cache ->
                    if cache.nodes == nodes_ then
                        ( cache.index, Just cache )

                    else
                        ( Index.build nodes_, Nothing )

                Nothing ->
                    ( Index.build nodes_, Nothing )

        -- a single field that opened before its nodes had arrived opens on its
        -- value as soon as they have
        data =
            reveal index (leafify index data0)

        ( filterOf, filter ) =
            case reusable of
                Just cache ->
                    if cache.filterOf == data.query then
                        ( cache.filterOf, cache.filter )

                    else
                        -- typing more narrows the earlier matches
                        ( data.query, Index.narrow cache.filter data.query index )

                Nothing ->
                    ( data.query, Index.filter data.query index )

        ( derivedFor, derived ) =
            case reusable of
                Just cache ->
                    if cache.derivedFor == data.cover then
                        ( cache.derivedFor, cache.derived )

                    else
                        ( data.cover, Cover.derive index data.cover )

                Nothing ->
                    ( data.cover, Cover.derive index data.cover )

        rowsFor =
            { expanded = data.expanded, flips = data.flips }

        -- the rows of a large tree are worth keeping between messages that change
        -- nothing they are made of (the highlight, the pointer, a letter more that
        -- keeps every match: `Index.narrow` then keeps the very same sets, which
        -- compare at once)
        rows =
            case reusable of
                Just cache ->
                    if Maybe.map setsOf cache.filter == Maybe.map setsOf filter && cache.rowsFor == Just rowsFor then
                        cache.rows

                    else
                        Index.rows { expanded = data.expanded, flips = data.flips, filter = filter } index

                Nothing ->
                    Index.rows { expanded = data.expanded, flips = data.flips, filter = filter } index

        labelled =
            rememberLabels index data
    in
    { labelled
        | cache =
            Just
                { nodes = nodes_
                , index = index
                , filterOf = filterOf
                , filter = filter
                , derivedFor = derivedFor
                , derived = derived
                , rows = rows
                , rowsFor = Just rowsFor
                }
    }


{-| With `leavesOnly` a multiple field holds leaves only: a branch in its value (set
from the code, before the field knew the nodes) is written out as its leaves, so
unchecking one leaf never puts a branch back. A lazy node that is not loaded stays.
-}
leafify : Index id -> Data id -> Data id
leafify index data =
    let
        isBranch key =
            case Index.get key index |> Maybe.map .kids of
                Just (Kids _) ->
                    True

                _ ->
                    False
    in
    if data.leavesOnly && data.multiple && List.any isBranch (Set.toList data.cover) then
        setCover index (Set.fromList (Cover.leaves index data.cover)) data

    else
        data


{-| An open single field shows its value: the nodes above it are opened and it is
highlighted. It happens once for each time the popup opens, as soon as the nodes
have the value (they may come from the backend after the popup opened).
-}
reveal : Index id -> Data id -> Data id
reveal index data =
    if data.revealed || not data.open || data.multiple then
        data

    else
        case Dict.keys data.chosen of
            key :: _ ->
                if Index.get key index == Nothing then
                    data

                else
                    { data
                        | expanded = List.foldl Set.insert data.expanded (Index.ancestors key index)
                        , highlighted = Just (AtNode key)
                        , revealed = True
                    }

            [] ->
                { data | revealed = True }


refreshCached : Data id -> Data id
refreshCached data =
    case data.cache of
        Just cache ->
            refreshWith cache.nodes data

        Nothing ->
            data


{-| A chosen node whose label is not known yet gets it from the tree, so that the
closed field does not have to look for it again.
-}
rememberLabels : Index id -> Data id -> Data id
rememberLabels index data =
    if List.all (\c -> c.label /= Nothing) (Dict.values data.chosen) then
        data

    else
        { data
            | chosen =
                Dict.map
                    (\key c ->
                        case c.label of
                            Just _ ->
                                c

                            Nothing ->
                                { c | label = Index.get key index |> Maybe.map .label }
                    )
                    data.chosen
        }


{-| Sets the chosen nodes to this cover. New members are numbered after the
others, in the order of the tree, and get their label from the tree.
-}
setCover : Index id -> Set String -> Data id -> Data id
setCover index cover data =
    let
        known =
            Set.toList cover |> List.filter (\key -> Dict.member key data.chosen)

        fresh =
            Set.toList cover
                |> List.filter (\key -> not (Dict.member key data.chosen))
                |> List.filterMap (\key -> Index.get key index)
                |> List.sortBy .position

        kept =
            List.filterMap (\key -> Dict.get key data.chosen |> Maybe.map (Tuple.pair key)) known

        ( chosen, next ) =
            List.foldl
                (\entry ( dict, n ) ->
                    ( Dict.insert entry.key { id = Picking.id entry.node, order = n, label = Just entry.label } dict, n + 1 )
                )
                ( Dict.fromList kept, data.next )
                fresh
    in
    { data | chosen = chosen, cover = Set.fromList (Dict.keys chosen), next = next }


{-| What the rows are made of in a filter (its words are not).
-}
setsOf : Index.Filter -> ( Set String, Set String )
setsOf f =
    ( f.matched, f.forced )


{-| The data as it is for these nodes: as it is when its cache is for them, else
with the cache built now.
-}
refreshFor : List (Node id) -> Data id -> Data id
refreshFor nodes_ data =
    case data.cache of
        Just cache ->
            refreshKnown (cache.nodes == nodes_) nodes_ data

        Nothing ->
            refreshWith nodes_ data


{-| As `refreshFor`, when it is known whether the cache is for these nodes.
-}
refreshKnown : Bool -> List (Node id) -> Data id -> Data id
refreshKnown sameNodes nodes_ data =
    case data.cache of
        Just cache ->
            if sameNodes && cache.derivedFor == data.cover && cache.filterOf == data.query then
                data

            else
                refreshWith nodes_ data

        Nothing ->
            refreshWith nodes_ data


remove : String -> Data id -> Data id
remove key data =
    case data.cache of
        Just cache ->
            setCover cache.index (Cover.uncheck cache.index data.cover key) data |> refreshCached

        Nothing ->
            replaceKeys (Set.remove key data.cover) data


{-| Keeps only the chosen nodes with these keys.
-}
replaceKeys : Set String -> Data id -> Data id
replaceKeys keys data =
    let
        chosen =
            Dict.filter (\key _ -> Set.member key keys) data.chosen
    in
    { data | chosen = chosen, cover = Set.fromList (Dict.keys chosen) }


isOpenNow : Data id -> String -> Bool
isOpenNow data key =
    Set.member key (openKeys data)


{-| Opens or closes a node. While a filter is active the nodes with matches below
are open by themselves, so what the user does is remembered as a difference from
that, and forgotten when the text changes.
-}
setOpen : Bool -> String -> Data id -> Data id
setOpen wanted key data =
    case data.cache |> Maybe.andThen .filter of
        Just f ->
            { data
                | flips =
                    if Set.member key f.forced == wanted then
                        Set.remove key data.flips

                    else
                        Set.insert key data.flips
            }

        Nothing ->
            { data
                | expanded =
                    if wanted then
                        Set.insert key data.expanded

                    else
                        Set.remove key data.expanded
            }
