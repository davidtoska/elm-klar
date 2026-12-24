module Klar.WorkQueue exposing
    ( view
    , State, init, Msg, update, selected, setSelected, query
    , Attribute, meta, assignee, onKey, searchable, onLoadMore, loadingMore, totalCount, onRetry, settings
    )

{-| A keyboard-driven work list beside a detail pane, for processing one record
at a time without losing the surrounding queue.

Use when: a person works through cases, approvals or incoming orders one by one.
Do not use when: the main task is comparing rows and columns; use `Klar.Table`.
Quick path: `init`, `update`, `view`, `selected`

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
states, including retained empty data, are drawn.

**Opening a record.** Selecting a row already shows its `detail` beside the list,
so most queues need nothing more. When a record also has a page or a drawer of its
own, bind Enter with `onKey` (as above: it sends the selected record's id) and put
an "Open" button in `detail` for the mouse. That is the one way to open: the queue
has no `onOpen` of its own and no double click.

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

@docs State, init, Msg, update, selected, setSelected, query


# Attributes

@docs Attribute, meta, assignee, onKey, searchable, onLoadMore, loadingMore, totalCount, onRetry, settings

-}

import Array
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Collection as Collection
import Klar.Internal.Event as Event
import Klar.Internal.KeyBindings as KeyBindings
import Klar.Kbd as Kbd
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Search as Search
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.TextInput as TextInput
import Klar.Theme exposing (Size(..), Tone)


{-| Queue-local selection and search text; no application records are kept here.
-}
type State
    = State { id : String, selected : Maybe String, query : String, recentKeys : KeyBindings.Recent }


{-| Creates an unselected queue. The string is a DOM id unique on the page.
-}
init : String -> State
init id =
    State { id = id, selected = Nothing, query = "", recentKeys = KeyBindings.nothingRecent }


{-| Internal queue interactions. Route them through `update`.
-}
type Msg
    = Choose String String
    | Search String
    | KeysHeard KeyBindings.Recent
    | NoOp


{-| Applies selection and search changes and moves focus on keyboard navigation.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    case msg of
        Choose key focusId ->
            ( State { state | selected = Just key, recentKeys = KeyBindings.nothingRecent }, Internal.focus focusId NoOp )

        Search value ->
            ( State { state | query = value }, Cmd.none )

        KeysHeard recent ->
            ( State { state | recentKeys = recent }, Cmd.none )

        NoOp ->
            ( State state, Cmd.none )


{-| The selected application id, or `Nothing` before selection or for an unknown key.
It may refer to a record outside the loaded page; the view reports that separately.
-}
selected : Ids id -> State -> Maybe id
selected ids (State state) =
    state.selected |> Maybe.andThen (Ids.fromKey ids)


{-| Sets or clears selection without moving focus. Search is preserved.
-}
setSelected : Ids id -> Maybe id -> State -> State
setSelected ids value (State state) =
    State { state | selected = Maybe.map (Ids.toKey ids) value }


{-| Current search text. Initially empty; search is local to the loaded page.
-}
query : State -> String
query (State state) =
    state.query


{-| Queue settings; later attributes of a kind win. No meta, no keys of the
application's own, no search, no load-more action and no server count by default.
`record` and `id` are the application's types, as in `view`.
-}
type Attribute record id msg
    = Attribute (Config record id msg -> Config record id msg)


type alias Config record id msg =
    { searchable : Bool
    , onLoadMore : Maybe msg
    , loadingMore : Bool
    , total : Maybe Int
    , onRetry : Maybe msg
    , locale : Locale
    , settings : Settings
    , meta : Maybe (record -> List { text : String, tone : Maybe Tone })
    , assignee : Maybe (record -> Maybe String)
    , keys : List { keys : Shortcut.Keys, label : String, onPress : id -> msg }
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
search hides the selected one, they are not listed and do nothing.

Reserved, and ignored here: the up and down arrows, `j`, `k`, Home and End (moving
through the queue), Tab and Shift+Tab (leaving it), Space (selecting a row) and
Escape (left to a dialog or drawer around the queue, which closes on it). A
`Shortcut.sequence` of two or more keys is ignored too, and of two bindings for the
same keys the first wins. A bound key no longer does what the browser does with it,
so leave the browser's own keys alone (`mod (char 'c')` copies, `mod (char 'f')`
finds). Holding a key down sends its message once, as a `Shortcut` does.

**Shortcuts of two keys** (`Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'd' ]`)
go before a binding for their last key. When a character that the queue does not use (`g`)
was pressed on the row, a bound character (`d`, and `j` or `k`) within 1.2 seconds after
it is left to the page: `g d` runs the shortcut and not the row's `d`. After a pause, or on
its own, `d` is the row's key again. Bindings with Ctrl, Alt or Cmd and named keys (Enter)
always work. So a letter can be both a row's key and the end of a sequence, but not the
start of one: with `g` bound here the row takes it.

These keys are not in [`Klar.ShortcutHelp`](Klar-ShortcutHelp) by themselves: give
them to `ShortcutHelp.extra` to list them there. For keys that act wherever the focus
is, use [`Klar.Shortcut`](Klar-Shortcut) with `selected`, and `Shortcut.conflicts` to
check them.

-}
onKey : List { keys : Shortcut.Keys, label : String, onPress : id -> msg } -> Attribute record id msg
onKey bindings =
    Attribute (\c -> { c | keys = bindings })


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
                { searchable = False, onLoadMore = Nothing, loadingMore = False, total = Nothing, onRetry = Nothing, locale = Locale.default, settings = Settings.default, meta = Nothing, assignee = Nothing, keys = [] }
                attributes

        appKeys =
            KeyBindings.usable reservedSteps c.keys

        keyShortcuts =
            KeyBindings.ariaKeyShortcuts { mac = Settings.platform c.settings == Settings.mac } reservedSteps c.keys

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

        -- The part comes before the key, so no key can make one row's id another's.
        partId part record =
            state.id ++ "-" ++ part ++ "-" ++ Internal.percentEncode (key record)

        itemId =
            partId "item"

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

        choose record =
            toMsg (Choose (key record) (itemId record))

        render records =
            let
                visible =
                    if c.searchable then
                        List.filter (\record -> Search.matches state.query (searchText record)) records

                    else
                        records

                active =
                    records |> List.filter (key >> Just >> (==) state.selected) |> List.head

                selectedVisible =
                    List.any (key >> Just >> (==) state.selected) visible

                tabKey =
                    if selectedVisible then
                        state.selected

                    else
                        List.head visible |> Maybe.map key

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

                        hasMeta =
                            not (List.isEmpty facts) || person /= Nothing

                        ownKeys =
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
                                |> List.filterMap (\( name, maybe ) -> Maybe.map (\target -> ( name, choose target )) maybe)
                    in
                    ( key record
                    , Html.li []
                        [ Html.button
                            [ Attr.type_ "button"
                            , Attr.id (itemId record)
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
                            , Attr.attribute "aria-controls" (state.id ++ "-detail")
                            , Attr.attribute "aria-labelledby" (partId "title" record)
                            , Attr.attribute "aria-describedby"
                                (if hasMeta then
                                    partId "summary" record ++ " " ++ partId "meta" record

                                 else
                                    partId "summary" record
                                )
                            , Internal.attrIf (isSelected && keyShortcuts /= "") (Attr.attribute "aria-keyshortcuts" keyShortcuts)
                            , Events.onClick (choose record)
                            , Event.preventDefaultOn "keydown"
                                (KeyBindings.hear
                                    { recent = state.recentKeys, remember = KeysHeard >> toMsg, ignore = toMsg NoOp }
                                    { own = bindings, app = ownKeys }
                                )
                            ]
                            [ Html.strong [ Attr.id (partId "title" record), Internal.cls [ "klar-work-queue__title" ] ] [ Html.text (data.title record) ]
                            , Html.span [ Attr.id (partId "summary" record), Internal.cls [ "klar-work-queue__summary" ] ] [ Html.text (data.summary record) ]
                            , if hasMeta then
                                Html.span [ Attr.id (partId "meta" record), Internal.cls [ "klar-work-queue__meta" ] ]
                                    (List.map viewFact facts ++ [ Internal.viewMaybe viewAssignee person ])

                              else
                                Html.text ""
                            ]
                        ]
                    )
            in
            Html.div []
                [ Html.div [ Internal.cls [ "klar-workbench__bar" ] ]
                    [ if c.searchable then
                        TextInput.view [ TextInput.id (state.id ++ "-search"), TextInput.label (pick "Search loaded queue" "Søk i innlastet kø"), TextInput.value state.query, TextInput.onInput (Search >> toMsg), TextInput.search, TextInput.settings (Settings.withLocale c.locale Settings.default) ]

                      else
                        Html.text ""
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
                , Html.div [ Internal.cls [ "klar-work-queue__panes" ] ]
                    [ Html.div [ Internal.cls [ "klar-work-queue__list-pane" ] ]
                        [ if List.isEmpty visible then
                            Collection.empty (pick "No matches in loaded queue" "Ingen treff i innlastet kø")

                          else
                            Keyed.ul [ Internal.cls [ "klar-work-queue__list" ], Attr.attribute "aria-label" data.label ] (List.indexedMap row visible)
                        , Html.p [ Internal.cls [ "klar-work-queue__help" ] ]
                            (Html.text (pick "↑ ↓ or j/k to navigate · Tab for details" "↑ ↓ eller j/k for å navigere · Tab for detaljer")
                                :: (if selectedVisible then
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
                    , Html.section [ Attr.id (state.id ++ "-detail"), Attr.tabindex 0, Attr.attribute "aria-label" (pick "Selected item" "Valgt post"), Internal.cls [ "klar-work-queue__detail" ] ]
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
    in
    Html.section [ Attr.id state.id, Attr.tabindex -1, Attr.attribute "aria-label" data.label, Internal.cls [ "klar-work-queue" ] ]
        (Collection.view { locale = c.locale, settings = c.settings, onRetry = c.onRetry, onLoadMore = Nothing } (pick "Queue is empty" "Køen er tom") data.items render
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
