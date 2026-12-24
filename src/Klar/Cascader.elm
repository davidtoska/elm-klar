module Klar.Cascader exposing
    ( State, init, Msg, update, view
    , value, setValue, setPath, clear
    , query, isOpen, open, close, loadRequests
    , Attribute, nodes, remote, onRetry, onRetryChildren, anyNode, separator
    , label, labelHidden, hint, error, errorMaybe, required, optionalText
    , placeholder, searchPlaceholder, clearable, valueText, disabled, readOnly, size, visibleRows, settings
    )

{-| A field for choosing a path through levels: Region, Country, City; Category,
Subcategory, Product. The popup shows one column for each level, like a file
browser, and the closed field shows the path ("Europe / Norway / Oslo").

Use when: the user picks one value by drilling down through levels they know, such as country, region and city.
Do not use when: the user picks from a tree with check boxes (as `Klar.TreeSelect`) or from one flat list (as `Klar.Select`).
Quick path: `init`, `update`, `view`, `nodes`, `value`

See also [Klar.TreeSelect](Klar-TreeSelect) and [Klar.Select](Klar-Select).

    import Klar.Cascader as Cascader
    import Klar.Picking as Picking

    -- model: one State per field; the String is a DOM id, unique on the page
    type alias Model =
        { place : Cascader.State PlaceId }

    init =
        { place = Cascader.init "place" }

    -- update
    PlaceMsg inner ->
        let
            ( place, cmd ) =
                Cascader.update inner model.place
        in
        ( { model | place = place }, Cmd.map PlaceMsg cmd )

    -- view
    Cascader.view PlaceMsg
        [ Cascader.label "Place"
        , Cascader.nodes
            [ Picking.branch placeIds europe
                "Europe"
                [ Picking.branch placeIds norway "Norway" [ Picking.leaf placeIds oslo "Oslo" ] ]
            ]
        , Cascader.clearable
        ]
        model.place

    -- reading the value: the path from the top down
    Cascader.value model.place --> Maybe (List PlaceId)

The nodes are built with [Klar.Picking](Klar-Picking), the same as for a
[Klar.TreeSelect](Klar-TreeSelect), so one hierarchy serves both. The value is the
path of ids from the top level down to the node that was chosen: `Just [ europe,
norway, oslo ]`, or `Nothing` when nothing is chosen (an empty path cannot exist).
By default only a node without children can be chosen; `anyNode` also lets the user
choose a branch. As in every Klar field, the state holds the value and there are no
out-messages: compare `Cascader.value` before and after `update` to react.

A path that is not a path of the nodes you give (a place that was removed, a saved
path through a branch that is not loaded) is not dropped: the field shows the
labels it remembers from when the path was chosen or set with `setPath`, and
otherwise "Unknown value" (or what `valueText` writes).

Typing in the search box leaves the columns and shows a flat list of the full paths
that match ("oslo" finds "Europe / Norway / Oslo"), best match first; clearing the
text brings the columns back as they were. Only the rows on screen are drawn, in
every column and in the list of results (see [Klar.VirtualList](Klar-VirtualList)),
so a level with thousands of nodes stays fast.

Nodes can come from the backend, the top level as a `Remote` (`remote`) and the
children of a node with `Picking.lazy`. When the user opens a lazy node whose
children are `NotAsked`, `loadRequests` names it once (call it after every update);
mark it `Loading`, fetch it, and put the answer in the node the next time you build
the tree. A branch that failed shows the problem with a "Try again" button
(`onRetryChildren`). Data that is `Kept` stays on screen: a branch whose children
are refreshed is busy, and a column of old children starts with a row that says "Old
data from 14:05" with "Try again" (the top level says it above the columns; give
`settings` for the time zone).

Keyboard: on the closed field Enter, Space, ArrowDown, ArrowUp or a printable
character open the popup. The keyboard focus stays in the search box, and the
highlight is shown with `aria-activedescendant`. ArrowDown and ArrowUp move in the
column, Home and End go to its first and last node (in a text they move the caret,
and Ctrl or Cmd with them move in the column), PageUp and PageDown move a page. ArrowRight opens the highlighted branch and then moves into its column,
ArrowLeft closes the open branch and then moves back to its parent (in a text they
move the caret instead, until it is at the end or the start). Enter chooses the
highlighted node when it can be chosen, and otherwise opens the branch like
ArrowRight. Escape closes the popup and returns to the field, and Tab closes it and
moves on. In the list of search results ArrowDown, ArrowUp, Home, End and Enter
work on the results. Typing searches, so there is no separate type-ahead.

The open popup is not modal. It closes when focus leaves the field and the popup, and
a press outside still reaches what was pressed: one click on Save in the footer of
a drawer closes the popup and saves. A click on the field closes the popup, and a press
on the backdrop of a dialog closes the popup but keeps the dialog open. A press on
something that keeps focus where it is (a slider handle, a splitter) leaves it open.

Accessibility: no standard pattern describes columns, so a cascader is a tree that
is drawn in columns. The field is a button with `role="combobox"` and
`aria-haspopup="tree"`; the popup is a `tree` whose `treeitem` rows have
`aria-level` (the column), `aria-setsize` and `aria-posinset` (among the nodes of
their column), `aria-expanded` (the opened branch) and `aria-selected` (the node
that is chosen, the end of the path). The nodes of each column after the first are
a `group` that the opened branch before it owns (`aria-owns`), so a screen reader
hears Oslo inside Norway inside Europe and not one column after the other. While
the user searches, the search box offers the `listbox` of results. The field also lists
the whole path for a screen reader when the visible path is shortened. The
built-in text follows the language of `settings` and is English by default (see
[Klar.Locale](Klar-Locale)).

On a narrow screen the columns do not wrap: the popup scrolls sideways, and
opening a branch scrolls to its column. Right-to-left languages are not supported:
the arrow keys and the order of the columns assume left-to-right text.


# State

@docs State, init, Msg, update, view


# Value

@docs value, setValue, setPath, clear


# Popup and lazy nodes

@docs query, isOpen, open, close, loadRequests


# Attributes

Pass attributes to `view` in a list; later ones win over earlier ones.

@docs Attribute, nodes, remote, onRetry, onRetryChildren, anyNode, separator


# Field

The label, hint and error around the field work the same in every Klar form
control.

@docs label, labelHidden, hint, error, errorMaybe, required, optionalText


# Behavior and looks

@docs placeholder, searchPlaceholder, clearable, valueText, disabled, readOnly, size, visibleRows, settings

-}

import Array exposing (Array)
import Browser.Dom as Dom
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Cascader.Columns as Columns exposing (Cell(..), Column)
import Klar.Cascader.Cursor exposing (cursorAt, listAt, posOfCell)
import Klar.Cascader.Ids exposing (popupId, resultsId, searchId, treeId)
import Klar.Cascader.Layout exposing (commonLength, geometry, navigable, nearest)
import Klar.Cascader.Refresh exposing (refreshCached, refreshFor, refreshWith)
import Klar.Cascader.Types exposing (Action(..), Config, Data, Env, Move(..), Pos(..))
import Klar.Cascader.ViewControl exposing (Shown(..), viewControl)
import Klar.Cascader.ViewPopup exposing (viewPopup)
import Klar.Field as Field
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.ChoicePopup as ChoicePopup
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Picking as Picking exposing (Node)
import Klar.Picking.Index as Index exposing (Index, Kids(..))
import Klar.Picking.Texts as Texts exposing (Texts)
import Klar.Picking.View as View
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Size(..))
import Klar.VirtualList as VirtualList
import Set exposing (Set)
import Task


{-| The messages a cascader sends. Wrap it in a constructor of your own message
type (`PlaceMsg Cascader.Msg`), give that constructor to `view`, and pass the
messages you get back to `update`.
-}
type Msg id
    = Msg (Action id)


{-| Everything one cascader keeps track of: the chosen path, whether the popup is
open, the search text, which branches are open and which row is highlighted. Make
it with `init`, keep it in your model and pass it to `view` and `update`. The
`id` is the type of your ids.
-}
type State id
    = State (Data id)


{-| A closed cascader with nothing chosen. The `String` is the DOM id of the
field and must be unique on the page: the label points to it, and the ids of the
popup are derived from it (`place-search`, `place-tree`, `place-popup`).

    Cascader.init "place"

-}
init : String -> State id
init domId =
    State
        { id = domId
        , open = False
        , query = ""
        , path = []
        , trail = []
        , cursor = Nothing
        , revealed = False
        , found = Nothing
        , lists = Dict.empty
        , results = VirtualList.init (resultsId domId)
        , cache = Nothing
        , requested = []
        }


{-| The chosen path from the top down, or `Nothing` when nothing is chosen. A path
set with `setValue` is returned at once, also while the nodes are still loading.
-}
value : State id -> Maybe (List id)
value (State data) =
    case data.path of
        [] ->
            Nothing

        steps ->
            Just (List.map .id steps)


{-| Chooses a path from your code, for example to show a saved record. The labels
are looked up in the nodes when the field is shown; use `setPath` when the nodes
may not contain them (a branch that is not loaded). An empty list clears the
value.

    Cascader.setValue placeIds [ europe, norway, oslo ] model.place

-}
setValue : Ids id -> List id -> State id -> State id
setValue ids path (State data) =
    State (refreshCached { data | path = List.map (\id -> { id = id, key = Ids.toKey ids id, label = Nothing }) path })


{-| Chooses a path of nodes and remembers their labels, so the field shows the
path even when the nodes you give do not contain it. Only the nodes themselves are
used, not their children. An empty list clears the value.

    Cascader.setPath [ europeNode, norwayNode, osloNode ] model.place

-}
setPath : List (Node id) -> State id -> State id
setPath path (State data) =
    State
        (refreshCached
            { data
                | path = List.map (\node -> { id = Picking.id node, key = Picking.key node, label = Just (Picking.label node) }) path
            }
        )


{-| Removes the chosen path, so `value` is `Nothing` again.
-}
clear : State id -> State id
clear (State data) =
    State (refreshCached { data | path = [] })


{-| The text in the search box while the popup is open, and `""` when it is
closed.
-}
query : State id -> String
query (State data) =
    data.query


{-| Whether the popup is open.
-}
isOpen : State id -> Bool
isOpen (State data) =
    data.open


{-| Opens the popup with an empty search and moves focus into its search box, for
example from a button of your own. A field that is scrolled away is brought into view
first, with its popup; a field in view scrolls nothing. Map the command like the one from
`update`.
-}
open : State id -> ( State id, Cmd (Msg id) )
open (State data) =
    ( State
        { data
            | open = True
            , query = ""
            , cursor = Nothing
            , found = Nothing

            -- as when the user opens the field: the columns open on the value
            -- (when the search box gets the focus) and start at the top
            , trail = []
            , revealed = False
            , lists = Dict.empty
            , results = VirtualList.reset data.results
            , requested = []
        }
    , ChoicePopup.focusRevealing { field = data.id, inside = searchId data.id } (Msg NoOp)
    )


{-| Closes the popup, forgets the search text, and gives focus back to the field
if the popup was open. Map the command like the one from `update`.
-}
close : State id -> ( State id, Cmd (Msg id) )
close (State data) =
    ( State { data | open = False, query = "", cursor = Nothing, found = Nothing }
    , if data.open then
        Internal.focus data.id (Msg NoOp)

      else
        Cmd.none
    )


{-| The lazy nodes that the last `update` opened while their children are
`NotAsked`: the user opened them, or the popup opened on a value inside them.
Usually zero or one. Call it after every `update` of the field, set the children of
the nodes it names to `Loading` in your data and fetch them; the next time you
build the nodes they hold the answer. Each node is named once (scrolling a column
or another message does not name it again), so the wiring below never fetches
twice and needs no guard of its own.

    PlaceMsg inner ->
        let
            ( place, cmd ) =
                Cascader.update inner model.place

            requested =
                Cascader.loadRequests place
        in
        ( { model | place = place, areas = markLoading requested model.areas }
        , Cmd.batch (Cmd.map PlaceMsg cmd :: List.map fetchAreas requested)
        )

A node that you leave `NotAsked` is named again the next time the popup opens. If
you set an open node back to `NotAsked` yourself (to load it again), fetch it
yourself too. After a failure the user retries with the button that
`onRetryChildren` adds.

-}
loadRequests : State id -> List id
loadRequests (State data) =
    if data.open then
        data.requested

    else
        []


{-| The keys of the open branches of the open popup whose children are `NotAsked`.
-}
waitingKeys : Data id -> List String
waitingKeys data =
    case ( data.open, data.cache ) of
        ( True, Just cache ) ->
            List.filter (\key -> Maybe.map .kids (Index.get key cache.index) == Just Unloaded) data.trail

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


{-| Handles a message of the cascader and returns the new state with a command
(moving focus, scrolling the columns). Map the command into your own message type
with `Cmd.map`.

    PlaceMsg inner ->
        let
            ( place, cmd ) =
                Cascader.update inner model.place
        in
        ( { model | place = place }, Cmd.map PlaceMsg cmd )

-}
update : Msg id -> State id -> ( State id, Cmd (Msg id) )
update (Msg action) (State data) =
    let
        ( next, cmd ) =
            advance action data
    in
    ( State { next | requested = newlyWaiting data next }, Cmd.map Msg cmd )


advance : Action id -> Data id -> ( Data id, Cmd (Action id) )
advance msg data =
    case msg of
        Open env text ->
            if data.open then
                if text == "" then
                    ( data, Cmd.none )

                else
                    advance (QueryChanged env (data.query ++ text)) data

            else
                openWith env text data

        Backspace env ->
            if data.open then
                advance (QueryChanged env (String.dropRight 1 data.query)) data

            else
                ( data, Cmd.none )

        Close ->
            closeWith data

        Dismiss ->
            ( { data | open = False, query = "", cursor = Nothing, found = Nothing }, Cmd.none )

        QueryChanged env text ->
            let
                changed =
                    refreshWith env { data | query = text, found = Nothing }

                ( results, scroll ) =
                    VirtualList.scrollTo 0 changed.results

                withFound =
                    { changed
                        | results = results
                        , found =
                            case changed.cache of
                                Just cache ->
                                    if Array.isEmpty cache.results then
                                        Nothing

                                    else
                                        Just 0

                                Nothing ->
                                    Nothing
                    }
            in
            ( withFound, Cmd.map ResultsList scroll )

        Key env move ->
            if data.open then
                moveBy env move (refreshWith env data)

            else
                ( data, Cmd.none )

        Pick env key ->
            pick env key (refreshWith env data)

        Choose env key ->
            choose env key (refreshWith env data)

        Clear ->
            ( refreshCached { data | path = [] }
            , Internal.focus
                (if data.open then
                    searchId data.id

                 else
                    data.id
                )
                NoOp
            )

        FocusSearch ->
            ( data, Internal.focus (searchId data.id) NoOp )

        SearchFocused env ->
            -- the popup has its nodes from the first moment, also when it was
            -- opened with `open`: it opens on the value and centres the columns
            if not data.open then
                ( data, Cmd.none )

            else if data.revealed then
                ( refreshWith env data, Cmd.none )

            else
                centerAll env (refreshWith env data)

        ColumnList depth inner ->
            let
                ( list, cmd ) =
                    VirtualList.update inner (listAt data depth)
            in
            ( { data | lists = Dict.insert depth list data.lists }, Cmd.map (ColumnList depth) cmd )

        ResultsList inner ->
            let
                ( list, cmd ) =
                    VirtualList.update inner data.results
            in
            ( { data | results = list }, Cmd.map ResultsList cmd )

        NoOp ->
            ( data, Cmd.none )


closeWith : Data id -> ( Data id, Cmd (Action id) )
closeWith data =
    ( { data | open = False, query = "", cursor = Nothing, found = Nothing }
    , if data.open then
        Internal.focus data.id NoOp

      else
        Cmd.none
    )


{-| The popup opens on the value: the branches above the chosen node are open and
the node is highlighted, and every column is scrolled to show it. Without a value
the first node of the top level is highlighted.
-}
openWith : Env id -> String -> Data id -> ( Data id, Cmd (Action id) )
openWith env text data =
    let
        revealed =
            refreshWith env
                { data
                    | open = True
                    , query = text
                    , found = Nothing
                    , cursor = Nothing
                    , trail = []
                    , revealed = text /= ""
                    , lists = Dict.empty
                    , results = VirtualList.reset data.results
                }

        ( final, scrolls ) =
            centerAll env revealed
    in
    ( final
    , Cmd.batch [ Internal.focus (searchId data.id) NoOp, scrolls, scrollColumnsToEnd data.id ]
    )


{-| Scrolls every column so that the node of the trail (or the highlighted one) is
in view.
-}
centerAll : Env id -> Data id -> ( Data id, Cmd (Action id) )
centerAll env data =
    let
        targets =
            List.indexedMap
                (\depth col ->
                    let
                        wanted =
                            case List.drop depth data.trail |> List.head of
                                Just key ->
                                    Just key

                                Nothing ->
                                    case data.cursor of
                                        Just (AtNode key) ->
                                            Just key

                                        _ ->
                                            Nothing
                    in
                    ( depth, col, wanted |> Maybe.andThen (\key -> Columns.indexOfKey key col) )
                )
                (data.cache |> Maybe.map .columns |> Maybe.withDefault [])
    in
    List.foldl
        (\( depth, col, found ) ( current, cmds ) ->
            case found of
                Just i ->
                    let
                        ( list, cmd ) =
                            VirtualList.center (geometry env.visibleRows (Array.length col.cells)) i (listAt current depth)
                    in
                    ( { current | lists = Dict.insert depth list current.lists }, Cmd.map (ColumnList depth) cmd :: cmds )

                Nothing ->
                    ( current, cmds )
        )
        ( data, [] )
        targets
        |> (\( d, cmds ) -> ( d, Cmd.batch cmds ))


{-| Scrolls the columns sideways so that the last one is in view (on a narrow
screen they do not all fit).
-}
scrollColumnsToEnd : String -> Cmd (Action id)
scrollColumnsToEnd domId =
    Dom.getViewportOf (treeId domId)
        |> Task.andThen (\viewport -> Dom.setViewportOf (treeId domId) (viewport.scene.width - viewport.viewport.width) 0)
        |> Task.attempt (\_ -> NoOp)


{-| Moves the cursor to a cell of a column. Moving to another node than the one
that is open in that column closes the columns to the right of it.
-}
cursorTo : Env id -> Column -> Int -> Data id -> ( Data id, Cmd (Action id) )
cursorTo env col i data =
    case Array.get i col.cells |> Maybe.andThen posOfCell of
        Just pos ->
            let
                opened =
                    List.drop col.depth data.trail |> List.head

                newTrail =
                    case pos of
                        AtNode key ->
                            if opened == Just key then
                                data.trail

                            else
                                List.take col.depth data.trail

                        AtRetry _ ->
                            data.trail

                moved =
                    refreshWith env { data | cursor = Just pos, trail = newTrail, lists = keepLists data.trail newTrail data.lists }

                ( list, scroll ) =
                    VirtualList.ensureVisible (geometry env.visibleRows (Array.length col.cells)) i (listAt moved col.depth)
            in
            ( { moved | lists = Dict.insert col.depth list moved.lists }, Cmd.map (ColumnList col.depth) scroll )

        Nothing ->
            ( data, Cmd.none )


{-| The scroll positions of the columns that still show the same nodes after the
trail changed: the columns up to the first place where the trails differ.
-}
keepLists : List String -> List String -> Dict Int VirtualList.State -> Dict Int VirtualList.State
keepLists old new lists =
    let
        common =
            commonLength old new
    in
    Dict.filter (\depth _ -> depth <= common) lists


{-| Opens a branch: the trail now ends with it, and the column of its children
appears to the right.
-}
drill : Env id -> Int -> String -> Data id -> ( Data id, Cmd (Action id) )
drill env depth key data =
    let
        newTrail =
            List.take depth data.trail ++ [ key ]
    in
    ( refreshWith env { data | trail = newTrail, lists = keepLists data.trail newTrail data.lists }
    , scrollColumnsToEnd data.id
    )


moveBy : Env id -> Move -> Data id -> ( Data id, Cmd (Action id) )
moveBy env move data =
    if not (String.isEmpty (String.trim data.query)) then
        moveInResults env move data

    else
        moveInColumns env move data


moveInColumns : Env id -> Move -> Data id -> ( Data id, Cmd (Action id) )
moveInColumns env move data =
    case ( data.cache, cursorAt env.canRetry data ) of
        ( Just cache, Just ( col, i ) ) ->
            let
                accept =
                    navigable env.canRetry

                stay =
                    ( data, Cmd.none )

                goTo target =
                    case target of
                        Just j ->
                            cursorTo env col j data

                        Nothing ->
                            stay

                page =
                    max 1 (env.visibleRows - 1)

                cell =
                    Array.get i col.cells

                entry =
                    case cell of
                        Just (ItemCell key _ _) ->
                            Index.get key cache.index

                        _ ->
                            Nothing
            in
            case move of
                Down ->
                    goTo (Columns.nextItem accept i col |> Maybe.withDefault i |> Just)

                Up ->
                    goTo (Columns.previousItem accept i col |> Maybe.withDefault i |> Just)

                PageDown ->
                    goTo (nearest accept 1 (min (Array.length col.cells - 1) (i + page)) col |> Maybe.withDefault i |> Just)

                PageUp ->
                    goTo (nearest accept -1 (max 0 (i - page)) col |> Maybe.withDefault i |> Just)

                First ->
                    goTo (Columns.firstItem accept col |> Maybe.withDefault i |> Just)

                Last ->
                    goTo (Columns.lastItem accept col |> Maybe.withDefault i |> Just)

                Right ->
                    case entry of
                        Just e ->
                            intoBranch env col e data

                        Nothing ->
                            stay

                Left ->
                    case entry of
                        Just e ->
                            if List.drop col.depth data.trail |> List.head |> (==) (Just e.key) then
                                -- the node is open: close it
                                let
                                    newTrail =
                                        List.take col.depth data.trail
                                in
                                ( refreshWith env { data | trail = newTrail, lists = keepLists data.trail newTrail data.lists }, Cmd.none )

                            else
                                toParent env col data

                        Nothing ->
                            toParent env col data

                Enter ->
                    case entry of
                        Just e ->
                            if e.disabled then
                                intoBranch env col e data

                            else if Columns.choosable env.anyNode e then
                                choose env e.key data

                            else
                                intoBranch env col e data

                        Nothing ->
                            stay

        _ ->
            ( data, Cmd.none )


{-| ArrowRight on a node: a branch that is not open is opened; one that is open
gives the cursor to the first node of its column.
-}
intoBranch : Env id -> Column -> Index.Entry id -> Data id -> ( Data id, Cmd (Action id) )
intoBranch env col entry data =
    case entry.kids of
        NoKids ->
            ( data, Cmd.none )

        _ ->
            if List.drop col.depth data.trail |> List.head |> (==) (Just entry.key) then
                case data.cache |> Maybe.andThen (\cache -> List.drop (col.depth + 1) cache.columns |> List.head) of
                    Just next ->
                        case Columns.firstItem (navigable env.canRetry) next of
                            Just j ->
                                cursorTo env next j data

                            Nothing ->
                                ( data, Cmd.none )

                    Nothing ->
                        ( data, Cmd.none )

            else
                let
                    ( opened, cmd ) =
                        drill env col.depth entry.key data
                in
                ( { opened | cursor = Just (AtNode entry.key) }, cmd )


toParent : Env id -> Column -> Data id -> ( Data id, Cmd (Action id) )
toParent env col data =
    case List.drop (col.depth - 1) data.trail |> List.head of
        Just parentKey ->
            if col.depth > 0 then
                case data.cache |> Maybe.andThen (\cache -> List.drop (col.depth - 1) cache.columns |> List.head) of
                    Just parentColumn ->
                        case Columns.indexOfKey parentKey parentColumn of
                            Just j ->
                                -- the cursor goes back; the column it leaves stays open
                                let
                                    moved =
                                        { data | cursor = Just (AtNode parentKey) }

                                    ( list, scroll ) =
                                        VirtualList.ensureVisible (geometry env.visibleRows (Array.length parentColumn.cells)) j (listAt moved parentColumn.depth)
                                in
                                ( { moved | lists = Dict.insert parentColumn.depth list moved.lists }, Cmd.map (ColumnList parentColumn.depth) scroll )

                            Nothing ->
                                ( data, Cmd.none )

                    Nothing ->
                        ( data, Cmd.none )

            else
                ( data, Cmd.none )

        Nothing ->
            ( data, Cmd.none )


moveInResults : Env id -> Move -> Data id -> ( Data id, Cmd (Action id) )
moveInResults env move data =
    case data.cache of
        Just cache ->
            let
                count =
                    Array.length cache.results

                current =
                    Maybe.withDefault 0 data.found

                page =
                    max 1 (env.visibleRows - 1)

                goTo j =
                    let
                        target =
                            clamp 0 (count - 1) j

                        ( list, scroll ) =
                            VirtualList.ensureVisible (geometry env.visibleRows count) target data.results
                    in
                    ( { data | found = Just target, results = list }, Cmd.map ResultsList scroll )
            in
            if count == 0 then
                ( data, Cmd.none )

            else
                case move of
                    Down ->
                        goTo (current + 1)

                    Up ->
                        goTo (current - 1)

                    PageDown ->
                        goTo (current + page)

                    PageUp ->
                        goTo (current - page)

                    First ->
                        goTo 0

                    Last ->
                        goTo (count - 1)

                    Enter ->
                        case Array.get current cache.results of
                            Just result ->
                                choose env result.key data

                            Nothing ->
                                ( data, Cmd.none )

                    _ ->
                        ( data, Cmd.none )

        Nothing ->
            ( data, Cmd.none )


{-| A click on a row: a node that can be chosen is chosen, a branch is opened.
-}
pick : Env id -> String -> Data id -> ( Data id, Cmd (Action id) )
pick env key data =
    case data.cache |> Maybe.andThen (\cache -> Index.get key cache.index) of
        Just entry ->
            case entry.kids of
                NoKids ->
                    if entry.disabled then
                        ( data, Cmd.none )

                    else
                        choose env key data

                _ ->
                    let
                        ( opened, cmd ) =
                            drill env entry.depth key data
                    in
                    ( { opened | cursor = Just (AtNode key) }, cmd )

        Nothing ->
            ( data, Cmd.none )


{-| Chooses the node: the path to it becomes the value and the popup closes.
-}
choose : Env id -> String -> Data id -> ( Data id, Cmd (Action id) )
choose env key data =
    case data.cache of
        Just cache ->
            case Index.get key cache.index of
                Just entry ->
                    if entry.disabled || not (Columns.choosable env.anyNode entry) then
                        ( data, Cmd.none )

                    else
                        ( refreshCached
                            { data
                                | path =
                                    Index.pathTo key cache.index
                                        |> List.filterMap (\k -> Index.get k cache.index)
                                        |> List.map (\e -> { id = Picking.id e.node, key = e.key, label = Just e.label })
                                , open = False
                                , query = ""
                                , cursor = Nothing
                                , found = Nothing
                            }
                        , Internal.focus data.id NoOp
                        )

                Nothing ->
                    ( data, Cmd.none )

        Nothing ->
            ( data, Cmd.none )


{-| A setting of a cascader. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.
-}
type Attribute id msg
    = Attribute (Config id msg -> Config id msg)


configure : List (Attribute id msg) -> Config id msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { field = Field.empty
        , nodes = Loaded []
        , freshness = Freshness.Fresh
        , settings = Settings.default
        , anyNode = False
        , separator = " / "
        , placeholder = Nothing
        , searchPlaceholder = Nothing
        , clearable = False
        , valueText = Nothing
        , disabled = False
        , readOnly = False
        , size = Medium
        , visibleRows = 8
        , locale = Locale.default
        , onRetry = Nothing
        , onRetryChildren = Nothing
        }
        attributes


updateField : (Field.Config -> Field.Config) -> Attribute id msg
updateField change =
    Attribute (\config -> { config | field = change config.field })


{-| The top level of the hierarchy, built with `Picking.leaf`, `Picking.branch` and
`Picking.lazy`. The default is no nodes. Use `nodes` or `remote`, not both: the
later one wins.

    Cascader.nodes [ Picking.branch placeIds europe "Europe" [ Picking.leaf placeIds oslo "Oslo" ] ]

-}
nodes : List (Node id) -> Attribute id msg
nodes list =
    Attribute (\config -> { config | nodes = Loaded list, freshness = Freshness.Fresh })


{-| The top level of the hierarchy from the backend, as a `Remote` (see
[Klar.Remote](Klar-Remote)). The popup shows loading rows while the data is
`Loading` or `NotAsked`, a compact error with a retry button on `Failed` (see
`onRetry`), the empty state on `Loaded []`, and the columns on `Loaded`.

    Cascader.remote model.places

-}
remote : Remote (List (Node id)) -> Attribute id msg
remote data =
    let
        ( current, freshness ) =
            Freshness.settleInPopup data
    in
    Attribute (\config -> { config | nodes = current, freshness = freshness })


{-| The message to send when the user presses the "Try again" button of the error
shown when the top level (`remote`) failed to load. The button appears only for
problems that are worth retrying (network trouble, timeouts, server errors); while
it is shown, Enter in the search box sends the message as well.
-}
onRetry : msg -> Attribute id msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| The message to send, given the node id, when the user presses "Try again" on a
branch whose children failed to load (Enter does the same while that row is
highlighted). The button is only shown for problems that are worth retrying. Set
the children of that node to `Loading` again and fetch them.

    Cascader.onRetryChildren ReloadAreas

-}
onRetryChildren : (id -> msg) -> Attribute id msg
onRetryChildren toMsg =
    Attribute (\config -> { config | onRetryChildren = Just toMsg })


{-| Lets the user choose a node that has children as well as a node without. The
default is that only a node without children can be chosen, which is what a path of
levels usually means (a city, not a country). With `anyNode`, ArrowRight and a
click open a branch and Enter, a double click or the button under the columns
choose it; the value is then a shorter path. `Klar.TreeSelect` has the opposite
default: any node is a choice there unless `TreeSelect.leavesOnly` is given.
-}
anyNode : Attribute id msg
anyNode =
    Attribute (\config -> { config | anyNode = True })


{-| The text between the labels of a path, in the field and in the list of search
results. The default is `" / "`.

    Cascader.separator " > "

-}
separator : String -> Attribute id msg
separator text =
    Attribute (\config -> { config | separator = text })


{-| The label above the field. It names the cascader for screen readers.
-}
label : String -> Attribute id msg
label text =
    updateField (Field.setLabel text)


{-| Keeps the label for screen readers but does not draw it. It needs a `label`.
-}
labelHidden : Attribute id msg
labelHidden =
    updateField Field.setLabelHidden


{-| A short help text under the field. Screen readers read it with the field.
-}
hint : String -> Attribute id msg
hint text =
    updateField (Field.setHint text)


{-| Shows an error message under the field and marks the field invalid
(`aria-invalid`). The message is tied to the field (`aria-describedby`), so a screen reader reads
it with the field; it is not announced on its own.
-}
error : String -> Attribute id msg
error text =
    updateField (Field.setError (Just text))


{-| Like `error`, but takes a `Maybe`: `Nothing` shows no error. Handy with a
validation result.
-}
errorMaybe : Maybe String -> Attribute id msg
errorMaybe maybe =
    updateField (Field.setError maybe)


{-| Marks the field as required: an asterisk after the label and `aria-required`.
It does not validate anything; show a problem with `error`.
-}
required : Attribute id msg
required =
    updateField (Field.setRequired True)


{-| A text after the label of a field that is not `required`, such as
"(optional)".
-}
optionalText : String -> Attribute id msg
optionalText text =
    updateField (Field.setOptionalText text)


{-| The text shown while nothing is chosen. Default "Select ..." (in the language
of `settings`).
-}
placeholder : String -> Attribute id msg
placeholder text =
    Attribute (\config -> { config | placeholder = Just text })


{-| The placeholder of the search box in the open popup. Default "Search ...".
-}
searchPlaceholder : String -> Attribute id msg
searchPlaceholder text =
    Attribute (\config -> { config | searchPlaceholder = Just text })


{-| Shows a small x in the field that removes the chosen path. Backspace and
Delete do the same on the focused field. Nothing is shown while no path is chosen.
-}
clearable : Attribute id msg
clearable =
    Attribute (\config -> { config | clearable = True })


{-| How to write an id when the field cannot find the labels of the chosen path:
the path is not a path of the nodes you give and the field has not seen the nodes
itself. The ids are written with this function and joined by the `separator`.
Without it the field says "Unknown value".

    Cascader.valueText PlaceId.toString

-}
valueText : (id -> String) -> Attribute id msg
valueText toText =
    Attribute (\config -> { config | valueText = Just toText })


{-| While `True` the field is dimmed, cannot be focused or opened, and has no
clear button. The value is kept. The default is `False`.
-}
disabled : Bool -> Attribute id msg
disabled value_ =
    Attribute (\config -> { config | disabled = value_ })


{-| While `True` the field shows its value but does not let the user change it:
the popup does not open, and there is no chevron or clear button. Unlike
`disabled`, a read-only field can be focused. The two are independent; with both
set the field is disabled. The default is `False`.
-}
readOnly : Bool -> Attribute id msg
readOnly value_ =
    Attribute (\config -> { config | readOnly = value_ })


{-| The height of the field: `Small`, `Medium` or `Large` from
[Klar.Theme](Klar-Theme). The default is `Medium`.
-}
size : Size -> Attribute id msg
size value_ =
    Attribute (\config -> { config | size = value_ })


{-| How many rows a column shows before it scrolls. The default is 8; numbers
below 3 or above 20 are brought into that range.
-}
visibleRows : Int -> Attribute id msg
visibleRows n =
    Attribute (\config -> { config | visibleRows = clamp 3 20 n })


{-| The settings of the application (`Klar.Settings`): the language of the built-in
text (the placeholders, the search box, the counts, the loading and error states and
the labels for screen readers; English without it, see [Klar.Locale](Klar-Locale)) and
the time zone of the time in
"Old data from 14:05", for the top level (`remote`) and for lazy nodes. Without
it the time is written in UTC and ends in "UTC".

    Cascader.settings model.settings

-}
settings : Settings -> Attribute id msg
settings given =
    Attribute (\config -> { config | settings = given, locale = Settings.locale given })


{-| The cascader. It takes the constructor that wraps the component's `Msg` in
your own message type, a list of attributes, and the state.

    Cascader.view PlaceMsg
        [ Cascader.label "Place"
        , Cascader.nodes places
        , Cascader.required
        ]
        model.place

Always give the field a `label`; `labelHidden` keeps it off the screen but
available to screen readers.

-}
view : (Msg id -> msg) -> List (Attribute id msg) -> State id -> Html msg
view toMsg attributes (State data) =
    let
        config =
            configure attributes

        field =
            Field.setId data.id config.field

        t =
            Texts.texts config.locale

        env =
            { nodes = Remote.withDefault [] config.nodes
            , anyNode = config.anyNode
            , separator = config.separator
            , visibleRows = config.visibleRows
            , canRetry = View.isJust config.onRetryChildren
            }

        interactive =
            not config.disabled && not config.readOnly

        current =
            if data.open && interactive then
                refreshFor env data

            else
                data
    in
    Field.view field
        (Html.div
            (Internal.cls
                [ "klar-anchor"
                , "klar-anchor--block"
                , "klar-select"
                , "klar-cascader"
                , if data.open && interactive then
                    "klar-select--open"

                  else
                    ""
                ]
                -- Focus that leaves the field and its open popup closes it,
                -- without taking focus back: the press outside goes on to its
                -- target (the layer lets the pointer through).
                :: ChoicePopup.onFocusLeave
                    { id = data.id, popup = popupId data.id, search = searchId data.id, open = data.open && interactive }
                    { left = toMsg (Msg Dismiss), lost = toMsg (Msg FocusSearch) }
            )
            [ viewControl (Msg >> toMsg) config field t env data
            , if data.open && interactive then
                viewPopup (Msg >> toMsg) config t env current

              else
                Html.text ""
            ]
        )
