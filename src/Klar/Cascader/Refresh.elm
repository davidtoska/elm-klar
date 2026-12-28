module Klar.Cascader.Refresh exposing (refreshCached, refreshFor, refreshWith, rememberLabels, resultsKey, reveal, validTrail)

{-| What is worked out from the nodes, the open branches and the search text, and
the rebuilding of it.
-}

import Array exposing (Array)
import Klar.Cascader.Columns as Columns
import Klar.Cascader.Types exposing (Data, Env, Pos(..))
import Klar.Picking.Index as Index exposing (Index, Kids(..))


{-| Rebuilds what is worked out from the nodes, the open branches and the search
text. The index and the search texts are reused while the nodes are the same list.
-}
refreshWith : Env id -> Data id -> Data id
refreshWith env data0 =
    let
        reusable =
            case data0.cache of
                Just cache ->
                    if cache.nodes == env.nodes then
                        Just cache

                    else
                        Nothing

                Nothing ->
                    Nothing

        index =
            case reusable of
                Just cache ->
                    cache.index

                Nothing ->
                    Index.build env.nodes

        -- a field that opened before its nodes had arrived opens on its value as
        -- soon as they have
        data =
            reveal index data0

        searching =
            not (String.isEmpty (String.trim data.query))

        sameSearch =
            case reusable of
                Just cache ->
                    cache.anyNode == env.anyNode && cache.separator == env.separator

                Nothing ->
                    False

        searchables =
            case ( searching, reusable ) of
                ( False, Just cache ) ->
                    if sameSearch then
                        cache.searchables

                    else
                        Nothing

                ( False, Nothing ) ->
                    Nothing

                ( True, Just cache ) ->
                    if sameSearch then
                        case cache.searchables of
                            Just built ->
                                Just built

                            Nothing ->
                                Just (Columns.searchables env.anyNode env.separator index)

                    else
                        Just (Columns.searchables env.anyNode env.separator index)

                ( True, Nothing ) ->
                    Just (Columns.searchables env.anyNode env.separator index)

        ( resultsFor, results ) =
            case ( searching, searchables ) of
                ( True, Just built ) ->
                    case reusable of
                        Just cache ->
                            if sameSearch && cache.resultsFor == data.query then
                                ( cache.resultsFor, cache.results )

                            else
                                ( data.query, Columns.results data.query built )

                        Nothing ->
                            ( data.query, Columns.results data.query built )

                _ ->
                    ( "", Array.empty )

        trail =
            validTrail index data.trail

        cursor =
            case data.cursor of
                Just (AtNode key) ->
                    if Index.get key index /= Nothing then
                        data.cursor

                    else
                        Nothing

                Just (AtRetry key) ->
                    if Index.get key index /= Nothing then
                        data.cursor

                    else
                        Nothing

                Nothing ->
                    Nothing

        labelled =
            rememberLabels index data
    in
    { labelled
        | trail = trail
        , cursor = cursor
        , cache =
            Just
                { nodes = env.nodes
                , anyNode = env.anyNode
                , separator = env.separator
                , index = index
                , searchables = searchables
                , resultsFor = resultsFor
                , results = results
                , columns = Columns.columns index trail
                }
    }


{-| An open field shows its value: the branches above it are open and it is
highlighted. It happens once for each time the popup opens, as soon as the nodes
have the path (they may come from the backend after the popup opened).
-}
reveal : Index id -> Data id -> Data id
reveal index data =
    if data.revealed || not data.open then
        data

    else
        let
            pathKeys =
                List.map .key data.path
        in
        if List.isEmpty pathKeys then
            { data | revealed = True }

        else if Columns.isValidPath index pathKeys then
            { data
                | trail = List.take (List.length pathKeys - 1) pathKeys
                , cursor = Maybe.map AtNode (List.head (List.reverse pathKeys))
                , revealed = True
            }

        else
            data


refreshCached : Data id -> Data id
refreshCached data =
    case data.cache of
        Just cache ->
            refreshWith { nodes = cache.nodes, anyNode = cache.anyNode, separator = cache.separator, visibleRows = 8, canRetry = False } data

        Nothing ->
            data


{-| The longest start of a trail that is a trail of the tree: each node is a
branch and the child of the one before.
-}
validTrail : Index id -> List String -> List String
validTrail index trail =
    let
        go parent keys =
            case keys of
                [] ->
                    []

                key :: rest ->
                    case Index.get key index of
                        Just entry ->
                            if entry.parent == parent && entry.kids /= NoKids then
                                key :: go (Just key) rest

                            else
                                []

                        Nothing ->
                            []
    in
    go Nothing trail


{-| A chosen step whose label is not known yet gets it from the tree, when the
tree has it.
-}
rememberLabels : Index id -> Data id -> Data id
rememberLabels index data =
    if List.all (\step -> step.label /= Nothing) data.path then
        data

    else if Columns.isValidPath index (List.map .key data.path) then
        { data
            | path =
                List.map
                    (\step ->
                        case step.label of
                            Just _ ->
                                step

                            Nothing ->
                                { step | label = Index.get step.key index |> Maybe.map .label }
                    )
                    data.path
        }

    else
        data


refreshFor : Env id -> Data id -> Data id
refreshFor env data =
    case data.cache of
        Just cache ->
            if cache.nodes == env.nodes && cache.anyNode == env.anyNode && cache.separator == env.separator && cache.resultsFor == resultsKey data then
                data

            else
                refreshWith env data

        Nothing ->
            refreshWith env data


resultsKey : Data id -> String
resultsKey data =
    if String.isEmpty (String.trim data.query) then
        ""

    else
        data.query
