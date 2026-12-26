module Klar.MultiSelect exposing
    ( State, init, Msg, update, view
    , values, setValues, setOptions, clear, query, isOpen, open, close
    , Attribute, options, remote, serverSearch, onRetry
    , label, labelHidden, hint, error, errorMaybe, required, optionalText
    , placeholder, searchPlaceholder, clearable, creatable, valueText, disabled, readOnly, size, visibleRows, settings
    , maxSelected, maxVisibleChips
    )

{-| Choose several values from a searchable list. The chosen values are shown as
chips in the field; the list has a checkbox per option and stays open while the
user picks. Use [Klar.Select](Klar-Select) when exactly one value is wanted.

Use when: several values are chosen from a searchable list, shown as chips in the field.
Do not use when: exactly one value is wanted (`Klar.Select`) or a handful of options fit on screen (`Klar.CheckboxGroup`).
Quick path: `init`, `update`, `view`, `values`

    import Klar.MultiSelect as MultiSelect
    import Klar.Select as Select

    -- model: one State per field, of your own id type; the String is a DOM id,
    -- unique on the page
    type alias Model =
        { categories : MultiSelect.State CategoryId }

    init =
        { categories = MultiSelect.init "categories" }

    -- update
    CategoriesMsg inner ->
        let
            ( categories, cmd ) =
                MultiSelect.update inner model.categories
        in
        ( { model | categories = categories }, Cmd.map CategoriesMsg cmd )

    -- view
    MultiSelect.view CategoriesMsg
        [ MultiSelect.label "Product categories"
        , MultiSelect.options (List.map (\c -> Select.option c.id c.name) categories)
        , MultiSelect.maxVisibleChips 3
        ]
        model.categories

    -- reading the values, in the order they were chosen
    MultiSelect.values model.categories --> List CategoryId

It shares the option model, the search, the keyboard handling and the remote
states with [Klar.Select](Klar-Select): options are `Select.Option` values, made
with `Select.option` and its `with*` helpers. As there, the state holds the values,
so react to a change by comparing `MultiSelect.values` before and after in your
`update`.

To save once when the list closes, not on every checkbox (labels of an issue,
say), there is no "closed" message: Klar components have no out-messages. Save
in your `update` when the list is closed after the update and the values differ
from the ones you saved last. Picks made while the list is open are not saved
until it closes (Escape, Tab out, a press outside, a click on the field), and a
chip removed from the closed field with its × or Backspace, or the clear button,
is saved at once, as it changes the values without opening the list:

    LabelsMsg inner ->
        let
            ( labels, cmd ) =
                MultiSelect.update inner model.labels

            chosen =
                MultiSelect.values labels

            save =
                not (MultiSelect.isOpen labels) && chosen /= model.savedLabels
        in
        ( { model
            | labels = labels
            , savedLabels =
                if save then
                    chosen

                else
                    model.savedLabels
          }
        , Cmd.batch
            [ Cmd.map LabelsMsg cmd
            , if save then
                saveLabels chosen

              else
                Cmd.none
            ]
        )

To act on the closing itself (whether or not anything changed), compare
`MultiSelect.isOpen` before and after: `MultiSelect.isOpen model.labels && not
(MultiSelect.isOpen labels)`.

**A value per chosen item.** `MultiSelect` holds a set of ids and nothing else per
item: it cannot carry a second value (a transition name per target, a quantity per
product). Compose it: keep the set in `MultiSelect` and the per-item value in a
`Dict` of your own, and draw one field per chosen id under it (`Klar.Select`,
`Klar.TextInput`) from `MultiSelect.values`, in that order. Drop the entries of ids
that left the set when you update. When the user needs to edit many values at once, or
sort and scan them, a `Klar.Table` or `Klar.DataGrid` with one row per item is the
better fit, and the select is only how items are added:

    -- model: targets : MultiSelect.State StatusId, transitions : Dict StatusId String
    TargetsMsg inner ->
        let
            ( targets, cmd ) =
                MultiSelect.update inner model.targets

            chosen =
                MultiSelect.values targets
        in
        ( { model
            | targets = targets
            , transitions = Dict.filter (\id _ -> List.member id chosen) model.transitions
          }
        , Cmd.map TargetsMsg cmd
        )

    -- view: the set, then a field per chosen item
    MultiSelect.view TargetsMsg [ MultiSelect.label "Targets", MultiSelect.options statusOptions ] model.targets
        :: List.map
            (\id ->
                TextInput.view
                    [ TextInput.label ("Transition to " ++ statusName id)
                    , TextInput.value (Dict.get id model.transitions |> Maybe.withDefault "")
                    , TextInput.onInput (TransitionChanged id)
                    ]
            )
            (MultiSelect.values model.targets)

The field shows the first five chips and "+N" for the rest (`maxVisibleChips`
changes that). A chosen value whose label is not known, because the options are
still loading or failed to load, is a muted "Loading ..." or "Could not be
loaded" chip, never the raw value (usually an id); `values` returns the values
all the time.

Under the list are the buttons "Select all" (or "Select all filtered" while a
search is active) and "Clear all", and a status line such as "12 of 40 matches ·
3 selected". `maxSelected` limits how many values can be chosen. `creatable`
lets the user add a value that is not an option (a "Create “…”" row while the
typed text matches no option exactly): people from a directory and an external email address in one
field, say.

Keyboard: on the closed field Enter, Space, ArrowDown, ArrowUp, Alt+ArrowDown or a
printable character open the list, Home and End open it on the first and the last
option, and Backspace removes the last chip. The field is
one Tab stop, also with many chips: the × of the chips are not in the Tab order.
ArrowLeft on the closed field moves the focus to the last ×, and there ArrowLeft and
ArrowRight go to the chip before and after (past the last one back to the field),
Home goes to the first chip, End and Escape back to the field, Delete removes the
chip and moves the focus to the one that takes its place, Backspace removes it and
moves the focus to the one before (both on a fresh press only), and Enter or Space
works like Delete. In the open list ArrowUp and ArrowDown, and PageUp and PageDown move
the highlight; Home and End go to the first and the last option while the search
box is empty (with text in it they move the caret), and Ctrl+Home and Ctrl+End
always do. Enter checks or unchecks the highlighted option, Backspace in an empty
search box removes the last chip, Escape (or Alt+ArrowUp) closes the list, and Tab moves on to
"Try again" of old options (when it is shown), "Select all" and "Clear all", and
then out of the list. Backspace removes a chip only on a fresh key press, so
holding it down to delete search text never eats the chips. Keys that belong to
an input method composition (Japanese, Chinese, Korean ...) are left to it.

The open list is not modal. It closes when focus leaves the field and the list, and
a press outside still reaches what was pressed: one click on Save in the footer of
a drawer closes the list and saves, and one click on a table row behind closes the
list and acts on the row. A click on the field closes the list, and a press on
the backdrop of a dialog closes the list but keeps the dialog open. The list stays
open when the window loses focus (another window, the address bar). On a touch
screen a tap outside the list closes it and is not passed on (a tap on a bare part
of the page does not take focus on iOS). One known gap follows from closing on
focus: a mouse press on something that keeps focus where it is (a slider handle, a
splitter, a toolbar that prevents focus) leaves the list open.

Accessibility: the field is a button with `role="combobox"` whose hidden text
lists the chosen values for screen readers ("3 selected: Books, Games, Toys"),
and the open list is a `listbox` with `aria-multiselectable`. The status line is
announced politely, so is "No matches" when the search leaves nothing, and so is a value removed from the closed field with the ×
of its chip, Backspace or the clear button ("Books removed"). The built-in texts
follow the language of `settings` and are English by default (see [Klar.Locale](Klar-Locale)).


# State

@docs State, init, Msg, update, view


# Values and popup

@docs values, setValues, setOptions, clear, query, isOpen, open, close


# Attributes

Pass attributes to `view` in a list; later ones win over earlier ones.

@docs Attribute, options, remote, serverSearch, onRetry


# Field

The label, hint and error around the field work the same in every Klar form
control.

@docs label, labelHidden, hint, error, errorMaybe, required, optionalText


# Behavior and looks

@docs placeholder, searchPlaceholder, clearable, creatable, valueText, disabled, readOnly, size, visibleRows, settings


# Limits and chips

@docs maxSelected, maxVisibleChips

-}

import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed
import Json.Decode as Decode
import Klar.Button as Button
import Klar.Field as Field
import Klar.Field.Config as FieldConfig
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.ChoicePopup as ChoicePopup
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.MultiSelect.Chips as Chips exposing (Chip(..), backTarget, chipText, defaultVisibleChips, forwardTarget, fromRemoveButton, hiddenPreview, isLabelled, numbered, resolve, spokenNames)
import Klar.MultiSelect.Chosen as Chosen exposing (AllChosen, Selected, dedupe, dedupeBy, isChosen, unchosen)
import Klar.MultiSelect.Helpers exposing (isLoaded, viewLoading)
import Klar.MultiSelect.Types as Types exposing (Config, Inner, Said(..), chipId, listboxId, popupId, searchId)
import Klar.Overlay.Focus as Focus
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Select as Select exposing (Option)
import Klar.Select.Match as Match
import Klar.Select.Option as Option
import Klar.Select.Popup as Popup
import Klar.Settings as Settings exposing (Settings)
import Klar.Tag as Tag
import Klar.Tag.Setup as TagSetup
import Klar.Theme as Theme exposing (Size(..))
import Klar.VirtualList as VirtualList
import Process
import Task



-- STATE


{-| Everything one multi select keeps track of: the chosen values in the order
they were chosen, the search text, and whether the list is open. Make it with
`init`, keep it in your model and pass it to `view` and `update`.
-}
type State id
    = State (Inner id)


{-| A closed multi select with nothing chosen. The `String` is the DOM id of the
field and must be unique on the page: the label points to it, and the ids of the
open list are derived from it (`categories-search`, `categories-listbox`,
`categories-popup`).

    MultiSelect.init "categories"

-}
init : String -> State id
init id =
    State (Types.fresh id)


append : List (Option id) -> State id -> State id
append opts (State state) =
    State (Types.append opts state)


remove : id -> State id -> State id
remove v (State state) =
    State (Types.removeValue v state)


{-| The chosen values, in the order they were chosen: the `value` of every
chosen option. The list is empty when nothing is chosen. Values set with
`setValues` are returned at once, also while the options are still loading.
-}
values : State id -> List id
values (State state) =
    List.map .value state.selected


{-| Replaces the chosen values from your code, for example to show a saved
record. Duplicates are dropped (in a list of up to 2000 values; a longer list is
taken as it is, so give unique values). The labels are looked up in the options
when the field is shown; use `setOptions` when the options may not contain them
(server search). A value that the loaded options do not contain is a chip with the
text `valueText` makes of it, or "Unknown value" without `valueText`. The
`maxSelected` limit is not applied to values set this way.

    MultiSelect.setValues [ "books", "games" ] model.categories

-}
setValues : List id -> State id -> State id
setValues newValues (State state) =
    let
        known v =
            state.selected |> List.filter (\sel -> sel.value == v) |> List.head

        unique =
            dedupe newValues
    in
    State
        { state
            | selected = List.map (\v -> known v |> Maybe.withDefault { value = v, option = Nothing }) unique
            , allChosen = Nothing
        }


{-| Sets the chosen values, with their labels: **despite the name, these are not
the options of the list**. Every option given becomes a chosen value (a chip), and
the values chosen so far are replaced. The labels are stored, so the chips show
them even when the options of the list do not contain them. Use it for saved
values with a server search, where the options are only the latest hits.

The options a search finds go to `MultiSelect.remote` (or `options`) and nowhere
else: passing hits to `setOptions` would choose every one of them. For values
without labels use `setValues`.

    MultiSelect.setOptions [ Select.option "c-42" "Contoso Ltd" ] model.customers

-}
setOptions : List (Option id) -> State id -> State id
setOptions opts (State state) =
    let
        unique =
            dedupeBy Option.value opts
    in
    State
        { state
            | selected = List.map (\opt -> { value = Option.value opt, option = Just opt }) unique
            , allChosen = Nothing
        }


{-| Removes all chosen values, so `values` is empty again.
-}
clear : State id -> State id
clear (State state) =
    State { state | selected = [], allChosen = Nothing }


{-| The text in the search box while the list is open, and `""` when it is
closed. With `serverSearch`, fetch when it changes: it then follows the box after a
pause of 300 ms in the typing, so it does not change on every key.
-}
query : State id -> String
query (State state) =
    state.searched


{-| Whether the list is open. Read it after `update` to save the values once
the list closes, as shown at the top of this page: save when it is `False` and
the values differ from the ones saved last.
-}
isOpen : State id -> Bool
isOpen (State state) =
    state.open


{-| Opens the list with an empty search and moves focus into its search box,
for example from a button of your own. A field that is scrolled away is brought into
view first, with its list; a field in view scrolls nothing. Map the command like the
one from `update`.

    OpenCategories ->
        let
            ( categories, cmd ) =
                MultiSelect.open model.categories
        in
        ( { model | categories = categories }, Cmd.map CategoriesMsg cmd )

-}
open : State id -> ( State id, Cmd (Msg id) )
open (State state) =
    ( State { state | open = True, query = "", searched = "", highlighted = Nothing, list = VirtualList.reset state.list, fromCode = True }
    , ChoicePopup.focusRevealing { field = state.id, inside = searchId state.id } NoOp
    )


{-| Closes the list, forgets the search text, and gives focus back to the field
if the list was open. Map the command like the one from `update`.
-}
close : State id -> ( State id, Cmd (Msg id) )
close (State state) =
    ( State { state | open = False, query = "", searched = "", highlighted = Nothing }
    , if state.open then
        Internal.focus state.id NoOp

      else
        Cmd.none
    )


{-| Whether "Select all" has anything to add: see `Chosen.anyLeft`.
-}
anyLeftToChoose : State id -> List (Option id) -> Bool
anyLeftToChoose (State state) matched =
    Chosen.anyLeft { selected = state.selected, query = state.query, allChosen = state.allChosen } matched



-- UPDATE


{-| The messages a multi select sends. Wrap it in a constructor of your own
message type (`CategoriesMsg MultiSelect.Msg`), give that constructor to `view`,
and pass the messages you get back to `update`.
-}
type Msg id
    = Open (Popup.Env id) String
    | OpenAt (Popup.Env id) (Popup.Context id) Popup.Move
    | Close
    | Leave (Popup.Env id) (Popup.Context id) { refocus : Bool }
    | Blocked { dropped : Bool }
    | LetGo
    | QueryChanged (Popup.Env id) String
    | Backspace (Popup.Env id)
    | Key (Popup.Env id) (Popup.Context id) Popup.Move
    | Hover Int
    | Navigate VirtualList.Geometry Int
    | Toggle (Option id)
    | CreateValue (Option id)
    | Remove (Option id)
    | RemoveLast
    | RemoveFocused (Option id) (Maybe Int)
    | FocusChip Int
    | FocusField
    | SelectAllMatched (Popup.Env id) (Maybe Int)
    | ClearAll
    | FocusSearch
    | SearchFocused (Popup.Env id)
    | ListMsg VirtualList.Msg
    | Settle Int
    | SearchNow
    | Unsay Int
    | NoOp


{-| Handles a message of the multi select and returns the new state with a
command (moving focus, scrolling the list). Map the command into your own
message type with `Cmd.map`.

    CategoriesMsg inner ->
        let
            ( categories, cmd ) =
                MultiSelect.update inner model.categories
        in
        ( { model | categories = categories }, Cmd.map CategoriesMsg cmd )

-}
update : Msg id -> State id -> ( State id, Cmd (Msg id) )
update msg ((State state) as current) =
    case msg of
        Open env text ->
            if state.open then
                -- letters typed on the field before focus reached the search box
                if text == "" then
                    ( current, Cmd.none )

                else
                    update (QueryChanged env (state.query ++ text)) current

            else
                State
                    { state
                        | open = True
                        , query = text
                        , highlighted = Nothing
                        , list = VirtualList.reset state.list
                        , cache = Just (Popup.refresh state.cache env text)
                        , said = Nothing
                    }
                    |> settle env
                    |> Tuple.mapSecond (\wait -> Cmd.batch [ Internal.focus (searchId state.id) NoOp, wait ])

        OpenAt env press move ->
            -- Home and End on the closed field: open the list, then go to the
            -- first or the last option (a move, never a choice)
            let
                ( opened, openCmd ) =
                    update (Open env "") current

                ( moved, moveCmd ) =
                    update (Key env press move) opened
            in
            ( moved, Cmd.batch [ openCmd, moveCmd ] )

        Backspace env ->
            -- Backspace on the field before focus reached the search box: it
            -- edits the search, or removes the last chip when the search is empty
            if not state.open then
                ( current, Cmd.none )

            else if state.query == "" then
                update RemoveLast current

            else
                update (QueryChanged env (String.dropRight 1 state.query)) current

        Key env press move ->
            -- worked out here, from the rows as they are now: keys that come
            -- before the next frame add up
            if state.open && state.fromCode then
                -- before focus reached the search box of a list opened from code
                let
                    ( ready, readyCmd ) =
                        update (SearchFocused env) current

                    ( moved, moveCmd ) =
                        update (Key env press move) ready
                in
                ( moved, Cmd.batch [ readyCmd, moveCmd ] )

            else if state.open then
                let
                    rows =
                        Popup.cachedRows state.cache env state.query

                    waiting =
                        Popup.isWaiting env press.old state

                    atMax =
                        case press.limit of
                            Just n ->
                                List.length state.selected >= n

                            Nothing ->
                                False
                in
                case Popup.actWhile waiting press.visibleRows rows state.highlighted move of
                    Just (Popup.Highlight index) ->
                        update (Navigate (Popup.geometry press.visibleRows rows) index) current

                    Just (Popup.Choose (Popup.Item _ opt)) ->
                        if Option.isDisabled opt || (atMax && not (isChosen (Option.value opt) state.selected)) then
                            ( current, Cmd.none )

                        else
                            update (Toggle opt) current

                    Just (Popup.Choose (Popup.Create _ text)) ->
                        if atMax then
                            ( current, Cmd.none )

                        else if Maybe.map Option.label press.created == Just text then
                            ( add (List.filterMap identity [ press.created ]) current, Cmd.none )

                        else
                            -- typed in this very moment, so the option of the row
                            -- is not made yet: the row is highlighted, and the next
                            -- Enter creates it
                            case Popup.resolve state.highlighted rows of
                                Just index ->
                                    update (Navigate (Popup.geometry press.visibleRows rows) index) current

                                Nothing ->
                                    ( current, Cmd.none )

                    _ ->
                        if move == Popup.MoveChoose && waiting then
                            update SearchNow current

                        else
                            ( current, Cmd.none )

            else
                ( current, Cmd.none )

        Close ->
            close current

        Leave env press { refocus } ->
            -- Tab and then the focus that leaves come as two messages: the second finds the
            -- list closed
            if state.open then
                let
                    ( closed, refocused ) =
                        close (add (leftText env press state) current)
                in
                ( closed
                , if refocus then
                    refocused

                  else
                    Cmd.none
                )

            else
                ( current, Cmd.none )

        Blocked { dropped } ->
            let
                (State closed) =
                    Tuple.first (close current)
            in
            if dropped then
                ( State { closed | held = True }, Internal.focus state.id NoOp )

            else
                ( State closed, Cmd.none )

        LetGo ->
            ( State { state | held = False }, Cmd.none )

        QueryChanged env text ->
            let
                ( list, scroll ) =
                    VirtualList.scrollTo 0 state.list
            in
            State
                { state
                    | query = text
                    , highlighted = Nothing
                    , list = list
                    , cache = Just (Popup.refresh state.cache env text)
                }
                |> settle env
                |> Tuple.mapSecond (\wait -> Cmd.batch [ Cmd.map ListMsg scroll, wait ])

        Hover index ->
            ( State { state | highlighted = Just index }, Cmd.none )

        Navigate geometry index ->
            let
                ( list, scroll ) =
                    VirtualList.ensureVisible geometry index state.list
            in
            ( State { state | highlighted = Just index, list = list }, Cmd.map ListMsg scroll )

        Toggle opt ->
            if isChosen (Option.value opt) state.selected then
                ( remove (Option.value opt) current, Cmd.none )

            else
                ( add [ opt ] current, Cmd.none )

        CreateValue opt ->
            ( add [ opt ] current, Cmd.none )

        Remove opt ->
            remove (Option.value opt) current
                |> say (RemovedValue (Just (Option.label opt)))
                |> Tuple.mapSecond
                    (\announce ->
                        if state.open then
                            announce

                        else
                            Cmd.batch [ announce, Internal.focus state.id NoOp ]
                    )

        RemoveFocused opt target ->
            -- the × of a chip with the focus on it, by the keyboard: the focus
            -- goes on to another chip, or back to the field
            remove (Option.value opt) current
                |> say (RemovedValue (Just (Option.label opt)))
                |> Tuple.mapSecond
                    (\announce ->
                        if state.open then
                            announce

                        else
                            Cmd.batch
                                [ announce
                                , Internal.focus (Maybe.withDefault state.id (Maybe.map (chipId state.id) target)) NoOp
                                ]
                    )

        FocusChip index ->
            ( current, Internal.focus (chipId state.id index) NoOp )

        FocusField ->
            ( current, Internal.focus state.id NoOp )

        RemoveLast ->
            case List.reverse state.selected of
                lastOne :: _ ->
                    remove lastOne.value current |> say (RemovedValue (Maybe.map Option.label lastOne.option))

                [] ->
                    ( current, Cmd.none )

        SelectAllMatched env limit ->
            -- worked out here, once per click, not on every render: it compares
            -- the matching options with the chosen values
            let
                rows =
                    Popup.cachedRows state.cache env state.query

                left =
                    unchosen rows.matched state.selected

                fresh =
                    case limit of
                        Just n ->
                            List.take (max 0 (n - List.length state.selected)) left

                        Nothing ->
                            left

                done =
                    if List.length fresh == List.length left then
                        Just { query = state.query, matches = List.map Option.value (List.filter (\opt -> not (Option.isDisabled opt)) rows.matched) }

                    else
                        Nothing

                (State added) =
                    append fresh current
            in
            ( State { added | allChosen = done }, Internal.focus (searchId state.id) NoOp )

        ClearAll ->
            clear current
                |> say RemovedAll
                |> Tuple.mapSecond
                    (\announce ->
                        Cmd.batch
                            [ announce
                            , if state.open then
                                Internal.focus (searchId state.id) NoOp

                              else
                                Internal.focus state.id NoOp
                            ]
                    )

        SearchFocused env ->
            -- A list opened from code (`open`) has not seen the options: keep
            -- its rows now, as a click on the field does.
            if state.open && state.fromCode then
                ( State { state | fromCode = False, cache = Just (Popup.refresh state.cache env state.query) }, Cmd.none )

            else
                ( current, Cmd.none )

        FocusSearch ->
            ( current, Internal.focus (searchId state.id) NoOp )

        ListMsg inner ->
            let
                ( list, cmd ) =
                    VirtualList.update inner state.list
            in
            ( State { state | list = list }, Cmd.map ListMsg cmd )

        Settle ticket ->
            if ticket == state.wait then
                ( State { state | searched = state.query }, Cmd.none )

            else
                ( current, Cmd.none )

        SearchNow ->
            if state.open && state.query /= state.searched then
                ( State { state | searched = state.query, wait = state.wait + 1 }, Cmd.none )

            else
                ( current, Cmd.none )

        Unsay ticket ->
            if ticket == state.saidTicket then
                ( State { state | said = Nothing }, Cmd.none )

            else
                ( current, Cmd.none )

        NoOp ->
            ( current, Cmd.none )


{-| A list that filters itself reports the search text at once; for `serverSearch` the
text waits for a pause of 300 ms in the typing, and an empty text is reported at once
(as in `Klar.Select`).
-}
settle : Popup.Env id -> State id -> ( State id, Cmd (Msg id) )
settle env (State state) =
    if env.filterLocally || state.query == "" then
        ( State { state | searched = state.query }, Cmd.none )

    else
        ( State { state | wait = state.wait + 1 }
        , Process.sleep 300 |> Task.perform (\_ -> Settle (state.wait + 1))
        )


{-| What the text in the search box stands for when the user leaves the list without
choosing: the option it names, else, with `creatable` and no option that matches, the new
value, which Enter would have chosen too. Text that matches options is a search. Hits of an
earlier search say nothing about the text (`isWaiting`), and a typed value is not lost for
an answer that has not come. (`press.created` is made in the view: a text typed in the very
frame the user leaves has none.)
-}
leftText : Popup.Env id -> Popup.Context id -> Inner id -> List (Option id)
leftText env press state =
    let
        text =
            String.trim state.query

        room =
            press.limit |> Maybe.map (\most -> List.length state.selected < most) |> Maybe.withDefault True

        rows =
            Popup.cachedRows state.cache env state.query

        named =
            List.filter (\opt -> Match.isExactMatch text opt && not (Option.isDisabled opt)) rows.matched

        created =
            if rows.matchCount == 0 || Popup.isWaiting env press.old state then
                List.filter (\opt -> Option.label opt == text) (List.filterMap identity [ press.created ])

            else
                []
    in
    if not env.creatable || text == "" || not room then
        []

    else
        List.take 1 (named ++ created)


add : List (Option id) -> State id -> State id
add opts ((State state) as current) =
    append (List.filter (\opt -> not (isChosen (Option.value opt) state.selected)) opts) current


{-| Tells a screen reader about a change made from the closed field. The open list
has its own status line, which says it already. Every announcement is a new text
node (keyed by `saidTicket`), so that two changes that read the same ("Value
removed" twice) are both announced, and the text goes away after a few seconds, so
that a screen reader in browse mode does not find an old one.
-}
say : Said -> State id -> ( State id, Cmd (Msg id) )
say said (State state) =
    if state.open then
        ( State { state | said = Nothing }, Cmd.none )

    else
        ( State { state | said = Just said, saidTicket = state.saidTicket + 1 }
        , Process.sleep 5000 |> Task.perform (\_ -> Unsay (state.saidTicket + 1))
        )



-- ATTRIBUTES


{-| A setting of a multi select. Make them with the functions below and pass a
list to `view`; later attributes win over earlier ones.
-}
type Attribute id msg
    = Attribute (Config id msg -> Config id msg)


configure : List (Attribute id msg) -> Config id msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        Types.defaultConfig
        attributes


updateField : (Field.Config -> Field.Config) -> Attribute id msg
updateField change =
    Attribute (\config -> { config | field = change config.field })


{-| Local options. The component filters and ranks them itself as the user
types. The default is no options. Use `options` or `remote`, not both: the later
one wins.

    MultiSelect.options [ Select.option "books" "Books", Select.option "toys" "Toys" ]

-}
options : List (Option id) -> Attribute id msg
options list =
    Attribute (\config -> { config | options = Loaded list, freshness = Freshness.Fresh })


{-| Options from the backend, as a `Remote` (see [Klar.Remote](Klar-Remote)).
The list shows loading rows while the data is `Loading` or `NotAsked`, a compact
error with a retry button on `Failed` (see `onRetry`), the empty state on
`Loaded []`, and the options on `Loaded`. Options that are `Kept` stay in the
list: dimmed and busy while they are refreshed, and with "Old data from 14:05"
and a retry (`onRetry`) at the top of the list when the last refresh failed.

    MultiSelect.remote model.categories

-}
remote : Remote (List (Option id)) -> Attribute id msg
remote data =
    let
        ( current, freshness ) =
            Freshness.settleInPopup data
    in
    Attribute (\config -> { config | options = current, freshness = freshness })


{-| The server does the searching. The component shows the options exactly as
they come and does not filter them; the application fetches when
`MultiSelect.query` changes, which waits for a pause of 300 ms in the typing, so
**write no debounce of your own** (drop an answer whose query is no longer the current
one). While the options are `NotAsked` (nothing fetched
yet, or a text too short to search for) the list says "Type to search". Chosen
values keep their labels as chips even when a later search no longer returns
them.

The hits of a search go only to `MultiSelect.remote`. Do not pass them to
`setOptions`: that sets the chosen values (see `setOptions`), so every hit
would become chosen. Use `setOptions` once, for the values that were saved with
the record.

    -- in update
    CategoriesMsg inner ->
        let
            ( categories, cmd ) =
                MultiSelect.update inner model.categories
        in
        if MultiSelect.query categories /= MultiSelect.query model.categories then
            ( { model | categories = categories, found = Remote.refresh model.found }
            , Cmd.batch [ Cmd.map CategoriesMsg cmd, searchCategories (MultiSelect.query categories) ]
            )

        else
            ( { model | categories = categories }, Cmd.map CategoriesMsg cmd )

    -- in view
    MultiSelect.view CategoriesMsg [ MultiSelect.serverSearch, MultiSelect.remote model.found ] model.categories

`Remote.refresh` keeps the hits of the last search on screen, dimmed and busy,
until the new ones arrive, so the list does not flash empty on every pause in the
typing.

While the options still are the hits of an earlier search (from the first key until the
answer) none of them is highlighted, so Enter pressed at once never chooses one of them: it
sends the search without the pause. The arrow keys and the mouse still choose them.

-}
serverSearch : Attribute id msg
serverSearch =
    Attribute (\config -> { config | serverSearch = True })


{-| The message to send when the user presses the "Try again" button of the error
shown when `remote` options failed. The button appears only for problems that are
worth retrying (network trouble, timeouts, server errors); while it is shown,
Enter in the search box sends the message as well. For other problems (no
access, not found ...) nothing is retried, and Enter does nothing.

    MultiSelect.onRetry ReloadCategories

-}
onRetry : msg -> Attribute id msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| The label above the field. It names the multi select for screen readers.
-}
label : String -> Attribute id msg
label text =
    updateField (Field.setLabel text)


{-| Keeps the label for screen readers but does not draw it. Use it when the
surroundings already name the field, as in a toolbar or a table cell. It needs a
`label`.
-}
labelHidden : Attribute id msg
labelHidden =
    updateField Field.setLabelHidden


{-| A short help text under the field. Screen readers read it with the field
(`aria-describedby`).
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

    MultiSelect.errorMaybe model.categoriesError

-}
errorMaybe : Maybe String -> Attribute id msg
errorMaybe maybe =
    updateField (Field.setError maybe)


{-| Marks the field as required: an asterisk after the label and
`aria-required` for screen readers. It does not validate anything; show a
problem with `error`, for example when `values` is empty.
-}
required : Attribute id msg
required =
    updateField (Field.setRequired True)


{-| A text after the label of a field that is not `required`, such as
"(optional)". Required fields show no such text.
-}
optionalText : String -> Attribute id msg
optionalText text =
    updateField (Field.setOptionalText text)


{-| The text shown while nothing is chosen. Default "Select ..." (in the
language of `settings`).
-}
placeholder : String -> Attribute id msg
placeholder text =
    Attribute (\config -> { config | placeholder = Just text })


{-| The placeholder of the search box in the open list. Default "Search ..."
(in the language of `settings`).
-}
searchPlaceholder : String -> Attribute id msg
searchPlaceholder text =
    Attribute (\config -> { config | searchPlaceholder = Just text })


{-| Shows a small × in the field that removes all chosen values. Nothing is
shown while no value is chosen.
-}
clearable : Attribute id msg
clearable =
    Attribute (\config -> { config | clearable = True })


{-| Offers a first row `Create “Acme Ltd”` (for a search text "Acme Ltd") when
the search text matches no option exactly, ignoring case and diacritics.
Choosing it adds a new value and keeps the list open: the typed text is the
label, and the value is what the function you give makes of the text (the text
itself for a select of `String`s, or a value of your own type). Add it to your
options if it should stay in the list.

    MultiSelect.creatable identity

The row is an option of the listbox (`role="option"`), first in the list, so
Enter right after typing chooses it; a click chooses it too, and the arrows move
past it like any option. Its text follows the language of
`settings` (`Create “Acme Ltd”`, `Opprett «Acme Ltd»`). The chip of a created
value shows the typed text even though it is not one of your options. There is
no message for the creation (Klar components have no out-messages): compare
`MultiSelect.values` before and after `update`, as for any change.

**Choosing from a directory, or typing a new value.** Give the values a type of
your own with a case for each, so a created text can never be mistaken for an id
of the directory. A guest list of people and external email addresses:

    type Guest
        = Person PersonId
        | ExternalAddress String

    MultiSelect.view GuestsMsg
        [ MultiSelect.label "Guests"
        , MultiSelect.options (List.map (\p -> Select.option (Person p.id) p.name) people)
        , MultiSelect.creatable ExternalAddress
        , MultiSelect.errorMaybe (invalidAddress (MultiSelect.values model.guests))
        ]
        model.guests

The text is taken as typed (trimmed). Check it yourself after `update` (an
email address, say) and show the problem with `errorMaybe`; the value stays
chosen until the user removes its chip. It works the same with `serverSearch`:
the row is offered for any text that none of the current options matches.

Text that is typed but not chosen is not lost when the user leaves the list (Tab, a press
outside, a click on the field): the option it names is chosen, or the new value when no
option matches. Text that still finds options is a search, and it is dropped. Escape,
Alt+ArrowUp and `close` always drop it.

-}
creatable : (String -> id) -> Attribute id msg
creatable make =
    Attribute (\config -> { config | creatable = Just make })


{-| While `True` the field is dimmed, cannot be focused or opened, and its chips
have no remove buttons. The values are kept. Pass a field of your model, for
example while a form is saving. The default is `False`.

When it becomes `True` while the list is open, the list closes and the field keeps the
focus until the user moves on; so with `readOnly`. It does not open again by itself.

-}
disabled : Bool -> Attribute id msg
disabled value_ =
    Attribute (\config -> { config | disabled = value_ })


{-| How to write a value that is in none of the options, for example a saved
value with a server search whose hits do not contain it. Without it the chip says
"Unknown value". The label of an option you know about is always its own; use
`setOptions` to give the select those options.

    MultiSelect.valueText CustomerId.toString

-}
valueText : (id -> String) -> Attribute id msg
valueText toText =
    Attribute (\config -> { config | valueText = Just toText })


{-| While `True` the field shows its chips but does not let the user change
them: the list does not open, and there is no chevron, clear button or remove
button. Unlike `disabled`, a read-only field can be focused. The default is
`False`. An open list closes, and the focus goes to the field.
-}
readOnly : Bool -> Attribute id msg
readOnly value_ =
    Attribute (\config -> { config | readOnly = value_ })


{-| The height of the field: `Small`, `Medium` or `Large` from
[Klar.Theme](Klar-Theme). The default is `Medium`. The chips are small in a
`Small` field and medium otherwise.
-}
size : Size -> Attribute id msg
size value_ =
    Attribute (\config -> { config | size = value_ })


{-| How many rows the open list shows before it scrolls. The default is 8;
numbers below 3 or above 20 are brought into that range. Group headings take a
row each.
-}
visibleRows : Int -> Attribute id msg
visibleRows n =
    Attribute (\config -> { config | visibleRows = clamp 3 20 n })


{-| The settings of the application (`Klar.Settings`): the time zone of the time in
"Old data from 14:05", and the language of the built-in text (the placeholders, the
search box, the chip and button labels, the counts under the list, the empty and
error states and the labels for screen readers; English by default, see
[Klar.Locale](Klar-Locale)). Without it the time is written in UTC and ends in "UTC".

    MultiSelect.settings model.settings

-}
settings : Settings -> Attribute id msg
settings given =
    Attribute (\config -> { config | settings = given, locale = Settings.locale given })


{-| The most values the user can choose, at least 1. By default there is no
limit. When the limit is reached the options that are not chosen are dimmed and
cannot be chosen, "Select all" adds only as many values as are left, and the
status line reads "3 of max 3 selected". The limit is not applied to
`setValues` and `setOptions`.

    MultiSelect.maxSelected 3

-}
maxSelected : Int -> Attribute id msg
maxSelected n =
    Attribute (\config -> { config | maxSelected = Just (max 1 n) })


{-| Shows at most this many chips and a "+N" chip for the rest. The default is
5, so that the field does not grow with the selection: "Select all" on a long
list would otherwise fill the page. The chips wrap onto as many lines as they
need, so a higher number makes a taller field; 200 is the most. The "+N" chip
names the hidden values in its tooltip, and the list shows every chosen value
ticked.
-}
maxVisibleChips : Int -> Attribute id msg
maxVisibleChips n =
    Attribute (\config -> { config | maxVisibleChips = Just (max 0 n) })



-- VIEW


{-| The multi select. It takes the constructor that wraps the component's `Msg`
in your own message type, a list of attributes, and the state.

    MultiSelect.view CategoriesMsg
        [ MultiSelect.label "Product categories"
        , MultiSelect.options categoryOptions
        , MultiSelect.maxSelected 5
        ]
        model.categories

Always give the field a `label`; `labelHidden` keeps it off the screen but
available to screen readers.

-}
view : (Msg id -> msg) -> List (Attribute id msg) -> State id -> Html msg
view toMsg attributes ((State state) as current) =
    let
        config =
            configure attributes

        field =
            Field.setId state.id config.field

        t =
            Popup.texts config.locale

        env =
            { options = Remote.withDefault [] config.options
            , filterLocally = not config.serverSearch
            , creatable = config.creatable /= Nothing
            }

        interactive =
            not config.disabled && not config.readOnly

        leave =
            toMsg (Leave env (pressFor config state.query (isOld config)) { refocus = False })
    in
    -- Always wrapped: an error that appears while the list is open must not
    -- rebuild the field and take the focus out of the search box.
    Field.view field
        (Html.div
            (Internal.cls
                [ "klar-anchor"
                , "klar-anchor--block"
                , "klar-select"
                , "klar-select--multi"
                , if state.open && interactive then
                    "klar-select--open"

                  else
                    ""
                ]
                -- Focus that leaves the field and its open list closes the list,
                -- without taking focus back: the press outside goes on to its
                -- target (see viewPopup).
                :: ChoicePopup.onFocusLeave
                    { id = state.id, popup = popupId state.id, search = searchId state.id, open = state.open && interactive }
                    { left = leave, lost = toMsg FocusSearch }
            )
            [ viewControl toMsg config field t env current
            , if state.open && interactive then
                viewPopup toMsg config t env current

              else if state.open then
                -- The list went away with the focus in it: the field was made read-only or
                -- disabled while it was open (a save of every pick). The guard looks once.
                Html.span [ Internal.cls [ "klar-select__guard" ] ]
                    [ Focus.settle { lost = toMsg (Blocked { dropped = True }), found = toMsg (Blocked { dropped = False }) } ]

              else
                Html.text ""
            ]
        )


{-| A click on a ×: with the mouse (`detail` 1 or more) it removes the value and
the focus goes to the field; from Enter or Space (`detail` 0) it works as Delete,
so the focus stays on the chips.
-}
removeClick : (Msg id -> msg) -> Option id -> Int -> Int -> Decode.Decoder msg
removeClick toMsg opt position count =
    Decode.oneOf [ Decode.field "detail" Decode.int, Decode.succeed 0 ]
        |> Decode.map
            (\clicks ->
                if clicks > 0 then
                    toMsg (Remove opt)

                else
                    toMsg (RemoveFocused opt (forwardTarget position count))
            )


{-| The keys of a ×: the arrows, Home and End move the focus between the chips
(past the last one, and with End and Escape, back to the field); Delete and
Backspace remove the value, on a fresh press only (a held key would go on
removing the chips the focus moves to).
-}
removeKey : (Msg id -> msg) -> Option id -> Int -> Int -> Decode.Decoder { message : msg, stopPropagation : Bool, preventDefault : Bool }
removeKey toMsg opt position count =
    Decode.map2 Tuple.pair
        Internal.keyEvent
        (Decode.oneOf [ Decode.field "repeat" Decode.bool, Decode.succeed False ])
        |> Decode.andThen
            (\( event, repeated ) ->
                let
                    handled message =
                        Decode.succeed { message = toMsg message, stopPropagation = True, preventDefault = True }
                in
                if event.ctrl || event.meta || event.alt || event.shift then
                    Decode.fail "modifier"

                else
                    case event.key of
                        "ArrowLeft" ->
                            handled (FocusChip (Basics.max 0 (position - 1)))

                        "ArrowRight" ->
                            if position + 1 < count then
                                handled (FocusChip (position + 1))

                            else
                                handled FocusField

                        "Home" ->
                            handled (FocusChip 0)

                        "End" ->
                            handled FocusField

                        "Escape" ->
                            handled FocusField

                        "Backspace" ->
                            if repeated then
                                Decode.fail "a held key"

                            else
                                handled (RemoveFocused opt (backTarget position count))

                        "Delete" ->
                            if repeated then
                                Decode.fail "a held key"

                            else
                                handled (RemoveFocused opt (forwardTarget position count))

                        _ ->
                            Decode.fail "unhandled key"
            )


{-| The message for choosing the "Create" row: the typed text as the label, and
the value the `creatable` function makes of it.
-}
createMsg : Config id msg -> String -> Msg id
createMsg config text =
    createdOption config text
        |> Maybe.map CreateValue
        |> Maybe.withDefault NoOp


createdOption : Config id msg -> String -> Maybe (Option id)
createdOption config text =
    config.creatable |> Maybe.map (\make -> Option.option (make text) text)


pressFor : Config id msg -> String -> Bool -> Popup.Context id
pressFor config text old =
    { visibleRows = config.visibleRows
    , old = old
    , created = createdOption config (String.trim text)
    , limit = config.maxSelected
    }


{-| Whether the options are not the answer to the search `query` reports: they are being
fetched again, or that failed.
-}
isOld : Config id msg -> Bool
isOld config =
    config.serverSearch && config.freshness /= Freshness.Fresh


viewControl : (Msg id -> msg) -> Config id msg -> Field.Config -> Popup.Texts -> Popup.Env id -> State id -> Html msg
viewControl toMsg config field t env (State state) =
    let
        interactive =
            not config.disabled && not config.readOnly

        count =
            List.length state.selected

        -- The field shows this many chips and "+N" for the rest, so it does
        -- not grow with the selection ("Select all" on a long list would give
        -- a field half a screen high). Every value stays reachable: the "+N"
        -- chip names the hidden ones in its tooltip, a screen reader hears the
        -- first ten in the summary, and the list shows them all ticked.
        chipLimit =
            min 200 (Maybe.withDefault defaultVisibleChips config.maxVisibleChips)

        resolved =
            resolve config env.options (List.take (max (chipLimit + hiddenPreview) 10) state.selected)

        visibleChips =
            List.take chipLimit resolved

        hiddenChips =
            List.take hiddenPreview (List.drop chipLimit resolved)

        hiddenCount =
            count - List.length visibleChips

        openMsg =
            toMsg (Open env "")

        tagSize =
            if config.size == Small then
                Small

            else
                Medium

        summary =
            if count == 0 then
                Maybe.withDefault t.placeholder config.placeholder

            else
                t.selected count
                    ++ ": "
                    ++ String.join ", " (spokenNames t (List.take 10 resolved))
                    ++ (if count > 10 then
                            ", …"

                        else
                            ""
                       )

        typed =
            Just (\char -> toMsg (Open env char))

        triggerKeys =
            if interactive && not state.open then
                Popup.onTriggerKeys
                    ([ ( "Enter", openMsg ), ( " ", openMsg ), ( "ArrowDown", openMsg ), ( "ArrowUp", openMsg ), ( "Alt+ArrowDown", openMsg ) ]
                        ++ [ ( "Home", toMsg (OpenAt env (pressFor config "" (isOld config)) Popup.MoveFirst) )
                           , ( "End", toMsg (OpenAt env (pressFor config "" (isOld config)) Popup.MoveLast) )
                           ]
                        ++ (if count > 0 then
                                [ ( "Backspace", toMsg RemoveLast ) ]

                            else
                                []
                           )
                        ++ (if removableCount > 0 then
                                [ ( "ArrowLeft", toMsg (FocusChip (removableCount - 1)) ) ]

                            else
                                []
                           )
                    )
                    typed

            else if interactive then
                -- Keys typed after the list opened but before focus reached its
                -- search box (Elm moves focus a frame later) still belong to the
                -- search: text, Backspace, arrows, Enter, Escape and Tab.
                Popup.onWindowKeys
                    { typed = \char -> toMsg (Open env char)
                    , backspace = toMsg (Backspace env)
                    , move = \move -> toMsg (Key env (pressFor config state.query (isOld config)) move)
                    , close = toMsg Close
                    , leave = toMsg (Leave env (pressFor config state.query (isOld config)) { refocus = False })
                    }

            else
                Internal.noAttr

        chipMark opt =
            case ( Option.color opt, Option.tone opt ) of
                ( Just value, _ ) ->
                    [ Tag.color value ]

                ( Nothing, Just value ) ->
                    [ Tag.tone value ]

                ( Nothing, Nothing ) ->
                    []

        -- The chips with a × are numbered in the order they are drawn: the ×
        -- are not Tab stops (`tabindex` -1), the arrow keys go between them.
        removableCount =
            if interactive then
                List.length (List.filter isLabelled visibleChips)

            else
                0

        chip ( position, item ) =
            case item of
                Labelled opt ->
                    Html.span [ Internal.cls [ "klar-select__chip" ] ]
                        [ Tag.view
                            ([ Tag.size tagSize, Tag.settings config.settings ]
                                ++ chipMark opt
                                ++ (if interactive then
                                        [ Tag.onRemove (toMsg (Remove opt))
                                        , TagSetup.removeAttrs
                                            [ Attr.id (chipId state.id position)
                                            , Attr.tabindex -1
                                            , Event.on "click" (removeClick toMsg opt position removableCount)
                                            , Event.custom "keydown" (removeKey toMsg opt position removableCount)
                                            ]
                                        ]

                                    else
                                        []
                                   )
                            )
                            (Option.label opt)
                        ]

                Unresolved _ ->
                    -- no label to name a remove button after: the chip is only a
                    -- place holder until the options arrive
                    Html.span [ Internal.cls [ "klar-select__chip", "klar-select__chip--unknown" ] ]
                        [ Tag.view [ Tag.size tagSize, Tag.outline, Tag.settings config.settings ] (chipText t item) ]

                Unlisted ->
                    Html.span [ Internal.cls [ "klar-select__chip", "klar-select__chip--unknown" ] ]
                        [ Tag.view [ Tag.size tagSize, Tag.outline, Tag.settings config.settings ] (chipText t item) ]

        more =
            if hiddenCount > 0 then
                Html.span
                    [ Internal.cls [ "klar-select__chip", "klar-select__more" ]
                    , Attr.title
                        (t.moreLabel hiddenCount
                            ++ ": "
                            ++ String.join ", " (List.map (chipText t) hiddenChips)
                            ++ (if hiddenCount > List.length hiddenChips then
                                    ", …"

                                else
                                    ""
                               )
                        )
                    ]
                    [ Tag.view [ Tag.size tagSize, Tag.outline ] (t.more hiddenCount) ]

            else
                Html.text ""
    in
    Html.div
        [ Internal.cls
            [ "klar-input"
            , "klar-input--" ++ Internal.sizeSuffix config.size
            , "klar-select__control"
            , "klar-select__control--multi"
            , if FieldConfig.error field /= Nothing then
                "klar-input--invalid"

              else
                ""
            , if config.disabled then
                "klar-input--disabled"

              else
                ""
            , if config.readOnly then
                "klar-input--readonly"

              else
                ""
            ]
        , if interactive then
            Event.on "click"
                (fromRemoveButton
                    |> Decode.andThen
                        (\isRemove ->
                            if isRemove then
                                Decode.fail "chip removed"

                            else if state.open then
                                -- a click on the field closes its open list
                                Decode.succeed (toMsg (Leave env (pressFor config state.query (isOld config)) { refocus = True }))

                            else
                                Decode.succeed openMsg
                        )
                )

          else
            Internal.noAttr
        , -- While the list is open, a press on the field (or a ×) leaves focus
          -- in the search box, so the list does not take it for focus leaving.
          Internal.attrIf (interactive && state.open) (Internal.onMouseDownPrevent (toMsg NoOp))
        ]
        [ Html.button
            (Field.controlAttributes field
                ++ [ Internal.cls [ "klar-select__trigger", "klar-select__trigger--overlay" ]
                   , Attr.type_ "button"
                   , Attr.attribute "role" "combobox"
                   , Attr.attribute "aria-haspopup" "listbox"
                   , Attr.attribute "aria-expanded"
                        (if state.open && interactive then
                            "true"

                         else
                            "false"
                        )
                   , Internal.attrIf (state.open && interactive) (Attr.attribute "aria-controls" (popupId state.id))
                   , Attr.disabled (config.disabled && not state.held)
                   , Internal.attrIf (config.disabled && state.held) (Attr.attribute "aria-disabled" "true")
                   , Internal.attrIf state.held (Event.on "blur" (Decode.succeed (toMsg LetGo)))
                   , Internal.attrIf config.readOnly (Attr.attribute "aria-readonly" "true")
                   , triggerKeys
                   ]
            )
            [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text summary ] ]
        , Html.div [ Internal.cls [ "klar-select__chips" ] ]
            (if count == 0 then
                [ Html.span [ Internal.cls [ "klar-select__placeholder" ], Attr.attribute "aria-hidden" "true" ]
                    [ Html.text (Maybe.withDefault t.placeholder config.placeholder) ]
                ]

             else
                List.map chip (numbered visibleChips) ++ [ more ]
            )
        , if config.clearable && interactive && count > 0 then
            Popup.viewClearButton t.clearAll (toMsg ClearAll)

          else
            Html.text ""
        , if config.readOnly then
            Html.text ""

          else
            Popup.viewChevron

        -- always on the page, so that a change is announced when it happens;
        -- a new key for every announcement (see `say`)
        , Html.Keyed.node "span"
            [ Internal.cls [ "klar-sr-only" ]
            , Attr.attribute "role" "status"
            , Attr.attribute "aria-live" "polite"
            ]
            [ ( String.fromInt state.saidTicket
              , Html.text
                    (case state.said of
                        Just (RemovedValue (Just name)) ->
                            t.removed name

                        Just (RemovedValue Nothing) ->
                            t.removedValue

                        Just RemovedAll ->
                            t.removedAll

                        Nothing ->
                            ""
                    )
              )
            ]
        ]


viewPopup : (Msg id -> msg) -> Config id msg -> Popup.Texts -> Popup.Env id -> State id -> Html msg
viewPopup toMsg config t env (State state) =
    let
        rows =
            Popup.cachedRows state.cache env state.query

        geometry =
            Popup.geometry config.visibleRows rows

        old =
            isOld config

        leave =
            toMsg (Leave env (pressFor config state.query old) { refocus = False })

        highlighted =
            Popup.highlight (Popup.isWaiting env old state) state.highlighted rows

        count =
            List.length state.selected

        remaining =
            Maybe.map (\limit -> max 0 (limit - count)) config.maxSelected

        atMax =
            remaining == Just 0

        loaded =
            isLoaded config.options

        hasRows =
            loaded && rows.optionRows > 0

        canSelectAll =
            hasRows && not atMax && anyLeftToChoose (State state) rows.matched

        canClear =
            count > 0

        navigation =
            if hasRows then
                let
                    bindings =
                        Popup.keyBindings (Key env (pressFor config state.query old) >> toMsg)
                in
                if highlighted == Nothing && state.query == state.searched && Popup.isJust staleRetry then
                    -- the search failed and its old hits are shown: Enter tries again
                    { bindings | handled = ( "Enter", Maybe.withDefault (toMsg NoOp) staleRetry ) :: bindings.handled }

                else
                    bindings

            else
                -- Enter never submits a surrounding form; it retries only
                -- when "Try again" is on screen, and sends a search that waits for
                -- a pause, also when that is typed after a failure
                { handled =
                    [ ( "Enter"
                      , if state.query == state.searched then
                            Maybe.withDefault (toMsg SearchNow) retry

                        else
                            toMsg SearchNow
                      )
                    ]
                , whenEmpty = []
                }

        -- The "Old data" notice above the list has a "Try again" button that
        -- Tab reaches.
        staleRetry =
            if hasRows then
                Popup.noticeRetry config.freshness config.onRetry

            else
                Nothing

        -- What Enter and Tab do on a failure depends on whether a "Try again"
        -- button is on screen: the problem must be worth retrying and the
        -- application must have said what retrying means.
        retry =
            case config.options of
                Failed problem ->
                    Popup.retryFor problem config.onRetry

                _ ->
                    Nothing

        retryFocusable =
            Popup.isJust retry

        actionsFocusable =
            (hasRows && (canSelectAll || canClear)) || emptyFooter

        -- "No matches" / "No options" keep the footer with "Clear all" while
        -- anything is chosen, so a search that matches nothing cannot hide it
        emptyFooter =
            loaded && rows.optionRows == 0 && canClear

        keys =
            Popup.onSearchKeys
                { handled = navigation.handled ++ [ ( "Escape", toMsg Close ), ( "Alt+ArrowUp", toMsg Close ) ]
                , whenEmpty = navigation.whenEmpty
                , passive =
                    ( "Shift+Tab", leave )
                        :: (if retryFocusable || actionsFocusable || Popup.isJust staleRetry then
                                []

                            else
                                [ ( "Tab", leave ) ]
                           )
                        ++ (if String.isEmpty state.query && count > 0 then
                                [ ( "Backspace", toMsg RemoveLast ) ]

                            else
                                []
                           )
                }

        leaveOnTab isLast =
            if isLast then
                [ Popup.onKeydown { handled = [], passive = [ ( "Tab", leave ) ] } ]

            else
                []

        actions =
            [ Button.view
                [ Button.small
                , Button.ghost
                , Button.disabled (not canSelectAll)
                , Button.onClick (toMsg (SelectAllMatched env config.maxSelected))
                , Button.htmlAttrs (Internal.onMouseDownPrevent (toMsg NoOp) :: leaveOnTab (canSelectAll && not canClear))
                ]
                (if String.isEmpty (String.trim state.query) then
                    t.selectAll

                 else
                    t.selectAllFiltered
                )
            , clearButton
            ]

        clearButton =
            Button.view
                [ Button.small
                , Button.ghost
                , Button.disabled (not canClear)
                , Button.onClick (toMsg ClearAll)
                , Button.htmlAttrs (Internal.onMouseDownPrevent (toMsg NoOp) :: leaveOnTab canClear)
                ]
                t.clearAll

        statusSuffix =
            " · "
                ++ (case config.maxSelected of
                        Just limit ->
                            t.selectedOfMax count limit

                        Nothing ->
                            t.selected count
                   )

        status =
            Popup.statusText t env.filterLocally state.query rows ++ statusSuffix

        rowConfig =
            { idBase = state.id
            , query = state.query
            , highlighted = highlighted
            , setSize = rows.optionRows
            , indicator = Popup.CheckBox
            , isSelected = \opt -> isChosen (Option.value opt) state.selected
            , isBlocked = \_ -> atMax
            , selectedFollowsHighlight = False
            , onPick = Toggle >> toMsg
            , onCreate =
                \text ->
                    if atMax then
                        toMsg NoOp

                    else
                        toMsg (createMsg config text)
            , onHover = Hover >> toMsg
            , noop = toMsg NoOp
            , texts = t
            }

        listAttributes =
            [ VirtualList.rowHeight Popup.rowHeight
            , VirtualList.height (Popup.listHeight config.visibleRows)
            , VirtualList.htmlAttrs
                [ Internal.cls [ "klar-select__list" ]
                , Attr.attribute "role" "listbox"
                , Attr.attribute "aria-multiselectable" "true"
                , Internal.attrMaybe (Attr.attribute "aria-label") (FieldConfig.label config.field)

                -- dragging the scrollbar must not take focus from the search box
                , Internal.onMouseDownPrevent (toMsg NoOp)
                ]
            ]

        list =
            if rows.grouped then
                VirtualList.viewGrouped (ListMsg >> toMsg)
                    listAttributes
                    { items = rows.rows, viewRow = Popup.viewRow rowConfig, viewHeader = Popup.viewPinned }
                    state.list

            else
                VirtualList.view (ListMsg >> toMsg)
                    listAttributes
                    { items = rows.rows, viewRow = Popup.viewRow rowConfig }
                    state.list

        loadedBody =
            if rows.optionRows == 0 then
                Html.div []
                    [ if String.isEmpty (String.trim state.query) then
                        Popup.viewEmpty Icon.inbox t.noOptions Nothing

                      else
                        Popup.viewEmpty Icon.search t.noMatches (Just (t.noMatchesFor (String.trim state.query)))
                    , if emptyFooter then
                        Popup.viewFooter
                            (case config.maxSelected of
                                Just limit ->
                                    t.selectedOfMax count limit

                                Nothing ->
                                    t.selected count
                            )
                            [ clearButton ]

                      else
                        Html.text ""
                    ]

            else
                Html.div
                    [ Internal.cls [ Freshness.className config.freshness ], Freshness.busyAttr config.freshness ]
                    [ Popup.viewNotice
                        { locale = config.locale
                        , settings = config.settings
                        , onRetry = config.onRetry
                        , refocus = toMsg FocusSearch
                        , leave =
                            if actionsFocusable then
                                -- Tab goes on to "Select all" and "Clear all"
                                Nothing

                            else
                                Just leave
                        }
                        config.freshness
                    , list
                    , Popup.viewFooter status actions
                    ]

        body =
            case config.options of
                Loaded _ ->
                    loadedBody

                Kept _ ->
                    loadedBody

                Failed problem ->
                    Popup.viewFailure
                        { locale = config.locale
                        , onRetry = retry
                        , focusable = True
                        , refocus = toMsg FocusSearch
                        , leave = leave
                        , noop = toMsg NoOp
                        }
                        problem

                Loading ->
                    viewLoading t

                NotAsked ->
                    -- with serverSearch, NotAsked means no request was made
                    -- (also when the text is too short to search for)
                    if config.serverSearch then
                        Popup.viewEmpty Icon.search t.typeToSearch Nothing

                    else
                        viewLoading t
    in
    -- No click-away layer that takes the press: the layer lets the pointer
    -- through, so one click on a button outside the list (Save in the footer
    -- of a drawer) both closes the list (the focus leaves the field, see
    -- onFocusLeave in view) and presses the button.
    Popup.viewLayer { close = toMsg Close, dismiss = leave }
        (Html.div
            [ Internal.cls [ "klar-popup", "klar-select__popup" ]
            , Attr.id (popupId state.id)
            , Internal.onClickStop (toMsg NoOp)
            , Popup.holdSearchFocus (toMsg NoOp)
            ]
            [ Popup.viewSearch
                { id = searchId state.id
                , listboxId =
                    if hasRows then
                        Just (listboxId state.id)

                    else
                        Nothing
                , query = state.query
                , placeholder = Maybe.withDefault t.searchPlaceholder config.searchPlaceholder
                , label = t.searchLabel
                , activeDescendant =
                    if loaded then
                        Popup.activeDescendant state.id geometry state.list highlighted

                    else
                        Nothing
                , onInput = QueryChanged env >> toMsg
                , onFocus = toMsg (SearchFocused env)
                , keys = keys
                , loading = Remote.isLoading config.options
                , loadingLabel = t.loading
                , clearLabel = t.clearQuery
                , noop = toMsg NoOp
                }
            , body
            , Popup.viewStatus
                (Popup.liveStatusText t
                    { pending =
                        case config.options of
                            Loaded _ ->
                                Nothing

                            Kept _ ->
                                Nothing

                            Failed _ ->
                                Just ""

                            NotAsked ->
                                if config.serverSearch then
                                    Just t.typeToSearch

                                else
                                    Just t.loading

                            Loading ->
                                Just t.loading
                    , filterLocally = env.filterLocally
                    , query = state.query
                    , suffix = statusSuffix
                    }
                    rows
                )
            ]
        )
