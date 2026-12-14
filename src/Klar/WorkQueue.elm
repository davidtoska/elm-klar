module Klar.WorkQueue exposing
    ( view
    , State, init, Msg, update, selected, setSelected, query
    , Attribute, meta, onKey, searchable, onLoadMore, onRetry, settings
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
a severity, an amount, an age) with `meta`, and the selected row can take the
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
the list for the detail pane. Search matches loaded titles, summaries and `meta` texts,
preserves their order and does not erase the selection. A selected record missing
after a refresh is reported, never silently replaced with another record. The detail
pane is keyed by id, so native form state cannot leak between records. All remote
states, including retained empty data, are drawn. This queue renders the loaded page;
use paging for very large queues, or `Klar.Table` with virtual rows.

@docs view


# State

@docs State, init, Msg, update, selected, setSelected, query


# Attributes

@docs Attribute, meta, onKey, searchable, onLoadMore, onRetry, settings

-}

import Array
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Json.Decode as Decode exposing (Decoder)
import Klar.Badge as Badge
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Collection as Collection
import Klar.Internal.Event as Event
import Klar.Internal.Keys as Notation
import Klar.Kbd as Kbd
import Klar.Kbd.Aria as Aria
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote exposing (Remote)
import Klar.Search as Search
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.TextInput as TextInput
import Klar.Theme exposing (Tone)


{-| Queue-local selection and search text; no application records are kept here.
-}
type State
    = State { id : String, selected : Maybe String, query : String }


{-| Creates an unselected queue. The string is a DOM id unique on the page.
-}
init : String -> State
init id =
    State { id = id, selected = Nothing, query = "" }


{-| Internal queue interactions. Route them through `update`.
-}
type Msg
    = Choose String String
    | Search String
    | NoOp


{-| Applies selection and search changes and moves focus on keyboard navigation.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    case msg of
        Choose key focusId ->
            ( State { state | selected = Just key }, Internal.focus focusId NoOp )

        Search value ->
            ( State { state | query = value }, Cmd.none )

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
application's own, no search and no load-more action by default. `record` and `id` are
the application's types, as in `view`.
-}
type Attribute record id msg
    = Attribute (Config record id msg -> Config record id msg)


type alias Config record id msg =
    { searchable : Bool
    , onLoadMore : Maybe msg
    , onRetry : Maybe msg
    , locale : Locale
    , settings : Settings
    , meta : Maybe (record -> List { text : String, tone : Maybe Tone })
    , keys : List { keys : Shortcut.Keys, label : String, onPress : id -> msg }
    }


{-| Short facts at the end of every row, the ones the person scans the queue for:
an SLA state, a severity, an amount, an age. A fact with a tone is drawn as
[`Badge.status`](Klar-Badge#status) (a coloured dot and the text), one without as small
gray text with tabular digits, like [`ListItem.meta`](Klar-ListItem#meta).

    WorkQueue.meta
        (\order ->
            [ { text = "Overdue", tone = Just Danger }
            , { text = Money.format order.total, tone = Nothing }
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
finds).

These keys are not in [`Klar.ShortcutHelp`](Klar-ShortcutHelp) by themselves: give
them to `ShortcutHelp.extra` to list them there. For keys that act wherever the focus
is, use [`Klar.Shortcut`](Klar-Shortcut) with `selected`, and `Shortcut.conflicts` to
check them.

-}
onKey : List { keys : Shortcut.Keys, label : String, onPress : id -> msg } -> Attribute record id msg
onKey bindings =
    Attribute (\c -> { c | keys = bindings })


{-| Adds a search field for loaded titles, summaries and `meta` texts. Off by default.
-}
searchable : Attribute record id msg
searchable =
    Attribute (\c -> { c | searchable = True })


{-| Adds a load-more button. The application appends or replaces the loaded page.
-}
onLoadMore : msg -> Attribute record id msg
onLoadMore msg =
    Attribute (\c -> { c | onLoadMore = Just msg })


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


{-| The bindings of `onKey` that can fire, each with its one step: no sequences, no
reserved keys, and the first of two bindings for the same keys.
-}
usableKeys : List { keys : Shortcut.Keys, label : String, onPress : id -> msg } -> List { step : String, binding : { keys : Shortcut.Keys, label : String, onPress : id -> msg } }
usableKeys bindings =
    List.foldl
        (\binding acc ->
            case Notation.steps ((\(Notation.Keys notation) -> notation) binding.keys) of
                [ step ] ->
                    if step == "" || List.member step reservedSteps || List.any (\taken -> taken.step == step) acc then
                        acc

                    else
                        acc ++ [ { step = step, binding = binding } ]

                _ ->
                    acc
        )
        []
        bindings


{-| A `keydown` matched against steps like `Klar.Shortcut` matches it; a key of an
input method composition matches nothing.
-}
onSteps : List ( String, msg ) -> Html.Attribute msg
onSteps bindings =
    Event.preventDefaultOn "keydown"
        (Internal.composing
            |> Decode.andThen
                (\isComposing ->
                    if isComposing then
                        Decode.fail "a key of an input method composition"

                    else
                        press
                )
            |> Decode.andThen
                (\info ->
                    case firstBinding (Notation.pressed info) bindings of
                        Just msg ->
                            Decode.succeed ( msg, True )

                        Nothing ->
                            Decode.fail "unhandled key"
                )
        )


press : Decoder { key : String, code : String, ctrl : Bool, meta : Bool, alt : Bool, shift : Bool, mac : Bool }
press =
    Decode.map7 (\key code ctrl metaKey alt shift mac -> { key = key, code = code, ctrl = ctrl, meta = metaKey, alt = alt, shift = shift, mac = mac })
        (Decode.field "key" Decode.string)
        (Decode.oneOf [ Decode.field "code" Decode.string, Decode.succeed "" ])
        (Decode.field "ctrlKey" Decode.bool)
        (Decode.field "metaKey" Decode.bool)
        (Decode.field "altKey" Decode.bool)
        (Decode.field "shiftKey" Decode.bool)
        Notation.onMac


firstBinding : List String -> List ( String, msg ) -> Maybe msg
firstBinding steps bindings =
    case bindings of
        [] ->
            Nothing

        ( step, msg ) :: rest ->
            if List.member step steps then
                Just msg

            else
                firstBinding steps rest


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
                { searchable = False, onLoadMore = Nothing, onRetry = Nothing, locale = Locale.default, settings = Settings.default, meta = Nothing, keys = [] }
                attributes

        appKeys =
            usableKeys c.keys

        keyShortcuts =
            appKeys
                |> List.filterMap (\{ binding } -> Aria.keyShortcuts { mac = Settings.platform c.settings == Settings.mac } binding.keys)
                |> String.join " "

        pick en nb =
            Locale.pick c.locale { en = en, nb = nb }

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

        choose record =
            toMsg (Choose (key record) (itemId record))

        render records =
            let
                visible =
                    if c.searchable then
                        List.filter (\record -> Search.matches state.query (String.join " " (data.title record :: data.summary record :: List.map .text (factsOf record)))) records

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
                                , ( "klar-work-queue__item--meta", not (List.isEmpty facts) )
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
                                (if List.isEmpty facts then
                                    partId "summary" record

                                 else
                                    partId "summary" record ++ " " ++ partId "meta" record
                                )
                            , Internal.attrIf (isSelected && keyShortcuts /= "") (Attr.attribute "aria-keyshortcuts" keyShortcuts)
                            , Events.onClick (choose record)
                            , onSteps (bindings ++ ownKeys)
                            ]
                            [ Html.strong [ Attr.id (partId "title" record), Internal.cls [ "klar-work-queue__title" ] ] [ Html.text (data.title record) ]
                            , Html.span [ Attr.id (partId "summary" record), Internal.cls [ "klar-work-queue__summary" ] ] [ Html.text (data.summary record) ]
                            , if List.isEmpty facts then
                                Html.text ""

                              else
                                Html.span [ Attr.id (partId "meta" record), Internal.cls [ "klar-work-queue__meta" ] ]
                                    (List.map viewFact facts)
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
                    , Html.span [ Attr.attribute "role" "status" ] [ Html.text (Format.int c.locale (List.length visible) ++ pick " of " " av " ++ Format.int c.locale (List.length records) ++ pick " loaded" " innlastet") ]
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
                        , Collection.more c.locale c.onLoadMore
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
        (Collection.view { locale = c.locale, settings = c.settings, onRetry = c.onRetry, onLoadMore = c.onLoadMore } (pick "Queue is empty" "Køen er tom") data.items render)


viewFact : { text : String, tone : Maybe Tone } -> Html msg
viewFact fact =
    case fact.tone of
        Just tone ->
            Badge.status tone fact.text

        Nothing ->
            Html.span [ Internal.cls [ "klar-work-queue__fact" ] ] [ Html.text fact.text ]
