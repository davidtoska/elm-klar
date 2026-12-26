module Klar.WorkQueue exposing
    ( view
    , State, init, Msg, update, selected, setSelected, query, focusSelected, focusDetail, showDetail, checkedIds, setCheckedIds
    , Attribute, meta, assignee, onKey, appShortcuts, selectable, searchable, onLoadMore, loadingMore, totalCount, onRetry, emptyState, settings
    )

{-| A keyboard-driven work list beside a detail pane, for processing one record
at a time without losing the surrounding queue.

Use when: a person works through cases, approvals or incoming orders one by one.
Do not use when: the main task is comparing rows and columns; use `Klar.Table`.
Quick path: `init`, `update`, `view`, `selected`; after a decision `setSelected` and `focusSelected`; `selectable` and `checkedIds` to handle several at once

    import Klar.WorkQueue as WorkQueue

    -- model: { queue : WorkQueue.State } -- WorkQueue.init "orders-queue"
    -- update:
    QueueMsg inner ->
        let
            ( queue, cmd ) =
                WorkQueue.update inner model.queue
        in
        ( { model | queue = queue }, Cmd.map QueueMsg cmd )

    -- view:
    WorkQueue.view QueueMsg [ WorkQueue.searchable ]
        { label = "Orders to review", items = model.orders
        , ids = orderIds, id = .id, title = .number, summary = .customer
        , detail = viewOrder
        }
        model.queue

Read `selected orderIds queue` before and after update to fetch extra detail when
selection changes. Actions such as approve and reject belong in `detail`, so they
retain the application's business rules and busy/error states. The queue never
approves anything on a navigation key.

Each row can end with the short facts the person scans the queue for (an SLA state,
a severity, an amount, an age) with `meta`, and who it is assigned to with `assignee`
(a small avatar after the facts), and the selected row can take the
application's own keys (Enter opens, `a` assigns) with `onKey`:

    import Klar.Shortcut as Shortcut
    import Klar.Theme exposing (Tone(..))

    WorkQueue.view QueueMsg
        [ WorkQueue.meta
            (\order ->
                [ { text = order.sla, tone = Just (slaTone order) }
                , { text = order.total, tone = Nothing }
                ]
            )
        , WorkQueue.onKey
            [ { keys = Shortcut.enter, label = "Open", onPress = OpenOrder }
            , { keys = Shortcut.char 'a', label = "Assign to me", onPress = AssignOrder }
            ]
        ]
        { label = "Orders to review", items = model.orders
        , ids = orderIds, id = .id, title = .number, summary = .customer
        , detail = viewOrder
        }
        model.queue

Arrow keys, j/k, Home and End move selection and focus inside the list. Tab leaves
the list for the detail pane. Search matches loaded titles, summaries, `meta` texts and
`assignee` names,
preserves their order and does not erase the selection. A selected record missing
after a refresh is reported, never silently replaced with another record. The detail
pane is keyed by id, so native form state cannot leak between records. All remote
states, including retained empty data, are drawn; say what an empty queue means here
("Nothing waits for you") with `emptyState`.

**Opening a record.** Selecting a row already shows its `detail` beside the list,
so most queues need nothing more. When a record also has a page or a drawer of its
own, bind Enter with `onKey` (as above: it sends the selected record's id) and put
an "Open" button in `detail` for the mouse. That is the one way to open: the queue
has no `onOpen` of its own and no double click.

**After a decision** the application chooses the next record, since only it knows its
rules: `setSelected` makes it the current one, and `focusSelected` puts the keyboard focus
on its row, so the arrows and the keys of `onKey` go on from there. (`setSelected` alone
moves no focus: the button that was pressed goes away with the old record, and the next
key press would go nowhere.)

    OrderApproved approvedId ->
        let
            orders =
                Remote.withDefault [] model.orders

            queue =
                WorkQueue.setSelected orderIds (nextAfter approvedId (List.map .id orders)) model.queue
        in
        ( { model
            | queue = queue
            , orders = Remote.map (List.filter (\order -> order.id /= approvedId)) model.orders
          }
        , Cmd.map QueueMsg (WorkQueue.focusSelected queue)
        )

    nextAfter : id -> List id -> Maybe id
    nextAfter handled ids =
        case ids of
            first :: next :: rest ->
                if first == handled then
                    Just next

                else
                    nextAfter handled (next :: rest)

            _ ->
                Nothing

After the last record `nextAfter` gives `Nothing`, and the focus goes to the queue itself.
Use `focusDetail` instead to go straight to the next record's detail pane, where Tab
reaches its first control.

**A narrow queue.** When the queue itself is at most 640 pixels wide (a phone, or a
narrow column on a wide screen) it shows either the list or the detail. Choosing a row
with a tap, Space or Enter shows its detail with a "Back to the list" button on top, which
returns the focus to the row; the arrow keys only move through the list. The queue starts
with the list, also when the application has set a selection; `setSelected` with
`Nothing` and `focusSelected` show the list, `focusDetail` the detail. There is
nothing to set.

**Several records at once.** With `selectable` every row has a checkbox, apart from the
selection of the one record in the detail pane. Read the checked records with
`checkedIds` and offer what can be done with them in a [`Klar.BulkBar`](Klar-BulkBar)
above the queue, which also says the count to screen readers:

    let
        checked =
            WorkQueue.checkedIds orderIds (List.map .id (Remote.withDefault [] model.orders)) model.queue
    in
    Html.div []
        [ BulkBar.view [ BulkBar.id "orders-bulk" ]
            { toolbar = Toolbar.view [ Toolbar.ariaLabel "Orders" ] [ Html.text "Orders to review" ]
            , selected = List.length checked
            , onClear = ClearChecked
            }
            [ Button.view [ Button.onClick (ApproveOrders checked) ] "Approve" ]
        , WorkQueue.view QueueMsg
            [ WorkQueue.selectable ]
            { label = "Orders to review"
            , items = model.orders
            , ids = orderIds
            , id = .id
            , title = .number
            , summary = .customer
            , detail = viewOrder
            }
            model.queue
        ]

`ClearChecked` sets `WorkQueue.setCheckedIds orderIds [] model.queue` and moves the focus
with `Klar.focus "orders-bulk"`, as the bar goes away.

**Paging.** The queue draws the records it is given. To fetch the next page from
the server, add `onLoadMore` (a "Load more" button under the list) and append the
answer to `items`; give the server's count with `totalCount`, so the queue says how
many of them are loaded and turns "Load more" into an unavailable "All loaded"
once all of them are:

    WorkQueue.view QueueMsg
        [ WorkQueue.onLoadMore LoadMoreOrders
        , WorkQueue.loadingMore model.loadingMore
        , WorkQueue.totalCount model.orderCount
        ]
        { label = "Orders to review"
        , items = model.orders
        , ids = orderIds
        , id = .id
        , title = .number
        , summary = .customer
        , detail = viewOrder
        }
        model.queue

`loadingMore` says a page is on its way: "Load more" is then busy and ignores
presses, so a double press never asks for the same page twice. `items` stays as it
is while the page loads (the records the user works on are not being replaced):

    LoadMoreOrders ->
        ( { model | loadingMore = True }, fetchOrders (List.length (Remote.withDefault [] model.orders)) )

    GotMoreOrders (Ok page) ->
        ( { model | loadingMore = False, orders = Remote.map (\loaded -> loaded ++ page) model.orders }, Cmd.none )

    GotMoreOrders (Err _) ->
        ( { model | loadingMore = False }, Cmd.none )

The status above the list then reads "20 of 20 loaded · 340 in queue". For a queue
of tens of thousands of rows that people scan rather than work through, use
[`Klar.Table`](Klar-Table) with virtual rows.

**Saved views.** The queue keeps no filter of its own: which records it holds is the
application's request (`items`), and `searchable` only narrows the loaded ones. So a
[`Klar.SavedViews`](Klar-SavedViews) beside the queue works on the application's filter
directly, with no [`Klar.ServerList`](Klar-ServerList) behind it: keep the rule (from a
[`Klar.FilterBar`](Klar-FilterBar), or one made with `Rule.setConditionOn` from a
`Select`) and any quick filter of your own in the model, give them to the views as
`currentRule` and `currentParams`, and when `revision` changes, load the active view's
`.rule` and `.params` and ask the server for the queue again:

    -- model: { views : SavedViews.State, rule : Rule, quick : String, queue : WorkQueue.State, cases : Remote (List Case) }
    ViewsMsg m ->
        let
            ( views, cmd ) =
                SavedViews.update m model.views

            next =
                { model | views = views }
        in
        if SavedViews.revision views /= SavedViews.revision model.views then
            let
                active =
                    SavedViews.active views

                applied =
                    { next
                        | rule = active |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup
                        , quick = active |> Maybe.andThen .params |> Maybe.map quickOf |> Maybe.withDefault next.quick
                        , cases = Remote.refresh next.cases
                    }
            in
            ( applied, Cmd.batch [ Cmd.map ViewsMsg cmd, fetchCases applied ] )

        else
            ( next, Cmd.map ViewsMsg cmd )

    -- view, above the queue
    SavedViews.view ViewsMsg
        [ SavedViews.currentRule model.rule
        , SavedViews.currentParams [ ( "quick", model.quick ) ]
        ]
        model.views

Here `quickOf` reads the `"quick"` pair of the view's parameters and `fetchCases` sends
the rule and the quick filter to your server. Store and restore the views as
[`Klar.SavedViews`](Klar-SavedViews) says (`encode`, `changes`). A selection that is not
in the new answer is reported by the queue, not replaced; clear it with `setSelected`
when a view should start from no record. The queue's own search is not part of a view.

@docs view


# State

@docs State, init, Msg, update, selected, setSelected, query, focusSelected, focusDetail, showDetail, checkedIds, setCheckedIds


# Attributes

@docs Attribute, meta, assignee, onKey, appShortcuts, selectable, searchable, onLoadMore, loadingMore, totalCount, onRetry, emptyState, settings

-}

import Array
import Browser.Dom as Dom
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Json.Decode as Decode
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Collection as Collection
import Klar.Internal.Event as Event
import Klar.Internal.KeyBindings as KeyBindings
import Klar.Kbd as Kbd
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.Remote as Remote exposing (Remote)
import Klar.Search as Search
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.TextInput as TextInput
import Klar.Theme exposing (Size(..), Tone)
import Set exposing (Set)
import Task exposing (Task)


{-| Queue-local selection, checked rows and search text, and whether a narrow queue shows
the list or the detail; no application records are kept here.
-}
type State
    = State
        { id : String
        , selected : Maybe String
        , checked : Set String
        , query : String
        , pane : Pane
        , recentKeys : KeyBindings.Recent

        -- the row last checked or unchecked with `x`, for the live region
        , toggled : Maybe ( String, Bool )

        -- the row with the focus in it, until the focus goes elsewhere
        , focused : Maybe Focus.Held
        }


{-| What a queue too narrow for both shows. A wide one draws both whatever this says.
-}
type Pane
    = ListPane
    | DetailPane


{-| Creates an unselected queue. The string is a DOM id unique on the page.
-}
init : String -> State
init id =
    State { id = id, selected = Nothing, checked = Set.empty, query = "", pane = ListPane, recentKeys = KeyBindings.nothingRecent, toggled = Nothing, focused = Nothing }


{-| Internal queue interactions. Route them through `update`.
-}
type Msg
    = Move String
    | Choose String
    | Back
    | FocusSelected (Maybe String)
    | RowNotDrawn String
    | FocusDetail
    | Check (List String) Bool
    | ToggleChecked String
    | Search String
    | KeysHeard KeyBindings.Recent
    | RowFocused Focus.Held
    | RowLeft
    | RowMoved (Maybe Int) Focus.Found
    | NoOp


{-| Applies selection and search changes and moves focus on keyboard navigation.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    case msg of
        Move key ->
            ( State { state | selected = Just key, recentKeys = KeyBindings.nothingRecent, toggled = Nothing }
            , Internal.focus (partId state.id "item" key) NoOp
            )

        Choose key ->
            ( State { state | selected = Just key, pane = DetailPane, focused = stillHeld state.id (Just key) state.focused, recentKeys = KeyBindings.nothingRecent, toggled = Nothing }
            , focusShownDetail state.id (Dom.focus (partId state.id "item" key))
            )

        Back ->
            ( State { state | pane = ListPane }, focusRow state.id state.selected )

        FocusSelected key ->
            ( State { state | pane = ListPane, focused = stillHeld state.id key state.focused }, focusRow state.id key )

        RowNotDrawn key ->
            -- The answer comes a frame later: by then the application may have selected
            -- another record and sent the focus to it, or to the detail, and that stays.
            ( State state
            , if state.pane == DetailPane then
                Cmd.none

              else if state.selected == Just key then
                Internal.focus state.id NoOp

              else
                focusRow state.id state.selected
            )

        FocusDetail ->
            -- The way to the detail takes some frames. The row that had the focus is
            -- forgotten, so that it does not take it back when new data moved it.
            ( State { state | pane = DetailPane, focused = Nothing }, focusShownDetail state.id (Dom.focus (detailId state.id)) )

        Check keys isChecked ->
            ( State
                { state
                    | toggled = Nothing
                    , checked =
                        if isChecked then
                            Set.union (Set.fromList keys) state.checked

                        else
                            List.foldl Set.remove state.checked keys
                }
            , Cmd.none
            )

        ToggleChecked key ->
            let
                isChecked =
                    not (Set.member key state.checked)
            in
            ( State
                { state
                    | toggled = Just ( key, isChecked )
                    , checked =
                        if isChecked then
                            Set.insert key state.checked

                        else
                            Set.remove key state.checked
                }
            , Cmd.none
            )

        Search value ->
            ( State { state | query = value }, Cmd.none )

        KeysHeard recent ->
            ( State { state | recentKeys = recent }, Cmd.none )

        RowFocused held ->
            ( State { state | focused = Just held }, Cmd.none )

        RowLeft ->
            ( State { state | focused = Nothing }, Cmd.none )

        RowMoved place found ->
            case ( state.focused, place, found ) of
                ( Just held, Just _, Focus.Dropped ) ->
                    -- The row moved to another place in the list, and the browser takes the
                    -- focus from an element that is moved. Focus that the same update sent
                    -- somewhere else is found there (`focusSelected` after a decision that
                    -- only moves the handled record), and stays.
                    ( State { state | focused = Nothing }, Internal.focus held.element NoOp )

                ( Just held, Just index, Focus.Within ) ->
                    ( State { state | focused = Just { held | place = index } }, Cmd.none )

                _ ->
                    -- a row that has left the list: the application decides (`focusSelected`)
                    ( State { state | focused = Nothing }, Cmd.none )

        NoOp ->
            ( State state, Cmd.none )


{-| The DOM ids of a row and its parts. The part comes before the key, so no key can
make one row's id another's.
-}
partId : String -> String -> String -> String
partId id part key =
    id ++ "-" ++ part ++ "-" ++ Internal.percentEncode key


detailId : String -> String
detailId id =
    id ++ "-detail"


backId : String -> String
backId id =
    id ++ "-back"


{-| What has the focus once the row with this key gets it. A row that has it already sends no
`focusin` for that, so it stays the one that is watched; another row is forgotten, so that it
does not take the focus back when new data moved it.
-}
stillHeld : String -> Maybe String -> Maybe Focus.Held -> Maybe Focus.Held
stillHeld id key focused =
    case focused of
        Just held ->
            if key == Just held.key then
                Just { held | element = partId id "item" held.key }

            else
                Nothing

        Nothing ->
            Nothing


{-| Focus the row with this key, or the queue's region when it is not drawn.
-}
focusRow : String -> Maybe String -> Cmd Msg
focusRow id key =
    case key of
        Just found ->
            Dom.focus (partId id "item" found)
                |> Task.attempt
                    (\result ->
                        case result of
                            Ok _ ->
                                NoOp

                            Err _ ->
                                RowNotDrawn found
                    )

        Nothing ->
            Internal.focus id NoOp


{-| Focus after the detail has been asked for. Only the stylesheet knows whether the
queue is narrow, and it draws the Back button only then: the button is focused first
(nothing happens when it is not drawn; when it is, the page scrolls to the top of the
detail in the same frame that hides the row, so the focus never falls to the body), then
the detail pane when the button has a size, else what `wide` says.
-}
focusShownDetail : String -> Task Dom.Error () -> Cmd Msg
focusShownDetail id wide =
    Dom.focus (backId id)
        |> Task.andThen (\_ -> Dom.getElement (backId id))
        |> Task.andThen
            (\{ element } ->
                if element.width > 0 then
                    Dom.focus (detailId id)

                else
                    wide
            )
        |> Task.attempt (\_ -> NoOp)


{-| The selected application id, or `Nothing` before selection or for an unknown key.
It may refer to a record outside the loaded page; the view reports that separately.
-}
selected : Ids id -> State -> Maybe id
selected ids (State state) =
    state.selected |> Maybe.andThen (Ids.fromKey ids)


{-| Sets or clears selection without moving focus (see `focusSelected`). Search and the
checked rows are preserved. A narrow queue goes on showing what it shows, the list or the
detail, except that `Nothing` shows the list.
-}
setSelected : Ids id -> Maybe id -> State -> State
setSelected ids value (State state) =
    State
        { state
            | selected = Maybe.map (Ids.toKey ids) value
            , pane =
                if value == Nothing then
                    ListPane

                else
                    state.pane
        }


{-| Moves the keyboard focus to the selected row, or to the queue itself when nothing is
selected or the row is not in the list (not loaded, or hidden by the search). A narrow
queue shows the list. A focused row that only gets another place, because the records are
sorted again, keeps the focus by itself, unless the same update moves the focus. Use this
after `setSelected` when a decision has handled the focused record, whether it leaves the
list or stays in it with a new status (see "After a decision" above), instead of building
the row's DOM id.

    ( { model | queue = queue }, Cmd.map QueueMsg (WorkQueue.focusSelected queue) )

-}
focusSelected : State -> Cmd Msg
focusSelected (State state) =
    Task.succeed () |> Task.perform (\_ -> FocusSelected state.selected)


{-| Moves the keyboard focus to the detail pane, from which Tab reaches the first control
of the record. A narrow queue shows the detail. For a shortcut that opens the selected
record's decision, say.

    ( model, Cmd.map QueueMsg (WorkQueue.focusDetail model.queue) )

When something in the detail is to have the focus instead (a form or a list the same update
opens), use `showDetail`: `focusDetail` would take the focus from it.

-}
focusDetail : State -> Cmd Msg
focusDetail _ =
    Task.succeed () |> Task.perform (\_ -> FocusDetail)


{-| Makes a narrow queue show the detail pane, without moving the focus; where both panes
have room it changes nothing. For an update that puts the focus in the detail itself, such
as a shortcut that opens the assignee's list of the selected record:

    AssignPressed ->
        let
            ( assignee, cmd ) =
                Select.open model.assignee
        in
        ( { model | queue = WorkQueue.showDetail model.queue, assignee = assignee }, Cmd.map AssigneeMsg cmd )

-}
showDetail : State -> State
showDetail (State state) =
    State { state | pane = DetailPane }


{-| The checked records of a `selectable` queue, among the ids you give (those of the
loaded `items`) and in their order. A record that has left the items is not in the answer,
so an action never reaches one that is no longer there; one that the queue's search only
hides still is.

    WorkQueue.checkedIds orderIds (List.map .id orders) model.queue

-}
checkedIds : Ids id -> List id -> State -> List id
checkedIds ids loaded (State state) =
    List.filter (\id -> Set.member (Ids.toKey ids id) state.checked) loaded


{-| Makes the checked records exactly these. Give `[]` when a bulk action has done its
work or the user clears the selection. The selected record stays.

    { model | queue = WorkQueue.setCheckedIds orderIds [] model.queue }

-}
setCheckedIds : Ids id -> List id -> State -> State
setCheckedIds ids values (State state) =
    State { state | toggled = Nothing, checked = values |> List.map (Ids.toKey ids) |> Set.fromList }


{-| Current search text. Initially empty; search is local to the loaded page.
-}
query : State -> String
query (State state) =
    state.query


{-| Queue settings; later attributes of a kind win. No meta, no keys of the
application's own, no checkboxes, no search, no load-more action and no server count by default.
`record` and `id` are the application's types, as in `view`.
-}
type Attribute record id msg
    = Attribute (Config record id msg -> Config record id msg)


type alias Config record id msg =
    { searchable : Bool
    , selectable : Bool
    , onLoadMore : Maybe msg
    , loadingMore : Bool
    , total : Maybe Int
    , onRetry : Maybe msg
    , emptyState : List (EmptyState.Attribute msg)
    , locale : Locale
    , settings : Settings
    , meta : Maybe (record -> List { text : String, tone : Maybe Tone })
    , assignee : Maybe (record -> Maybe String)
    , keys : List { keys : Shortcut.Keys, label : String, onPress : id -> msg }
    , shortcuts : Maybe (List Shortcut.Keys)
    }


{-| Short facts at the end of every row, the ones the person scans the queue for:
an SLA state, a severity, an amount, an age. A fact with a tone is drawn as
[`Badge.status`](Klar-Badge#status) (a coloured dot and the text), one without as small
gray text with tabular digits, like [`ListItem.meta`](Klar-ListItem#meta).

    WorkQueue.meta
        (\order ->
            [ { text = "Overdue", tone = Just Danger }
            , { text = order.age, tone = Nothing }
            ]
        )

The facts are text, never controls: the row is one button, and actions belong in
`detail`. The row is named by its title alone; the summary and the facts are its
description (`aria-describedby`), so a screen reader says the title first and each
fact once. The colour is not announced, so put the meaning in the text ("Overdue").
Search also matches the facts. An empty list draws nothing.

-}
meta : (record -> List { text : String, tone : Maybe Tone }) -> Attribute record id msg
meta facts =
    Attribute (\c -> { c | meta = Just facts })


{-| The name of the person a record is assigned to, drawn as a small
[`Klar.Avatar`](Klar-Avatar) with the initials after the `meta` facts at the end of
the row (the same name-only avatar as [`ListItem.avatar`](Klar-ListItem#avatar)).
`Nothing`, or a blank name, draws nothing: an unassigned record has no avatar. No
assignee by default.

    WorkQueue.assignee (\ticket -> Maybe.map .name ticket.assignee)

The name is not written out in the row (the row stays one line of facts), so it is
the avatar's tooltip, and a screen reader hears "Assigned to Ada Lovelace" once,
with the facts, as part of the row's description. Search also matches the name.
Like `meta` it is text, never a control: assigning belongs in `detail` or `onKey`.

-}
assignee : (record -> Maybe String) -> Attribute record id msg
assignee person =
    Attribute (\c -> { c | assignee = Just person })


{-| Keys of the application on the selected row, each with a short label and the
message for the selected record's id: Enter opens, `a` assigns.

    WorkQueue.onKey
        [ { keys = Shortcut.enter, label = "Open", onPress = OpenOrder }
        , { keys = Shortcut.char 'a', label = "Assign to me", onPress = AssignOrder }
        , { keys = Shortcut.mod Shortcut.enter, label = "Approve", onPress = ApproveOrder }
        ]

The keys are matched as [`Klar.Shortcut`](Klar-Shortcut) matches them: letters
whatever Caps Lock says, `shift` for capitals and named keys, `mod` for Ctrl or Cmd,
and with Ctrl, Alt or Cmd held a letter by the place of its key, so `mod (char 'k')`
fires on a Russian layout too.

They work while the selected row has focus, and only there: on another row Enter
selects that row as before, so a key never acts on a record whose detail is not on
screen. While the selected row is in the list they are named, with their labels,
under the list and in the row's `aria-keyshortcuts`; while no row is selected, or
search hides the selected one, they are not listed and do nothing. On a narrow queue
that shows the detail, the row is not on screen and its keys do nothing.

Reserved, and ignored here: the up and down arrows, `j`, `k`, Home and End (moving
through the queue), Tab and Shift+Tab (leaving it), Space (selecting a row) and
Escape (left to a dialog or drawer around the queue, which closes on it), and `x` in a
`selectable` queue. A
`Shortcut.sequence` of two or more keys is ignored too, and of two bindings for the
same keys the first wins. A bound key no longer does what the browser does with it,
so leave the browser's own keys alone (`mod (char 'c')` copies, `mod (char 'f')`
finds). Holding a key down sends its message once, as a `Shortcut` does.

If the application has shortcuts of its own, name them with `appShortcuts`, so that the
row knows when `d` is the end of `g d`.

These keys are not in [`Klar.ShortcutHelp`](Klar-ShortcutHelp) by themselves: give
them to `ShortcutHelp.extra` to list them there. For keys that act wherever the focus
is, use [`Klar.Shortcut`](Klar-Shortcut) with `selected`, and `Shortcut.conflicts` to
check them.

-}
onKey : List { keys : Shortcut.Keys, label : String, onPress : id -> msg } -> Attribute record id msg
onKey bindings =
    Attribute (\c -> { c | keys = bindings })


{-| The application's [`Klar.Shortcut`](Klar-Shortcut) list, the same one as
`Shortcut.listen` gets, so that the rows leave the keys of its sequences to the page. The
queue only reads the keys: it sends nothing for them.

    WorkQueue.view QueueMsg
        [ WorkQueue.onKey [ { keys = Shortcut.char 'd', label = "Close", onPress = CloseOrder } ]
        , WorkQueue.appShortcuts shortcuts
        ]

With `Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'd' ]` in the list, `d` within
1.2 seconds after `g` runs the shortcut and not the row's `d`; after a pause, or on its own,
`d` is the row's key again. This holds for every key of the queue (`j`, `k`, `x`) and for
steps with a modifier (`mod (char 'k')`, then `d`). Every other key works at once, also right
after a shortcut of one letter. The first key of a sequence must be free on the row: with
`g` bound in `onKey` the row takes it.

Without it the queue cannot tell what a character it does not use has started. To be safe, a
single-character key of `onKey` then does nothing within 1.2 seconds after such a character,
while keys with Ctrl, Alt or Cmd, named keys (Enter) and the queue's own keys always work.

The list may have messages of any type, so a page can take the root's list as an argument
of its `view`.

-}
appShortcuts : List (Shortcut.Shortcut any) -> Attribute record id msg
appShortcuts list =
    Attribute (\c -> { c | shortcuts = Just (List.map Shortcut.keysOf list) })


{-| Puts a checkbox before the title of every row and "Select all loaded" in the bar
above the list, to handle several records at once. Read the checked ones with
`checkedIds` and clear them with `setCheckedIds`. Off by default.

Checking a row does not select it: the detail pane goes on showing the selected record.
`x` checks and unchecks the focused row (it is then reserved, so a binding of `onKey` for
`x` alone is ignored), and is named under the list; Space still selects the row. While the
queue's search is in use the box above says "Select all shown" and changes only the
matching rows; rows checked before stay checked. A screen reader hears "Checked" with a
checked row, and what `x` did when it is pressed.

    WorkQueue.view QueueMsg [ WorkQueue.selectable, WorkQueue.searchable ]

-}
selectable : Attribute record id msg
selectable =
    Attribute (\c -> { c | selectable = True })


{-| Adds a search field for loaded titles, summaries, `meta` texts and `assignee`
names. Off by default.
-}
searchable : Attribute record id msg
searchable =
    Attribute (\c -> { c | searchable = True })


{-| Adds a "Load more" button under the list, for a queue that the server sends a
page at a time. The message asks for the next page; append the answer to `items`,
and give `loadingMore` while it is on its way. The selection stays, and so does the
focus on the button. Absent by default.

Give `totalCount` when the server counts: once every record is loaded the button
stays where it is as an unavailable "All loaded" (`aria-disabled`), so the
keyboard focus on it is not lost. Without a count, drop `onLoadMore` when the
server says there is nothing more; the button then goes away, so move the focus
yourself (`Klar.focus` on the queue's id, say).

-}
onLoadMore : msg -> Attribute record id msg
onLoadMore msg =
    Attribute (\c -> { c | onLoadMore = Just msg })


{-| Whether the page that "Load more" asked for is on its way. Pass a field of your
model, set when you send the request and cleared when its answer (or its failure)
comes. While `True` the button is busy (`aria-busy` and `aria-disabled`, a spinner
over its label) and sends nothing, so a second press cannot load the same page
twice; it keeps its place and the keyboard focus. `False` by default.

    WorkQueue.loadingMore model.loadingMore

-}
loadingMore : Bool -> Attribute record id msg
loadingMore value =
    Attribute (\c -> { c | loadingMore = value })


{-| How many records the whole queue holds on the server, when the server counts
(the same idea as `FilterBar.totalCount`). The status above the list adds it
("20 of 20 loaded · 340 in queue"), and "Load more" becomes an unavailable "All
loaded" once every record is loaded. Unknown by default: the status counts the
loaded records only. A count below the number of loaded records cannot be true and
is ignored.

    WorkQueue.totalCount model.orderCount

-}
totalCount : Int -> Attribute record id msg
totalCount count =
    Attribute (\c -> { c | total = Just count })


{-| Retry for initial failures and failed refreshes. Absent by default.
-}
onRetry : msg -> Attribute record id msg
onRetry msg =
    Attribute (\c -> { c | onRetry = Just msg })


{-| Changes the empty state of a queue that loaded with no records (titled "Queue is
empty" by default): say what an empty queue means here, and what to do next. The
attributes are those of [Klar.EmptyState](Klar-EmptyState), applied after the built-in
ones, so yours win, as with `Table.emptyState`. The title is also what a screen reader
hears when the last record leaves the queue.

    import Klar.EmptyState as EmptyState
    import Klar.Icon as Icon
    import Klar.WorkQueue as WorkQueue

    nothingWaits : WorkQueue.Attribute record id msg
    nothingWaits =
        WorkQueue.emptyState
            [ EmptyState.icon Icon.checkCircle
            , EmptyState.title "Nothing waits for you"
            , EmptyState.description "New requests from your team show up here."
            ]

It is never drawn while the queue loads or has failed, nor for a search that matches
nothing ("No matches in loaded queue").

-}
emptyState : List (EmptyState.Attribute msg) -> Attribute record id msg
emptyState attributes =
    Attribute (\c -> { c | emptyState = attributes })


{-| Built-in text language, how the keys of `onKey` are shown and announced (PC or Mac
key caps; the keys fire with Ctrl or Cmd either way) and formatting of retained-data
timestamps. Defaults to `Settings.default`: English, a PC keyboard, explicitly UTC.
-}
settings : Settings -> Attribute record id msg
settings value =
    Attribute (\c -> { c | settings = value, locale = Settings.locale value })


{-| The steps the queue keeps for itself, in the notation of `Klar.Internal.Keys`.
-}
reservedSteps : List String
reservedSteps =
    [ "up", "down", "j", "k", "home", "end", "tab", "shift+tab", "space", "esc" ]


{-| Draws a named queue of uniquely identified records and the selected record's
detail. The stable region id from `init` is also a focus target for retry handlers.
-}
view :
    (Msg -> msg)
    -> List (Attribute record id msg)
    -> { label : String, items : Remote (List record), ids : Ids id, id : record -> id, title : record -> String, summary : record -> String, detail : record -> Html msg }
    -> State
    -> Html msg
view toMsg attributes data (State state) =
    let
        c =
            List.foldl (\(Attribute change) acc -> change acc)
                { searchable = False, selectable = False, onLoadMore = Nothing, loadingMore = False, total = Nothing, onRetry = Nothing, emptyState = [], locale = Locale.default, settings = Settings.default, meta = Nothing, assignee = Nothing, keys = [], shortcuts = Nothing }
                attributes

        reserved =
            if c.selectable then
                "x" :: reservedSteps

            else
                reservedSteps

        appKeys =
            KeyBindings.usable reserved c.keys

        keyShortcuts =
            KeyBindings.ariaKeyShortcuts { mac = Settings.platform c.settings == Settings.mac } reserved c.keys

        checkKey =
            Shortcut.char 'x'

        isDetailPane =
            state.pane == DetailPane

        pick en nb =
            Locale.pick c.locale { en = en, nb = nb }

        -- A total that can be true (not below the loaded count) and is reached hides
        -- "Load more"; any other total is ignored.
        validTotal loaded =
            c.total
                |> Maybe.andThen
                    (\count ->
                        if count >= loaded then
                            Just count

                        else
                            Nothing
                    )

        allLoaded loaded =
            validTotal loaded == Just loaded

        loadMore loaded =
            if allLoaded loaded then
                Nothing

            else
                c.onLoadMore

        -- Once the count is reached the button stays (the same element, so focus on
        -- it survives the page that completed the queue), unavailable and saying so.
        moreButton loaded =
            case c.onLoadMore of
                Just msg ->
                    Html.div [ Internal.cls [ "klar-workbench__more" ] ]
                        [ if allLoaded loaded then
                            Button.view [ Button.small, Button.ariaDisabled True ] (pick "All loaded" "Alt er lastet inn")

                          else
                            -- a page on its way: busy, so a second press cannot ask for it again
                            Button.view [ Button.small, Button.ariaDisabled False, Button.loading c.loadingMore, Button.onClick msg ] (pick "Load more" "Last flere")
                        ]

                Nothing ->
                    Html.text ""

        key record =
            Ids.toKey data.ids (data.id record)

        rowPart part record =
            partId state.id part (key record)

        factsOf record =
            case c.meta of
                Just facts ->
                    facts record

                Nothing ->
                    []

        -- a blank name is no assignee
        assigneeOf record =
            c.assignee
                |> Maybe.andThen (\person -> person record)
                |> Maybe.andThen Internal.nonEmpty

        searchText record =
            String.join " "
                (data.title record
                    :: data.summary record
                    :: List.map .text (factsOf record)
                    ++ (assigneeOf record |> Maybe.map List.singleton |> Maybe.withDefault [])
                )

        viewAssignee name =
            let
                assignedTo =
                    pick "Assigned to " "Tildelt " ++ name
            in
            Html.span [ Internal.cls [ "klar-work-queue__assignee" ], Attr.title assignedTo ]
                [ Avatar.view [ Avatar.size Small, Avatar.decorative ] name
                , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text assignedTo ]
                ]

        move record =
            toMsg (Move (key record))

        render records =
            let
                visible =
                    if c.searchable then
                        List.filter (\record -> Search.matches state.query (searchText record)) records

                    else
                        records

                isChecked record =
                    Set.member (key record) state.checked

                active =
                    records |> List.filter (key >> Just >> (==) state.selected) |> List.head

                selectedVisible =
                    List.any (key >> Just >> (==) state.selected) visible

                tabKey =
                    if selectedVisible then
                        state.selected

                    else
                        List.head visible |> Maybe.map key

                checkedShown =
                    List.length (List.filter isChecked visible)

                checkAll =
                    Checkbox.view
                        [ Checkbox.label
                            (if List.length visible == List.length records then
                                pick "Select all loaded" "Velg alle innlastede"

                             else
                                pick "Select all shown" "Velg alle viste"
                            )
                        , Checkbox.checked (checkedShown > 0 && checkedShown == List.length visible)
                        , Checkbox.indeterminate (checkedShown > 0 && checkedShown < List.length visible)
                        , Checkbox.onCheck (Check (List.map key visible) >> toMsg)
                        ]

                toggledText =
                    case state.toggled of
                        Just ( toggledKey, on ) ->
                            records
                                |> List.filter (\record -> key record == toggledKey)
                                |> List.head
                                |> Maybe.map
                                    (\record ->
                                        data.title record
                                            ++ (if on then
                                                    pick " checked" " krysset av"

                                                else
                                                    pick " unchecked" " ikke krysset av"
                                               )
                                    )
                                |> Maybe.withDefault ""

                        Nothing ->
                            ""

                indexed =
                    Array.fromList visible

                lastIndex =
                    Array.length indexed - 1

                at index =
                    Array.get index indexed

                row index record =
                    let
                        isSelected =
                            state.selected == Just (key record)

                        facts =
                            factsOf record

                        person =
                            assigneeOf record

                        saysChecked =
                            c.selectable && isChecked record

                        hasMeta =
                            not (List.isEmpty facts) || person /= Nothing

                        rowShortcuts =
                            [ ( "X", c.selectable ), ( keyShortcuts, isSelected && keyShortcuts /= "" ) ]
                                |> List.filter Tuple.second
                                |> List.map Tuple.first
                                |> String.join " "

                        appBindings =
                            if isSelected then
                                List.map (\{ step, binding } -> ( step, binding.onPress (data.id record) )) appKeys

                            else
                                []

                        bindings =
                            [ ( "down", at (min lastIndex (index + 1)) )
                            , ( "j", at (min lastIndex (index + 1)) )
                            , ( "up", at (max 0 (index - 1)) )
                            , ( "k", at (max 0 (index - 1)) )
                            , ( "home", List.head visible )
                            , ( "end", at lastIndex )
                            ]
                                |> List.filterMap (\( name, maybe ) -> Maybe.map (\target -> ( name, move target )) maybe)

                        onKeys =
                            Event.preventDefaultOn "keydown"
                                (KeyBindings.hear
                                    { recent = state.recentKeys, shortcuts = c.shortcuts, remember = KeysHeard >> toMsg, ignore = toMsg NoOp }
                                    { own = bindings
                                    , ownOnce =
                                        if c.selectable then
                                            [ ( "x", toMsg (ToggleChecked (key record)) ) ]

                                        else
                                            []
                                    , app = appBindings
                                    }
                                )
                    in
                    ( key record
                    , Html.li
                        [ Internal.classes [ ( "klar-work-queue__row--selectable", c.selectable ) ]
                        , Event.on "focusin" (Focus.hold (\element -> toMsg (RowFocused { key = key record, element = element, place = index })))
                        ]
                        [ if c.selectable then
                            -- not a tab stop (x checks the focused row); after a click on it
                            -- the row's keys work here too
                            Html.div [ Internal.cls [ "klar-work-queue__check" ], onKeys ]
                                [ Checkbox.view
                                    [ Checkbox.ariaLabel (data.title record)
                                    , Checkbox.id (rowPart "check" record)
                                    , Checkbox.checked (isChecked record)
                                    , Checkbox.onCheck (Check [ key record ] >> toMsg)
                                    , Checkbox.tabIndex -1
                                    ]
                                ]

                          else
                            Html.text ""
                        , Html.button
                            [ Attr.type_ "button"
                            , Attr.id (rowPart "item" record)
                            , Internal.classes
                                [ ( "klar-work-queue__item", True )
                                , ( "klar-work-queue__item--selected", isSelected )
                                , ( "klar-work-queue__item--meta", hasMeta )
                                ]
                            , Attr.tabindex
                                (if tabKey == Just (key record) then
                                    0

                                 else
                                    -1
                                )
                            , Internal.attrIf isSelected (Attr.attribute "aria-current" "true")
                            , Attr.attribute "aria-controls" (detailId state.id)
                            , Attr.attribute "aria-labelledby" (rowPart "title" record)
                            , Attr.attribute "aria-describedby"
                                ([ ( "checked", saysChecked ), ( "summary", True ), ( "meta", hasMeta ) ]
                                    |> List.filter Tuple.second
                                    |> List.map (\( part, _ ) -> rowPart part record)
                                    |> String.join " "
                                )
                            , Internal.attrIf (rowShortcuts /= "") (Attr.attribute "aria-keyshortcuts" rowShortcuts)
                            , Events.onClick (toMsg (Choose (key record)))
                            , onKeys
                            ]
                            [ Html.strong [ Attr.id (rowPart "title" record), Internal.cls [ "klar-work-queue__title" ] ] [ Html.text (data.title record) ]
                            , Html.span [ Attr.id (rowPart "summary" record), Internal.cls [ "klar-work-queue__summary" ] ] [ Html.text (data.summary record) ]
                            , if hasMeta then
                                Html.span [ Attr.id (rowPart "meta" record), Internal.cls [ "klar-work-queue__meta" ] ]
                                    (List.map viewFact facts ++ [ Internal.viewMaybe viewAssignee person ])

                              else
                                Html.text ""

                            -- the focus is on the row, not on its checkbox, so the row says it
                            , if saysChecked then
                                Html.span [ Attr.id (rowPart "checked" record), Internal.cls [ "klar-sr-only" ] ] [ Html.text (pick "Checked" "Avkrysset") ]

                              else
                                Html.text ""
                            ]
                        ]
                    )
            in
            Html.div []
                [ Html.div [ Internal.classes [ ( "klar-workbench__bar", True ), ( "klar-work-queue__bar--detail", isDetailPane ) ] ]
                    [ if c.searchable then
                        TextInput.view [ TextInput.id (state.id ++ "-search"), TextInput.label (pick "Search loaded queue" "Søk i innlastet kø"), TextInput.value state.query, TextInput.onInput (Search >> toMsg), TextInput.search, TextInput.settings (Settings.withLocale c.locale Settings.default) ]

                      else
                        Html.text ""
                    , Internal.viewIf c.selectable checkAll
                    , Internal.viewIf c.selectable
                        -- klar-live: verified a queue is selectable from its first view, and only the text changes
                        (Html.span [ Internal.cls [ "klar-sr-only" ], Attr.attribute "aria-live" "polite" ] [ Html.text toggledText ])
                    , Html.span [ Attr.attribute "role" "status" ]
                        [ Html.text
                            (Format.int c.locale (List.length visible)
                                ++ pick " of " " av "
                                ++ Format.int c.locale (List.length records)
                                ++ pick " loaded" " innlastet"
                                ++ (case validTotal (List.length records) of
                                        Just count ->
                                            " · " ++ Format.int c.locale count ++ pick " in queue" " i køen"

                                        Nothing ->
                                            ""
                                   )
                            )
                        ]
                    ]
                , case state.focused of
                    Just held ->
                        let
                            place =
                                List.indexedMap Tuple.pair visible
                                    |> List.filter (\( _, record ) -> key record == held.key)
                                    |> List.head
                                    |> Maybe.map Tuple.first
                        in
                        if place == Just held.place then
                            Html.text ""

                        else
                            Focus.recover held.element (RowMoved place >> toMsg)

                    Nothing ->
                        Html.text ""
                , Html.div [ Internal.classes [ ( "klar-work-queue__panes", True ), ( "klar-work-queue__panes--detail", isDetailPane ) ] ]
                    [ Html.div [ Internal.cls [ "klar-work-queue__list-pane" ] ]
                        [ if List.isEmpty visible then
                            Collection.empty (pick "No matches in loaded queue" "Ingen treff i innlastet kø")

                          else
                            Keyed.ul [ Internal.cls [ "klar-work-queue__list" ], Attr.attribute "aria-label" data.label, Event.on "focusout" (Focus.left (toMsg RowLeft)) ] (List.indexedMap row visible)
                        , Html.p [ Internal.cls [ "klar-work-queue__help" ] ]
                            (Html.text (pick "↑ ↓ or j/k to navigate · " "↑ ↓ eller j/k for å navigere · ")
                                :: Html.span [ Internal.cls [ "klar-work-queue__wide" ] ] [ Html.text (pick "Tab for details" "Tab for detaljer") ]
                                :: Html.span [ Internal.cls [ "klar-work-queue__narrow" ] ] [ Html.text (pick "Space for details" "Mellomrom for detaljer") ]
                                :: (if c.selectable then
                                        [ Html.text " · "
                                        , Kbd.view [ Kbd.settings c.settings, Kbd.inline ] checkKey
                                        , Html.text (pick " to check the row" " for å krysse av raden")
                                        ]

                                    else
                                        []
                                   )
                                ++ (if selectedVisible then
                                        List.concatMap
                                            (\{ binding } ->
                                                [ Html.text " · "
                                                , Kbd.view [ Kbd.settings c.settings, Kbd.inline ] binding.keys
                                                , Html.text (" " ++ binding.label)
                                                ]
                                            )
                                            appKeys

                                    else
                                        []
                                   )
                            )
                        , moreButton (List.length records)
                        ]
                    , Html.div [ Internal.cls [ "klar-work-queue__detail-pane" ] ]
                        [ Html.div [ Internal.cls [ "klar-work-queue__back" ] ]
                            [ Button.view [ Button.id (backId state.id), Button.ghost, Button.small, Button.icon Icon.arrowLeft, Button.onClick (toMsg Back) ]
                                (pick "Back to the list" "Tilbake til listen")
                            ]
                        , Html.section [ Attr.id (detailId state.id), Attr.tabindex 0, Attr.attribute "aria-label" (pick "Selected item" "Valgt post"), Internal.cls [ "klar-work-queue__detail" ] ]
                            [ case active of
                                Just record ->
                                    Keyed.node "div" [] [ ( key record, data.detail record ) ]

                                Nothing ->
                                    Collection.empty
                                        (if state.selected == Nothing then
                                            pick "Choose an item to review" "Velg en post å behandle"

                                         else
                                            pick "Selected item is no longer in the loaded queue" "Valgt post finnes ikke lenger i den innlastede køen"
                                        )
                            ]
                        ]
                    ]
                ]
    in
    Html.section [ Attr.id state.id, Attr.tabindex -1, Attr.attribute "aria-label" data.label, Internal.cls [ "klar-work-queue" ] ]
        (Collection.viewWith { locale = c.locale, settings = c.settings, onRetry = c.onRetry, onLoadMore = Nothing } (EmptyState.title (pick "Queue is empty" "Køen er tom") :: c.emptyState) data.items render
            -- an empty first page draws the queue's own Load more, busy while `loadingMore`, as under a list
            ++ [ if Remote.toMaybe data.items == Just [] && loadMore 0 /= Nothing then
                    moreButton 0

                 else
                    Html.text ""
               ]
        )


viewFact : { text : String, tone : Maybe Tone } -> Html msg
viewFact fact =
    case fact.tone of
        Just tone ->
            Badge.status tone fact.text

        Nothing ->
            Html.span [ Internal.cls [ "klar-work-queue__fact" ] ] [ Html.text fact.text ]
