module Klar.Internal.Hierarchy exposing (fromFlat)

{-| The one implementation of `fromFlat` (`Klar.Tree.fromFlat`, `Klar.Picking.fromFlat`):
flat rows that name their parent become a forest of the caller's nodes.

Invariants, which the public docs promise:

  - Every row is in the result exactly once, except a second row with an id already
    seen (the first wins).
  - Siblings, and the nodes at the top, keep the order of the rows.
  - A row whose parent is `Nothing`, not among the rows, or the row itself is at the top.
  - A circle of parents is cut above its member that comes first in the rows: that
    row goes to the top with the rest of the circle below it; rows that hang below a
    circle stay below it.
  - No step recurses along the depth of the hierarchy: the walks are tail-recursive
    loops and the nodes are made bottom-up in a fold, so a chain of any depth is safe.
    Grouping and lookups use `Dict` and `Set`, so the whole is O(n log n).

-}

import Dict exposing (Dict)
import Set exposing (Set)


type alias Entry row =
    { index : Int, row : row }


fromFlat : { key : row -> String, parent : row -> Maybe String, make : row -> List node -> node } -> List row -> List node
fromFlat config rows =
    let
        -- The first row of each key, with its place in the list.
        firsts =
            List.foldl
                (\entry found ->
                    if Dict.member (config.key entry.row) found then
                        found

                    else
                        Dict.insert (config.key entry.row) entry found
                )
                Dict.empty
                (List.indexedMap (\index row -> { index = index, row = row }) rows)

        kept =
            Dict.values firsts |> List.sortBy .index

        parentOf row =
            config.parent row
                |> Maybe.andThen
                    (\key ->
                        if key /= config.key row && Dict.member key firsts then
                            Just key

                        else
                            Nothing
                    )

        -- The keys of the children of each key, in the order of the rows.
        childrenOf : Dict String (List String)
        childrenOf =
            List.foldr
                (\entry found ->
                    case parentOf entry.row of
                        Just key ->
                            Dict.update key (\siblings -> Just (config.key entry.row :: Maybe.withDefault [] siblings)) found

                        Nothing ->
                            found
                )
                Dict.empty
                kept

        childKeys key =
            Dict.get key childrenOf |> Maybe.withDefault []

        topRows =
            List.filter (\entry -> parentOf entry.row == Nothing) kept

        ( reachedFromTop, orderFromTop ) =
            reach childKeys (List.map (.row >> config.key) topRows) Set.empty []

        -- What no top row reaches hangs below a circle of parents: cut each circle
        -- above its first row, then reach what hangs below it.
        circles =
            List.foldl
                (\entry acc ->
                    if Set.member (config.key entry.row) acc.reached then
                        acc

                    else
                        let
                            start =
                                circleStart { key = config.key, parent = parentOf, firsts = firsts } entry Set.empty

                            ( reached, order ) =
                                reach childKeys [ config.key start.row ] acc.reached acc.order
                        in
                        { reached = reached, order = order, tops = start :: acc.tops }
                )
                { reached = reachedFromTop, order = orderFromTop, tops = [] }
                kept

        tops =
            (topRows ++ circles.tops) |> List.sortBy .index

        topKeys =
            Set.fromList (List.map (.row >> config.key) tops)

        -- `order` lists every row after all of its descendants, so the children of a
        -- row are made before it.
        made =
            List.foldl
                (\key done ->
                    case Dict.get key firsts of
                        Just entry ->
                            Dict.insert key
                                (config.make entry.row
                                    (childKeys key
                                        |> List.filter (\child -> not (Set.member child topKeys))
                                        |> List.filterMap (\child -> Dict.get child done)
                                    )
                                )
                                done

                        Nothing ->
                            done
                )
                Dict.empty
                circles.order
    in
    List.filterMap (\entry -> Dict.get (config.key entry.row) made) tops


{-| A depth-first walk with a stack of its own. Gives the keys seen and the keys in
the order they were first seen, last first: every key comes after its descendants.
-}
reach : (String -> List String) -> List String -> Set String -> List String -> ( Set String, List String )
reach childKeys stack seen order =
    case stack of
        [] ->
            ( seen, order )

        key :: rest ->
            if Set.member key seen then
                reach childKeys rest seen order

            else
                reach childKeys (childKeys key ++ rest) (Set.insert key seen) (key :: order)


{-| Walks up from a row that no top row reaches until a key repeats (it is then on
the circle), and gives the circle's first row. Each step adds a key to `path`, so the
walk ends within the number of rows.
-}
circleStart : { key : row -> String, parent : row -> Maybe String, firsts : Dict String (Entry row) } -> Entry row -> Set String -> Entry row
circleStart context entry path =
    let
        key =
            context.key entry.row
    in
    if Set.member key path then
        earliestInCircle context key entry entry

    else
        case context.parent entry.row |> Maybe.andThen (\parent -> Dict.get parent context.firsts) of
            Just parent ->
                circleStart context parent (Set.insert key path)

            Nothing ->
                entry


earliestInCircle : { key : row -> String, parent : row -> Maybe String, firsts : Dict String (Entry row) } -> String -> Entry row -> Entry row -> Entry row
earliestInCircle context stop best entry =
    case context.parent entry.row |> Maybe.andThen (\parent -> Dict.get parent context.firsts) of
        Just parent ->
            if context.key parent.row == stop then
                best

            else
                earliestInCircle context
                    stop
                    (if parent.index < best.index then
                        parent

                     else
                        best
                    )
                    parent

        Nothing ->
            best
