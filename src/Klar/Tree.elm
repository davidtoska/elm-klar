module Klar.Tree exposing
    ( view, viewRemote
    , Node, leaf, branch, lazy, unloaded, withIcon, withCount, withBadge, withDescription, withKeywords, disabled
    , State, Msg, init, update
    , expandedIds, isExpanded, setExpandedIds, expand, collapse, toggle, expandAll, collapseAll, newlyExpanded
    , selectedIds, selectedId, select, setSelectedIds, checkedIds, setCheckedIds, clearChecked
    , focused, focusNode, query, setQuery
    , loadRequests, onRetry, onRetryChildren
    , Attribute, ariaLabel, multiSelect, allowEmptySelection, checkboxes, filterBox, filterPlaceholder, onOpen, compact, maxHeight, maxChildren, virtual, emptyState, settings
    )

{-| A tree view for hierarchies: regions and warehouses, folders, product
categories, code lists.

Use when: a hierarchy is shown on the page itself, with open and closed branches.
Do not use when: the user picks a node in a form field (use `Klar.TreeSelect`), or the data is flat with columns (use `Klar.Table`).
Quick path: `init`, `update`, `view`, `selectedId`

It follows the WAI-ARIA tree pattern (`tree`, `treeitem`, `group`, `aria-expanded`,
`aria-selected`, `aria-level`) and is fully usable from the keyboard. The nodes are one
tab stop; the filter box and the buttons inside the tree ("Try again", "Show 300 more")
are tab stops of their own.

    import Html exposing (Html)
    import Klar.Ids as Ids
    import Klar.Theme exposing (Tone(..))
    import Klar.Tree as Tree

    type alias Model =
        { tree : Tree.State String, warehouse : Maybe String }

    init : Model
    init =
        { tree = Tree.init "warehouse-tree", warehouse = Nothing }

    type Msg
        = TreeMsg Tree.Msg

    update : Msg -> Model -> ( Model, Cmd Msg )
    update msg model =
        case msg of
            TreeMsg m ->
                let
                    ( tree, cmd ) =
                        Tree.update m model.tree
                in
                -- The tree sends no messages of its own: read the state after update.
                ( { model | tree = tree, warehouse = Tree.selectedId Ids.string tree }
                , Cmd.map TreeMsg cmd
                )

    view : Model -> Html Msg
    view model =
        Tree.view TreeMsg
            [ Tree.ariaLabel "Warehouses", Tree.filterBox ]
            model.tree
            [ Tree.branch Ids.string
                "north"
                "Northern region"
                [ Tree.leaf Ids.string "wh-3b" "Warehouse 3B" |> Tree.withCount 24
                , Tree.leaf Ids.string "wh-4a" "Warehouse 4A" |> Tree.withBadge Warning "Closed"
                ]
            ]

For a flat list with columns use [Klar.Table](Klar-Table), and for a few
collapsible sections [Klar.Accordion](Klar-Accordion).

Nodes are plain data (`leaf`, `branch`, `lazy`) that you build from your own
data on every render; the state only remembers what the user did: which nodes
are open, which are selected or checked, which has the focus, the filter text.
Read it with `selectedId`, `selectedIds`, `expandedIds` and `checkedIds` after
`update`, and compare with the state before to react to a change. There are no
out-messages. The state refers to nodes by id, so every node id must be unique
in the whole tree.

A tree with two kinds of node (regions with customers below them) has one id
type for all of them: a custom type with one constructor for each kind, written
as text once by one `Ids` (give each kind its own prefix, so a region "7" and a
customer 7 cannot collide). Every `leaf` and `branch` of the tree gets that same `Ids`,
and `selectedId` gives back the custom type to match on:

    import Klar.Ids as Ids exposing (Ids)
    import Klar.Tree as Tree

    type TreeId
        = Region String
        | Customer Int

    treeIds : Ids TreeId
    treeIds =
        Ids.make
            { toKey =
                \id ->
                    case id of
                        Region code ->
                            "region:" ++ code

                        Customer number ->
                            "customer:" ++ String.fromInt number
            , fromKey =
                \key ->
                    if String.startsWith "region:" key then
                        Just (Region (String.dropLeft 7 key))

                    else if String.startsWith "customer:" key then
                        Maybe.map Customer (String.toInt (String.dropLeft 9 key))

                    else
                        Nothing
            }

    customerNodes : List (Tree.Node TreeId)
    customerNodes =
        [ Tree.branch treeIds
            (Region "north")
            "Northern region"
            [ Tree.leaf treeIds (Customer 17) "Acme AS"
            , Tree.leaf treeIds (Customer 23) "Fjord Supply"
            ]
        ]

    openedCustomer : Tree.State TreeId -> Maybe Int
    openedCustomer tree =
        case Tree.selectedId treeIds tree of
            Just (Customer number) ->
                Just number

            _ ->
                Nothing

The model then holds a `Tree.State TreeId`. Only ids that are in your nodes are
selected, so a region never needs a customer number.

Keyboard: `Tab` enters and leaves the nodes. `Up` and `Down` move, `Right`
opens a closed node and then moves to its first child, `Left` closes an open node
and then moves to the parent, `Home` and `End` jump to the first and last visible
node, `PageUp` and `PageDown` move ten nodes, `Enter` calls `onOpen` (without
it, `Enter` does what `Space` does), `Space` selects (toggles in a `multiSelect`
tree, checks in a tree with `checkboxes`) and `*` opens all closed nodes on the
current level. In a `multiSelect` tree `Shift` with `Up`, `Down`, `PageUp`,
`PageDown`, `Home` or `End` extends the selection, `Shift`+`Space` selects from
the node last clicked or toggled to the focused one, `Ctrl`+`Space` toggles the
focused node (as `Space`), and `Ctrl`+`A` (`Cmd`+`A`) selects every visible node. Typing
letters jumps to the next visible node whose label starts with them. In the filter
box, `Down` moves into the tree and `Escape` clears the filter. With the mouse, a
click selects, the arrow in front of a node opens and closes it, and a double
click opens the node's detail (or, without `onOpen`, opens or closes the node).

Selection: single by default (a tree that filters something else adds
`allowEmptySelection`, so that a click on the selected node clears it);
`multiSelect` allows `Ctrl`+click to add and `Shift`+click for a range. With
`checkboxes` every node has a tri-state checkbox, and a click on a row toggles it:
checking a parent checks every leaf below it, and a parent with some of them
checked shows a dash. `checkedIds` returns the checked leaves. A node that is
`disabled` can be neither selected nor checked, and checking an ancestor passes it
and everything below it by.

Filter: with `filterBox` the tree has a search field (or call `setQuery`). The
tree then shows the nodes whose label, description (`withDescription`) or
keywords (`withKeywords`) contain every word typed (case and accents are
ignored), with every ancestor of a match opened and the matching text
highlighted. Checking a parent while a filter is active still checks every leaf
below it, also the ones the filter hides, and its checkbox shows all of them.
Only nodes that are in your data are searched, so the children of a lazy node
that has not been loaded are not: for a lazy tree, watch `query` (compare it
before and after `update`), ask the backend for the matching nodes with their
ancestors and put them in your data, or load every branch first. Nodes that the
user opens or closes while a filter is active are forgotten when the text changes.

Lazy loading: a `lazy` node carries a `Remote` of its children. A lazy node that is
open while its children are `NotAsked` asks for them once: when the user opens it,
or when it first shows up open (after `expand`, `setExpandedIds` or `expandAll`).
`loadRequests` after `update` names the nodes that asked; set their children to
`Loading`, fetch them, and put `Loaded` or `Failed` in the node on the next render.
The tree shows a spinner row while loading and a short failure with a retry button
(`onRetryChildren`); focus goes back to the node when the button is pressed. The
children of a lazy node may be lazy nodes too. The tree keeps no copy of your
nodes, so each level has its own `Remote` in your model: store what was loaded by
node id and build the nodes from it in every `view`.

    TreeMsg m ->
        let
            ( tree, cmd ) =
                Tree.update m model.tree

            requests =
                Tree.loadRequests Ids.string tree
        in
        ( { model | tree = tree, regions = markLoading requests model.regions }
        , Cmd.batch (Cmd.map TreeMsg cmd :: List.map fetchChildren requests)
        )

Here `markLoading` sets the children of the requested nodes to `Loading` in your
data and `fetchChildren` starts the request for one node id; both are yours. If
the whole top level comes from the backend, give it to `viewRemote`.

Large trees: only open branches are rendered (with keyed nodes), and a branch
with more than `maxChildren` children (default 300) shows the first ones and a
"Show 300 more" row. Every row on the screen is drawn again after each message, so
keep the number of open rows in the hundreds, or add `virtual` and draw only the
rows in view (thousands of open rows); when the nodes of a big tree are kept
in your model, draw it with `Html.Lazy.lazy2` on the state and the nodes: a message
that changes nothing gives back the very same state, so the tree is then not drawn
again for it.

The built-in text (the filter box, "Loading ...", "No matches" and so on) is
English unless the language of `settings` says otherwise. Labels, descriptions, counts and badges come from you.


# Views

@docs view, viewRemote


# Nodes

@docs Node, leaf, branch, lazy, unloaded, withIcon, withCount, withBadge, withDescription, withKeywords, disabled


# State and messages

@docs State, Msg, init, update

The `id` of `State id` and `Node id` is the type of your node ids (`Tree.State
RegionId`). Say once how it is written as a key, as a [Klar.Ids](Klar-Ids), and pass it
to the node constructors and the functions that speak ids; the open, selected and checked
nodes come back in your own type:

    regions : Ids RegionId

    -- import Klar.Ids as Ids exposing (Ids)
    regions =
        Ids.make { toKey = RegionId.toString, fromKey = RegionId.fromString }

A key `fromKey` rejects (it can come from a saved view that holds an old id) is left out
of the lists you get. The lists are ordered by key, as text.


# Open and closed

@docs expandedIds, isExpanded, setExpandedIds, expand, collapse, toggle, expandAll, collapseAll, newlyExpanded


# Selection and checkboxes

@docs selectedIds, selectedId, select, setSelectedIds, checkedIds, setCheckedIds, clearChecked


# Focus and filter

@docs focused, focusNode, query, setQuery


# Lazy loading

@docs loadRequests, onRetry, onRetryChildren


# Attributes

@docs Attribute, ariaLabel, multiSelect, allowEmptySelection, checkboxes, filterBox, filterPlaceholder, onOpen, compact, maxHeight, maxChildren, virtual, emptyState, settings

-}

import Browser.Dom as Dom
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Json.Decode as Decode
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.EmptyState as EmptyState
import Klar.ErrorState as ErrorState
import Klar.ErrorState.Setup as ErrorStateSetup
import Klar.Format as Format
import Klar.Icon as Icon exposing (Icon)
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Internal.Window as Window
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Search as Search
import Klar.Settings as Settings exposing (Settings)
import Klar.Skeleton as Skeleton
import Klar.Spinner as Spinner
import Klar.TextInput as TextInput
import Klar.Theme as Theme exposing (Size(..), Tone)
import Klar.Tree.Types exposing (CheckCount, ClickMode(..), Config, OpenRequest, Place, Places, StateData, Texts, noChecks)
import Process
import Set exposing (Set)
import Task



-- IDS


idOf : Ids id -> String -> Maybe id
idOf i key =
    Ids.fromKey i key


idsOf : Ids id -> Set String -> List id
idsOf i keys =
    List.filterMap (Ids.fromKey i) (Set.toList keys)


keysOf : Ids id -> List id -> List String
keysOf i =
    List.map (Ids.toKey i)



-- NODES


{-| One node of the tree. Build it with `leaf`, `branch`, `lazy` or `unloaded`,
and add an icon, a count, a badge, a description or search keywords with the
`with...` functions. Nodes are plain data: build them from your own data on every
render. For a large tree (tens of thousands of nodes) build them once, when the data
arrives, and keep them in the model: a node prepares its text for the filter when it
is built, so a kept tree filters without preparing it again on every keystroke.
-}
type Node id
    = Node (NodeData id)


type alias NodeData id =
    { id : String
    , value : id
    , label : String
    , icon : Maybe Icon
    , description : Maybe String
    , keywords : List String
    , count : Maybe Int
    , badge : Maybe ( Tone, String )
    , disabled : Bool
    , children : Children id

    -- The label, description and keywords normalized for the filter, made
    -- when the node is built: a tree kept in the model normalizes each node
    -- once, not once per keystroke.
    , haystack : String
    }


haystackOf : NodeData id -> String
haystackOf n =
    Search.normalize (String.join " " (n.label :: Maybe.withDefault "" n.description :: n.keywords))


type Children id
    = Leaf
    | Branch (List (Node id))
    | Lazy (Remote (List (Node id)))
    | LazyKept Freshness (List (Node id))


make : Ids id -> id -> String -> Children id -> Node id
make ids id label children =
    Node
        { id = Ids.toKey ids id
        , value = id
        , label = label
        , icon = Nothing
        , description = Nothing
        , keywords = []
        , count = Nothing
        , badge = Nothing
        , disabled = False
        , children = children
        , haystack = Search.normalize label
        }


{-| A node without children. The first `String` is the id, the second the label.

    Tree.leaf Ids.string "wh-3b" "Warehouse 3B"

The id must be unique in the whole tree, not only among its siblings: it is how
the state remembers what is open, selected and checked, and what the callbacks
receive. Use a stable id from your data. The label is written on one line and
cut with an ellipsis when it does not fit (the full label is the tooltip).

-}
leaf : Ids id -> id -> String -> Node id
leaf ids id label =
    make ids id label Leaf


{-| A node with children. The arguments are the id, the label and the child
nodes. The id must be unique in the whole tree.

    Tree.branch Ids.string "north" "Northern region" [ Tree.leaf Ids.string "wh-3b" "Warehouse 3B" ]

The children are only rendered while the node is open. A branch with an empty
list of children has no arrow and looks like a leaf; use `lazy` for children that
you do not have yet.

-}
branch : Ids id -> id -> String -> List (Node id) -> Node id
branch ids id label children =
    make ids id label (Branch children)


{-| A node whose children come from the backend and are fetched when the node
is first opened. Until then the `Remote` is `NotAsked`; while the request is on
its way you pass `Loading`, and then `Loaded` with the children or `Failed`
with a problem.

    Tree.lazy Ids.string "south" "Southern region" model.southWarehouses

See `loadRequests` for how to find out when to fetch. A lazy node always has an
arrow. When it is open the tree shows a spinner row while the children load, the
problem with a retry button when they failed (`onRetryChildren`), and "No items"
when the list is empty. Children that are `Kept` stay on the screen: dimmed while
they are refreshed, and with "Old data from 14:05" and a retry above them when the
last refresh failed.

-}
lazy : Ids id -> id -> String -> Remote (List (Node id)) -> Node id
lazy ids id label children =
    make ids
        id
        label
        (case Freshness.settle children of
            -- klar-rules: verified classifies the data (Lazy or LazyKept); both draw through the same group
            ( Remote.Loaded nodes, Freshness.Fresh ) ->
                Lazy (Remote.Loaded nodes)

            ( Remote.Loaded nodes, freshness ) ->
                LazyKept freshness nodes

            ( settled, _ ) ->
                Lazy settled
        )


{-| A node whose children have not been asked for yet: `lazy` with `NotAsked`.
The arguments are the id and the label.

    Tree.unloaded Ids.string "south" "Southern region"

-}
unloaded : Ids id -> id -> String -> Node id
unloaded ids id label =
    make ids id label (Lazy Remote.NotAsked)


{-| An icon in front of the label.

    Tree.leaf Ids.string "wh-3b" "Warehouse 3B" |> Tree.withIcon Icon.building

-}
withIcon : Icon -> Node id -> Node id
withIcon icon (Node data) =
    Node { data | icon = Just icon }


{-| A muted number after the label: open orders, items in stock. It is written
with the thousands separator of the language of the tree's `settings`.
-}
withCount : Int -> Node id -> Node id
withCount n (Node data) =
    Node { data | count = Just n }


{-| A small colored label after the label, for a status. The `Tone` (from
[Klar.Theme](Klar-Theme)) sets the color, the `String` is the text.

    Tree.leaf Ids.string "wh-4a" "Warehouse 4A" |> Tree.withBadge Warning "Closed"

-}
withBadge : Tone -> String -> Node id -> Node id
withBadge tone text (Node data) =
    Node { data | badge = Just ( tone, text ) }


{-| A short secondary text, shown dimmed after the label and searched too: a code,
a city, a short note. It takes at most 40% of the row and is cut with an ellipsis.
On a row it comes before the count and the badge.

    Tree.leaf Ids.string "wh-3b" "Warehouse 3B" |> Tree.withDescription "OSL-3B"

-}
withDescription : String -> Node id -> Node id
withDescription text (Node data) =
    let
        described =
            { data | description = Just text }
    in
    Node { described | haystack = haystackOf described }


{-| Extra words that also find the node in the filter box: synonyms, codes, old
names. They are searched but never shown. Calling it again adds to the words.

    Tree.leaf Ids.string "wh-3b" "Warehouse 3B" |> Tree.withKeywords [ "Oslo", "cold store" ]

-}
withKeywords : List String -> Node id -> Node id
withKeywords words (Node data) =
    let
        worded =
            { data | keywords = data.keywords ++ words }
    in
    Node { worded | haystack = haystackOf worded }


{-| A node that is shown but cannot be selected, checked or activated: a click,
`Space` and `Enter` leave it as it is. It can still be opened and closed. Its
children are not disabled with it: in a tree with `checkboxes` the leaves below a
disabled branch can still be checked one by one, and its own checkbox shows them.
Checking an ancestor passes the disabled node and everything below it by, and the
ancestor's checkbox does not count them.
-}
disabled : Node id -> Node id
disabled (Node data) =
    Node { data | disabled = True }


childNodes : Children id -> List (Node id)
childNodes children =
    case children of
        Branch nodes ->
            nodes

        Lazy (Remote.Loaded nodes) ->
            nodes

        LazyKept _ nodes ->
            nodes

        _ ->
            []


isExpandable : Children id -> Bool
isExpandable children =
    case children of
        Leaf ->
            False

        Branch nodes ->
            not (List.isEmpty nodes)

        Lazy _ ->
            True

        LazyKept _ _ ->
            True


{-| A lazy node whose children are being loaded or not asked for yet. A pattern,
not `==`, which would compare the children deeply on every drawn row.
-}
lazyLoading : Children id -> Bool
lazyLoading children =
    case children of
        Lazy Remote.Loading ->
            True

        Lazy Remote.NotAsked ->
            True

        _ ->
            False


lazyBusy : Children id -> Bool
lazyBusy children =
    case children of
        LazyKept freshness _ ->
            Freshness.busy freshness

        _ ->
            False


isUnloaded : Children id -> Bool
isUnloaded children =
    -- A pattern, not `==`: this runs for every row on screen.
    case children of
        Lazy Remote.NotAsked ->
            True

        _ ->
            False



-- STATE


{-| What the user has done to a tree: which nodes are open, selected or checked,
which has the keyboard focus, the filter text. Make one with `init`, keep it in
your model, pass every `Msg` through `update` and read it with the functions
below. The tree itself (the nodes) is not part of it.
-}
type State id
    = State StateData


{-| A tree state with nothing open, selected or checked. The `String` is the DOM
id of the tree and must be unique on the page. It goes on an element that lies
over the filter box and the nodes (it takes no clicks), in every state of
`viewRemote` too, so `Klar.focus "warehouse-tree" NoOp` puts the keyboard focus on
the node that has the tab stop (or on that element, which then outlines the tree,
while nothing is loaded). The nodes get ids that start with it, and the filter box
gets this id followed by `-filter`.

    Tree.init "warehouse-tree"

-}
init : String -> State id
init id =
    State
        { id = id
        , expanded = Set.empty
        , selected = Set.empty
        , anchor = Nothing
        , checked = Set.empty
        , focused = Nothing
        , pendingFocus = Nothing
        , query = ""
        , searched = ""
        , wait = 0
        , flips = Set.empty
        , extra = Dict.empty
        , typeahead = ""
        , typeaheadSeq = 0
        , requests = []
        , scrollTop = 0
        }


{-| The ids of the open nodes, in alphabetical order. While a filter is active the
tree opens the ancestors of the matches by itself, and nodes that the user opens
or closes meanwhile are temporary: they are not recorded here (see `setQuery`).
-}
expandedIds : Ids id -> State id -> List id
expandedIds ids (State s) =
    idsOf ids s.expanded


{-| Is the node with this id open, in the sense of `expandedIds`?
-}
isExpanded : Ids id -> id -> State id -> Bool
isExpanded ids id (State s) =
    Set.member (Ids.toKey ids id) s.expanded


{-| Opens exactly the nodes with these ids and closes all others: for example to
restore a saved view. A node is only on screen when its parents are open too. A
lazy node it opens asks for its children when it shows up (see `loadRequests`).
-}
setExpandedIds : Ids id -> List id -> State id -> State id
setExpandedIds ids values (State s) =
    State { s | expanded = Set.fromList (keysOf ids values) }


{-| Opens the node with this id. Its parents are not opened, so it stays out of
sight while one of them is closed. A lazy node opened this way asks for its
children when it shows up (see `loadRequests`).
-}
expand : Ids id -> id -> State id -> State id
expand ids id (State s) =
    State { s | expanded = Set.insert (Ids.toKey ids id) s.expanded }


{-| Closes the node with this id.
-}
collapse : Ids id -> id -> State id -> State id
collapse ids id (State s) =
    State { s | expanded = Set.remove (Ids.toKey ids id) s.expanded }


{-| Opens the node with this id when it is closed, and closes it when it is open
(in the sense of `isExpanded`).
-}
toggle : Ids id -> id -> State id -> State id
toggle ids id ((State s) as state) =
    if Set.member (Ids.toKey ids id) s.expanded then
        collapse ids id state

    else
        expand ids id state


{-| Opens every node that has children, at every depth; nodes that are already
open stay open. Give it the same nodes that you give to `view`.

    Tree.expandAll nodes model.tree

The lazy nodes it opens ask for their children when they show up, one message
each: `loadRequests` after `update` names them, as when the user opens them.

-}
expandAll : List (Node id) -> State id -> State id
expandAll nodes (State s) =
    State { s | expanded = Set.union s.expanded (Set.fromList (expandableIds nodes)) }


{-| Closes every node.
-}
collapseAll : State id -> State id
collapseAll (State s) =
    State { s | expanded = Set.empty, flips = Set.empty }


expandableIds : List (Node id) -> List String
expandableIds nodes =
    List.concatMap
        (\(Node n) ->
            if isExpandable n.children then
                n.id :: expandableIds (childNodes n.children)

            else
                []
        )
        nodes


{-| The ids of the nodes that were opened between two states: give it the state
before and the state after an update. Use it to react to nodes being opened, for
example to load something for them (`loadDetails` is a function of yours that
returns a `Cmd`).

    TreeMsg m ->
        let
            ( tree, cmd ) =
                Tree.update m model.tree

            opened =
                Tree.newlyExpanded Ids.string model.tree tree
        in
        ( { model | tree = tree }
        , Cmd.batch (Cmd.map TreeMsg cmd :: List.map loadDetails opened)
        )

-}
newlyExpanded : Ids id -> State id -> State id -> List id
newlyExpanded ids (State before) (State after) =
    Set.diff after.expanded before.expanded |> idsOf ids


{-| The ids of the selected nodes, in alphabetical order. A single-select tree has
at most one; a tree with `multiSelect` can have any number.
-}
selectedIds : Ids id -> State id -> List id
selectedIds ids (State s) =
    idsOf ids s.selected


{-| The selected id of a single-select tree, or `Nothing` when nothing is
selected. If several nodes are selected (`multiSelect`) it is the one that comes
first in alphabetical order.
-}
selectedId : Ids id -> State id -> Maybe id
selectedId ids (State s) =
    idsOf ids s.selected |> List.head


{-| Selects exactly the node with this id, and makes it the start of a
`Shift`+click range. The parents are not opened, so the node can stay out of
sight: `expand` them as well.
-}
select : Ids id -> id -> State id -> State id
select ids id (State s) =
    State { s | selected = Set.singleton (Ids.toKey ids id), anchor = Just (Ids.toKey ids id) }


{-| Selects exactly the nodes with these ids: for example to restore a saved
selection in a `multiSelect` tree. An empty list selects nothing.
-}
setSelectedIds : Ids id -> List id -> State id -> State id
setSelectedIds ids values (State s) =
    State { s | selected = Set.fromList (keysOf ids values) }


{-| The ids of the checked leaves, in alphabetical order (see `checkboxes`). A
parent is never in the list: its checkbox shows whether the leaves below it are
checked. A `disabled` leaf is never checked by a click.
-}
checkedIds : Ids id -> State id -> List id
checkedIds ids (State s) =
    idsOf ids s.checked


{-| Checks exactly the leaves with these ids and unchecks all others. Give it
leaves, not parents: a parent always shows what its leaves say.
-}
setCheckedIds : Ids id -> List id -> State id -> State id
setCheckedIds ids values (State s) =
    State { s | checked = Set.fromList (keysOf ids values) }


{-| Unchecks every leaf.
-}
clearChecked : State id -> State id
clearChecked (State s) =
    State { s | checked = Set.empty }


{-| The id of the node that has (or last had) the keyboard focus, or `Nothing`
before the user has focused any node.
-}
focused : Ids id -> State id -> Maybe id
focused ids (State s) =
    s.focused |> Maybe.andThen (Ids.fromKey ids)


{-| A command that moves the keyboard focus to the node with this id: for example
when a button of yours next to the tree goes away and the user should go on in the
tree. The buttons inside the tree ("Try again", "Show 300 more") move the focus
themselves.

    ClearCategory ->
        ( { model | category = Nothing }
        , Cmd.map TreeMsg (Tree.focusNode Ids.string "hardware" model.tree)
        )

The node has to be on screen (all its parents open) when the command runs. To put
the focus on whichever node has the tab stop, use `Klar.focus` with the id of `init`.

-}
focusNode : Ids id -> id -> State id -> Cmd Msg
focusNode ids id (State s) =
    Internal.focus (rowDomId s.id (Ids.toKey ids id)) Noop


{-| The filter text: what the user typed in the filter box, or what `setQuery`
set. Empty when the tree is not filtered. The tree filters its own nodes at once; this
text follows the box after a pause of 300 ms in the typing, so a lazy tree that asks the
backend when it changes needs no debounce of its own.
-}
query : State id -> String
query (State s) =
    s.searched


{-| Sets the filter text, as if the user had typed it in the filter box. It also
works without `filterBox`. It forgets the nodes that the user opened or closed by
hand while the previous filter was active, and an empty (or blank) text shows the
whole tree again.
-}
setQuery : String -> State id -> State id
setQuery text (State s) =
    State { s | query = text, searched = text, flips = Set.empty, extra = Dict.empty, scrollTop = 0 }



-- MESSAGES


{-| A message of the tree. Wrap it in a constructor of your own message type
(`TreeMsg`) and hand it to `update`.
-}
type Msg
    = SetOpen OpenRequest
    | OpenMany (List OpenRequest)
    | Click String ClickMode (List String)
    | ToggleCheck (List String) Bool String
    | Focused String
    | FocusDone String
    | MoveFocus String
    | Refocus String
    | Step Int (List String)
    | StepRange Int (List String) (List String)
    | Guard String Msg
    | QueryChanged String
    | SettleQuery Int
    | ClearQuery
    | ShowMore String Int String
    | TypeAhead String (List ( String, String ))
    | ClearTypeahead Int
    | RequestChildren String
    | SelectAll (List String)
    | Scrolled Float
    | Follow Int Int Places Msg
    | Noop


{-| The lazy nodes whose children the last `update` asked for: the ones the user
just opened while their children were `NotAsked`, and an open node that showed up
with `NotAsked` children (after `expand`, `setExpandedIds` or `expandAll`, or after
you set a node back to `NotAsked` to load it again). Usually zero or one id; `*`
on the keyboard can open several nodes at once.

Call it after every `update`, with the new state. Set the children of those nodes
to `Loading` in that same update, fetch them, and later put `Loaded` or `Failed`
in the node. An open node asks while its children are `NotAsked`: when it opens,
and again whenever its row is drawn anew (a hidden panel with the tree is shown
again), so a node left `NotAsked` can be asked for twice. If the automatic
request never comes (a stylesheet that switches every animation off), a "Load"
button appears under the node after a second. After a failure the user retries
with the button that `onRetryChildren` adds. The lazy loading example in the
introduction above shows the whole flow.

-}
loadRequests : Ids id -> State id -> List id
loadRequests ids (State s) =
    List.filterMap (idOf ids) s.requests


requestKeys : List OpenRequest -> List String
requestKeys requests =
    requests
        |> List.filter (\request -> request.open && request.load)
        |> List.map .id


{-| Handles opening and closing, selecting, checking, the filter box, keyboard
focus and type-ahead. The command moves the keyboard focus and clears the
type-ahead letters after a short pause, so map it with `Cmd.map` like any other
child. To react to what the user did, compare the state before and after, and
read `loadRequests` from the new state.
-}
update : Msg -> State id -> ( State id, Cmd Msg )
update msg ((State before) as original) =
    let
        -- The requests of a message are those of that message only.
        s =
            if List.isEmpty before.requests then
                before

            else
                { before | requests = [] }

        -- A message that changes nothing gives back the very same state, so
        -- that a view of the tree inside `Html.Lazy` is not drawn again.
        same =
            if List.isEmpty before.requests then
                original

            else
                State s
    in
    case msg of
        SetOpen request ->
            let
                opened =
                    { s | requests = requestKeys [ request ] }
            in
            if request.focus then
                focusRow request.id (applyOpen request opened)

            else
                ( State (applyOpen request opened), Cmd.none )

        OpenMany requests ->
            ( State (List.foldl applyOpen { s | requests = requestKeys requests } requests), Cmd.none )

        RequestChildren id ->
            ( State { s | requests = [ id ] }, Cmd.none )

        SelectAll ids ->
            ( State { s | selected = Set.fromList ids }, Cmd.none )

        Scrolled top ->
            if top == s.scrollTop then
                ( same, Cmd.none )

            else
                ( State { s | scrollTop = top }, Cmd.none )

        -- A key that moves the focus in a `virtual` tree: the row it moves to
        -- may be outside the window, so the offset that brings it into the
        -- window is set in the same update that sets the focus.
        Follow rowHeight viewport places inner ->
            let
                ( moved, command ) =
                    update inner same
            in
            case moved of
                State after ->
                    case after.focused |> Maybe.andThen (placeIn places) of
                        Just row ->
                            let
                                top =
                                    Window.scrollToRow
                                        { rowHeight = rowHeight, viewport = viewport, count = places.count }
                                        after.scrollTop
                                        row
                            in
                            if top == after.scrollTop then
                                ( moved, command )

                            else
                                ( State { after | scrollTop = top }
                                , Cmd.batch [ command, scrollTo after.id top ]
                                )

                        Nothing ->
                            ( moved, command )

        Refocus domId ->
            ( same, Internal.focus domId Noop )

        Click id mode visible ->
            focusRow id (applyClick id mode visible s)

        ToggleCheck ids target id ->
            -- A click on the checkbox does not focus the row by itself.
            focusRow id
                { s
                    | checked =
                        if target then
                            List.foldl Set.insert s.checked ids

                        else
                            List.foldl Set.remove s.checked ids
                }

        Focused id ->
            case s.pendingFocus of
                Just pending ->
                    if pending == id then
                        ( State { s | focused = Just id, pendingFocus = Nothing }, Cmd.none )

                    else
                        -- The browser is still catching up with a focus the
                        -- model has moved past: do not move the model back.
                        ( same, Cmd.none )

                Nothing ->
                    if s.focused == Just id then
                        ( same, Cmd.none )

                    else
                        ( State { s | focused = Just id }, Cmd.none )

        FocusDone id ->
            if s.pendingFocus == Just id then
                ( State { s | pendingFocus = Nothing }, Cmd.none )

            else
                ( same, Cmd.none )

        MoveFocus id ->
            focusRow id s

        -- A key that was meant for a row that no longer has the focus (it
        -- arrived before the page was redrawn after the focus moved) is
        -- dropped instead of acting on the wrong row.
        Guard id inner ->
            if s.focused == Just id || s.focused == Nothing then
                update inner same

            else
                ( same, Cmd.none )

        -- The arrow keys move relative to where the focus is in the model, not
        -- relative to the row that had it when the page was last drawn: keys
        -- that arrive faster than the screen is redrawn still add up.
        Step delta visible ->
            case stepTarget s delta visible of
                Just id ->
                    focusRow id s

                Nothing ->
                    ( same, Cmd.none )

        StepRange delta visible selectable ->
            case stepTarget s delta visible of
                Just id ->
                    focusRow id (extendRange id visible selectable s)

                Nothing ->
                    ( same, Cmd.none )

        QueryChanged text ->
            ( State { s | query = text, flips = Set.empty, extra = Dict.empty, wait = s.wait + 1, scrollTop = 0 }
            , Cmd.batch
                [ Process.sleep 300 |> Task.perform (\_ -> SettleQuery (s.wait + 1))
                , scrollBack s
                ]
            )

        SettleQuery ticket ->
            if ticket == s.wait then
                ( State { s | searched = s.query }, Cmd.none )

            else
                ( same, Cmd.none )

        ClearQuery ->
            ( State { s | query = "", searched = "", flips = Set.empty, extra = Dict.empty, scrollTop = 0 }, scrollBack s )

        ShowMore key count firstNew ->
            -- The button that was pressed moves down (or goes away): keyboard
            -- focus goes to the first row that was just revealed.
            focusRow firstNew
                { s | extra = Dict.update key (\current -> Just (Maybe.withDefault 0 current + count)) s.extra }

        TypeAhead char visible ->
            let
                buffer =
                    s.typeahead ++ Search.normalize char

                position =
                    s.focused
                        |> Maybe.andThen (\id -> pairIndex id 0 visible)
                        |> Maybe.withDefault -1

                -- One typed letter looks after the current node; more letters
                -- may keep the current node if it still matches.
                start =
                    if String.length buffer <= 1 then
                        position + 1

                    else
                        max 0 position

                -- `visible` pairs each id with the node's text prepared for the
                -- filter, which starts with the normalized label and a space.
                -- The letters typed hold no space, so they start that text
                -- exactly when they start the label: nothing is normalized here.
                match =
                    case typeAheadFrom buffer start 0 visible of
                        Just found ->
                            Just found

                        Nothing ->
                            typeAheadUntil buffer start 0 visible

                sequence =
                    s.typeaheadSeq + 1
            in
            case match of
                Just ( id, _ ) ->
                    let
                        ( moved, focusCmd ) =
                            focusRow id { s | typeahead = buffer, typeaheadSeq = sequence }
                    in
                    ( moved
                    , Cmd.batch
                        [ focusCmd
                        , Process.sleep 700 |> Task.perform (\_ -> ClearTypeahead sequence)
                        ]
                    )

                Nothing ->
                    ( State { s | typeahead = "", typeaheadSeq = sequence }, Cmd.none )

        ClearTypeahead sequence ->
            if sequence == s.typeaheadSeq then
                ( State { s | typeahead = "" }, Cmd.none )

            else
                ( same, Cmd.none )

        Noop ->
            ( same, Cmd.none )


scrollDomId : String -> String
scrollDomId treeId =
    treeId ++ "-scroll"


scrollTo : String -> Float -> Cmd Msg
scrollTo treeId top =
    Dom.setViewportOf (scrollDomId treeId) 0 top |> Task.attempt (\_ -> Noop)


{-| A new filter text starts at the top of the rows. Nothing to do (and no
command) for a tree that is not scrolled, which is every tree that is not `virtual`.
-}
scrollBack : StateData -> Cmd Msg
scrollBack s =
    if s.scrollTop == 0 then
        Cmd.none

    else
        scrollTo s.id 0


{-| Move the keyboard focus to a row from the program. The model says at once
which row has the focus; the browser follows a moment later, and the `focus`
events of the rows it passes on the way (when keys come faster than the page is
redrawn) must not move the model back. `pendingFocus` is the row the browser is
on its way to.
-}
focusRow : String -> StateData -> ( State id, Cmd Msg )
focusRow id s =
    ( State { s | focused = Just id, pendingFocus = Just id }
    , Internal.focus (rowDomId s.id id) (FocusDone id)
    )


applyOpen : OpenRequest -> StateData -> StateData
applyOpen request s =
    if String.trim s.query /= "" then
        -- While filtering the nodes with matches below are open by default;
        -- the user's toggles are remembered as differences from that.
        { s
            | flips =
                if request.open == request.forced then
                    Set.remove request.id s.flips

                else
                    Set.insert request.id s.flips
        }

    else
        { s
            | expanded =
                if request.open then
                    Set.insert request.id s.expanded

                else
                    Set.remove request.id s.expanded
        }


applyClick : String -> ClickMode -> List String -> StateData -> StateData
applyClick id mode visible s =
    case mode of
        Replace ->
            { s | selected = Set.singleton id, anchor = Just id, focused = Just id }

        ReplaceOrClear ->
            if s.selected == Set.singleton id then
                { s | selected = Set.empty, anchor = Just id, focused = Just id }

            else
                { s | selected = Set.singleton id, anchor = Just id, focused = Just id }

        Toggle ->
            { s
                | selected =
                    if Set.member id s.selected then
                        Set.remove id s.selected

                    else
                        Set.insert id s.selected
                , anchor = Just id
                , focused = Just id
            }

        Range ->
            case ( Maybe.andThen (\from -> indexOf from visible) s.anchor, indexOf id visible ) of
                ( Just a, Just b ) ->
                    let
                        ( low, high ) =
                            ( min a b, max a b )
                    in
                    { s
                        | selected = visible |> List.drop low |> List.take (high - low + 1) |> Set.fromList
                        , focused = Just id
                    }

                _ ->
                    -- The anchor is not on screen (or cannot be selected):
                    -- start a new range here.
                    { s | selected = Set.singleton id, anchor = Just id, focused = Just id }


{-| Select the rows that can be selected between the start of the range and this
row, both included, by their places among the visible rows. The row itself can be
one that cannot be selected (`Shift`+`End` on a disabled last node).
-}
extendRange : String -> List String -> List String -> StateData -> StateData
extendRange id visible selectable s =
    case ( Maybe.andThen (\from -> indexOf from visible) s.anchor, indexOf id visible ) of
        ( Just a, Just b ) ->
            let
                allowed =
                    Set.fromList selectable
            in
            { s
                | selected =
                    visible
                        |> List.drop (min a b)
                        |> List.take (abs (a - b) + 1)
                        |> List.filter (\key -> Set.member key allowed)
                        |> Set.fromList
            }

        _ ->
            if List.member id selectable then
                { s | selected = Set.singleton id, anchor = Just id }

            else
                s


{-| The row `delta` steps from the one that has the focus (the first or the last
row when nothing has it yet), never beyond the ends.
-}
stepTarget : StateData -> Int -> List String -> Maybe String
stepTarget s delta visible =
    -- No `List.length`: the list can hold 100 000 rows, and a step past the
    -- end lands on the last one anyway.
    case s.focused |> Maybe.andThen (\id -> indexOf id visible) of
        Just current ->
            case List.drop (max 0 (current + delta)) visible of
                target :: _ ->
                    Just target

                [] ->
                    lastOf visible

        Nothing ->
            if delta > 0 then
                List.head visible

            else
                lastOf visible


lastOf : List a -> Maybe a
lastOf list =
    case list of
        [] ->
            Nothing

        [ only ] ->
            Just only

        _ :: rest ->
            lastOf rest


pairIndex : String -> Int -> List ( String, String ) -> Maybe Int
pairIndex id index pairs =
    case pairs of
        [] ->
            Nothing

        ( key, _ ) :: rest ->
            if sameKey key id then
                Just index

            else
                pairIndex id (index + 1) rest


{-| The first row at place `start` or after whose text starts with the letters.
-}
typeAheadFrom : String -> Int -> Int -> List ( String, String ) -> Maybe ( String, String )
typeAheadFrom buffer start index pairs =
    case pairs of
        [] ->
            Nothing

        (( _, text ) as pair) :: rest ->
            if index >= start && String.startsWith buffer text then
                Just pair

            else
                typeAheadFrom buffer start (index + 1) rest


{-| The first row before place `start` whose text starts with the letters (the
search wraps around).
-}
typeAheadUntil : String -> Int -> Int -> List ( String, String ) -> Maybe ( String, String )
typeAheadUntil buffer start index pairs =
    case pairs of
        [] ->
            Nothing

        (( _, text ) as pair) :: rest ->
            if index >= start then
                Nothing

            else if String.startsWith buffer text then
                Just pair

            else
                typeAheadUntil buffer start (index + 1) rest


{-| Whether two keys are the same. `compare` on two strings is one plain
comparison, while `==` is Elm's deep equality, which costs an allocation per call:
the loops over 100 000 rows use this.
-}
sameKey : String -> String -> Bool
sameKey a b =
    case compare a b of
        EQ ->
            True

        _ ->
            False


indexOf : String -> List String -> Maybe Int
indexOf target items =
    indexOfFrom target 0 items


indexOfFrom : String -> Int -> List String -> Maybe Int
indexOfFrom target index items =
    case items of
        [] ->
            Nothing

        item :: rest ->
            if sameKey item target then
                Just index

            else
                indexOfFrom target (index + 1) rest



-- ATTRIBUTES


{-| A setting of a tree. Make them with the functions below and pass a list to
`view` or `viewRemote`; later attributes win over earlier ones.
-}
type Attribute id msg
    = Attribute (Config id msg -> Config id msg)


configure : List (Attribute id msg) -> Config id msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { label = Nothing
        , multiSelect = False
        , allowEmptySelection = False
        , checkboxes = False
        , filterBox = False
        , filterPlaceholder = Nothing
        , onOpen = Nothing
        , onRetry = Nothing
        , onRetryChildren = Nothing
        , compact = False
        , maxHeight = Nothing
        , maxChildren = 300
        , virtual = Nothing
        , emptyState = []
        , locale = Locale.default
        , settings = Settings.default
        }
        attributes


{-| The accessible name of the tree, for example "Warehouses". Give every tree
on a page its own name.
-}
ariaLabel : String -> Attribute id msg
ariaLabel text =
    Attribute (\config -> { config | label = Just text })


{-| Several nodes can be selected: `Ctrl` or `Cmd`+click toggles a node,
`Shift`+click selects a range of the visible nodes (nodes that are `disabled` are
skipped), `Shift` with an arrow, `PageUp`, `PageDown`, `Home` or `End` extends the
range, `Ctrl`+`A` (`Cmd`+`A`) selects every visible node, and `Space` toggles.
Read the result with `selectedIds`. It does not change how clicks work in a tree
with `checkboxes`.
-}
multiSelect : Attribute id msg
multiSelect =
    Attribute (\config -> { config | multiSelect = True })


{-| A click on the selected node (or `Space`, or `Enter` without `onOpen`) selects
nothing, so the selection can go back to "no node", the normal state of a tree that
filters something else ("all locations"). Without it a selected node stays selected
until another is chosen (or `setSelectedIds` with no ids clears it). In a `multiSelect`
tree a plain click on the only selected node clears it too; `Ctrl`+click toggles as
before. The node loses `aria-selected="true"` and its highlight, and keeps the focus.

    Tree.view TreeMsg [ Tree.allowEmptySelection, Tree.ariaLabel "Locations" ] model.tree nodes

-}
allowEmptySelection : Attribute id msg
allowEmptySelection =
    Attribute (\config -> { config | allowEmptySelection = True })


{-| A tri-state checkbox on every node. Checking a parent checks all the leaves
below it; a parent with some of them checked shows a dash. A click anywhere on a
row toggles its checkbox, and so do `Space` and (without `onOpen`) `Enter`.
Rows are not highlighted as selected in this mode. Lazy nodes can be checked once
their children have loaded. A `disabled` node stops the cascade: its own checkbox
cannot be changed, checking an ancestor leaves it and everything below it as it
is, and the ancestor's checkbox does not count them (the leaves below a disabled
branch can still be checked one by one). While a filter is active a parent still
stands for every leaf below it, also the hidden ones. Read the result with
`checkedIds`.
-}
checkboxes : Attribute id msg
checkboxes =
    Attribute (\config -> { config | checkboxes = True })


{-| A search field above the tree that filters it as the user types. The nodes
whose label, description or keywords contain every typed word are kept, together
with their ancestors (which are opened), and the matching text of the label and
the description is highlighted. A hidden status line tells screen readers how many
nodes match. The text is part of the state: see `query` and `setQuery`. In
`viewRemote` the box stays while the nodes load or fail, so a search that asks the
backend keeps the focus in the box.
-}
filterBox : Attribute id msg
filterBox =
    Attribute (\config -> { config | filterBox = True })


{-| The placeholder of the filter box. The default is "Search the tree ...".
-}
filterPlaceholder : String -> Attribute id msg
filterPlaceholder text =
    Attribute (\config -> { config | filterPlaceholder = Just text })


{-| The message to send, given the node id, when the user presses `Enter` on a
node or double-clicks it: open the record, navigate. Without it `Enter` selects
and a double click opens or closes. Nodes that are `disabled` are not opened.
It is the same idea as `CardList.onOpen`, `Kanban.onOpen` and
`NotificationCenter.onOpen`; a plain click only selects.
-}
onOpen : (id -> msg) -> Attribute id msg
onOpen toMsg =
    Attribute (\config -> { config | onOpen = Just toMsg })


{-| The message sent by the "Try again" button of `viewRemote`: when the top level
failed to load, and in the "Old data from 14:05" marker when a refresh of it
failed. The button is only shown when the problem is worth retrying (see
`Klar.Remote.isRetryable`). The tree moves the keyboard focus to its filter box,
or to the element with the id of `init`, before the button goes away.

    Tree.viewRemote TreeMsg [ Tree.onRetry ReloadRegions ] model.tree model.regions

-}
onRetry : msg -> Attribute id msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| The message to send, given the node id, when the user presses "Try again" on
a lazy node whose children failed to load (or in its "Old data" marker when a
refresh of them failed). The button is only shown when the problem is worth
retrying (see `Klar.Remote.isRetryable`). Set the children to `Loading` again (or
`Remote.refresh` them) and fetch them; the tree puts the keyboard focus back on the
node itself.

    Tree.onRetryChildren ReloadBranch

-}
onRetryChildren : (id -> msg) -> Attribute id msg
onRetryChildren toMsg =
    Attribute (\config -> { config | onRetryChildren = Just toMsg })


{-| Shorter rows (24px instead of 28px): for dense layouts and side panels. A tree
in an application with a compact density (`Klar.Settings`) is already compact; this
makes just this tree compact.
-}
compact : Attribute id msg
compact =
    Attribute (\config -> { config | compact = True })


{-| Makes the tree scroll inside itself when it is taller than this many pixels.
The filter box stays above the scrolling part. Default: no limit.
-}
maxHeight : Int -> Attribute id msg
maxHeight pixels =
    Attribute (\config -> { config | maxHeight = Just pixels })


{-| How many children of one node are rendered before a "Show N more" row. The
default is 300; the value is kept between 10 and 10000. Each press on the row
shows up to that many more and moves the keyboard focus to the first new row.
-}
maxChildren : Int -> Attribute id msg
maxChildren n =
    Attribute (\config -> { config | maxChildren = clamp 10 10000 n })


{-| Draws only the rows that are in view, so a tree with tens of thousands of open
rows stays quick to scroll and to use. Each view (a scroll event too) draws the
rows of the window and only counts the other open rows, in one walk that makes
nothing for them; with `checkboxes` it counts the leaves below the drawn rows only.
A filter text still goes over the whole tree on each view. Give it the height of
one row and of the whole tree, both in pixels: the tree then scrolls inside a box
of that height (`maxHeight` is not used), with empty room above and below for the
rows that are not drawn.

    Tree.virtual { rowHeight = 32, height = 480 }

Use it when more than about a thousand rows can be open at once; for fewer, the
tree without it is simpler and lets every row grow to its content.

What changes: every row is exactly `rowHeight` pixels high (a long label is cut off,
so take the height of a normal row, 32 or 28 when `compact`); the rows are one flat
list, each with `aria-level`, `aria-setsize` and `aria-posinset`, not nested groups;
a status row (loading, failed, empty branch, old data) is a row like the others;
`maxChildren` is ignored, as there is no "Show more" row, because the window already
limits what is drawn; the keyboard (arrows, Home, End, PageUp, PageDown, type-ahead)
moves the focus to a row outside the window by scrolling it into the window in the
same update; a new filter text scrolls back to the top. The scroll position is kept
in the `State`.

-}
virtual : { rowHeight : Int, height : Int } -> Attribute id msg
virtual { rowHeight, height } =
    Attribute (\config -> { config | virtual = Just { rowHeight = max 1 rowHeight, height = max 1 height } })


{-| Changes the empty state shown when there are no nodes at all (titled "No
nodes" by default, with a folder icon). The attributes are those of
[Klar.EmptyState](Klar-EmptyState), applied after the built-in ones, so yours win.
While a filter matches nothing the tree says "No matches" instead, which this does
not change.

    Tree.emptyState [ EmptyState.title "No warehouses yet", EmptyState.actions [ addButton ] ]

-}
emptyState : List (EmptyState.Attribute msg) -> Attribute id msg
emptyState value =
    Attribute (\config -> { config | emptyState = value })


{-| The settings of the application (`Klar.Settings`): the language of the built-in text
(the filter box, "Loading ...", "Try again", "No items", "No matches", "Show N more",
"Old data") and of the numbers (English by default, see [Klar.Locale](Klar-Locale)), and
the time zone of the time in "Old data from 14:05". Without it the time is written in UTC
and ends in "UTC".

    Tree.settings model.settings

-}
settings : Settings -> Attribute id msg
settings given =
    Attribute (\config -> { config | settings = given, locale = Settings.locale given })



-- TEXT


texts : Locale -> Texts
texts loc =
    let
        pick nb en =
            Locale.pick loc { nb = nb, en = en }
    in
    { filterLabel = pick "Filtrer treet" "Filter the tree"
    , filterPlaceholder = pick "Søk i treet ..." "Search the tree ..."
    , loading = pick "Henter ..." "Loading ..."
    , loadingNode = \name -> pick ("Henter " ++ name ++ " ...") ("Loading " ++ name ++ " ...")
    , load = pick "Last inn" "Load"
    , retry = pick "Prøv igjen" "Try again"
    , retryNode = \name -> pick ("Prøv igjen: " ++ name) ("Try again: " ++ name)
    , emptyBranch = pick "Ingen elementer" "No items"
    , noMatches = pick "Ingen treff" "No matches"
    , matches = \n -> Format.int loc n ++ " " ++ Format.plural loc n { one = pick "treff" "match", other = pick "treff" "matches" }
    , showMore = \n -> pick ("Vis " ++ Format.int loc n ++ " flere") ("Show " ++ Format.int loc n ++ " more")
    , noNodes = pick "Ingen noder" "No nodes"
    }



-- FILTERING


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
    { toMsg : Msg -> msg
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



-- IDS


{-| The DOM id of the element of a node: the `li` with `role="treeitem"`, which
is what takes the keyboard focus. It is the id of the tree, `-n-` and the encoded
node id.
-}
rowDomId : String -> String -> String
rowDomId treeId nodeId =
    treeId ++ "-n-" ++ encodeId nodeId


{-| The DOM id of the row inside the element of a node, the part that names the
node (`aria-labelledby`). It is the id of the tree, `-l-` and the encoded node
id. The element of a node has `-n-` in the same place, so the two kinds of id
can never be mistaken for each other, whatever the node ids look like. (A check
on how an id ends, such as `_row`, would not be safe: an encoded node id can end
in the same letters.)
-}
nameDomId : String -> String -> String
nameDomId treeId nodeId =
    treeId ++ "-l-" ++ encodeId nodeId


{-| A node id as something that is safe in a DOM id: letters, digits and "-"
stay; every other character becomes `_` + its code point + `_`. Two different
node ids never give the same result, because `_` only ever starts or ends such a
code.
-}
encodeId : String -> String
encodeId raw =
    -- Every row needs it on every render: most ids are already safe, and
    -- those cost one pass without building anything.
    if String.all safeInId raw then
        raw

    else
        String.foldr
            (\c encoded ->
                if safeInId c then
                    String.cons c encoded

                else
                    "_" ++ String.fromInt (Char.toCode c) ++ "_" ++ encoded
            )
            ""
            raw


safeInId : Char -> Bool
safeInId c =
    let
        code =
            Char.toCode c
    in
    (code >= 97 && code <= 122) || (code >= 65 && code <= 90) || (code >= 48 && code <= 57) || code == 45



-- VIEW


{-| The tree. The arguments are the wrapper for the tree's messages, the
attributes, the state and the top-level nodes.

    Tree.view TreeMsg [ Tree.ariaLabel "Warehouses" ] model.tree nodes

With no nodes the tree shows an empty state ("No nodes", or your `emptyState`),
and while a filter matches nothing it says "No matches".

-}
view : (Msg -> msg) -> List (Attribute id msg) -> State id -> List (Node id) -> Html msg
view toMsg attributes (State s) nodes =
    render toMsg (configure attributes) s (Remote.Loaded nodes)


{-| The same tree for a top level that comes from the backend. `NotAsked` and
`Loading` show a skeleton, `Failed` shows the problem with a "Try again" button
(`onRetry`), and `Loaded` shows the tree. Nodes that are `Kept` stay on the
screen: dimmed and busy while they are refreshed, and with "Old data from 14:05"
and a retry above them when the last refresh failed (`settings` gives the time
zone). The element with the id of `init`, the filter box and the tree are the same
elements in every state, so the focus in the filter box or on a node survives a
refresh.

    Tree.viewRemote TreeMsg [ Tree.onRetry ReloadRegions ] model.tree model.regions

For the children of a single node use `lazy` instead.

-}
viewRemote : (Msg -> msg) -> List (Attribute id msg) -> State id -> Remote (List (Node id)) -> Html msg
viewRemote toMsg attributes (State s) data =
    render toMsg (configure attributes) s data


{-| Every state draws the same elements around the content: the element with the
id of the tree, the filter box, a live region, the slot of the "Old data" marker
and the scrolling body. Only what is inside the body changes, so the focus in the
filter box or on a node is never lost to a change of state.
-}
render : (Msg -> msg) -> Config id msg -> StateData -> Remote (List (Node id)) -> Html msg
render toMsg config s data =
    let
        ( settled, freshness ) =
            Freshness.settle data

        nodes =
            case settled of
                Remote.Loaded loaded ->
                    loaded

                _ ->
                    []

        t =
            texts config.locale

        filtering =
            String.trim s.query /= ""

        filtered =
            if filtering then
                filterNodes s.query nodes

            else
                { nodes = nodes, forced = Set.empty, matched = 0 }

        walker =
            { state = s, config = config, filtering = filtering, forced = filtered.forced }

        -- One walk over the open rows per view, which only counts them and
        -- notes a few of them (`scanRows`). No record is made for each open
        -- row: a `virtual` tree makes the ones of its window, and a key or a
        -- click walks them when it happens (`env.places`, `env.findRow`). A scroll
        -- event, which runs this view again, so costs a count of the open
        -- rows and the rows drawn.
        scan =
            scanRows walker filtered.nodes

        -- The row with the tab stop and its place in the flat list: the
        -- focused row if it is on screen, or else the first selected row, or
        -- else the first row.
        stopAt =
            case ( s.focused, scan.focused ) of
                ( Just id, Just place ) ->
                    Just ( id, place )

                _ ->
                    case scan.selected of
                        Just found ->
                            Just found

                        Nothing ->
                            Maybe.map (\id -> ( id, 0 )) scan.first

        tabStop =
            Maybe.map Tuple.first stopAt

        flat =
            flatOf walker filtered.nodes scan.count (Maybe.map Tuple.second stopAt)

        -- Whether any row is loading its children or failed to; only then are
        -- the rows made, for the two questions of the live region below.
        lazyNews =
            scan.news

        -- The open nodes that load or failed, in the order of the rows, for
        -- the live region below: a walk that keeps only them.
        news =
            if lazyNews then
                loadNewsOf walker filtered.nodes

            else
                { waiting = [], failures = [] }

        env =
            { toMsg = toMsg
            , flat = flat
            , config = config
            , t = t
            , state = s
            , filtering = filtering
            , forced = filtered.forced
            , words = queryWords s.query
            , tabStop = tabStop
            , rows = \() -> visibleRows walker filtered.nodes
            , places = \() -> placesOf walker filtered.nodes
            , pairs = \() -> List.reverse (foldVisible walker (\n _ acc -> ( n.id, n.haystack ) :: acc) [] filtered.nodes)
            , selectable =
                \() ->
                    List.reverse
                        (foldVisible walker
                            (\n _ acc ->
                                if n.disabled then
                                    acc

                                else
                                    n.id :: acc
                            )
                            []
                            filtered.nodes
                        )
            , findRow = \id -> findRow walker id filtered.nodes
            , allNodes = nodes
            , checks =
                case ( config.checkboxes, flat ) of
                    ( False, _ ) ->
                        Dict.empty

                    ( True, Just window ) ->
                        windowChecks filtering s.checked nodes window.entries

                    ( True, Nothing ) ->
                        checkCounts s.checked nodes
            }

        filterId =
            s.id ++ "-filter"

        -- Where the focus goes when a button that is about to go away is
        -- pressed ("Try again"): an element that is there in every state.
        refocus =
            toMsg
                (Refocus
                    (if config.filterBox then
                        filterId

                     else
                        s.id
                    )
                )

        filterView =
            if config.filterBox then
                Html.div
                    [ Internal.cls [ "klar-tree__filter" ]
                    , Internal.onKeys
                        (List.filterMap identity
                            [ Maybe.map (\id -> ( "ArrowDown", toMsg (MoveFocus id) )) tabStop
                            , if s.query /= "" then
                                Just ( "Escape", toMsg ClearQuery )

                              else
                                Nothing
                            ]
                        )

                    -- A press on the box around the field (the magnifier, the
                    -- padding, the clear button) puts the focus in the field,
                    -- as a click on a label would, instead of on the page.
                    , Event.preventDefaultOn "mousedown"
                        (Decode.at [ "target", "tagName" ] Decode.string
                            |> Decode.andThen
                                (\tag ->
                                    if tag == "INPUT" then
                                        Decode.fail "the field takes the press itself"

                                    else
                                        Decode.succeed ( toMsg (Refocus filterId), True )
                                )
                        )
                    ]
                    [ TextInput.view
                        [ TextInput.id filterId
                        , TextInput.label t.filterLabel
                        , TextInput.labelHidden
                        , TextInput.search
                        , TextInput.clearable
                        , TextInput.size Small
                        , TextInput.placeholder (Maybe.withDefault t.filterPlaceholder config.filterPlaceholder)
                        , TextInput.value s.query
                        , TextInput.onInput (\text -> toMsg (QueryChanged text))
                        , TextInput.settings (Settings.withLocale config.locale Settings.default)
                        ]
                    ]

            else
                Html.text ""

        -- One live region that is always there, so that screen readers hear
        -- what it says: the loading (of the tree, or of an open branch), and
        -- how many nodes the filter finds.
        treeRefreshing =
            case settled of
                Remote.Failed _ ->
                    Remote.isRefreshing settled

                _ ->
                    False

        treeFailure =
            case settled of
                Remote.Failed problem ->
                    Remote.title config.locale problem

                _ ->
                    ""

        live =
            Html.span [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ]
                [ Html.text
                    (if Freshness.waiting settled || treeRefreshing then
                        t.loading

                     else if not (List.isEmpty news.waiting) then
                        -- Named by the node, so that the branch that loads is told.
                        news.waiting |> List.map t.loadingNode |> String.join ". "

                     else if treeFailure /= "" then
                        treeFailure

                     else if not (List.isEmpty news.failures) then
                        String.join ". " news.failures

                     else if not filtering then
                        ""

                     else if filtered.matched == 0 then
                        t.noMatches

                     else
                        t.matches filtered.matched
                    )
                ]

        notice =
            Html.div [ Internal.cls [ "klar-tree__notice" ], Events.onClick refocus ]
                [ -- klar-rules: verified the notice div is there in every state
                  Freshness.notice
                    { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = False }
                    freshness
                ]

        content =
            case settled of
                Remote.Loaded _ ->
                    if not (List.isEmpty filtered.nodes) then
                        case flat of
                            Just window ->
                                viewFlat env window

                            Nothing ->
                                viewGroup env { root = True, depth = 0, parent = Nothing, leading = [], busy = False } filtered.nodes

                    else if filtering then
                        EmptyState.view [ EmptyState.compact, EmptyState.icon Icon.search, EmptyState.title t.noMatches ]

                    else
                        EmptyState.view
                            ([ EmptyState.compact, EmptyState.icon Icon.folder, EmptyState.title t.noNodes ]
                                ++ config.emptyState
                            )

                Remote.Failed problem ->
                    Html.div [ Internal.cls [ "klar-tree__state" ], Events.onClick refocus ]
                        [ ErrorState.view
                            (List.filterMap identity
                                [ Just ErrorState.compact
                                , Just ErrorStateSetup.silent
                                , Just (ErrorState.settings (Settings.default |> Settings.withLocale config.locale))
                                , Maybe.map ErrorState.onRetry config.onRetry
                                ]
                            )
                            problem
                        ]

                _ ->
                    viewSkeleton

        scrollAttributes =
            case flat of
                Just window ->
                    [ Attr.id (scrollDomId s.id)
                    , Event.on "scroll" (Decode.map (Scrolled >> toMsg) (Decode.at [ "target", "scrollTop" ] Decode.float))
                    ]
                        ++ (case ( window.stopHidden, tabStop ) of
                                -- The row with the tab stop is not on the page:
                                -- the box takes the tab stop and brings that row
                                -- back when it is focused.
                                ( True, Just stop ) ->
                                    [ Attr.tabindex 0
                                    , Event.on "focus" (Decode.map (\_ -> toMsg (followMsg env (MoveFocus stop))) (Decode.succeed ()))
                                    ]

                                _ ->
                                    []
                           )

                Nothing ->
                    []

        -- The element with the id of the tree: `Klar.focus` with that id and
        -- "Try again" send the focus here, and it hands it on to the node with
        -- the tab stop (or keeps it while there is none). It lies over the
        -- tree and takes no clicks (`pointer-events: none`), so a press on a
        -- part of the tree that is not a control (the magnifier of the filter
        -- box, a gap) does not pull the focus into the tree.
        anchor =
            Html.span
                [ Internal.cls [ "klar-tree__anchor" ]
                , Attr.id s.id
                , Attr.tabindex -1
                , case tabStop of
                    Just stop ->
                        Event.on "focus" (Decode.map (\_ -> toMsg (followMsg env (MoveFocus stop))) (Decode.succeed ()))

                    Nothing ->
                        Internal.noAttr
                ]
                []
    in
    Html.div
        [ Internal.cls
            [ "klar-tree-wrap"
            , if config.compact then
                "klar-tree--compact"

              else
                ""
            ]
        ]
        [ anchor
        , filterView
        , live
        , notice
        , Html.div
            ([ Internal.cls
                [ "klar-tree__scroll"
                , Freshness.className freshness
                , if flat == Nothing then
                    ""

                  else
                    "klar-tree__scroll--virtual"
                ]
             , Freshness.busyAttr freshness
             , case ( flat, config.maxHeight ) of
                ( Just window, _ ) ->
                    Internal.styleVars [ ( "height", Internal.px window.height ) ]

                ( Nothing, Just pixels ) ->
                    Internal.styleVars [ ( "max-height", Internal.px pixels ) ]

                ( Nothing, Nothing ) ->
                    Internal.noAttr
             ]
                ++ scrollAttributes
            )
            [ content ]
        ]


clickRows : Env id msg -> ClickMode -> List String
clickRows env mode =
    case mode of
        Range ->
            env.selectable ()

        _ ->
            -- Only a range needs the rows.
            []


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


viewSkeleton : Html msg
viewSkeleton =
    Html.div [ Internal.cls [ "klar-tree__skeleton" ], Attr.attribute "aria-busy" "true" ]
        (List.map
            (\( level, width ) ->
                Html.div
                    [ Internal.cls [ "klar-tree__skeleton-row" ]
                    , Internal.styleVars [ ( "--klar-level", String.fromInt level ) ]
                    , Attr.attribute "aria-hidden" "true"
                    ]
                    [ Skeleton.line width ]
            )
            [ ( 0, 55 ), ( 1, 42 ), ( 1, 60 ), ( 2, 38 ), ( 0, 48 ), ( 1, 52 ) ]
        )


{-| Where a group sits and what comes before its nodes.
-}
type alias GroupPlace msg =
    { root : Bool
    , depth : Int
    , parent : Maybe String
    , leading : List ( String, Html msg )
    , busy : Bool
    }


{-| One level of the tree: a keyed `ul` with the nodes, plus the "Show N more"
row. Every state of a lazy node draws this same element (a status row is one of
its items), so the rows of the children are kept when the state changes. The
keys of nodes start with `n:` and those of the other rows with `s:`, so a node
id can never clash with them.
-}
viewGroup : Env id msg -> GroupPlace msg -> List (Node id) -> Html msg
viewGroup env place nodes =
    let
        key =
            Maybe.withDefault "" place.parent

        limit =
            limitFor env.state env.config.maxChildren key

        shown =
            List.take limit nodes

        hidden =
            List.length nodes - List.length shown

        total =
            List.length nodes

        firstRevealed =
            nodes
                |> List.drop (List.length shown)
                |> List.head
                |> Maybe.map (\(Node n) -> n.id)
                |> Maybe.withDefault ""

        items =
            List.indexedMap
                (\index ((Node n) as node) ->
                    ( "n:" ++ n.id, viewNode env place.depth place.parent (placeOf place.depth index total) Nothing node )
                )
                shown

        moreRow =
            if hidden > 0 then
                [ ( "s:more"
                  , Html.li [ Internal.cls [ "klar-tree__status" ], Attr.attribute "role" "none", Internal.styleVars [ ( "--klar-level", String.fromInt place.depth ) ] ]
                        [ Button.view
                            [ Button.link
                            , Button.onClick (env.toMsg (ShowMore key (min hidden env.config.maxChildren) firstRevealed))
                            ]
                            (if hidden <= env.config.maxChildren then
                                env.t.showMore hidden

                             else
                                env.t.showMore env.config.maxChildren ++ " (" ++ Format.int env.config.locale hidden ++ ")"
                            )
                        ]
                  )
                ]

            else
                []
    in
    Keyed.ul
        ([ Internal.cls
            [ if place.root then
                "klar-tree"

              else
                "klar-tree__group"
            , if place.busy then
                "klar-refreshing"

              else
                ""
            ]
         , Attr.attribute "role"
            (if place.root then
                "tree"

             else
                "group"
            )
         ]
            ++ (if place.root then
                    rootAttributes env

                else
                    []
               )
        )
        (place.leading ++ items ++ moreRow)


rootAttributes : Env id msg -> List (Html.Attribute msg)
rootAttributes env =
    [ Internal.attrMaybe (Attr.attribute "aria-label") env.config.label
    , Internal.attrMaybe (\stop -> keyHandler env stop) env.tabStop
    , Internal.attrIf env.config.multiSelect (Attr.attribute "aria-multiselectable" "true")
    ]


{-| The same message, wrapped so that `update` also scrolls the row the focus
moves to into the window of a `virtual` tree. Unchanged in a tree that is not.
-}
followMsg : Env id msg -> Msg -> Msg
followMsg env msg =
    case env.config.virtual of
        Just v ->
            Follow v.rowHeight v.height (env.places ()) msg

        Nothing ->
            msg


{-| `followMsg` with the places the key has made already (`Step` carries the
same ids).
-}
followWith : Env id msg -> Places -> Msg -> Msg
followWith env places msg =
    case env.config.virtual of
        Just v ->
            Follow v.rowHeight v.height places msg

        Nothing ->
            msg


{-| The rows of a `virtual` tree that are in the window, between an empty row for
the room of the rows above and one for those below. The list is flat, so every
node says its own level, size of its set and place in it (see `Row`).
-}
viewFlat : Env id msg -> Flat id -> Html msg
viewFlat env flat =
    let
        drawn =
            flat.window

        shown =
            flat.entries

        spacer key height =
            if height > 0 then
                [ ( key
                  , Html.li
                        [ Attr.attribute "role" "presentation"
                        , Attr.attribute "aria-hidden" "true"
                        , Internal.styleVars [ ( "height", Internal.px height ) ]
                        ]
                        []
                  )
                ]

            else
                []

        draw entry =
            case entry.status of
                Nothing ->
                    ( entryKey entry
                    , viewNode env
                        (entry.row.level - 1)
                        entry.row.parent
                        { level = entry.row.level, setsize = entry.row.setsize, posinset = entry.row.posinset }
                        (Just flat.rowHeight)
                        entry.row.node
                    )

                Just number ->
                    let
                        (Node n) =
                            entry.row.node
                    in
                    ( entryKey entry
                    , (childParts env (entry.row.level - 1) entry.row.id n.label n.value n.children).leading
                        |> List.drop number
                        |> List.head
                        |> Maybe.map Tuple.second
                        |> Maybe.withDefault (Html.text "")
                    )
    in
    Keyed.ul
        ([ Internal.cls [ "klar-tree" ]
         , Attr.attribute "role" "tree"
         ]
            ++ rootAttributes env
        )
        (spacer "z:before" drawn.before ++ List.map draw shown ++ spacer "z:after" drawn.after)


viewNode : Env id msg -> Int -> Maybe String -> Place -> Maybe Int -> Node id -> Html msg
viewNode env depth parent place flatHeight ((Node n) as node) =
    let
        s =
            env.state

        -- The node id is written into two DOM ids: encode it once.
        encoded =
            encodeId n.id

        itemDomId =
            s.id ++ "-n-" ++ encoded

        labelDomId =
            s.id ++ "-l-" ++ encoded

        config =
            env.config

        expandable =
            isExpandable n.children

        forced =
            Set.member n.id env.forced

        open =
            expandable && isOpenIn s env.filtering env.forced n.id forced

        isSelected =
            Set.member n.id s.selected

        isTabStop =
            case env.tabStop of
                Just stop ->
                    sameKey stop n.id

                Nothing ->
                    False

        -- What the checkbox of the node stands for: the leaves below it in the
        -- whole tree, also the ones a filter hides.
        count =
            checkOf env n.id

        allChecked =
            if count.leaves == 0 then
                n.disabled && Set.member n.id s.checked

            else
                count.checked == count.leaves

        someChecked =
            count.checked > 0 && not allChecked

        -- A disabled node, a node with nothing below it that can be checked, and
        -- a lazy node that has not loaded cannot be checked as a whole.
        checkDisabled =
            n.disabled || count.leaves == 0

        -- Worked out when the user clicks, from the whole tree.
        toggleCheck =
            Decode.succeed ()
                |> Decode.map (\_ -> env.toMsg (ToggleCheck (leavesUnder env n.id) (not allChecked) n.id))

        openRequest wantOpen focusAfter =
            { id = n.id
            , open = wantOpen
            , forced = forced
            , load = isUnloaded n.children
            , focus = focusAfter
            }

        selectMsg mode =
            if n.disabled then
                Noop

            else
                -- Called in the click decoder, so the list is made per click.
                Click n.id mode (clickRows env mode)

        plainClick =
            if config.allowEmptySelection then
                ReplaceOrClear

            else
                Replace

        -- The second click of a double click (`detail` 2) does not select
        -- again: with `allowEmptySelection` it would clear what the first one
        -- selected, and `Ctrl` would toggle it back.
        clickDecoder =
            Decode.map4
                (\ctrl meta shift detail ->
                    if config.checkboxes then
                        if checkDisabled then
                            Decode.succeed (env.toMsg Noop)

                        else
                            toggleCheck

                    else if detail >= 2 then
                        Decode.succeed (env.toMsg Noop)

                    else if not config.multiSelect then
                        Decode.succeed (env.toMsg (selectMsg plainClick))

                    else if shift then
                        Decode.succeed (env.toMsg (selectMsg Range))

                    else if ctrl || meta then
                        Decode.succeed (env.toMsg (selectMsg Toggle))

                    else
                        Decode.succeed (env.toMsg (selectMsg plainClick))
                )
                (Decode.field "ctrlKey" Decode.bool)
                (Decode.field "metaKey" Decode.bool)
                (Decode.field "shiftKey" Decode.bool)
                (Decode.oneOf [ Decode.field "detail" Decode.int, Decode.succeed 1 ])
                |> Decode.andThen identity

        -- A node that cannot be selected cannot be activated either; it can
        -- still be opened and closed.
        doubleClickMsg =
            case ( config.onOpen, n.disabled ) of
                ( Just toApp, False ) ->
                    Just (toApp n.value)

                _ ->
                    if expandable then
                        Just (env.toMsg (SetOpen (openRequest (not open) False)))

                    else
                        Nothing

        matched =
            env.filtering && matchesWords env.words n

        marked text =
            if matched then
                Search.highlight s.query text

            else
                [ Html.text text ]

        label =
            Html.span [ Internal.cls [ "klar-tree__label" ], Attr.title n.label ] (marked n.label)

        arrow =
            if expandable then
                Html.button
                    [ Internal.cls [ "klar-tree__toggle" ]
                    , Attr.type_ "button"
                    , Attr.tabindex -1
                    , Attr.attribute "aria-hidden" "true"
                    , Internal.onMouseDownPrevent (env.toMsg Noop)
                    , Internal.onClickStop (env.toMsg (SetOpen (openRequest (not open) True)))
                    ]
                    [ Icon.sized Icon.Small Icon.chevronRight ]

            else
                Html.span [ Internal.cls [ "klar-tree__spacer" ] ] []

        checkbox =
            if config.checkboxes then
                Html.span
                    [ Internal.cls [ "klar-tree__check" ]
                    , Internal.onMouseDownPrevent (env.toMsg Noop)
                    , if checkDisabled then
                        Internal.onClickStop (env.toMsg Noop)

                      else
                        Event.stopPropagationOn "click" (Decode.map (\msg -> ( msg, True )) toggleCheck)
                    ]
                    [ Html.span [ Attr.attribute "inert" "" ]
                        [ Checkbox.view
                            [ Checkbox.ariaLabel n.label
                            , Checkbox.checked allChecked
                            , Checkbox.indeterminate someChecked
                            , Checkbox.disabled checkDisabled
                            ]
                        ]
                    ]

            else
                Html.text ""

        trailing =
            [ Internal.viewMaybe (\text -> Html.span [ Internal.cls [ "klar-tree__description" ], Attr.title text ] (marked text)) n.description
            , Internal.viewMaybe
                (\value -> Html.span [ Internal.cls [ "klar-tree__count", "klar-tabular" ] ] [ Html.text (Format.int config.locale value) ])
                n.count
            , Internal.viewMaybe
                (\( tone, text ) -> Html.span [ Internal.cls [ "klar-tree__badge" ] ] [ Badge.view [ Badge.tone tone, Badge.size Small ] text ])
                n.badge
            ]

        rowEl =
            Html.div
                ([ Internal.cls
                    [ "klar-tree__row"
                    , if isSelected && not config.checkboxes then
                        "klar-tree__row--selected"

                      else
                        ""
                    , if n.disabled then
                        "klar-tree__row--disabled"

                      else
                        ""
                    ]
                 , Attr.id labelDomId
                 , Internal.styleVars [ ( "--klar-level", String.fromInt depth ) ]
                 , Event.on "click" clickDecoder
                 ]
                    ++ (case doubleClickMsg of
                            Just msg ->
                                [ Event.on "dblclick" (Decode.succeed msg) ]

                            Nothing ->
                                []
                       )
                )
                ([ arrow
                 , checkbox
                 , case n.icon of
                    Just glyph ->
                        Html.span [ Internal.cls [ "klar-tree__icon" ] ] [ Icon.view glyph ]

                    Nothing ->
                        Html.text ""
                 , label
                 ]
                    ++ trailing
                )

        childGroup =
            if open && flatHeight == Nothing then
                [ viewChildren env depth n.id n.label n.value n.children ]

            else
                []
    in
    Html.li
        ([ Internal.cls [ "klar-tree__item" ]
         , Attr.id itemDomId
         , Attr.attribute "role" "treeitem"

         -- The name of a node is its own row (label, count, badge), not the
         -- text of everything below it.
         , Attr.attribute "aria-labelledby" labelDomId
         , Attr.tabindex
            (if isTabStop then
                0

             else
                -1
            )
         , Attr.attribute "aria-level" (String.fromInt place.level)
         , Attr.attribute "aria-setsize" (String.fromInt place.setsize)
         , Attr.attribute "aria-posinset" (String.fromInt place.posinset)
         , Event.on "focus" (Decode.succeed (env.toMsg (Focused n.id)))
         ]
            ++ (case flatHeight of
                    Just height ->
                        [ Internal.styleVars [ ( "height", Internal.px height ) ] ]

                    Nothing ->
                        []
               )
            ++ (if expandable then
                    [ Attr.attribute "aria-expanded"
                        (if open then
                            "true"

                         else
                            "false"
                        )
                    ]

                else
                    []
               )
            ++ (if config.checkboxes then
                    [ Attr.attribute "aria-checked"
                        (if allChecked then
                            "true"

                         else if someChecked then
                            "mixed"

                         else
                            "false"
                        )
                    ]

                else
                    [ Attr.attribute "aria-selected"
                        (if isSelected then
                            "true"

                         else
                            "false"
                        )
                    ]
               )
            ++ (if n.disabled then
                    [ Attr.attribute "aria-disabled" "true" ]

                else
                    []
               )
            ++ (if open && (lazyLoading n.children || lazyBusy n.children) then
                    [ Attr.attribute "aria-busy" "true" ]

                else
                    []
               )
        )
        (rowEl :: childGroup)


{-| The children of an open node. Every state is the same keyed group: the
children, and for a lazy node a status row in front of them (loading, failed,
empty, old data).
-}
viewChildren : Env id msg -> Int -> String -> String -> id -> Children id -> Html msg
viewChildren env depth parentId parentLabel parentValue children =
    let
        parts =
            childParts env depth parentId parentLabel parentValue children
    in
    viewGroup env
        { root = False, depth = depth + 1, parent = Just parentId, leading = parts.leading, busy = parts.busy }
        parts.nodes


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


{-| What an open node shows below it: the status rows (keyed), whether the group is
busy, and the child nodes.
-}
childParts : Env id msg -> Int -> String -> String -> id -> Children id -> { leading : List ( String, Html msg ), busy : Bool, nodes : List (Node id) }
childParts env depth parentId parentLabel parentValue children =
    let
        group leading busy nodes =
            { leading = leading, busy = busy, nodes = nodes }

        -- A click in a status row (on its "Try again", which is about to go
        -- away) puts the focus back on the node.
        status key content =
            ( key
            , Html.li
                [ Internal.cls [ "klar-tree__status" ]
                , Attr.attribute "role" "none"
                , Internal.styleVars
                    (( "--klar-level", String.fromInt (depth + 1) )
                        :: (case env.flat of
                                Just flat ->
                                    [ ( "height", Internal.px flat.rowHeight ) ]

                                Nothing ->
                                    []
                           )
                    )
                , Events.onClick (env.toMsg (MoveFocus parentId))
                ]
                content
            )

        -- The live region of the tree says that a branch loads; this text is
        -- for the eyes.
        loadingText =
            Html.span [ Internal.cls [ "klar-tree__status-text" ] ]
                [ Spinner.view [ Spinner.size Small ], Html.text env.t.loading ]

        -- If the automatic request never comes (a stylesheet that switches all
        -- animations off) the user can still ask. The stylesheet keeps the
        -- button hidden for its first second, the time the request normally
        -- takes to turn the row into a loading one.
        loadButton =
            Html.span [ Internal.cls [ "klar-tree__load" ] ]
                [ Button.view [ Button.link, Button.onClick (env.toMsg (RequestChildren parentId)) ] env.t.load ]

        emptyRow =
            status "s:status" [ Html.span [ Internal.cls [ "klar-tree__status-text" ] ] [ Html.text env.t.emptyBranch ] ]

        retryChildren =
            Maybe.map (\toApp -> toApp parentValue) env.config.onRetryChildren
    in
    case children of
        Lazy Remote.Loading ->
            group [ status "s:status" [ loadingText ] ] False []

        Lazy Remote.NotAsked ->
            -- Open, and nobody has asked for the children yet (the node was
            -- opened by the program): the row asks as soon as it is drawn.
            group [ status "s:status" [ loadingText, loadButton, autoRequest env parentId ] ] False []

        Lazy (Remote.Failed problem) ->
            group
                [ status "s:status"
                    [ Html.span [ Internal.cls [ "klar-tree__status-text", "klar-tree__status-text--error" ] ]
                        [ Icon.view Icon.errorCircle
                        , Html.span [ Attr.title (Maybe.withDefault (Remote.title env.config.locale problem) (Remote.detail env.config.locale problem)) ] [ Html.text (Remote.title env.config.locale problem) ]
                        , case ( retryChildren, Remote.isRetryable problem ) of
                            ( Just msg, True ) ->
                                Button.view [ Button.link, Button.icon Icon.refresh, Button.loading (Remote.isRefreshing (Remote.Failed problem)), Button.onClick msg, Button.ariaLabel (env.t.retryNode parentLabel) ] env.t.retry

                            _ ->
                                Html.text ""
                        ]
                    ]
                ]
                False
                []

        Lazy (Remote.Loaded []) ->
            group [ emptyRow ] False []

        LazyKept freshness nodes ->
            let
                marker =
                    case freshness of
                        Freshness.Stale _ ->
                            [ status "s:stale"
                                [ -- klar-rules: verified an inline marker (no live region) in a keyed status row; the data rows keep their elements
                                  Freshness.notice
                                    { locale = env.config.locale
                                    , settings = env.config.settings
                                    , onRetry = retryChildren
                                    , inline = True
                                    }
                                    freshness
                                ]
                            ]

                        _ ->
                            []
            in
            group
                (marker
                    ++ (if List.isEmpty nodes then
                            [ emptyRow ]

                        else
                            []
                       )
                )
                (Freshness.busy freshness)
                nodes

        _ ->
            group [] False (childNodes children)


{-| An invisible element that asks for the children of an open lazy node whose
children are `NotAsked`. The stylesheet runs the animation `klar-tree-autoload`
on it once, when it is put on the page: that start is the only signal pure Elm
gets that something was drawn. Closing and opening the node draws it again.
-}
autoRequest : Env id msg -> String -> Html msg
autoRequest env id =
    Html.span
        [ Internal.cls [ "klar-tree__autoload" ]
        , Attr.attribute "aria-hidden" "true"
        , Event.on "animationstart"
            (Decode.field "animationName" Decode.string
                |> Decode.andThen
                    (\name ->
                        if name == "klar-tree-autoload" then
                            Decode.succeed (env.toMsg (RequestChildren id))

                        else
                            Decode.fail "another animation"
                    )
            )
        ]
        []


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



-- KEYBOARD


{-| The keys of the tree. One handler on the tree itself, made for the row that
is the tab stop (the row the model says has the focus). It sits on the tree, not
on that row: when the focus has just moved, the browser needs a moment to follow,
and a key pressed in between would otherwise land on a row without a handler and
be lost. It ignores keys that come from controls inside a row (buttons, the
checkbox).
-}
keyHandler : Env id msg -> String -> Html.Attribute msg
keyHandler env nodeId =
    Event.preventDefaultOn "keydown"
        (Decode.at [ "target", "id" ] Decode.string
            |> Decode.andThen
                (\targetId ->
                    if not (isRowId env.state.id targetId) then
                        Decode.fail "from inside the row"

                    else
                        Internal.keyEvent
                            |> Decode.andThen
                                (\event ->
                                    let
                                        name =
                                            keyName event

                                        bound =
                                            List.any (\( key, _ ) -> key == name) (keyBindings env nodeId)

                                        typeAhead =
                                            String.length event.key == 1 && event.key /= " " && not event.ctrl && not event.meta && not event.alt
                                    in
                                    if not bound && not typeAhead then
                                        Decode.fail "unhandled key"

                                    else
                                        -- Only the message of the key pressed is made,
                                        -- and it walks only what it needs (a view
                                        -- makes none of it): with 100 000 open rows
                                        -- each walk is a pass over them.
                                        case
                                            List.filter (\( key, _ ) -> key == name) (keyBindings env nodeId)
                                                |> List.head
                                                |> Maybe.andThen (\( _, toMsg ) -> toMsg env.rows)
                                        of
                                            Just msg ->
                                                Decode.succeed ( msg, True )

                                            Nothing ->
                                                if typeAhead then
                                                    Decode.succeed ( env.toMsg (followMsg env (TypeAhead event.key (env.pairs ()))), True )

                                                else
                                                    Decode.fail "unhandled key"
                                )
                )
        )


{-| Is this DOM id the id of a node (and not of something inside it)? Only the
element of a node has an id that starts with the id of the tree and `-n-` (see
`rowDomId`); the row inside it starts with `-l-` (see `nameDomId`), and the
controls inside a row have no id of this kind at all.
-}
isRowId : String -> String -> Bool
isRowId treeId domId =
    String.startsWith (treeId ++ "-n-") domId


keyName : Internal.KeyEvent -> String
keyName event =
    (if event.ctrl then
        "Ctrl+"

     else
        ""
    )
        ++ (if event.meta then
                "Meta+"

            else
                ""
           )
        ++ (if event.alt then
                "Alt+"

            else
                ""
           )
        -- Shift is part of the name of a named key and of Space (`Shift+ `), not
        -- of a character, where it is already in the key (`*`, `A`).
        ++ (if event.shift && (String.length event.key > 1 || event.key == " ") then
                "Shift+"

            else
                ""
           )
        ++ event.key


{-| The keys of the row `nodeId`, each with the message it sends. A message is
made only for the key that was pressed (`Nothing`: the key does nothing here),
since most of them walk the rows, and a large tree has 100 000 of them.
-}
keyBindings : Env id msg -> String -> List ( String, (() -> List (Row id)) -> Maybe msg )
keyBindings env nodeId =
    let
        position rows =
            rowIndex nodeId rows |> Maybe.withDefault 0

        at rows index =
            rows |> List.drop index |> List.head

        current rows =
            at rows (position rows)

        -- The row of this node, from a walk that stops at it; the first row
        -- when it is not on screen (as `position` falls back to 0).
        here () =
            case env.findRow nodeId of
                Just row ->
                    Just row

                Nothing ->
                    (env.places ()).ids |> List.head |> Maybe.andThen env.findRow

        moveIn places id =
            env.toMsg (followWith env places (MoveFocus id))

        -- Only the ids: the rows themselves are not made for a step.
        step delta _ =
            let
                places =
                    env.places ()
            in
            Just (env.toMsg (followWith env places (Step delta places.ids)))

        -- The first child of an open node, when it has a row on screen right
        -- below it (a lazy node can show a status row instead, which is not a
        -- node).
        firstChild row =
            if row.open then
                case childNodes (rowNode row).children of
                    (Node child) :: _ ->
                        env.findRow child.id
                            |> Maybe.andThen
                                (\next ->
                                    if next.parent == Just row.id then
                                        Just next

                                    else
                                        Nothing
                                )

                    [] ->
                        Nothing

            else
                Nothing

        -- For the keys that act on this very row.
        held msg =
            env.toMsg (Guard nodeId msg)

        request row wantOpen =
            { id = row.id
            , open = wantOpen
            , forced = row.forced
            , load = isUnloaded (rowNode row).children
            , focus = False
            }

        siblings rows row =
            rows |> List.filter (\r -> r.parent == row.parent && r.expandable && not r.open)

        isDisabled row =
            row |> Maybe.map .disabled |> Maybe.withDefault False

        activate row =
            case ( env.config.onOpen, isDisabled row ) of
                ( Just toApp, False ) ->
                    row |> Maybe.map (\r -> toApp (rowNode r).value)

                _ ->
                    Nothing

        plainSelect =
            if env.config.allowEmptySelection then
                ReplaceOrClear

            else
                Replace

        -- Worked out for `Enter` and `Space` when pressed, and only with
        -- checkboxes, from what the checkbox of this row stands for.
        toggleCheck row =
            let
                count =
                    checkOf env nodeId
            in
            if env.config.checkboxes && not (isDisabled row) && count.leaves > 0 then
                held (ToggleCheck (leavesUnder env nodeId) (count.checked /= count.leaves) nodeId)

            else
                env.toMsg Noop

        -- The keys select with `Replace`, `ReplaceOrClear` or `Toggle`, which
        -- need no rows (only a range does).
        selectKey row mode =
            if env.config.checkboxes then
                toggleCheck row

            else if isDisabled row then
                env.toMsg Noop

            else
                held (Click nodeId mode [])

        -- The row right after this one is its first child only when the node
        -- has child rows on the screen (a lazy node can show a status row
        -- instead, which is not a node).
        -- Enter: open the record, or select. A node that cannot be selected
        -- is only opened or closed.
        enterMsg row =
            case ( activate row, row ) of
                ( Just msg, _ ) ->
                    msg

                ( Nothing, Just this ) ->
                    if this.disabled then
                        if this.expandable then
                            held (SetOpen (request this (not this.open)))

                        else
                            env.toMsg Noop

                    else
                        selectKey row plainSelect

                ( Nothing, Nothing ) ->
                    selectKey row plainSelect

        -- Space selects (toggles in a `multiSelect` tree, checks with checkboxes).
        spaceKey _ =
            Just
                (selectKey (here ())
                    (if env.config.multiSelect then
                        Toggle

                     else
                        plainSelect
                    )
                )
    in
    [ ( "ArrowDown", step 1 )
    , ( "ArrowUp", step -1 )
    , ( "Home"
      , \_ ->
            let
                places =
                    env.places ()
            in
            List.head places.ids |> Maybe.map (moveIn places)
      )
    , ( "End"
      , \_ ->
            let
                places =
                    env.places ()
            in
            lastOf places.ids |> Maybe.map (moveIn places)
      )
    , ( "ArrowRight"
      , \_ ->
            here ()
                |> Maybe.map
                    (\row ->
                        if row.expandable && not row.open then
                            held (SetOpen (request row True))

                        else
                            case firstChild row of
                                Just child ->
                                    env.toMsg (followMsg env (Guard nodeId (MoveFocus child.id)))

                                Nothing ->
                                    -- An end node, or an open node without child
                                    -- rows: nothing to move to (and no scrolling).
                                    env.toMsg Noop
                    )
      )
    , ( "ArrowLeft"
      , \_ ->
            here ()
                |> Maybe.map
                    (\row ->
                        if row.open then
                            held (SetOpen (request row False))

                        else
                            case row.parent |> Maybe.andThen env.findRow of
                                Just parent ->
                                    env.toMsg (followMsg env (Guard nodeId (MoveFocus parent.id)))

                                Nothing ->
                                    env.toMsg Noop
                    )
      )
    , ( "*"
      , \makeRows ->
            -- The only key that needs every row (the closed siblings).
            let
                rows =
                    makeRows ()
            in
            current rows
                |> Maybe.andThen
                    (\row ->
                        case siblings rows row of
                            [] ->
                                Nothing

                            closed ->
                                Just (held (OpenMany (List.map (\r -> request r True) closed)))
                    )
      )
    , ( "Enter", \_ -> Just (enterMsg (here ())) )
    , ( " ", spaceKey )
    , ( "PageDown", step pageSize )
    , ( "PageUp", step (negate pageSize) )
    ]
        ++ (if env.config.multiSelect && not env.config.checkboxes then
                let
                    range toDelta _ =
                        let
                            places =
                                env.places ()
                        in
                        Just (env.toMsg (followWith env places (StepRange (toDelta (List.length places.ids)) places.ids (env.selectable ()))))

                    selectAll _ =
                        Just (env.toMsg (SelectAll (env.selectable ())))

                    -- Shift+Space: from the start of the range to this node, as
                    -- a Shift+click (WAI-ARIA tree view, multi-select).
                    rangeHere _ =
                        if isDisabled (here ()) then
                            Just (env.toMsg Noop)

                        else
                            Just (held (Click nodeId Range (env.selectable ())))
                in
                [ ( "Shift+ ", rangeHere )

                -- Ctrl+Space toggles the node, as Space and Ctrl+click do.
                , ( "Ctrl+ ", spaceKey )
                , ( "Meta+ ", spaceKey )
                , ( "Ctrl+Shift+End", range identity )
                , ( "Ctrl+Shift+Home", range negate )
                , ( "Shift+ArrowDown", range (\_ -> 1) )
                , ( "Shift+ArrowUp", range (\_ -> -1) )
                , ( "Shift+PageDown", range (\_ -> pageSize) )
                , ( "Shift+PageUp", range (\_ -> negate pageSize) )
                , ( "Shift+End", range identity )
                , ( "Shift+Home", range negate )
                , ( "Ctrl+a", selectAll )
                , ( "Meta+a", selectAll )

                -- With Caps Lock, or with Shift, the key is a capital A.
                , ( "Ctrl+A", selectAll )
                , ( "Meta+A", selectAll )
                ]

            else
                -- Without a range, Shift+Space is Space.
                [ ( "Shift+ ", spaceKey ) ]
           )


{-| How many rows `PageUp` and `PageDown` move.
-}
pageSize : Int
pageSize =
    10


findNode : String -> List (Node id) -> Maybe (Node id)
findNode id nodes =
    case nodes of
        [] ->
            Nothing

        ((Node n) as node) :: rest ->
            if n.id == id then
                Just node

            else
                case findNode id (childNodes n.children) of
                    Just found ->
                        Just found

                    Nothing ->
                        findNode id rest
