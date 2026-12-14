module Klar.CommandPalette exposing
    ( view
    , State, init, Msg, update
    , open, close, isOpen, openedFrom, query, setQuery
    , Item, item, withDescription, withIcon, withShortcut, withKeywords, withCommand, withId, withDisabled
    , argument
    , Section, section, remote, onRetry, withEmptyText
    , Attribute, sections, recent, placeholder, ariaLabel, emptyText, settings
    )

{-| A command palette: one search box, usually opened with `Ctrl K`, for commands
("New order", "Go to invoices") and for content ("Ada Lovelace"). Type to narrow
the list, use the arrow keys to move, `Enter` to run and `Escape` to close.

Use when: the application needs one search box for its commands and places, usually opened with Ctrl K.
Do not use when: the user chooses one value in a form (use `Klar.Select`) or searches inside a page (use `Klar.SearchInput`).
Quick path: `init`, `open`, `update`, `view`, `close`, `isOpen`

    import Klar.CommandPalette as CommandPalette
    import Klar.Icon as Icon
    import Klar.Shortcut as Shortcut

    -- model
    { palette : CommandPalette.State } -- CommandPalette.init "palette"

    -- the shortcut (see Klar.Shortcut)
    Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) "Navigation" "Open the command palette" OpenPalette
        |> Shortcut.inInputs

    -- update
    OpenPalette ->
        let
            ( palette, cmd ) =
                CommandPalette.open "" model.palette
        in
        ( { model | palette = palette, customerHits = Remote.NotAsked }, Cmd.map PaletteMsg cmd )

    PaletteMsg m ->
        let
            ( palette, cmd ) =
                CommandPalette.update m model.palette

            text =
                CommandPalette.query palette
        in
        if text /= CommandPalette.query model.palette then
            -- the query settled on a new text: ask the backend (see "Sections")
            ( { model
                | palette = palette
                , customerHits =
                    if text == "" then
                        Remote.NotAsked

                    else
                        Remote.Loading
              }
            , Cmd.batch
                [ Cmd.map PaletteMsg cmd
                , if text == "" then
                    Cmd.none

                  else
                    searchCustomers text
                ]
            )

        else
            ( { model | palette = palette }, Cmd.map PaletteMsg cmd )

    GotCustomers asked result ->
        -- an answer to a query that is no longer the palette's comes too late
        if asked == CommandPalette.query model.palette then
            ( { model | customerHits = Remote.fromResult (Result.map (List.map customerItem) result) }, Cmd.none )

        else
            ( model, Cmd.none )

    -- view
    CommandPalette.view PaletteMsg
        [ CommandPalette.sections
            [ CommandPalette.section "Navigation"
                [ CommandPalette.item "Go to orders" (GoTo Orders)
                    |> CommandPalette.withIcon Icon.table
                    |> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'o' ])
                , CommandPalette.item "New order" NewOrder
                    |> CommandPalette.withIcon Icon.plus
                    |> CommandPalette.withKeywords [ "create", "add" ]
                ]
            , CommandPalette.remote "Customers" model.customerHits
                |> CommandPalette.onRetry RetryCustomers
            ]
        , CommandPalette.recent model.recentItems
        , CommandPalette.settings model.settings -- the keyboard for the key caps, the zone
        ]
        model.palette

Picking an item closes the palette, gives focus back to its opener and sends the
item's own message (a message that moves focus, such as one that opens a drawer,
wins). `Escape` and a click outside close it without running anything. The palette is a modal
dialog: `view` returns an [`Overlay`](Klar-Overlay#Overlay), and while it is open
the page behind it is inert.
Pressing the shortcut again while the palette is open starts over with an empty
query; call `close` instead if you want the shortcut to toggle.

**Keyboard and screen readers**: the search box keeps focus, also when the user
clicks the frame of the palette, and takes it back if the focused element goes
away. `ArrowDown` and `ArrowUp` move the highlight (and wrap around),
`PageDown` and `PageUp` move six items, `Enter` runs the highlighted item. The
`Enter` that confirms the text of an input method (Japanese, Chinese) runs
nothing. The highlighted item is the `aria-activedescendant` of the search box,
which is a combobox, and a polite live region announces the number of results.
Focus cannot leave the palette: `Tab` only moves between the search box and the
"Try again" button of a failed section. `Escape` gives focus back to the `opener`
given to `open`, or, with `""`, to the element that had it before the palette
opened (if it has an id), otherwise to the start of the page. The shortcut of an item is drawn by [Klar.Kbd](Klar-Kbd) for the
keyboard of `settings` (Ctrl on a PC, ⌘ on a Mac) and read out as a phrase ("Control plus
K").

**Text**: the built-in text (placeholder, headings, hints, the announcement of
the number of results) follows the language of `settings`, which is English by default. The labels
of items and sections are yours.


# View

@docs view


# State

@docs State, init, Msg, update


# Opening, closing and the query

@docs open, close, isOpen, openedFrom, query, setQuery


# Items

An item is a command or a piece of content: a label, the message to send when it
is picked and, if you like, an icon, a description, the keys of its shortcut and
extra words it is found by. The palette keeps track of the highlighted item by
identity, so a result that arrives above it does not move the highlight. Give
items with identical labels a `withId`.

@docs Item, item, withDescription, withIcon, withShortcut, withKeywords, withCommand, withId, withDisabled


## Command words

A palette often has a section that searches the backend next to the commands:
the user types "go to order 1001" and the section should ask for "1001", not for
the words of the command. Declare the words on the item with `withCommand` and ask
`argument` for what follows them. The item stays in the list while its words are
followed by an argument (without `withCommand` no item matches "go to order
1001", as "1001" is nowhere in "Go to order").

@docs argument


# Sections

A section is a titled group of items. There are two kinds.

`section` takes items that you know in advance, such as the commands of the
application. The palette filters and ranks them with
[Klar.Search](Klar-Search) as the user types: case, diacritics and word order do
not matter, and every word has to match somewhere ("ne ord" finds "New order").
Sections without matches disappear. With an empty query everything is listed,
preceded by `recent` if you gave any.

`remote` takes a `Remote (List Item)` ([Klar.Remote](Klar-Remote)) that the
application fills, for example with the result of a search in the backend. The
palette shows a skeleton while it is `Loading`, a short failure message when it
is `Failed` (with a "Try again" button if the section has an `onRetry` and the
problem can be retried), "No results" when it is `Loaded []` (see
`withEmptyText`). A section that is `NotAsked` shows the skeleton while the user
is typing (the request is about to start), so the palette never says "No
results" before the answer is there, and is left out once the typing has paused:
that is how the application says there is nothing to ask for this text. Data
that is `Kept` stays in the list, empty or not: dimmed and busy while it is
refreshed (`Remote.refresh`), and with "Old data from 14:05" next to the title
of the section when the last refresh failed. The items of a remote section are
not filtered again: the backend already did that.

The search is the wiring at the top of this page, and it needs **no debounce and
no ticket of your own**. `query` waits for a pause of 300 ms in the typing (an
empty text comes at once), so ask the backend whenever `query` changes from
before `update` to after it. Send the text with the request and drop an answer
whose text is no longer `CommandPalette.query model.palette`: it answers an old
question. `query` is `""` while the palette is closed, so an answer that arrives
after the palette closed is dropped too. Set the section to `NotAsked` when you
`open` the palette, so the results of the last opening do not show under the new
empty query. For a text that is too short to search for, or a command that has no
argument yet ("go to order"), set the section to `NotAsked` and send nothing: the
section goes away when the typing pauses.

@docs Section, section, remote, onRetry, withEmptyText


# Attributes

@docs Attribute, sections, recent, placeholder, ariaLabel, emptyText, settings

-}

import Browser.Dom as Dom
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode exposing (Decoder)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness
import Klar.Kbd as Kbd
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Problem, Remote(..))
import Klar.Search as Search
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Skeleton as Skeleton
import Process
import Task



-- STATE


{-| The state of the palette: whether it is open, what the user has typed, which
item is highlighted and where focus goes back to. Make one with `init`, keep it
in your model and pass it to `view` and `update`.
-}
type State
    = State
        { id : String
        , open : Bool

        -- what is in the search box
        , query : String

        -- the text `query` reports: the box, trimmed, after a pause in the typing
        , searched : String

        -- the number of the last pause that was waited for
        , wait : Int
        , active : Maybe String
        , opener : String
        }


{-| A closed palette. The `String` is the DOM id of the palette and must be
unique on the page; the ids of its parts (search box, list ...) start with it.

    CommandPalette.init "palette"

-}
init : String -> State
init id =
    State { id = id, open = False, query = "", searched = "", wait = 0, active = Nothing, opener = "" }


{-| Is the palette open? The page is made inert by the overlay `view` returns;
this is for your own logic (a shortcut that toggles the palette, say).
-}
isOpen : State -> Bool
isOpen (State state) =
    state.open


{-| What the user has typed, trimmed, once the typing pauses for 300 ms: the text
to search the backend for. Compare it before and after `update` and ask when it
changes; write no debounce of your own. An emptied box, `setQuery` and `open`
change it at once, and it is `""` while the palette is closed. The sections made
with `section` filter as the user types and do not wait.
-}
query : State -> String
query (State state) =
    state.searched


{-| The DOM id of the element the palette was opened from: the `opener` given to
`open`, or the element that had focus. It is `""` if there is none. `Escape`
gives focus back to it. Pass it as the opener of a dialog that an item opens:
the palette is gone by then, and the dialog should return to where the user was.
-}
openedFrom : State -> String
openedFrom (State state) =
    state.opener


{-| Replaces the query and clears the highlight, for example to open the palette
with a prefix. `query` reports it at once, without the pause, so ask the backend
for it in the same update (a remote section left `NotAsked` is not shown). It
does not open the palette and does nothing to a closed one (`open` starts with
an empty query), so call it after `open`.

    CommandPalette.open "" model.palette
        |> Tuple.mapFirst (CommandPalette.setQuery "customer ")

-}
setQuery : String -> State -> State
setQuery text ((State state) as current) =
    if state.open then
        State { state | query = text, searched = String.trim text, wait = state.wait + 1, active = Nothing }

    else
        current


{-| A message from the palette. Wrap it in one of your own messages and pass it to
`update`.
-}
type Msg
    = Input String
    | Settle Int
    | Highlight Reveal
    | Hover String
    | Close
    | Picked
    | ClearQuery
    | CameFrom String
    | FocusRetry
    | FocusInput
    | Noop


{-| The highlighted entry and the part of the list that must be visible.
-}
type alias Reveal =
    { key : String
    , top : Int
    , bottom : Int
    }


{-| Handles typing, the pause before `query` changes, the highlight, closing and
scrolling. The command moves focus, scrolls the list and waits for the pause, so
map it with `Cmd.map`. Compare `query` before and after to start searches.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg ((State state) as current) =
    case msg of
        Input text ->
            let
                trimmed =
                    String.trim text
            in
            if trimmed == "" || trimmed == state.searched then
                -- nothing to wait for: an empty box is reported at once
                ( State { state | query = text, searched = trimmed, wait = state.wait + 1, active = Nothing }
                , scrollList (listId state.id) 0
                )

            else
                ( State { state | query = text, wait = state.wait + 1, active = Nothing }
                , Cmd.batch
                    [ scrollList (listId state.id) 0
                    , Process.sleep searchWait |> Task.perform (\_ -> Settle (state.wait + 1))
                    ]
                )

        Settle ticket ->
            if ticket == state.wait && state.open then
                ( State { state | searched = String.trim state.query }, Cmd.none )

            else
                ( current, Cmd.none )

        Highlight reveal ->
            ( State { state | active = Just reveal.key }
            , revealRange (listId state.id) reveal.top reveal.bottom
            )

        Hover key ->
            ( if state.active == Just key then
                current

              else
                State { state | active = Just key }
            , Cmd.none
            )

        Close ->
            close current

        Picked ->
            -- Closes like `Escape`, before the item's own message is handled (see
            -- `viewEntry`): focus goes back to the opener unless that message
            -- moves it somewhere else.
            close current

        ClearQuery ->
            ( State { state | query = "", searched = "", wait = state.wait + 1, active = Nothing }
            , Cmd.batch [ Internal.focus (inputId state.id) Noop, scrollList (listId state.id) 0 ]
            )

        CameFrom id ->
            -- The search box got focus from this element (outside the palette):
            -- that is where `Escape` gives it back, unless `open` was told.
            if state.opener == "" && id /= "" && not (String.startsWith (state.id ++ "-") id) then
                ( State { state | opener = id }, Cmd.none )

            else
                ( current, Cmd.none )

        FocusRetry ->
            ( current, Internal.focus (retryId state.id) Noop )

        FocusInput ->
            ( current, Internal.focus (inputId state.id) Noop )

        Noop ->
            ( current, Cmd.none )


{-| Opens the palette with an empty query and focuses the search box.

`opener` is the DOM id of the element that gets focus back when the palette
closes: with `Escape`, a click outside, `close`, or when an item is picked (unless
the item's own message moves focus elsewhere, by opening a drawer say). Give the
id of the button that opened the palette:

    -- view: the button has an id
    Button.view [ Button.id "search-button", Button.onClick OpenPalette ] "Search"

    -- update
    OpenPalette ->
        let
            ( palette, cmd ) =
                CommandPalette.open "search-button" model.palette
        in
        ( { model | palette = palette }, Cmd.map PaletteMsg cmd )

Give `""` when the palette was opened with a keyboard shortcut: focus then goes
back to the element that had focus when the palette opened, if that element has
an id, and otherwise to the start of the page. Opening a palette that is already
open with `""` keeps the opener it had. `openedFrom` reads the opener back.

-}
open : String -> State -> ( State, Cmd Msg )
open opener (State state) =
    ( State
        { state
            | open = True
            , query = ""
            , searched = ""
            , wait = state.wait + 1
            , active = Nothing
            , opener =
                if state.open && opener == "" then
                    state.opener

                else
                    opener
        }
    , Internal.focus (inputId state.id) Noop
    )


{-| Closes the palette without running anything and returns focus to its opener
(see `openedFrom`). Picking an item closes the palette by itself. The query is
emptied, so `query` is `""` while the palette is closed.
-}
close : State -> ( State, Cmd Msg )
close (State state) =
    ( State { state | open = False, query = "", searched = "", wait = state.wait + 1, active = Nothing }
    , if state.open then
        Internal.focusFirst (List.filter ((/=) "") [ state.opener ] ++ [ Internal.pageStartId ]) Noop

      else
        Cmd.none
    )


{-| How long the typing must pause before `query` reports the text, in
milliseconds (the same as `Select.query` with `serverSearch`).
-}
searchWait : Float
searchWait =
    300


inputId : String -> String
inputId id =
    id ++ "-input"


listboxId : String -> String
listboxId id =
    id ++ "-listbox"


listId : String -> String
listId id =
    id ++ "-list"


retryId : String -> String
retryId id =
    id ++ "-retry"


optionId : String -> Int -> String
optionId id index =
    id ++ "-option-" ++ String.fromInt index


scrollList : String -> Float -> Cmd Msg
scrollList id y =
    Dom.setViewportOf id 0 y
        |> Task.attempt (\_ -> Noop)


{-| Scroll the list just enough to show the range `top` to `bottom`.
-}
revealRange : String -> Int -> Int -> Cmd Msg
revealRange id top bottom =
    Dom.getViewportOf id
        |> Task.andThen
            (\found ->
                let
                    current =
                        found.viewport.y

                    next =
                        if toFloat top < current then
                            toFloat top

                        else if toFloat bottom > current + found.viewport.height then
                            toFloat bottom - found.viewport.height

                        else
                            current
                in
                if next == current then
                    Task.succeed ()

                else
                    Dom.setViewportOf id 0 next
            )
        |> Task.attempt (\_ -> Noop)



-- ITEMS


{-| One entry of the palette: a command or a piece of content, with the message
it sends when picked. Make one with `item` and add details with the `with...`
functions.
-}
type Item msg
    = Item (ItemData msg)


type alias ItemData msg =
    { id : Maybe String
    , label : String
    , description : Maybe String
    , icon : Maybe Icon
    , shortcut : Maybe Shortcut.Keys
    , keywords : List String
    , commands : List String
    , disabled : Maybe String
    , onSelect : msg
    }


{-| A command or a piece of content. The first argument is the label that is
shown and searched, the second the message that is sent when the item is picked.

    CommandPalette.item "New order" NewOrder

-}
item : String -> msg -> Item msg
item text msg =
    Item
        { id = Nothing
        , label = text
        , description = Nothing
        , icon = Nothing
        , shortcut = Nothing
        , keywords = []
        , commands = []
        , disabled = Nothing
        , onSelect = msg
        }


{-| A second, quieter line of text after the label. It is searched too.

    CommandPalette.item "Order A-1001" (GoToOrder "A-1001")
        |> CommandPalette.withDescription "Ada Lovelace, 2026-10-20"

-}
withDescription : String -> Item msg -> Item msg
withDescription text =
    mapItem (\data -> { data | description = Just text })


{-| An icon before the label.
-}
withIcon : Icon -> Item msg -> Item msg
withIcon value =
    mapItem (\data -> { data | icon = Just value })


{-| The shortcut of the command, shown as key caps at the right (drawn by
[Klar.Kbd](Klar-Kbd) for the keyboard of `settings`). Write it in the keys of
[Klar.Shortcut](Klar-Shortcut): `mod (char 'k')`, `char '?'`. It is only a
hint: the palette does not listen for the keys, a `Shortcut` in your list does.
-}
withShortcut : Shortcut.Keys -> Item msg -> Item msg
withShortcut keys =
    mapItem (\data -> { data | shortcut = Just keys })


{-| Extra words the item is found by, without showing them. A match on a
keyword ranks below a match on the label. Called twice, the words add up (as
with `withCommand`).

    CommandPalette.item "New order" NewOrder
        |> CommandPalette.withKeywords [ "create", "add" ]

-}
withKeywords : List String -> Item msg -> Item msg
withKeywords words =
    mapItem (\data -> { data | keywords = data.keywords ++ words })


{-| The words that call the item, for an item that takes an argument: "go to
order" in "go to order 1001". The item matches while the query starts with these
words (any case, any accents), also after an argument has been typed. Use
`argument` to get the part of the query after the words. An item can have several
commands (one for each language, say); the words are not shown.

    CommandPalette.item "Go to order ..." (GoTo Orders)
        |> CommandPalette.withCommand "go to order"

-}
withCommand : String -> Item msg -> Item msg
withCommand words =
    mapItem (\data -> { data | commands = words :: data.commands })


{-| The `query` without the command words of the items that are called by them,
for the request to the backend. When the query starts with the `withCommand`
words of one of the items (the longest wins), the rest of the query is returned,
trimmed; otherwise the whole query. Like `query` it waits for a pause in the
typing, so compare `query` to know when to ask. Give it the same items as the
view, so a function that makes them can be shared.

    CommandPalette.argument [ goToOrder ] palette -- "1001", for "Go to order 1001"

-}
argument : List (Item msg) -> State -> String
argument items (State state) =
    let
        words =
            state.searched

        normalized =
            Search.normalize words

        rests =
            items
                |> List.concatMap (\(Item data) -> data.commands)
                |> List.filterMap (commandRest normalized)
    in
    case List.sortBy String.length rests of
        shortest :: _ ->
            -- The lengths are of the rest: the shortest rest is the longest command.
            String.trim (String.right (String.length shortest) words)

        [] ->
            words


{-| What is left of the normalized query after the command, when the query starts
with the command followed by a space or nothing.
-}
commandRest : String -> String -> Maybe String
commandRest normalizedQuery command =
    let
        start =
            String.trim (Search.normalize command)
    in
    if start == "" then
        Nothing

    else if normalizedQuery == start then
        Just ""

    else if String.startsWith (start ++ " ") normalizedQuery then
        Just (String.dropLeft (String.length start) normalizedQuery)

    else
        Nothing


{-| A stable identity, for items with the same label (two customers called "Ada
Lovelace"). It keeps the highlight on the right item when the results change.
-}
withId : String -> Item msg -> Item msg
withId value =
    mapItem (\data -> { data | id = Just value })


{-| An item that cannot run now, with the reason in place of its description:
the user still finds the command and learns why it is not there yet. The arrow
keys skip it, `Enter` and a click do nothing, and a screen reader hears it as
unavailable (`aria-disabled`).

    CommandPalette.item "Export the selection" ExportSelection
        |> CommandPalette.withDisabled "Select some rows first"

-}
withDisabled : String -> Item msg -> Item msg
withDisabled reason =
    mapItem (\data -> { data | disabled = Just reason })


isEnabled : Item msg -> Bool
isEnabled (Item data) =
    data.disabled == Nothing


mapItem : (ItemData msg -> ItemData msg) -> Item msg -> Item msg
mapItem change (Item data) =
    Item (change data)



-- SECTIONS


{-| A titled group of items. Make one with `section` (items the palette filters
itself) or `remote` (items the application provides).
-}
type Section msg
    = StaticSection String (List (Item msg))
    | RemoteSection
        { title : String
        , remote : Remote (List (Item msg))
        , onRetry : Maybe msg
        , emptyText : Maybe String
        }


{-| A titled group of items that the palette filters and ranks itself as the
user types. The section is left out while no item matches.

    CommandPalette.section "Navigation" [ goToOrders, goToInvoices ]

-}
section : String -> List (Item msg) -> Section msg
section title items =
    StaticSection title items


{-| A titled group of items that the application provides, for example the result
of a search in the backend. It is not filtered again. Pair it with `onRetry`
and `withEmptyText`.

    CommandPalette.remote "Customers" model.customerHits
        |> CommandPalette.onRetry SearchCustomers

-}
remote : String -> Remote (List (Item msg)) -> Section msg
remote title data =
    RemoteSection { title = title, remote = data, onRetry = Nothing, emptyText = Nothing }


{-| The message that the "Try again" button of a failed remote section sends. The
button is only shown for a problem that is worth retrying (see
`Remote.isRetryable`). Does nothing to a section made with `section`.
-}
onRetry : msg -> Section msg -> Section msg
onRetry msg found =
    case found of
        RemoteSection data ->
            RemoteSection { data | onRetry = Just msg }

        other ->
            other


{-| What a remote section says when it has no items, for example "No customers
found". The default is the palette's `emptyText`, "No results". Does nothing to a
section made with `section`.

    CommandPalette.remote "Customers" model.customerHits
        |> CommandPalette.withEmptyText "No customers found"

-}
withEmptyText : String -> Section msg -> Section msg
withEmptyText text found =
    case found of
        RemoteSection data ->
            RemoteSection { data | emptyText = Just text }

        other ->
            other



-- ATTRIBUTES


{-| A setting of the palette. Make them with the functions below and pass a list
to `view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type alias Config msg =
    { sections : List (Section msg)
    , recent : List (Item msg)
    , placeholder : Maybe String
    , label : Maybe String
    , emptyText : Maybe String
    , locale : Locale
    , settings : Settings
    }


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { sections = []
        , recent = []
        , placeholder = Nothing
        , label = Nothing
        , emptyText = Nothing
        , locale = Locale.default
        , settings = Settings.default
        }
        attributes


{-| The sections, in the order they are shown. The default is none.
-}
sections : List (Section msg) -> Attribute msg
sections value =
    Attribute (\config -> { config | sections = value })


{-| Items shown first, under the heading "Recent", while the query is empty:
the commands the user ran last, for example. The default is none.
-}
recent : List (Item msg) -> Attribute msg
recent value =
    Attribute (\config -> { config | recent = value })


{-| The hint in the empty search box. The default is "Search commands and
content ...".
-}
placeholder : String -> Attribute msg
placeholder value =
    Attribute (\config -> { config | placeholder = Just value })


{-| The accessible name of the dialog and of its list, which only a screen reader
hears. The default is "Command palette".
-}
ariaLabel : String -> Attribute msg
ariaLabel value =
    Attribute (\config -> { config | label = Just value })


{-| The text shown when nothing matches at all, and what an empty remote section
says unless it has a `withEmptyText` of its own. The default is "No results".
-}
emptyText : String -> Attribute msg
emptyText value =
    Attribute (\config -> { config | emptyText = Just value })


{-| The settings of the application (`Klar.Settings`): the language of the built-in text (`Settings.withLocale`; English without it, see
[Klar.Locale](Klar-Locale)), the keyboard the shortcuts of
the items are written for (`Settings.withPlatform`: Ctrl on a PC, the default, or ⌘ on
a Mac; [Klar.Shortcut](Klar-Shortcut) finds a Mac by itself, a view cannot, so without
it a Mac user reads "Ctrl K" for a shortcut that fires on ⌘ K) and the time zone of
the time in "Old data from 14:05" (UTC, ending in "UTC", until it is given).

    CommandPalette.settings model.settings

-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | settings = given, locale = Settings.locale given })



-- LAYOUT (heights in px; they must match overlay.css)


resultsPadding : Int
resultsPadding =
    4


headingHeight : Int
headingHeight =
    28


itemHeight : Int
itemHeight =
    36


noticeHeight : Int
noticeHeight =
    40


{-| A section as it is drawn: `busy` while its items are being refreshed (or the
query has not settled yet), `old` with "Old data from 14:05" when the last
refresh failed.
-}
type alias Block msg =
    { key : String
    , title : String
    , busy : Bool
    , old : Maybe String
    , body : List (Body msg)
    }


type Body msg
    = EntryBody (Item msg) String
    | LoadingBody
    | FailureBody Problem String (Maybe msg)
    | EmptyBody String


type alias PlacedBlock msg =
    { id : String
    , title : String
    , busy : Bool
    , old : Maybe String
    , rows : List (PlacedRow msg)
    }


type PlacedRow msg
    = EntryRow (Placed msg)
    | LoadingRow
    | FailureRow Problem String (Maybe msg)
    | EmptyRow String


type alias Placed msg =
    { key : String
    , index : Int
    , item : Item msg
    , top : Int
    , revealTop : Int
    }


texts : Locale -> { placeholder : String, label : String, noResults : String, recent : String, retry : String, clear : String, navigate : String, select : String, close : String, searching : String }
texts language =
    { placeholder = Locale.pick language { nb = "Søk etter kommandoer og innhold ...", en = "Search commands and content ..." }
    , label = Locale.pick language { nb = "Kommandopalett", en = "Command palette" }
    , noResults = Locale.pick language { nb = "Ingen treff", en = "No results" }
    , recent = Locale.pick language { nb = "Nylig brukt", en = "Recent" }
    , retry = Locale.pick language { nb = "Prøv igjen", en = "Try again" }
    , clear = Locale.pick language { nb = "Tøm søket", en = "Clear search" }
    , navigate = Locale.pick language { nb = "Naviger", en = "Navigate" }
    , select = Locale.pick language { nb = "Velg", en = "Select" }
    , close = Locale.pick language { nb = "Lukk", en = "Close" }
    , searching = Locale.pick language { nb = "Søker ...", en = "Searching ..." }
    }


{-| The groups to show for this query: static sections filtered and ranked,
remote sections as the application gave them. `settled` is false while the
typing has not paused yet: the remote sections still show the answer to the
last query, so they are drawn busy.
-}
buildBlocks : Config msg -> String -> Bool -> List (Block msg)
buildBlocks config text settled =
    let
        words =
            String.trim text

        language =
            texts config.locale

        recentBlock =
            if words == "" && not (List.isEmpty config.recent) then
                [ { key = "recent", title = language.recent, busy = False, old = Nothing, body = keyedBody "recent" config.recent } ]

            else
                []

        blockFor index found =
            let
                key =
                    "s" ++ String.fromInt index

                block title body =
                    { key = key, title = title, busy = False, old = Nothing, body = body }
            in
            case found of
                StaticSection title items ->
                    let
                        matching =
                            rankItems words items
                    in
                    if List.isEmpty matching then
                        []

                    else
                        [ block title (keyedBody key matching) ]

                RemoteSection data ->
                    let
                        ( current, freshness ) =
                            Freshness.settle data.remote

                        loadingRows =
                            [ LoadingBody, LoadingBody, LoadingBody ]

                        -- refreshed, or with "Old data" after a failed refresh
                        withFreshness body =
                            { key = key
                            , title = data.title
                            , busy = Freshness.busy freshness || not settled
                            , old =
                                case freshness of
                                    Freshness.Stale old ->
                                        Just (Freshness.text config.locale config.settings old.at)

                                    _ ->
                                        Nothing
                            , body = body
                            }
                    in
                    case current of
                        NotAsked ->
                            if words == "" || settled then
                                -- Nothing was asked for this query: the
                                -- application found it too short, or it is a
                                -- command still waiting for its argument.
                                []

                            else
                                -- the typing has not paused yet: the request is
                                -- about to start
                                [ block data.title loadingRows ]

                        Loading ->
                            [ block data.title loadingRows ]

                        Failed problem ->
                            [ block data.title [ FailureBody problem (Remote.title config.locale problem) data.onRetry ] ]

                        Loaded [] ->
                            [ withFreshness [ EmptyBody (Maybe.withDefault (Maybe.withDefault language.noResults config.emptyText) data.emptyText) ] ]

                        Loaded items ->
                            [ withFreshness (keyedBody key items) ]

                        -- `settle` has turned a `Kept` into `Loaded`
                        Kept _ ->
                            []
    in
    recentBlock ++ List.concat (List.indexedMap blockFor config.sections)


{-| Give every item a key that is unique within the palette, also when labels
repeat.
-}
keyedBody : String -> List (Item msg) -> List (Body msg)
keyedBody sectionKey items =
    items
        |> List.foldl
            (\((Item data) as entry) ( seen, collected ) ->
                let
                    base =
                        Maybe.withDefault data.label data.id

                    times =
                        Dict.get base seen |> Maybe.withDefault 0
                in
                ( Dict.insert base (times + 1) seen
                , EntryBody entry (sectionKey ++ "|" ++ base ++ "|" ++ String.fromInt times) :: collected
                )
            )
            ( Dict.empty, [] )
        |> Tuple.second
        |> List.reverse


rankItems : String -> List (Item msg) -> List (Item msg)
rankItems words items =
    if words == "" then
        items

    else
        items
            |> List.filterMap (\entry -> Maybe.map (\points -> ( points, entry )) (scoreItem words entry))
            |> List.sortBy Tuple.first
            |> List.map Tuple.second


scoreItem : String -> Item msg -> Maybe Int
scoreItem words (Item data) =
    let
        calledBy =
            List.any (\command -> commandRest (Search.normalize words) command /= Nothing) data.commands

        byLabel =
            Search.score words data.label

        everything =
            String.join " " (data.label :: Maybe.withDefault "" data.description :: data.keywords)

        byAll =
            Search.score words everything |> Maybe.map (\points -> points + 4)
    in
    if calledBy then
        Just 0

    else
        case ( byLabel, byAll ) of
            ( Just a, Just b ) ->
                Just (min a b)

            ( Just a, Nothing ) ->
                Just a

            ( Nothing, other ) ->
                other


{-| Number the entries and compute where each row sits in the scrolling
list, so the keyboard can keep the highlighted entry in view.
-}
place : String -> List (Block msg) -> ( List (PlacedBlock msg), List (Placed msg) )
place paletteId blocks =
    let
        placeBlock block done =
            let
                revealHeading =
                    if done.y <= resultsPadding then
                        0

                    else
                        done.y

                placeRow body cursor =
                    case body of
                        EntryBody entry key ->
                            let
                                placed =
                                    { key = key
                                    , index = cursor.index
                                    , item = entry
                                    , top = cursor.y
                                    , revealTop =
                                        if List.isEmpty cursor.rows then
                                            revealHeading

                                        else
                                            cursor.y
                                    }
                            in
                            { y = cursor.y + itemHeight
                            , index = cursor.index + 1
                            , rows = EntryRow placed :: cursor.rows
                            , entries = placed :: cursor.entries
                            }

                        LoadingBody ->
                            { cursor | y = cursor.y + itemHeight, rows = LoadingRow :: cursor.rows }

                        FailureBody problem title retry ->
                            { cursor | y = cursor.y + noticeHeight, rows = FailureRow problem title retry :: cursor.rows }

                        EmptyBody text ->
                            { cursor | y = cursor.y + noticeHeight, rows = EmptyRow text :: cursor.rows }

                finished =
                    List.foldl placeRow
                        { y = done.y + headingHeight, index = done.index, rows = [], entries = [] }
                        block.body
            in
            { y = finished.y
            , index = finished.index
            , blocks =
                { id = paletteId ++ "-group-" ++ block.key
                , title = block.title
                , busy = block.busy
                , old = block.old
                , rows = List.reverse finished.rows
                }
                    :: done.blocks
            , entries = finished.entries ++ done.entries
            }

        result =
            List.foldl placeBlock { y = resultsPadding, index = 0, blocks = [], entries = [] } blocks
    in
    ( List.reverse result.blocks, List.reverse result.entries )



-- VIEW


{-| The palette, centered near the top of the window above everything else.
Renders nothing while closed. Put it in the list of overlays of
[`Overlay.host`](Klar-Overlay#host) (or `AppShell.overlays`) so the page behind it
becomes inert. The first argument turns the palette's messages
into yours.

    CommandPalette.view PaletteMsg
        [ CommandPalette.sections [ navigation ] ]
        model.palette

-}
view : (Msg -> msg) -> List (Attribute msg) -> State -> Overlay msg
view toMsg attributes ((State state) as current) =
    Overlay.dialog
        { open = state.open
        , entry = Nothing
        , watch = Nothing
        , render = \around -> viewPalette toMsg attributes around.top current
        }


viewPalette : (Msg -> msg) -> List (Attribute msg) -> Bool -> State -> Html msg
viewPalette toMsg attributes onTop (State state) =
    if not state.open then
        Html.text ""

    else
        let
            config =
                configure attributes

            language =
                texts config.locale

            words =
                String.trim state.query

            ( blocks, entries ) =
                place state.id (entriesFirst (buildBlocks config state.query (String.trim state.query == state.searched)))

            ( entryBlocks, noticeBlocks ) =
                List.partition (\block -> List.any isEntryRow block.rows) blocks

            count =
                List.length entries

            -- the entries that can run: a disabled item is never highlighted
            usable =
                List.filter (\entry -> isEnabled entry.item) entries

            usableCount =
                List.length usable

            activeEntry =
                case state.active of
                    Just key ->
                        case List.filter (\entry -> entry.key == key) usable of
                            found :: _ ->
                                Just found

                            [] ->
                                List.head usable

                    Nothing ->
                        List.head usable

            -- where the highlighted entry is among the ones that can run
            activePosition =
                case activeEntry of
                    Just current ->
                        usable
                            |> List.indexedMap Tuple.pair
                            |> List.filter (\( _, entry ) -> entry.key == current.key)
                            |> List.head
                            |> Maybe.map Tuple.first

                    Nothing ->
                        Nothing

            anyLoading =
                List.any (\block -> block.busy || List.any isLoadingRow block.rows) blocks

            -- "Old data from 14:05" of the sections whose last refresh failed
            oldText =
                List.filterMap .old blocks |> List.head

            hasRetry =
                List.any (\block -> List.any isRetryRow block.rows) blocks

            nothingToShow =
                List.isEmpty blocks

            failureText =
                blocks
                    |> List.concatMap .rows
                    |> List.filterMap
                        (\row ->
                            case row of
                                FailureRow _ title _ ->
                                    Just title

                                _ ->
                                    Nothing
                        )
                    |> List.head

            moveTo delta =
                case activePosition of
                    Just position ->
                        usable
                            |> List.drop (modBy usableCount (position + delta))
                            |> List.head
                            |> Maybe.map (\target -> toMsg (Highlight { key = target.key, top = target.revealTop, bottom = target.top + itemHeight + resultsPadding }))

                    Nothing ->
                        Nothing

            moveClamped delta =
                case activePosition of
                    Just position ->
                        usable
                            |> List.drop (clamp 0 (usableCount - 1) (position + delta))
                            |> List.head
                            |> Maybe.map (\target -> toMsg (Highlight { key = target.key, top = target.revealTop, bottom = target.top + itemHeight + resultsPadding }))

                    Nothing ->
                        Nothing

            navigationKeys =
                List.filterMap identity
                    [ Maybe.map (\msg -> ( "ArrowDown", msg )) (moveTo 1)
                    , Maybe.map (\msg -> ( "ArrowUp", msg )) (moveTo -1)
                    , Maybe.map (\msg -> ( "PageDown", msg )) (moveClamped 6)
                    , Maybe.map (\msg -> ( "PageUp", msg )) (moveClamped -6)
                    ]

            runMsg =
                Maybe.map (\entry -> selectMsg entry.item) activeEntry

            statusText =
                if anyLoading then
                    language.searching

                else if count == 0 then
                    Maybe.withDefault language.noResults config.emptyText

                else
                    resultCountText config.locale count

            -- The failure and the old data are not notices inside the list (a
            -- listbox may only hold options): the polite status says them.
            announced =
                case ( anyLoading, failureText ) of
                    ( False, Just title ) ->
                        if count == 0 then
                            title

                        else
                            statusText ++ ". " ++ title

                    ( False, Nothing ) ->
                        case oldText of
                            Just old ->
                                statusText ++ ". " ++ old

                            Nothing ->
                                statusText

                    _ ->
                        statusText
        in
        Html.div [ Internal.cls [ "klar-palette" ] ]
            [ Html.div [ Internal.cls [ "klar-modal-lock" ] ] []
            , Html.div
                [ Internal.cls [ "klar-palette__backdrop" ]
                , Internal.onMouseDownPrevent (toMsg Noop)
                , Events.onClick (toMsg Close)
                ]
                []
            , Html.div
                [ Internal.cls [ "klar-palette__panel" ]
                , Attr.attribute "role" "dialog"
                , Attr.attribute "aria-modal" "true"
                , Attr.attribute "aria-label" (Maybe.withDefault language.label config.label)

                -- A press on the frame (the footer, the icon, the padding) keeps
                -- focus in the search box, where the keys of the palette work.
                , Event.preventDefaultOn "mousedown" (keepFocus (toMsg Noop))

                -- One keydown handler only: a node keeps just the last handler
                -- for an event name. The input has its own Enter handler that
                -- runs the item; this one (on the panel) closes the palette.
                , Internal.onKeys
                    (navigationKeys
                        ++ [ ( "Escape", toMsg Close )
                           , ( "Tab", toMsg Noop )
                           , ( "Shift+Tab", toMsg Noop )
                           ]
                        ++ (case runMsg of
                                Just msg ->
                                    [ ( "Enter", msg ) ]

                                Nothing ->
                                    []
                           )
                    )
                ]
                [ viewSearch toMsg config language state activeEntry (not (List.isEmpty entryBlocks)) (Maybe.map (\_ -> toMsg Picked) runMsg) hasRetry
                , Html.div
                    [ Internal.cls [ "klar-palette__results" ]
                    , Attr.id (listId state.id)

                    -- A scrolling area must be focusable (axe). The pointer never
                    -- focuses it (the search box keeps focus) and `Tab` is held
                    -- by the panel, so it is no real stop.
                    , Attr.tabindex 0
                    , Internal.onMouseDownPrevent (toMsg Noop)
                    ]
                    (if nothingToShow then
                        [ viewNoResults config language words ]

                     else
                        -- A listbox holds only options (and their groups): the
                        -- skeletons, failures and "No results" of the sections
                        -- without items come after it, outside.
                        (if List.isEmpty entryBlocks then
                            Html.text ""

                         else
                            Html.div
                                [ Attr.id (listboxId state.id)
                                , Attr.attribute "role" "listbox"
                                , Attr.attribute "aria-label" (Maybe.withDefault language.label config.label)
                                ]
                                (List.map (viewBlock toMsg config state language words activeEntry) entryBlocks)
                        )
                            :: List.map (viewBlock toMsg config state language words activeEntry) noticeBlocks
                    )
                , viewFooter config language

                -- klar-live: verified the palette exists only while it is open and the region is part of its first view; only its text changes
                , Html.div
                    [ Internal.cls [ "klar-sr-only" ]
                    , Attr.attribute "role" "status"
                    , Attr.attribute "aria-live" "polite"
                    ]
                    [ Html.text
                        announced
                    ]

                -- Focus that falls out of the palette (the element that had it
                -- went away) comes back to the search box: see `klar-modal__guard`.
                , Internal.viewIf onTop (focusGuard (toMsg FocusInput))
                ]
            ]


{-| A press of the mouse anywhere in the panel but on the search box keeps focus
where it is, in the search box. The press still clicks: a button in the panel
works as before.
-}
keepFocus : msg -> Decoder ( msg, Bool )
keepFocus noop =
    Decode.oneOf [ Decode.at [ "target", "tagName" ] Decode.string, Decode.succeed "" ]
        |> Decode.andThen
            (\tag ->
                if tag == "INPUT" then
                    Decode.fail "the search box takes the press itself"

                else
                    Decode.succeed ( noop, True )
            )


{-| An invisible element that the stylesheet animates while no overlay holds
focus; its `animationstart` is the only sign plain Elm gets that the focused
element went away (the same guard as a `Klar.Modal`).
-}
focusGuard : msg -> Html msg
focusGuard lost =
    Html.span
        [ Internal.cls [ "klar-modal__guard" ]
        , Attr.attribute "aria-hidden" "true"
        , Event.on "animationstart"
            (Decode.field "animationName" Decode.string
                |> Decode.andThen
                    (\name ->
                        if name == "klar-focus-lost" then
                            Decode.succeed lost

                        else
                            Decode.fail "another animation"
                    )
            )
        ]
        []


selectMsg : Item msg -> msg
selectMsg (Item data) =
    data.onSelect


isEntryRow : PlacedRow msg -> Bool
isEntryRow row =
    case row of
        EntryRow _ ->
            True

        _ ->
            False


{-| Sections with items first, then the ones that only have a notice, so the
list of options is one piece and the placement (the scrolling of the highlight)
follows the order on the page.
-}
entriesFirst : List (Block msg) -> List (Block msg)
entriesFirst blocks =
    let
        hasEntry block =
            List.any
                (\body ->
                    case body of
                        EntryBody _ _ ->
                            True

                        _ ->
                            False
                )
                block.body
    in
    List.filter hasEntry blocks ++ List.filter (not << hasEntry) blocks


isLoadingRow : PlacedRow msg -> Bool
isLoadingRow row =
    case row of
        LoadingRow ->
            True

        _ ->
            False


{-| A failure with a "Try again" button.
-}
isRetryRow : PlacedRow msg -> Bool
isRetryRow row =
    case row of
        FailureRow problem _ (Just _) ->
            Remote.isRetryable problem

        _ ->
            False


viewSearch :
    (Msg -> msg)
    -> Config msg
    -> { a | placeholder : String, clear : String }
    -> { b | id : String, query : String }
    -> Maybe (Placed msg)
    -> Bool
    -> Maybe msg
    -> Bool
    -> Html msg
viewSearch toMsg config language state activeEntry hasList runMsg hasRetry =
    Html.div [ Internal.cls [ "klar-palette__search" ] ]
        [ Html.span [ Internal.cls [ "klar-palette__search-icon" ] ] [ Icon.view Icon.search ]
        , Html.input
            ([ Internal.cls [ "klar-palette__input" ]
             , Attr.id (inputId state.id)
             , Attr.type_ "text"
             , Attr.value state.query
             , Attr.placeholder (Maybe.withDefault language.placeholder config.placeholder)
             , Attr.attribute "role" "combobox"
             , Attr.attribute "aria-autocomplete" "list"
             , Attr.attribute "aria-expanded"
                (if hasList then
                    "true"

                 else
                    "false"
                )
             , Attr.attribute "autocomplete" "off"
             , Attr.attribute "autocapitalize" "off"
             , Attr.attribute "spellcheck" "false"
             , Events.onInput (\text -> toMsg (Input text))

             -- The element that had focus before: where Escape gives it back.
             , Event.on "focusin" (Decode.at [ "relatedTarget", "id" ] Decode.string |> Decode.map (\id -> toMsg (CameFrom id)))
             ]
                ++ (if hasList then
                        [ Attr.attribute "aria-controls" (listboxId state.id) ]

                    else
                        []
                   )
                ++ (case activeEntry of
                        Just entry ->
                            [ Attr.attribute "aria-activedescendant" (optionId state.id entry.index) ]

                        Nothing ->
                            []
                   )
                -- One keydown handler only (see the panel): Enter runs the
                -- item, Tab reaches the "Try again" button of a failed section.
                ++ [ searchKeys (toMsg Noop)
                        (List.filterMap identity
                            [ Maybe.map (\msg -> ( "Enter", msg )) runMsg
                            , if hasRetry then
                                Just ( "Tab", toMsg FocusRetry )

                              else
                                Nothing
                            ]
                        )
                   ]
            )
            []
        , if state.query /= "" then
            Html.button
                [ Internal.cls [ "klar-palette__clear" ]
                , Attr.type_ "button"
                , Attr.tabindex -1
                , Attr.attribute "aria-label" language.clear
                , Events.onClick (toMsg ClearQuery)
                ]
                [ Icon.view Icon.close ]

          else
            -- a hint for the eye; the dialog itself says that Escape closes it
            Html.span [ Internal.cls [ "klar-palette__esc" ], Attr.attribute "aria-hidden" "true" ] [ Internal.kbd "Esc" ]
        ]


{-| The keys of the search box: `Enter` and `Tab` without modifiers, with the
browser's default prevented. A key that belongs to the composition of an input
method (the `Enter` that confirms Japanese or Chinese text, the `Escape` that
cancels it) is the input method's: it runs nothing and does not reach the keys
of the panel either.
-}
searchKeys : msg -> List ( String, msg ) -> Html.Attribute msg
searchKeys noop bindings =
    Event.custom "keydown"
        (Decode.map2 Tuple.pair composing Internal.keyEvent
            |> Decode.andThen
                (\( isComposing, event ) ->
                    if isComposing then
                        Decode.succeed { message = noop, stopPropagation = True, preventDefault = False }

                    else if event.ctrl || event.meta || event.alt || event.shift then
                        Decode.fail "a key of the panel"

                    else
                        case List.filter (\( name, _ ) -> name == event.key) bindings of
                            ( _, msg ) :: _ ->
                                Decode.succeed { message = msg, stopPropagation = False, preventDefault = True }

                            [] ->
                                Decode.fail "a key of the panel"
                )
        )


{-| The press belongs to the composition of an input method: browsers say so
with `isComposing`, Safari with the `keyCode` 229.
-}
composing : Decoder Bool
composing =
    Decode.map2 (||)
        (Decode.oneOf [ Decode.field "isComposing" Decode.bool, Decode.succeed False ])
        (Decode.oneOf [ Decode.field "keyCode" Decode.int |> Decode.map ((==) 229), Decode.succeed False ])


viewBlock : (Msg -> msg) -> Config msg -> { a | id : String } -> { b | retry : String } -> String -> Maybe (Placed msg) -> PlacedBlock msg -> Html msg
viewBlock toMsg config state language words activeEntry block =
    Html.div
        [ Internal.cls
            [ "klar-palette__group"
            , if block.busy then
                "klar-refreshing"

              else
                ""
            ]
        , Attr.attribute "role" "group"
        , Attr.attribute "aria-labelledby" block.id
        , Internal.attrIf block.busy (Attr.attribute "aria-busy" "true")
        ]
        (Html.div [ Internal.cls [ "klar-palette__heading" ], Attr.id block.id ]
            [ Html.span [ Internal.cls [ "klar-truncate" ] ] [ Html.text block.title ]

            -- In the heading, which names the group: a listbox holds only options.
            , Internal.viewMaybe
                (\text ->
                    Html.span [ Internal.cls [ "klar-palette__old" ] ]
                        [ Icon.view Icon.clock, Html.text text ]
                )
                block.old
            ]
            :: List.map (viewRow toMsg config state language words activeEntry) block.rows
        )


viewRow : (Msg -> msg) -> Config msg -> { a | id : String } -> { b | retry : String } -> String -> Maybe (Placed msg) -> PlacedRow msg -> Html msg
viewRow toMsg config state language words activeEntry row =
    case row of
        EntryRow placed ->
            viewEntry toMsg config state words (Maybe.map .key activeEntry == Just placed.key) placed

        LoadingRow ->
            Html.div [ Internal.cls [ "klar-palette__row" ], Attr.attribute "aria-hidden" "true" ]
                [ Html.div [ Internal.cls [ "klar-palette__item", "klar-palette__item--loading" ] ]
                    [ Skeleton.circle 16
                    , Html.span [ Internal.cls [ "klar-palette__text" ] ] [ Skeleton.line 45 ]
                    ]
                ]

        FailureRow problem title retry ->
            Html.div
                [ Internal.cls [ "klar-palette__notice", "klar-palette__notice--error" ]

                -- When the answer to "Try again" comes, the button goes:
                -- keep the focus in the palette, where Escape works.
                , Events.onClick (toMsg FocusInput)
                ]
                [ Html.span [ Internal.cls [ "klar-palette__notice-icon" ] ] [ Icon.view Icon.errorCircle ]
                , Html.span [ Internal.cls [ "klar-palette__notice-text", "klar-truncate" ] ] [ Html.text title ]
                , case ( retry, Remote.isRetryable problem ) of
                    ( Just msg, True ) ->
                        Button.view
                            [ Button.id (retryId state.id)
                            , Button.small
                            , Button.icon Icon.refresh
                            , Button.loading (Remote.isRefreshing (Remote.Failed problem))
                            , Button.onClick msg
                            , Button.htmlAttrs [ retryKeys toMsg ]
                            ]
                            language.retry

                    _ ->
                        Html.text ""
                ]

        EmptyRow text ->
            Html.div [ Internal.cls [ "klar-palette__notice" ] ]
                [ Html.span [ Internal.cls [ "klar-palette__notice-text" ] ] [ Html.text text ] ]


{-| Keys on the "Try again" button. `Tab` goes back to the search box (focus
never leaves the palette); the arrows do too, and then move the highlight as
usual; `Enter` must reach the button, so it is kept from the palette's own
`Enter`, which would close the palette.
-}
retryKeys : (Msg -> msg) -> Html.Attribute msg
retryKeys toMsg =
    Event.custom "keydown"
        (Internal.keyEvent
            |> Decode.andThen
                (\event ->
                    case event.key of
                        "Tab" ->
                            Decode.succeed { message = toMsg FocusInput, stopPropagation = True, preventDefault = True }

                        "ArrowDown" ->
                            Decode.succeed { message = toMsg FocusInput, stopPropagation = False, preventDefault = False }

                        "ArrowUp" ->
                            Decode.succeed { message = toMsg FocusInput, stopPropagation = False, preventDefault = False }

                        "Enter" ->
                            Decode.succeed { message = toMsg Noop, stopPropagation = True, preventDefault = False }

                        _ ->
                            Decode.fail "not a key of the retry button"
                )
        )


viewEntry : (Msg -> msg) -> Config msg -> { a | id : String } -> String -> Bool -> Placed msg -> Html msg
viewEntry toMsg config state words isActive placed =
    case placed.item of
        Item data ->
            -- The click goes first to the inner element, which closes the palette
            -- and gives focus back, and then bubbles to the outer one, which sends
            -- the application's message: a message that moves focus (it opens a
            -- drawer) comes last and wins.
            let
                disabled =
                    data.disabled /= Nothing
            in
            Html.div
                ([ Internal.cls [ "klar-palette__row" ]
                 , Attr.id (optionId state.id placed.index)
                 , Attr.attribute "role" "option"
                 , Attr.attribute "aria-selected"
                    (if isActive then
                        "true"

                     else
                        "false"
                    )
                 ]
                    ++ (if disabled then
                            -- seen and found, but it runs nothing and stays open
                            [ Attr.attribute "aria-disabled" "true" ]

                        else
                            [ Events.onClick data.onSelect ]
                       )
                )
                [ Html.div
                    ([ Internal.cls
                        [ "klar-palette__item"
                        , if isActive then
                            "klar-palette__item--active"

                          else
                            ""
                        , if disabled then
                            "klar-palette__item--disabled"

                          else
                            ""
                        ]
                     ]
                        ++ (if disabled then
                                []

                            else
                                [ Events.onClick (toMsg Picked)
                                , Event.on "mousemove" (movedDecoder (toMsg (Hover placed.key)))
                                ]
                           )
                    )
                    [ Html.span [ Internal.cls [ "klar-palette__icon" ] ]
                        [ Internal.viewMaybe Icon.view data.icon ]
                    , Html.span [ Internal.cls [ "klar-palette__text" ] ]
                        [ Html.span [ Internal.cls [ "klar-palette__label", "klar-truncate" ] ] (Search.highlight words data.label)
                        , Internal.viewMaybe
                            (\text -> Html.span [ Internal.cls [ "klar-palette__description", "klar-truncate" ] ] [ Html.text text ])
                            (case data.disabled of
                                Just reason ->
                                    Just reason

                                Nothing ->
                                    data.description
                            )
                        ]
                    , Internal.viewMaybe (viewShortcut config) data.shortcut
                    ]
                ]


{-| Pointer movement, not just a pointer that rests where the list scrolled to.
-}
movedDecoder : msg -> Decoder msg
movedDecoder msg =
    Decode.map2 (\dx dy -> ( dx, dy ))
        (Decode.oneOf [ Decode.field "movementX" Decode.float, Decode.succeed 1 ])
        (Decode.oneOf [ Decode.field "movementY" Decode.float, Decode.succeed 1 ])
        |> Decode.andThen
            (\( dx, dy ) ->
                if dx == 0 && dy == 0 then
                    Decode.fail "did not move"

                else
                    Decode.succeed msg
            )


viewShortcut : Config msg -> Shortcut.Keys -> Html msg
viewShortcut config keys =
    Html.span [ Internal.cls [ "klar-palette__keys" ] ]
        [ Kbd.view [ Kbd.small, Kbd.settings (Settings.withLocale config.locale config.settings) ] keys ]


viewNoResults : Config msg -> { a | noResults : String } -> String -> Html msg
viewNoResults config language words =
    EmptyState.view
        [ EmptyState.compact
        , EmptyState.icon Icon.search
        , EmptyState.title (Maybe.withDefault language.noResults config.emptyText)
        , if words == "" then
            EmptyState.description ""

          else
            EmptyState.description
                (Locale.pick config.locale
                    { nb = "Ingen treff for «" ++ words ++ "». Prøv et annet søkeord."
                    , en = "Nothing matches “" ++ words ++ "”. Try another word."
                    }
                )
        ]


{-| The keys of the palette, for the eye: a screen reader hears the combobox and
its options, which say the same.
-}
viewFooter : Config msg -> { a | navigate : String, select : String, close : String } -> Html msg
viewFooter config language =
    Html.div [ Internal.cls [ "klar-palette__footer" ], Attr.attribute "aria-hidden" "true" ]
        [ hint [ "↑", "↓" ] language.navigate
        , hint
            [ if Settings.platform config.settings == Settings.mac then
                "↩"

              else
                "↵"
            ]
            language.select
        , hint [ "Esc" ] language.close
        ]


hint : List String -> String -> Html msg
hint keys text =
    Html.span [ Internal.cls [ "klar-palette__hint" ] ]
        [ Internal.kbdCombo keys
        , Html.text text
        ]


resultCountText : Locale -> Int -> String
resultCountText language count =
    Locale.pick language
        { nb = String.fromInt count ++ " treff"
        , en =
            if count == 1 then
                "1 result"

            else
                String.fromInt count ++ " results"
        }
