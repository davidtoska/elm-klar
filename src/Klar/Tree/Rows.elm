module Klar.Tree.Rows exposing (..)

{-| Filtering and the visible rows of `Klar.Tree`: what the view and the keyboard read from the nodes. Not exposed.
-}

import Dict exposing (Dict)
import Klar.Internal.Freshness as Freshness
import Klar.Internal.Window as Window
import Klar.Remote as Remote exposing (Remote)
import Klar.Search as Search
import Klar.Tree.Core exposing (..)
import Klar.Tree.Ops exposing (..)
import Klar.Tree.Types exposing (..)
import Set exposing (Set)


type alias Filtered id =
    { nodes : List (Node id)
    , forced : Set String
    , matched : Int
    }


{-| Keep the nodes that match and the ancestors of the nodes that match.
`forced` are the ancestors (opened by the filter), `matched` counts the matches
(a set of 100 000 ids would cost more than the rest of the filter; a drawn row
asks `matchesWords` again).
-}
filterNodes : String -> List (Node id) -> Filtered id
filterNodes text nodes =
    filterWith (queryWords text) nodes


{-| The words of the filter text, normalized (case and diacritics ignored).
A node matches when its label, description and keywords together contain every
word, as in `Klar.Select` and `Klar.Transfer`. The label and the description show
the matching text highlighted; keywords are never shown.
-}
queryWords : String -> List String
queryWords text =
    Search.normalize text
        |> String.words
        |> List.filter (\word -> word /= "")


matchesWords : List String -> NodeData id -> Bool
matchesWords words n =
    containsAll words n.haystack


{-| `List.all` written out: it runs for every node of the tree on every view
while the filter has text, and a lambda per node costs a closure call each.
-}
containsAll : List String -> String -> Bool
containsAll words haystack =
    case words of
        [] ->
            True

        word :: rest ->
            String.contains word haystack && containsAll rest haystack


filterWith : List String -> List (Node id) -> Filtered id
filterWith words nodes =
    filterInto words nodes Set.empty 0


{-| Filter the nodes, carrying the sets that come in: the sets are carried from
node to node (one insert per hit), never merged, which is what keeps a broad
filter over a large tree linear. Every result is a new record of three fields,
never a record update (`{ r | nodes = [] }` copies the record field by field,
and this runs once per node: a third of the filter of 100 000 nodes was that).
-}
filterInto : List String -> List (Node id) -> Set String -> Int -> Filtered id
filterInto words nodes forced matched =
    List.foldr (filterNode words) { nodes = [], forced = forced, matched = matched } nodes


filterNode : List String -> Node id -> Filtered id -> Filtered id
filterNode words ((Node n) as node) acc =
    case childNodes n.children of
        [] ->
            -- A leaf (or a lazy node without children yet): no level below
            -- to filter.
            if matchesWords words n then
                { nodes = node :: acc.nodes, forced = acc.forced, matched = acc.matched + 1 }

            else
                acc

        children ->
            let
                selfMatch =
                    matchesWords words n

                inner =
                    filterInto words children acc.forced acc.matched
            in
            case inner.nodes of
                [] ->
                    if selfMatch then
                        { nodes = node :: acc.nodes, forced = acc.forced, matched = acc.matched + 1 }

                    else
                        -- Nothing matched below, so the sets came back as they went in.
                        acc

                kept ->
                    { nodes = Node { n | children = keepChildren kept n.children } :: acc.nodes
                    , forced = Set.insert n.id inner.forced
                    , matched =
                        if selfMatch then
                            inner.matched + 1

                        else
                            inner.matched
                    }


{-| The same kind of children, holding only the ones the filter keeps.
-}
keepChildren : List (Node id) -> Children id -> Children id
keepChildren kept children =
    case children of
        Branch _ ->
            Branch kept

        Lazy (Remote.Loaded _) ->
            Lazy (Remote.Loaded kept)

        LazyKept freshness _ ->
            LazyKept freshness kept

        _ ->
            children



-- VISIBLE ROWS


{-| What the view and the keyboard need to know about a rendered row.
-}
type alias Row id =
    { id : String

    -- No more than the keys and the window need: one is made for every
    -- open row on each view (the value, label and so on are in `node`).
    , depth : Int
    , parent : Maybe String
    , expandable : Bool
    , open : Bool
    , waiting : Bool
    , waitingLabel : String

    -- the failure of the children of an open branch, for the live region
    , failure : Maybe String
    , forced : Bool
    , disabled : Bool

    -- Where the row stands among its siblings, as `aria-level`, `aria-setsize`
    -- and `aria-posinset` say it. The nested view and a flat window draw the
    -- same values.
    , level : Int
    , setsize : Int
    , posinset : Int

    -- For the flat window: the node to draw, and how many status rows follow
    -- the row (an open lazy node that loads, failed, is empty or is old)
    , node : Node id
    , statuses : Int
    }


rowNode : Row id -> NodeData id
rowNode row =
    let
        (Node n) =
            row.node
    in
    n


{-| A row of the flat list of a `virtual` tree: a node (`status` is `Nothing`) or
the status row with this number below an open lazy node.
-}
type alias Entry id =
    { row : Row id
    , status : Maybe Int
    }


entryKey : Entry id -> String
entryKey entry =
    case entry.status of
        Nothing ->
            "n:" ++ entry.row.id

        Just number ->
            "s:" ++ entry.row.id ++ ":" ++ String.fromInt number


{-| The entries of a row that fall in the window from `first` to `end`: the row
at place `offset` and its status rows (`span` places in all), put in front of
`acc` in reverse order.
-}
entriesOf : Row id -> Int -> Int -> Int -> Int -> List (Entry id) -> List (Entry id)
entriesOf row first end offset span acc =
    List.foldl
        (\place list ->
            if offset + place >= first && offset + place < end then
                { row = row
                , status =
                    if place == 0 then
                        Nothing

                    else
                        Just (place - 1)
                }
                    :: list

            else
                list
        )
        acc
        (List.range 0 (span - 1))


{-| The ids of the rows on screen, in order, the open nodes that have status rows
below them, and how many places the flat list has: what `Step` and `Follow`
carry. Two walks that make no `Row` record (`foldVisible`).
-}
placesOf : Walk id msg -> List (Node id) -> Places
placesOf w nodes =
    let
        ids =
            List.reverse (foldVisible w (\n _ acc -> n.id :: acc) [] nodes)

        statuses =
            List.reverse
                (foldVisible w
                    (\n open acc ->
                        let
                            count =
                                statusesOf n.children open
                        in
                        if count > 0 then
                            ( n.id, count ) :: acc

                        else
                            acc
                    )
                    []
                    nodes
                )
    in
    { ids = ids
    , count = List.foldl (\( _, count ) sum -> sum + count) (List.length ids) statuses
    , statuses = statuses
    }


{-| The place in the flat list of the node row with this id.
-}
placeIn : Places -> String -> Maybe Int
placeIn places id =
    indexOf id places.ids
        |> Maybe.map
            (\position ->
                List.foldl
                    (\( above, statuses ) sum ->
                        case indexOf above places.ids of
                            Just at ->
                                if at < position then
                                    sum + statuses

                                else
                                    sum

                            Nothing ->
                                sum
                    )
                    position
                    places.statuses
            )


{-| The window of a `virtual` tree: the geometry, the entries to draw, and
whether the row with the tab stop is outside it.
-}
type alias Flat id =
    { rowHeight : Int
    , height : Int

    -- how many places the flat list has
    , count : Int
    , window : Window.Window
    , entries : List (Entry id)
    , stopHidden : Bool
    }


{-| The window of a `virtual` tree. `count` is the number of places (from
`scanRows`), and `stopPlace` gives the place of the row with the tab stop. Only
the entries of the window are made (`windowEntries`), so a scroll costs the rows
drawn and one walk that only counts up to them, not a record for every open row.
-}
flatOf : Walk id msg -> List (Node id) -> Int -> Maybe Int -> Maybe (Flat id)
flatOf w nodes count stopPlace =
    w.config.virtual
        |> Maybe.map
            (\v ->
                let
                    drawn =
                        Window.window { overscan = 4, chunk = 16 }
                            { rowHeight = v.rowHeight, viewport = v.height, count = count }
                            w.state.scrollTop
                in
                { rowHeight = v.rowHeight
                , height = v.height
                , count = count
                , window = drawn
                , entries = windowEntries w drawn.first drawn.end nodes
                , stopHidden =
                    case stopPlace of
                        Just row ->
                            not (Window.isDrawn drawn row)

                        Nothing ->
                            False
                }
            )


placeOf : Int -> Int -> Int -> Place
placeOf depth index total =
    { level = depth + 1, setsize = total, posinset = index + 1 }


type alias Env id msg =
    { toMsg : Action -> msg
    , config : Config id msg
    , t : Texts
    , state : StateData
    , filtering : Bool
    , forced : Set String
    , words : List String
    , tabStop : Maybe String

    -- Every row on screen, made only for the one key that needs them all
    -- (`*`), never for a view: with 100 000 open rows that is a record each.
    , rows : () -> List (Row id)

    -- Lighter than `rows`, for the keys that are pressed most: the ids of the
    -- rows and the status rows (`Step`, `Follow`), the ids with their text
    -- (type-ahead), and the row of one id (a walk that stops at it). None of
    -- them makes a `Row` record per open row.
    , places : () -> Places
    , pairs : () -> List ( String, String )
    , selectable : () -> List String
    , findRow : String -> Maybe (Row id)

    -- Only with `virtual`: the window that is drawn.
    , flat : Maybe (Flat id)

    -- The whole tree, not only what the filter keeps: a checkbox stands for
    -- every leaf below its node.
    , allNodes : List (Node id)

    -- The counts of the nodes drawn: every node, or with `virtual` the rows
    -- of the window (`checkOf` works out any other when an event asks).
    , checks : Dict String CheckCount
    }


{-| The counts of every node of the whole tree, in one pass.
-}
checkCounts : Set String -> List (Node id) -> Dict String CheckCount
checkCounts checkedKeys nodes =
    List.foldl (\node acc -> Tuple.second (countNode (\_ -> True) checkedKeys node acc)) Dict.empty nodes


{-| The counts of the rows of the window of a `virtual` tree, and of no other
node. Unfiltered, a row's node is the node of the whole tree, so its subtree is
counted (a walk below the drawn rows only); filtered, the filter has cut its
children, so one pass over the whole tree keeps the drawn ones.
-}
windowChecks : Bool -> Set String -> List (Node id) -> List (Entry id) -> Dict String CheckCount
windowChecks filtering checkedKeys allNodes entries =
    let
        drawn =
            List.filterMap
                (\entry ->
                    case entry.status of
                        Nothing ->
                            Just entry.row

                        Just _ ->
                            Nothing
                )
                entries
    in
    if filtering then
        let
            ids =
                Set.fromList (List.map .id drawn)
        in
        List.foldl (\node acc -> Tuple.second (countNode (\id -> Set.member id ids) checkedKeys node acc)) Dict.empty allNodes

    else
        List.foldl (\row acc -> Dict.insert row.id (countOf checkedKeys row.node) acc) Dict.empty drawn


{-| What the checkbox of one node stands for, counted below it.
-}
countOf : Set String -> Node id -> CheckCount
countOf checkedKeys ((Node n) as node) =
    countNode (\id -> sameKey id n.id) checkedKeys node Dict.empty
        |> Tuple.second
        |> Dict.get n.id
        |> Maybe.withDefault noChecks


{-| The count of the node with this id: from the counts drawn, or worked out from
the whole tree (a key on a row of a `virtual` tree that is not drawn).
-}
checkOf : Env id msg -> String -> CheckCount
checkOf env id =
    case Dict.get id env.checks of
        Just count ->
            count

        Nothing ->
            if env.config.checkboxes then
                findNode id env.allNodes
                    |> Maybe.map (countOf env.state.checked)
                    |> Maybe.withDefault noChecks

            else
                noChecks


{-| The counts below a node, put in `acc` for the nodes `keep` says (all of
them, or only those drawn).
-}
countNode : (String -> Bool) -> Set String -> Node id -> Dict String CheckCount -> ( CheckCount, Dict String CheckCount )
countNode keep checkedKeys (Node n) acc =
    let
        ( count, withChildren ) =
            case leafChildren n.children of
                Nothing ->
                    ( if n.disabled then
                        noChecks

                      else
                        { leaves = 1
                        , checked =
                            if Set.member n.id checkedKeys then
                                1

                            else
                                0
                        }
                    , acc
                    )

                Just children ->
                    List.foldl
                        (\child ( sum, dict ) ->
                            let
                                ( one, next ) =
                                    countNode keep checkedKeys child dict
                            in
                            ( { leaves = sum.leaves + one.leaves, checked = sum.checked + one.checked }, next )
                        )
                        ( noChecks, acc )
                        children

        -- A disabled node shows what is checked below it, but an ancestor
        -- neither counts it nor changes it.
        upward =
            if n.disabled then
                noChecks

            else
                count
    in
    ( upward
    , if keep n.id then
        Dict.insert n.id count withChildren

      else
        withChildren
    )


{-| The leaves under the node with this id in the whole tree: what its checkbox
stands for. Worked out when the user clicks, not on every render.
-}
leavesUnder : Env id msg -> String -> List String
leavesUnder env id =
    case findNode id env.allNodes of
        Just node ->
            terminalsOf node

        Nothing ->
            []


isOpenIn : StateData -> Bool -> Set String -> String -> Bool -> Bool
isOpenIn s filtering forcedIds id _ =
    if filtering then
        -- Not `/=`: on two Bools that is Elm's deep equality, once per open row.
        if Set.member id s.flips then
            not (Set.member id forcedIds)

        else
            Set.member id forcedIds

    else
        Set.member id s.expanded


limitFor : StateData -> Int -> String -> Int
limitFor s base key =
    base + Maybe.withDefault 0 (Dict.get key s.extra)


{-| What a walk over the rows on screen needs at every level: which nodes are
open, and how many children of a long branch are shown.
-}
type alias Walk id msg =
    { state : StateData
    , config : Config id msg
    , filtering : Bool
    , forced : Set String
    }


{-| The rows that are on screen, in order: open branches only, and only the
first children of long branches, in one pass that copies no list (a tree can
have 100 000 open rows). Made only for `*` (see `Env.rows`); the other keys
walk the same rows with `foldVisible` or `findRow`, a view counts them
(`scanRows`) and a `virtual` one makes only its window (`windowEntries`).
-}
visibleRows : Walk id msg -> List (Node id) -> List (Row id)
visibleRows w nodes =
    List.reverse (walk w 0 Nothing nodes [])


{-| The rows of one level, each followed by the open rows below it, put in front
of `acc` in reverse order.
-}
walk : Walk id msg -> Int -> Maybe String -> List (Node id) -> List (Row id) -> List (Row id)
walk w depth parent nodes acc =
    let
        total =
            List.length nodes

        limit =
            if w.config.virtual == Nothing then
                limitFor w.state w.config.maxChildren (Maybe.withDefault "" parent)

            else
                total
    in
    walkLevel w depth parent total limit 0 nodes acc


walkLevel : Walk id msg -> Int -> Maybe String -> Int -> Int -> Int -> List (Node id) -> List (Row id) -> List (Row id)
walkLevel w depth parent total limit index nodes acc =
    case nodes of
        [] ->
            acc

        ((Node n) as node) :: rest ->
            if index >= limit then
                acc

            else
                let
                    open =
                        isExpandable n.children && isOpenIn w.state w.filtering w.forced n.id False

                    row =
                        rowOf w depth parent index total node open
                in
                if open then
                    walkLevel w depth parent total limit (index + 1) rest (walk w (depth + 1) (Just n.id) (childNodes n.children) (row :: acc))

                else
                    walkLevel w depth parent total limit (index + 1) rest (row :: acc)


{-| A fold over the nodes of the rows on screen, in the order of `walk` (the
same rows: open branches only, and only the first children of a long branch
without `virtual`), giving `step` each node and whether it is open. It makes
nothing per row itself, so a key that only needs the ids costs a list of ids,
not a `Row` record for each of 100 000 open rows.
-}
foldVisible : Walk id msg -> (NodeData id -> Bool -> a -> a) -> a -> List (Node id) -> a
foldVisible w step acc nodes =
    foldLevel w step Nothing nodes acc


foldLevel : Walk id msg -> (NodeData id -> Bool -> a -> a) -> Maybe String -> List (Node id) -> a -> a
foldLevel w step parent nodes acc =
    foldStep w step (levelLimit w parent) 0 nodes acc


{-| How many children of `parent` are on screen; -1 for all of them (a
`virtual` tree shows every child).
-}
levelLimit : Walk id msg -> Maybe String -> Int
levelLimit w parent =
    case w.config.virtual of
        Nothing ->
            limitFor w.state w.config.maxChildren (Maybe.withDefault "" parent)

        Just _ ->
            -1


foldStep : Walk id msg -> (NodeData id -> Bool -> a -> a) -> Int -> Int -> List (Node id) -> a -> a
foldStep w step limit index nodes acc =
    case nodes of
        [] ->
            acc

        (Node n) :: rest ->
            if limit >= 0 && index >= limit then
                acc

            else if isExpandable n.children && isOpenIn w.state w.filtering w.forced n.id False then
                foldStep w step limit (index + 1) rest (foldLevel w step (Just n.id) (childNodes n.children) (step n True acc))

            else
                foldStep w step limit (index + 1) rest (step n False acc)


{-| The row on screen with this id (the first one, as `rowIndex` finds it), made
by a walk that stops there: the keys that act on one row need no other.
-}
findRow : Walk id msg -> String -> List (Node id) -> Maybe (Row id)
findRow w id nodes =
    findLevel w id 0 Nothing nodes


findLevel : Walk id msg -> String -> Int -> Maybe String -> List (Node id) -> Maybe (Row id)
findLevel w id depth parent nodes =
    let
        total =
            List.length nodes

        given =
            levelLimit w parent

        limit =
            if given < 0 then
                total

            else
                given
    in
    findStep w id { depth = depth, parent = parent, total = total, limit = limit } 0 nodes


findStep : Walk id msg -> String -> { depth : Int, parent : Maybe String, total : Int, limit : Int } -> Int -> List (Node id) -> Maybe (Row id)
findStep w id level index nodes =
    case nodes of
        [] ->
            Nothing

        ((Node n) as node) :: rest ->
            if index >= level.limit then
                Nothing

            else
                let
                    open =
                        isExpandable n.children && isOpenIn w.state w.filtering w.forced n.id False
                in
                if sameKey n.id id then
                    Just (rowOf w level.depth level.parent index level.total node open)

                else if open then
                    case findLevel w id (level.depth + 1) (Just n.id) (childNodes n.children) of
                        Just found ->
                            Just found

                        Nothing ->
                            findStep w id level (index + 1) rest

                else
                    findStep w id level (index + 1) rest


{-| The row of a node on screen: its depth, its parent, its place among its
`total` siblings, and whether it is open.
-}
rowOf : Walk id msg -> Int -> Maybe String -> Int -> Int -> Node id -> Bool -> Row id
rowOf w depth parent index total ((Node n) as node) open =
    let
        config =
            w.config

        expandable =
            isExpandable n.children

        forced =
            Set.member n.id w.forced
    in
    { id = n.id
    , depth = depth
    , parent = parent
    , expandable = expandable
    , open = open
    , waiting =
        open
            && (case n.children of
                    Lazy Remote.Loading ->
                        True

                    Lazy Remote.NotAsked ->
                        True

                    Lazy ((Remote.Failed _) as failed) ->
                        Remote.isRefreshing failed

                    _ ->
                        False
               )
    , waitingLabel = n.label
    , failure =
        case ( open, n.children ) of
            ( True, Lazy ((Remote.Failed problem) as failed) ) ->
                if Remote.isRefreshing failed then
                    Nothing

                else
                    -- Named by the node, so that two failed branches are told apart.
                    Just (n.label ++ ": " ++ Remote.title config.locale problem)

            _ ->
                Nothing
    , forced = forced
    , disabled = n.disabled

    -- as `placeOf` says them
    , level = depth + 1
    , setsize = total
    , posinset = index + 1
    , node = node
    , statuses = statusesOf n.children open
    }


statusesOf : Children id -> Bool -> Int
statusesOf children open =
    if open then
        statusCount children

    else
        0


{-| What a view needs to know of all the rows on screen: how many places the flat
list has (a node row and its status rows each), the place of the focused row,
the first selected row and its place, the first row, and whether a row is
loading its children or failed to (`news`). Found in one walk that makes no
record per row (`scanRows`), so a view of 100 000 open rows costs a count of
them, not a copy; the rows themselves are made only for an event (`Env.rows`).
-}
type alias Scan =
    { count : Int
    , focused : Maybe Int
    , selected : Maybe ( String, Int )
    , first : Maybe String
    , news : Bool
    }


scanRows : Walk id msg -> List (Node id) -> Scan
scanRows w nodes =
    let
        ( count, found ) =
            scanLevel w Nothing nodes 0 { count = 0, focused = Nothing, selected = Nothing, first = Nothing, news = False }
    in
    { found | count = count }


{-| One level of `scanRows`, the same rows in the same order as `walk` (open
branches only, and only the first children of a long branch without `virtual`).
It gives the place after the level and what it found.
-}
scanLevel : Walk id msg -> Maybe String -> List (Node id) -> Int -> Scan -> ( Int, Scan )
scanLevel w parent nodes offset found =
    let
        -- -1: no limit (a `virtual` tree shows every child)
        limit =
            if w.config.virtual == Nothing then
                limitFor w.state w.config.maxChildren (Maybe.withDefault "" parent)

            else
                -1
    in
    scanStep w limit 0 nodes offset found


scanStep : Walk id msg -> Int -> Int -> List (Node id) -> Int -> Scan -> ( Int, Scan )
scanStep w limit index nodes offset found =
    case nodes of
        [] ->
            ( offset, found )

        (Node n) :: rest ->
            if limit >= 0 && index >= limit then
                ( offset, found )

            else
                let
                    open =
                        isExpandable n.children && isOpenIn w.state w.filtering w.forced n.id False

                    noted =
                        scanNote w.state n open offset found

                    next =
                        offset + 1 + statusesOf n.children open
                in
                if open then
                    let
                        ( after, below ) =
                            scanLevel w (Just n.id) (childNodes n.children) next noted
                    in
                    scanStep w limit (index + 1) rest after below

                else
                    scanStep w limit (index + 1) rest next noted


{-| What one row at place `offset` adds to a scan: usually nothing, and then the
same record.
-}
scanNote : StateData -> NodeData id -> Bool -> Int -> Scan -> Scan
scanNote s n open offset found =
    let
        withFirst =
            if offset == 0 then
                { found | first = Just n.id }

            else
                found

        -- Nested cases, not one on a tuple: this runs for every open row.
        withFocused =
            case withFirst.focused of
                Nothing ->
                    case s.focused of
                        Just id ->
                            if sameKey n.id id then
                                { withFirst | focused = Just offset }

                            else
                                withFirst

                        Nothing ->
                            withFirst

                Just _ ->
                    withFirst

        withSelected =
            case withFocused.selected of
                Nothing ->
                    if not (Set.isEmpty s.selected) && Set.member n.id s.selected then
                        { withFocused | selected = Just ( n.id, offset ) }

                    else
                        withFocused

                Just _ ->
                    withFocused
    in
    if open && not withSelected.news && hasLoadNews n.children then
        { withSelected | news = True }

    else
        withSelected


{-| Whether an open node is loading its children or failed to load them (the
`waiting` or `failure` of its row).
-}
hasLoadNews : Children id -> Bool
hasLoadNews children =
    case children of
        Lazy Remote.Loading ->
            True

        Lazy Remote.NotAsked ->
            True

        Lazy (Remote.Failed _) ->
            True

        _ ->
            False


{-| The labels of the open nodes on screen that load their children (`waiting`
of their rows), and the failures of the ones that failed to (`failure`), in the
order of the rows, from a walk that keeps only those.
-}
loadNewsOf : Walk id msg -> List (Node id) -> { waiting : List String, failures : List String }
loadNewsOf w nodes =
    let
        found =
            foldVisible w
                (\n open acc ->
                    if open && hasLoadNews n.children then
                        let
                            row =
                                rowOf w 0 Nothing 0 0 (Node n) open
                        in
                        { waiting =
                            if row.waiting then
                                row.waitingLabel :: acc.waiting

                            else
                                acc.waiting
                        , failures =
                            case row.failure of
                                Just failure ->
                                    failure :: acc.failures

                                Nothing ->
                                    acc.failures
                        }

                    else
                        acc
                )
                { waiting = [], failures = [] }
                nodes
    in
    { waiting = List.reverse found.waiting, failures = List.reverse found.failures }


{-| The entries from place `first` up to (not including) `end` of the flat list
of a `virtual` tree (the node rows, each followed by its status rows, which is
the order of the nested view), straight from the nodes: a row record is made
only for the window, the rows above it are only counted, and the walk stops
after it. The rows are the ones `visibleRows` makes for the same places.
-}
windowEntries : Walk id msg -> Int -> Int -> List (Node id) -> List (Entry id)
windowEntries w first end nodes =
    List.reverse (Tuple.second (windowLevel w first end 0 Nothing nodes 0 []))


windowLevel : Walk id msg -> Int -> Int -> Int -> Maybe String -> List (Node id) -> Int -> List (Entry id) -> ( Int, List (Entry id) )
windowLevel w first end depth parent nodes offset acc =
    if offset >= end then
        ( offset, acc )

    else
        windowStep w { first = first, end = end, depth = depth, parent = parent, total = List.length nodes } 0 nodes offset acc


windowStep : Walk id msg -> { first : Int, end : Int, depth : Int, parent : Maybe String, total : Int } -> Int -> List (Node id) -> Int -> List (Entry id) -> ( Int, List (Entry id) )
windowStep w level index nodes offset acc =
    case nodes of
        [] ->
            ( offset, acc )

        ((Node n) as node) :: rest ->
            if offset >= level.end then
                ( offset, acc )

            else
                let
                    open =
                        isExpandable n.children && isOpenIn w.state w.filtering w.forced n.id False

                    span =
                        1 + statusesOf n.children open

                    withRow =
                        if offset + span <= level.first then
                            acc

                        else
                            entriesOf (rowOf w level.depth level.parent index level.total node open) level.first level.end offset span acc
                in
                if open then
                    let
                        ( after, below ) =
                            windowLevel w level.first level.end (level.depth + 1) (Just n.id) (childNodes n.children) (offset + span) withRow
                    in
                    windowStep w level (index + 1) rest after below

                else
                    windowStep w level (index + 1) rest (offset + span) withRow


{-| How many status rows an open node has in front of its children: see
`childParts`, which draws them.
-}
statusCount : Children id -> Int
statusCount children =
    case children of
        Lazy (Remote.Loaded []) ->
            1

        Lazy Remote.Loading ->
            1

        Lazy Remote.NotAsked ->
            1

        Lazy (Remote.Failed _) ->
            1

        LazyKept freshness nodes ->
            (case freshness of
                Freshness.Stale _ ->
                    1

                _ ->
                    0
            )
                + (if List.isEmpty nodes then
                    1

                   else
                    0
                  )

        _ ->
            0


{-| The children of a node that count for its checkbox: `Nothing` when the node
is a leaf itself (no children, or a lazy node that loaded none).
-}
leafChildren : Children id -> Maybe (List (Node id))
leafChildren children =
    case children of
        Leaf ->
            Nothing

        Branch [] ->
            Nothing

        Branch nodes ->
            Just nodes

        Lazy (Remote.Loaded []) ->
            Nothing

        Lazy (Remote.Loaded nodes) ->
            Just nodes

        LazyKept _ [] ->
            Nothing

        LazyKept _ nodes ->
            Just nodes

        Lazy _ ->
            -- Children that have not loaded yet: nothing below can be checked
            -- (the node itself is not a leaf, so it is not reported as one).
            Just []


{-| The leaves under a node, as far as they are known: what a checkbox on
the node stands for. A disabled node stops the cascade: neither it nor anything
below it is changed from above.
-}
terminalsOf : Node id -> List String
terminalsOf (Node n) =
    if n.disabled then
        []

    else
        case leafChildren n.children of
            Nothing ->
                [ n.id ]

            Just children ->
                List.concatMap terminalsOf children


{-| The place of the row with this id among the rows.
-}
rowIndex : String -> List (Row id) -> Maybe Int
rowIndex id rows =
    rowIndexFrom id 0 rows


rowIndexFrom : String -> Int -> List (Row id) -> Maybe Int
rowIndexFrom id index rows =
    case rows of
        [] ->
            Nothing

        row :: rest ->
            if sameKey row.id id then
                Just index

            else
                rowIndexFrom id (index + 1) rest


{-| The same message, wrapped so that `update` also scrolls the row the focus
moves to into the window of a `virtual` tree. Unchanged in a tree that is not.
-}
followMsg : Env id msg -> Action -> Action
followMsg env msg =
    case env.config.virtual of
        Just v ->
            Follow v.rowHeight v.height (env.places ()) msg

        Nothing ->
            msg


{-| `followMsg` with the places the key has made already (`Step` carries the
same ids).
-}
followWith : Env id msg -> Places -> Action -> Action
followWith env places msg =
    case env.config.virtual of
        Just v ->
            Follow v.rowHeight v.height places msg

        Nothing ->
            msg
