module Klar.TreeSelect exposing
    ( State, init, Msg, update, view
    , Mode, Single, Multiple, single, multiple
    , value, setValue, setNode, values, setValues, setNodes, leaves, clear
    , query, isOpen, open, close, loadRequests
    , Attribute, nodes, remote, onRetry, onRetryChildren
    , label, labelHidden, hint, error, errorMaybe, required, optionalText
    , placeholder, searchPlaceholder, clearable, valueText, disabled, readOnly, size, visibleRows, maxVisibleChips, settings, leavesOnly
    )

{-| A field that opens a popup with a tree and lets the user choose one node, or
several with check boxes.

Use when: the user picks from a hierarchy that is too big for a plain list (regions and warehouses, product categories, an organisation).
Do not use when: the list is short and flat (as `Klar.Select` or `Klar.MultiSelect`), the user drills down through levels (as `Klar.Cascader`) or the tree is shown on the page itself (as `Klar.Tree`).
Quick path: `init`, `update`, `view`, `nodes`, `value`

See also [Klar.Select](Klar-Select), [Klar.MultiSelect](Klar-MultiSelect),
[Klar.Cascader](Klar-Cascader) and [Klar.Tree](Klar-Tree).

    import Klar.Ids as Ids exposing (Ids)
    import Klar.Picking as Picking
    import Klar.TreeSelect as TreeSelect

    -- how a SiteId is written as a key, once
    siteIds : Ids SiteId
    siteIds =
        Ids.make { toKey = SiteId.toString, fromKey = SiteId.fromString }

    -- model: one State per field; the String is a DOM id, unique on the page
    type alias Model =
        { site : TreeSelect.State TreeSelect.Single SiteId }

    init =
        { site = TreeSelect.init "site" TreeSelect.single }

    -- update
    SiteMsg inner ->
        let
            ( site, cmd ) =
                TreeSelect.update inner model.site
        in
        ( { model | site = site }, Cmd.map SiteMsg cmd )

    -- view
    TreeSelect.view SiteMsg
        [ TreeSelect.label "Warehouse"
        , TreeSelect.nodes
            [ Picking.branch siteIds oslo "Oslo" [ Picking.leaf siteIds hall3 "Hall 3" ] ]
        , TreeSelect.clearable
        ]
        model.site

    -- reading the value
    TreeSelect.value model.site --> Maybe SiteId

The mode is the one choice you make when you create the field: `single` for one
node, `multiple` for any number. It is part of the type, so `value` only works on
a single field and `values` on a multiple one. As in every Klar field, the state
holds the value, and there are no out-messages: compare the value before and after
`update` to react (`TreeSelect.value new /= TreeSelect.value old`).

**What a checked box means** (`multiple`). Checking a node chooses it and
everything below it, so checking "Europe" puts one id, `europe`, in the value, also
when Europe holds a thousand warehouses and some of them are not loaded yet. A node
with only some of its nodes checked shows a dash. The value is kept as short as it
can be: when all the children of a node are checked they are replaced by the node,
and when the user unchecks one node of a checked branch, the branch is replaced by
what is left of it. A node that is `disabled` is never chosen: checking its parent
chooses the nodes around it one by one, and the parent shows a check when all of
them are chosen. To get the warehouses and not the regions, ask for `leaves`.

That promise has one price: with a `disabled` node somewhere under "Europe", checking
"Europe" cannot say `europe` (it would include the disabled node), so the value is
one id for each part of Europe that has nothing disabled inside it, which can be
many. Without disabled nodes below it, a checked branch is always one id.

**Only the leaves are choices** (`leavesOnly`). When the branches only group the
choices (a site and a floor around the rooms), give `leavesOnly`: a branch still
opens, closes and is walked through with the keyboard, but it is not a choice, in a
single and in a multiple field, and none of the above applies to it. Do not mark
the branches `disabled` for that: a disabled node is dimmed and says it cannot be
had, a group says nothing. It is the opposite default of
[Klar.Cascader](Klar-Cascader), where only leaves are choices unless you give
`Cascader.anyNode`.

Typing in the search box filters the tree: it keeps the nodes that contain every
word, with the nodes above them, opened and with the matching text highlighted.
When the text is cleared the tree is as the user left it. Only nodes that are in
your data are searched, so the children of a lazy node that is not loaded are not.
Only the rows on screen are drawn (see [Klar.VirtualList](Klar-VirtualList)), so
a tree of many thousands of nodes stays fast.

Nodes can come from the backend: the top level as a `Remote` (`remote`), and the
children of a node with `Picking.lazy`. When the user opens a lazy node that is
`NotAsked`, `loadRequests` names it once (call it after every update), so that you
can mark it `Loading` and fetch it; a failed branch shows the problem and a "Try
again" button (`onRetryChildren`) and does not block the rest of the tree. Data
that is `Kept` stays on screen: a node whose children are refreshed is busy, and
children that are old after a failed refresh sit under a row that says "Old data
from 14:05" with "Try again" (the top level says it above the tree; give `settings`
for the time zone). Nothing else is loaded behind your back.

Keyboard: on the closed field Enter, Space, ArrowDown, ArrowUp or a printable
character open the popup (the character starts the search). The keyboard focus
stays in the search box while the popup is open, and the arrow keys move a
highlight (`aria-activedescendant`): ArrowDown and ArrowUp, PageUp and PageDown,
and Home and End (in a text Home and End move the caret, and Ctrl or Cmd with them
move the highlight). ArrowRight opens a closed node and then moves into it, ArrowLeft
closes an open node and then moves to its parent; in a text they move the caret
instead, until it is at the end (right) or the start (left). Enter chooses the
highlighted node (in a multiple field it checks or unchecks it and the popup stays
open), and Space does the same while the search box is empty; with `leavesOnly`,
Enter and Space on a branch open or close it. `*` opens all nodes
on the highlighted level while the search box is empty. Escape closes the popup and
returns to the field, and Tab closes it and moves on. Typing letters searches
instead of jumping to the next node whose name starts with them: the search is the
type-ahead.

The open popup is not modal. It closes when focus leaves the field and the popup, and
a press outside still reaches what was pressed: one click on Save in the footer of
a drawer closes the popup and saves. A click on the field closes the popup, and a press
on the backdrop of a dialog closes the popup but keeps the dialog open. A press on
something that keeps focus where it is (a slider handle, a splitter) leaves it open.

Accessibility: the field is a button with `role="combobox"` and
`aria-haspopup="tree"`. The open popup is a `tree` of `treeitem` rows with
`aria-level`, `aria-setsize`, `aria-posinset` and `aria-expanded`, and
`aria-selected` (single) or `aria-checked` (multiple, with `mixed` for the dash, and
`aria-multiselectable` on the tree), except on the branches of a `leavesOnly` field. The counts under the tree are announced politely. The built-in text follows
the language of `settings` and is English by default (see [Klar.Locale](Klar-Locale)).

Limits: a node must have a unique id in the whole tree, ids are compared through
their key (see [Klar.Picking](Klar-Picking)), and a value that is not in the tree
you give is shown as "Unknown value" unless you say how to write it (`valueText`)
or give the component its node (`setNode`, `setNodes`). On the closed field of a
multiple field Backspace removes the last chosen id, which can be a whole branch
(the Select family does the same for its chips). Right-to-left languages are not
supported: the arrow keys and the indents assume left-to-right text.


# State

@docs State, init, Msg, update, view


# Single or multiple

@docs Mode, Single, Multiple, single, multiple


# Value

@docs value, setValue, setNode, values, setValues, setNodes, leaves, clear


# Popup and lazy nodes

@docs query, isOpen, open, close, loadRequests


# Attributes

Pass attributes to `view` in a list; later ones win over earlier ones.

@docs Attribute, nodes, remote, onRetry, onRetryChildren


# Field

The label, hint and error around the field work the same in every Klar form
control.

@docs label, labelHidden, hint, error, errorMaybe, required, optionalText


# Behavior and looks

@docs placeholder, searchPlaceholder, clearable, valueText, disabled, readOnly, size, visibleRows, maxVisibleChips, settings, leavesOnly

-}

import Dict
import Html exposing (Html)
import Klar.Field as Field
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.ChoicePopup as ChoicePopup
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Picking as Picking exposing (Node)
import Klar.Picking.Cover as Cover
import Klar.Picking.Index as Index
import Klar.Picking.Texts as Texts
import Klar.Picking.View as View
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Size)
import Klar.TreeSelect.Config as Config exposing (Config)
import Klar.TreeSelect.Data as Data
import Klar.TreeSelect.Step as Step
import Klar.TreeSelect.Types as Types exposing (Action, Data, popupId, searchId)
import Klar.TreeSelect.ViewControl as ViewControl
import Klar.TreeSelect.ViewPopup as ViewPopup
import Klar.VirtualList as VirtualList
import Set



-- MODE


{-| The kind of a field that chooses one node. It only exists as the first
argument of `State`: `TreeSelect.State TreeSelect.Single SiteId`.
-}
type Single
    = Single


{-| The kind of a field that chooses any number of nodes with check boxes:
`TreeSelect.State TreeSelect.Multiple SiteId`.
-}
type Multiple
    = Multiple


{-| Whether the field chooses one node or several, given once to `init`. Make it
with `single` or `multiple`. It is a type of its own rather than a flag, so that
the functions that only make sense for one kind do not compile for the other.
-}
type Mode mode
    = Mode Bool


{-| The field chooses one node, or none. Read it with `value`.
-}
single : Mode Single
single =
    Mode False


{-| The field chooses any number of nodes, each with a check box. Read it with
`values`.
-}
multiple : Mode Multiple
multiple =
    Mode True



-- STATE


{-| Everything one field keeps track of: the chosen nodes, whether the popup is
open, the search text, which nodes are open and which row is highlighted. Make
it with `init`, keep it in your model and pass it to `view` and `update`. The
`mode` is `Single` or `Multiple`, and `id` the type of your ids.
-}
type State mode id
    = State (Data id)


{-| A closed field with nothing chosen. The `String` is the DOM id of the field
and must be unique on the page: the label points to it, and the ids of the popup
are derived from it (`site-search`, `site-tree`, `site-popup`). The second
argument is `single` or `multiple`.

    TreeSelect.init "site" TreeSelect.single

-}
init : String -> Mode mode -> State mode id
init domId (Mode isMultiple) =
    State (Data.initial domId isMultiple)


{-| The chosen node of a single field, or `Nothing` when nothing is chosen. A
value set with `setValue` is returned at once, also while the nodes are still
loading.
-}
value : State Single id -> Maybe id
value (State data) =
    List.head (Data.chosenIds data)


{-| The chosen nodes of a multiple field, in the order they were chosen. A node
that stands for a branch is one id: see "What a checked box means" above. With
`leavesOnly` they are always leaves (once the field has seen the nodes). Ids set
with `setValues` are returned at once, also while the nodes are still loading.
-}
values : State Multiple id -> List id
values (State data) =
    Data.chosenIds data


{-| Chooses a node of a single field from your code, for example to show a saved
record; `Nothing` empties the field, so `setValue ids (value state)` changes
nothing. The label is looked up in the nodes when they are shown; use `setNode`
when the node may not be among them (it is inside a branch that is not loaded).

    TreeSelect.setValue siteIds (Just hall3) model.site

-}
setValue : Ids id -> Maybe id -> State Single id -> State Single id
setValue ids maybeId (State data) =
    let
        picks =
            case maybeId of
                Just id ->
                    [ { id = id, key = Ids.toKey ids id, label = Nothing } ]

                Nothing ->
                    []
    in
    State (Data.refreshCached (Data.replaceChosen picks data))


{-| Chooses a node of a single field and remembers its label, so the field shows
it even when the nodes you give do not contain it. Only the node itself is used,
not its children.
-}
setNode : Node id -> State Single id -> State Single id
setNode node (State data) =
    State (Data.refreshCached (Data.replaceChosen [ Data.fromNode node ] data))


{-| Replaces the chosen nodes of a multiple field from your code. Duplicates are
dropped. The labels are looked up in the nodes when they are shown; use `setNodes`
when they may not be among them. The value is taken as you give it as long as the
field does not know the nodes (`europe` and `oslo` together are two ids, and the
field draws what that means: Oslo inside a checked Europe is simply checked, and
Norway with Oslo and Bergen checked is checked); once the field has seen the nodes
(its popup has been open) it puts what you set in its shortest form, like what the
user checks.

    TreeSelect.setValues siteIds [ europe, asia ] model.sites

-}
setValues : Ids id -> List id -> State Multiple id -> State Multiple id
setValues ids ids_ (State data) =
    State
        (Data.refreshCached
            (Data.normalizeCover (Data.replaceChosen (List.map (\id -> { id = id, key = Ids.toKey ids id, label = Nothing }) ids_) data))
        )


{-| Replaces the chosen nodes of a multiple field with these nodes and remembers
their labels. Only the nodes themselves are used, not their children.
-}
setNodes : List (Node id) -> State Multiple id -> State Multiple id
setNodes nodes_ (State data) =
    State (Data.refreshCached (Data.normalizeCover (Data.replaceChosen (List.map Data.fromNode nodes_) data)))


{-| The chosen nodes of a multiple field written out as the nodes that have no
children: every node below a chosen branch, in the order of the tree, without the
ones that are `disabled`. A node whose children are not loaded stays as it is, and
so does a chosen id that is not in the nodes. Give it the same nodes that you give
to `view`.

    TreeSelect.leaves nodes model.sites --> the halls, not the regions

-}
leaves : List (Node id) -> State Multiple id -> List id
leaves nodes_ (State data) =
    let
        index =
            Index.build nodes_

        byKey key =
            case Index.get key index of
                Just entry ->
                    Just (Picking.id entry.node)

                Nothing ->
                    Dict.get key data.chosen |> Maybe.map .id
    in
    Cover.leaves index data.cover |> List.filterMap byKey


{-| Removes the chosen node or nodes, so that `value` is `Nothing` and `values`
is empty again.
-}
clear : State mode id -> State mode id
clear (State data) =
    State (Data.refreshCached (Data.replaceChosen [] data))


{-| The text in the search box while the popup is open, and `""` when it is
closed.
-}
query : State mode id -> String
query (State data) =
    data.query


{-| Whether the popup is open.
-}
isOpen : State mode id -> Bool
isOpen (State data) =
    data.open


{-| Opens the popup with an empty search and moves focus into its search box, for
example from a button of your own. A field that is scrolled away is brought into view
first, with its popup; a field in view scrolls nothing. Map the command like the one from
`update`.
-}
open : State mode id -> ( State mode id, Cmd (Msg id) )
open (State data) =
    ( State
        { data
            | open = True
            , query = ""
            , highlighted = Nothing
            , flips = Set.empty
            , list = VirtualList.reset data.list

            -- a single field shows its value again, as when the user opens it
            , revealed = False
            , requested = []

            -- what was waiting before the popup opened is asked for again
            , cache = Maybe.map Data.forgetWaiting data.cache
        }
    , ChoicePopup.focusRevealing { field = data.id, inside = searchId data.id } (Msg Types.NoOp)
    )


{-| Closes the popup, forgets the search text, and gives focus back to the field
if the popup was open. Map the command like the one from `update`.
-}
close : State mode id -> ( State mode id, Cmd (Msg id) )
close (State data) =
    ( State { data | open = False, query = "", highlighted = Nothing, flips = Set.empty }
    , if data.open then
        Internal.focus data.id (Msg Types.NoOp)

      else
        Cmd.none
    )


{-| The lazy nodes that the last `update` opened while their children are
`NotAsked`: the user opened them, `*` opened several, or the popup opened on a
value inside them. Usually zero or one. Call it after every `update` of the field,
set the children of the nodes it names to `Loading` in your data and fetch them;
the next time you build the nodes they hold the answer. Each node is named once
(scrolling, hovering or another message does not name it again), so the wiring
below never fetches twice and needs no guard of its own.

    SiteMsg inner ->
        let
            ( site, cmd ) =
                TreeSelect.update inner model.site

            requested =
                TreeSelect.loadRequests site
        in
        ( { model | site = site, zones = markLoading requested model.zones }
        , Cmd.batch (Cmd.map SiteMsg cmd :: List.map fetchZones requested)
        )

A node that you leave `NotAsked` is named again the next time the popup opens. If
you set an open node back to `NotAsked` yourself (to load it again), fetch it
yourself too. After a failure the user retries with the button that
`onRetryChildren` adds.

-}
loadRequests : State mode id -> List id
loadRequests (State data) =
    if data.open then
        data.requested

    else
        []



-- UPDATE


{-| The messages a field sends. Wrap it in a constructor of your own message type
(`SiteMsg TreeSelect.Msg`), give that constructor to `view`, and pass the messages
you get back to `update`.
-}
type Msg id
    = Msg (Action id)


{-| Handles a message of the field and returns the new state with a command
(moving focus, scrolling the list). Map the command into your own message type
with `Cmd.map`.

    SiteMsg inner ->
        let
            ( site, cmd ) =
                TreeSelect.update inner model.site
        in
        ( { model | site = site }, Cmd.map SiteMsg cmd )

-}
update : Msg id -> State mode id -> ( State mode id, Cmd (Msg id) )
update (Msg action) (State data) =
    let
        ( next, cmd ) =
            Step.step action data
    in
    ( State { next | requested = Data.newlyWaiting data next }, Cmd.map Msg cmd )



-- ATTRIBUTES


{-| A setting of a field. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.
-}
type Attribute id msg
    = Attribute (Config id msg -> Config id msg)


configure : List (Attribute id msg) -> Config id msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config) Config.defaults attributes


updateField : (Field.Config -> Field.Config) -> Attribute id msg
updateField change =
    Attribute (\config -> { config | field = change config.field })


{-| The top level of the tree, built with `Picking.leaf`, `Picking.branch` and
`Picking.lazy`. The default is no nodes. Use `nodes` or `remote`, not both: the
later one wins.

    TreeSelect.nodes [ Picking.branch siteIds oslo "Oslo" [ Picking.leaf siteIds hall3 "Hall 3" ] ]

-}
nodes : List (Node id) -> Attribute id msg
nodes list =
    Attribute (\config -> { config | nodes = Loaded list, freshness = Freshness.Fresh })


{-| The top level of the tree from the backend, as a `Remote` (see
[Klar.Remote](Klar-Remote)). The popup shows loading rows while the data is
`Loading` or `NotAsked`, a compact error with a retry button on `Failed` (see
`onRetry`), the empty state on `Loaded []`, and the tree on `Loaded`. A tree that is
`Kept` stays on screen and can be used: dimmed and busy while it is refreshed, and
with "Old data from 14:05" and a retry (`onRetry`) above it when the last refresh
failed (the time is written in the zone of `settings`).

    TreeSelect.remote model.sites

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

    TreeSelect.onRetry ReloadSites

-}
onRetry : msg -> Attribute id msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| The message to send, given the node id, when the user presses "Try again" on
a lazy node whose children failed to load (Enter does the same while that row is
highlighted). The button is only shown for problems that are worth retrying. Set
the children of that node to `Loading` again and fetch them; the rest of the tree
keeps working meanwhile.

    TreeSelect.onRetryChildren ReloadZones

-}
onRetryChildren : (id -> msg) -> Attribute id msg
onRetryChildren toMsg =
    Attribute (\config -> { config | onRetryChildren = Just toMsg })


{-| The label above the field. It names the field for screen readers.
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
(`aria-invalid`). Screen readers read the message with the field (`aria-describedby`); it is not announced on its own.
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


{-| Shows a small x in the field that removes the chosen node or nodes. In a
single field Backspace and Delete do the same on the focused field. Nothing is
shown while nothing is chosen.
-}
clearable : Attribute id msg
clearable =
    Attribute (\config -> { config | clearable = True })


{-| How to write an id that is in none of the nodes you give, for example a saved
value inside a branch that is not loaded. Without it the field says "Unknown
value". The label of a node the field knows about is always its own.

    TreeSelect.valueText SiteId.toString

-}
valueText : (id -> String) -> Attribute id msg
valueText toText =
    Attribute (\config -> { config | valueText = Just toText })


{-| While `True` the field is dimmed, cannot be focused or opened, and has no
clear button. The value is kept. Pass a field of your model, for example while a
form is saving. The default is `False`.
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


{-| How many rows the open popup shows before it scrolls. The default is 8;
numbers below 3 or above 20 are brought into that range.
-}
visibleRows : Int -> Attribute id msg
visibleRows n =
    Attribute (\config -> { config | visibleRows = clamp 3 20 n })


{-| How many chosen nodes a multiple field writes out as chips. The default is 3.
When more nodes are chosen, the field shows one chip "40 selected" instead, which
has the remove button of the whole choice, so that the field does not grow with the
choice. The most is 20.
-}
maxVisibleChips : Int -> Attribute id msg
maxVisibleChips n =
    Attribute (\config -> { config | maxVisibleChips = clamp 0 20 n })


{-| The settings of the application (`Klar.Settings`): the time zone of the time in
"Old data from 14:05", for the top level (`remote`) and for lazy nodes, and the
language of the built-in text (the placeholders, the search box, the counts, the
loading and error states and the labels for screen readers; English by default, see
[Klar.Locale](Klar-Locale)). Without it the time is written in UTC and ends in "UTC".

    TreeSelect.settings model.settings

-}
settings : Settings -> Attribute id msg
settings given =
    Attribute (\config -> { config | settings = given, locale = Settings.locale given })


{-| Only the nodes without children are choices; the branches group them. A
branch still opens and closes (a click on it, Enter or Space, ArrowRight and
ArrowLeft) and is walked through with the keyboard and found by the search, but it
is never chosen: it has no `aria-selected` (single) or `aria-checked` and no check
box (multiple), so a screen reader does not offer it as a choice. A lazy node counts
as a branch while its children are not loaded, loading or failed; one whose children
load empty (and a `Picking.branch` with no children) is a leaf and a choice, as in
[Klar.Cascader](Klar-Cascader). The value is leaves: in a multiple field checking
every room of a floor gives the rooms, not the floor. The default is that any node
that is not `disabled` can be chosen (in `Klar.Cascader` it is the other way round:
only leaves, unless `Cascader.anyNode`).
The counts under the tree ("5 matches") count the branches too.

    -- a site > floor > room picker: only the rooms are choices
    TreeSelect.view RoomMsg
        [ TreeSelect.label "Room"
        , TreeSelect.nodes
            [ Picking.branch roomIds
                oslo
                "Oslo office"
                [ Picking.branch roomIds
                    osloFloor2
                    "Floor 2"
                    [ Picking.leaf roomIds fjord "Fjord", Picking.leaf roomIds lake "Lake" ]
                ]
            ]
        , TreeSelect.leavesOnly
        ]
        model.room

In a multiple field without it, a checked branch stands for everything below it,
and `leaves` writes the value out as leaves; give `leavesOnly` when a branch should
not be checkable at all. Ids you set with `setValues` are taken as they are until
the field has seen the nodes; then a branch among them is written out as its leaves.
`setValue` of a single field takes the id as it is, so give a leaf there.

-}
leavesOnly : Attribute id msg
leavesOnly =
    Attribute (\config -> { config | leavesOnly = True })



-- VIEW


{-| The field. It takes the constructor that wraps the component's `Msg` in your
own message type, a list of attributes, and the state.

    TreeSelect.view SiteMsg
        [ TreeSelect.label "Warehouse"
        , TreeSelect.nodes sites
        , TreeSelect.required
        ]
        model.site

Always give the field a `label`; `labelHidden` keeps it off the screen but
available to screen readers.

-}
view : (Msg id -> msg) -> List (Attribute id msg) -> State mode id -> Html msg
view toMsg attributes (State data) =
    let
        configured =
            configure attributes

        -- the one comparison of the nodes in a draw: is the cache for them?
        config =
            { configured
                | sameNodes =
                    case data.cache of
                        Just cache ->
                            cache.nodes == Remote.withDefault [] configured.nodes

                        Nothing ->
                            False
            }

        field =
            Field.setId data.id config.field

        t =
            Texts.texts config.locale

        topNodes =
            Remote.withDefault [] config.nodes

        env =
            { nodes = topNodes
            , visibleRows = config.visibleRows
            , canRetry = View.isJust config.onRetryChildren
            , leavesOnly = config.leavesOnly
            }

        interactive =
            not config.disabled && not config.readOnly

        -- what the popup works from: the cache when it is for these nodes, or
        -- one built now (the first draw after the nodes changed)
        current =
            if data.open && interactive then
                Data.refreshKnown config.sameNodes topNodes data

            else
                data

        wrap action =
            toMsg (Msg action)
    in
    Field.view field
        (Html.div
            (Internal.cls
                [ "klar-anchor"
                , "klar-anchor--block"
                , "klar-select"
                , "klar-tree-select"
                , if data.multiple then
                    "klar-select--multi klar-tree-select--multiple"

                  else
                    ""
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
                    { left = wrap Types.Dismiss, lost = wrap Types.FocusSearch }
            )
            [ ViewControl.viewControl wrap config field t env data
            , if data.open && interactive then
                ViewPopup.viewPopup wrap config t env current

              else
                Html.text ""
            ]
        )
