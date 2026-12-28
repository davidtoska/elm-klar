module Klar.Menu.Popup exposing
    ( ActionConfig
    , Item(..)
    , Mark(..)
    , PopupConfig
    , SubmenuConfig
    , checkItem
    , close
    , danger
    , disabledItem
    , heading
    , item
    , link
    , newTab
    , radioItem
    , separator
    , submenu
    , update
    , viewPopup
    , withHint
    , withIcon
    , withShortcut
    )

{-| The items, the state changes and the open menu of `Klar.Menu`, shared with
`Klar.Menubar`, whose menus are the same menus. Not meant for application code:
`Klar.Menu.Item` is this `Item`.
-}

import Browser.Dom as Dom
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode exposing (Decoder)
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Kbd as Kbd
import Klar.Kbd.Aria as Aria
import Klar.Link.Destination as Destination exposing (Target)
import Klar.Locale as Locale
import Klar.Menu.Core exposing (Highlight(..), MenuMsg(..), MenuState(..), Pointed(..), Row(..), openWith, popupId, triggerIdOf)
import Klar.Menu.Scroll as Scroll
import Klar.Menu.TypeAhead as TypeAhead
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut exposing (Keys)
import Process
import Task


{-| See `Klar.Menu.update`. Keyboard focus follows the highlight onto a link
item (see `followFocus`).
-}
update : MenuMsg -> MenuState -> ( MenuState, Cmd MenuMsg )
update msg current =
    case msg of
        Among rows inner ->
            update inner (relocate rows current)

        _ ->
            updateFocused msg current


updateFocused : MenuMsg -> MenuState -> ( MenuState, Cmd MenuMsg )
updateFocused msg current =
    let
        ( MenuState next, cmd ) =
            updateState msg current

        ( linkFocus, focusCmd ) =
            case msg of
                FocusItem _ ->
                    ( next.open, Nothing )

                Pin _ link_ ->
                    ( next.open && (next.linkFocus || link_ /= Nothing), Nothing )

                _ ->
                    followFocus (byPointer msg) current (MenuState next)

        updated =
            MenuState { next | linkFocus = linkFocus }
    in
    -- no batch when there is nothing to add: a menu that closes with Tab, or
    -- the pointer over a menu that has focus, sends no command at all
    case focusCmd of
        Just focusing ->
            ( updated, Cmd.batch [ cmd, focusing ] )

        Nothing ->
            ( updated, cmd )


byPointer : MenuMsg -> Bool
byPointer msg =
    case msg of
        Hover _ ->
            True

        HoverSettled _ _ ->
            True

        _ ->
            False


{-| Focus stays on the menu, which names the highlighted row with
`aria-activedescendant`, except on a link item that the keyboard highlights:
only an `<a href>` that has focus is followed by `Enter` (and opened in a new tab
by `Ctrl+Enter`), and Elm cannot click one. So when a key moves the highlight in
an open menu, focus goes to the menu and then to the highlighted row; a link
(`tabindex="-1"`) takes it, any other row (a `div` without `tabindex`) cannot,
and focus stays on the menu. The keys of a focused link bubble to the menu, so
they work the same. A highlight that is not an index yet (`FirstItem` when the
menu opens) is found by the menu's `focus` handler, which knows the items, and is
an index from then on (`Pin`), so an item that arrives above it does not take it.

Items that arrive or go while a row has focus change the row under the focus, or
take it away: no message says so, and the guard brings focus back
(`focusGuard`).

The pointer never moves focus onto a link: `focus()` scrolls a half-hidden row
into view, which would move the rows under the pointer. A highlight that the
pointer moves takes focus back to the menu, and only when a key had moved it onto
a row (`linkFocus`): otherwise the pointer sends no command. `Enter` on the menu
with a link highlighted then moves focus to the link (`FocusItem`), and the next
`Enter` follows it.

Answers whether focus may now be on a row, and the command, if any.

-}
followFocus : Bool -> MenuState -> MenuState -> ( Bool, Maybe (Cmd MenuMsg) )
followFocus pointer (MenuState before) (MenuState after) =
    if not after.open then
        ( False, Nothing )

    else if before.open && (before.highlight /= after.highlight || before.path /= after.path) then
        case ( pointer, after.highlight ) of
            ( False, Index index ) ->
                ( True
                , Dom.focus (popupId after.id)
                    |> Task.onError (\_ -> Task.succeed ())
                    |> Task.andThen (\_ -> Dom.focus (optionId after.id after.path index))
                    |> Task.attempt (\_ -> Noop)
                    |> Just
                )

            ( False, _ ) ->
                ( False, Just (Internal.focus (popupId after.id) Noop) )

            ( True, _ ) ->
                if before.linkFocus then
                    ( False, Just (Internal.focus (popupId after.id) Noop) )

                else
                    ( False, Nothing )

    else
        ( before.linkFocus && before.open, Nothing )


updateState : MenuMsg -> MenuState -> ( MenuState, Cmd MenuMsg )
updateState msg ((MenuState state) as current) =
    case msg of
        Among _ _ ->
            -- taken apart by `update`
            ( current, Cmd.none )

        Toggle target ->
            if state.open then
                close current

            else
                openWith target current

        OpenWith target ->
            openWith target current

        Close ->
            close current

        -- `Tab` leaves the menu: the browser moves focus on, and the menu must
        -- not pull it back to the button.
        CloseQuiet ->
            ( MenuState { state | open = False, highlight = NoItem, typed = "", path = [] }, Cmd.none )

        -- The pointer rests on an item or on the row of a submenu: it can be seen,
        -- so the list stays put. A move that would close an open submenu waits
        -- (see `pointTo`).
        Hover pointed ->
            pointTo pointed current

        -- The pointer stayed where it was: the move it waited for happens, unless
        -- the pointer moved on, a key was pressed or the menu closed meanwhile.
        HoverSettled counter pointed ->
            if state.open && counter == state.pointerAt then
                ( settle pointed current, Cmd.none )

            else
                ( current, Cmd.none )

        -- A submenu opens (the arrow key, Enter or Space on its item, or a click):
        -- the path to it, and what to highlight in it.
        -- A click on the item of the submenu that is open already keeps the
        -- highlight in it.
        Descend path target ->
            if path == state.path && target == NoItem then
                ( cancelPointer current, Cmd.none )

            else
                ( MenuState { state | path = path, highlight = target, typed = "", pointerAt = state.pointerAt + 1 }, Cmd.none )

        -- Back to the item of the deepest open submenu, which closes. The path is
        -- the one drawn, which the items may have cut short since the state was made.
        Ascend drawn ->
            case List.reverse drawn of
                last :: above ->
                    ( MenuState { state | path = List.reverse above, highlight = Index last, typed = "", pointerAt = state.pointerAt + 1 }, Cmd.none )

                [] ->
                    ( current, Cmd.none )

        -- Relative to the highlight in the model, not to the one the page was
        -- last drawn with: arrow keys that come faster than a redraw add up.
        Step direction enabledIndices ->
            case neighbour direction enabledIndices (resolve enabledIndices state.highlight |> Maybe.withDefault -1) of
                Just index ->
                    ( MenuState { state | highlight = Index index, typed = "", pointerAt = state.pointerAt + 1 }, bringIntoView state.id state.path enabledIndices index )

                Nothing ->
                    ( current, Cmd.none )

        -- `Home` and `End`: the first or the last item that can be picked.
        Jump index enabledIndices ->
            ( MenuState { state | highlight = Index index, typed = "", pointerAt = state.pointerAt + 1 }, bringIntoView state.id state.path enabledIndices index )

        -- A printable key: the typed letters so far, and the items that can be
        -- picked with their labels. The letters are forgotten after a pause.
        Type letter labelled ->
            let
                typed =
                    state.typed ++ letter

                from =
                    resolve (List.map Tuple.first labelled) state.highlight |> Maybe.withDefault -1

                counter =
                    state.typedAt + 1

                forget =
                    Process.sleep 700 |> Task.perform (\_ -> TypedTimeout counter)
            in
            case TypeAhead.find { typed = typed, from = from } labelled of
                Just index ->
                    ( MenuState { state | highlight = Index index, typed = typed, typedAt = counter, pointerAt = state.pointerAt + 1 }
                    , Cmd.batch [ bringIntoView state.id state.path (List.map Tuple.first labelled) index, forget ]
                    )

                Nothing ->
                    ( MenuState { state | typed = typed, typedAt = counter }, forget )

        TypedTimeout counter ->
            if counter == state.typedAt then
                ( MenuState { state | typed = "" }, Cmd.none )

            else
                ( current, Cmd.none )

        FocusItem itemId ->
            ( current, Internal.focus itemId Noop )

        Pin index link_ ->
            if state.open && (state.highlight == FirstItem || state.highlight == LastItem) then
                ( MenuState { state | highlight = Index index }
                , link_ |> Maybe.map (\itemId -> Internal.focus itemId Noop) |> Maybe.withDefault Cmd.none
                )

            else
                ( current, Cmd.none )

        Noop ->
            ( current, Cmd.none )


{-| The labels of the items, for `Among`.
-}
rowsOf : List (Item msg) -> List Row
rowsOf =
    List.map
        (\entry ->
            case entry of
                Action action ->
                    Row action.label []

                Submenu sub ->
                    Row sub.label (rowsOf sub.items)

                Heading text ->
                    Row text []

                Separator ->
                    Row "" []
        )


{-| The state with `path` and `highlight` counted in these rows. A row is found again
by its label (the second "Copy" is the second one still); with as many rows as before
a label that is gone was renamed, and its row stays. A submenu that is gone closes, and
a highlighted row that is gone leaves nothing highlighted.
-}
relocate : List Row -> MenuState -> MenuState
relocate rows (MenuState state) =
    if rows == state.rows || List.isEmpty state.rows then
        MenuState { state | rows = rows }

    else
        let
            found =
                follow state.rows rows state.path
        in
        MenuState
            { state
                | rows = rows
                , path = found.path
                , highlight =
                    case ( found.levels, state.highlight ) of
                        ( Just ( old, new ), Index index ) ->
                            sameRow old new index |> Maybe.map Index |> Maybe.withDefault NoItem

                        ( Just _, other ) ->
                            other

                        ( Nothing, _ ) ->
                            NoItem
            }


{-| The path in the new rows, and the rows before and now at its end (`Nothing` when a
submenu of it is gone).
-}
follow : List Row -> List Row -> List Int -> { path : List Int, levels : Maybe ( List Row, List Row ) }
follow old new path =
    case path of
        [] ->
            { path = [], levels = Just ( old, new ) }

        index :: rest ->
            case sameRow old new index of
                Just now ->
                    let
                        deeper =
                            follow (rowsIn index old) (rowsIn now new) rest
                    in
                    { deeper | path = now :: deeper.path }

                Nothing ->
                    { path = [], levels = Nothing }


rowsIn : Int -> List Row -> List Row
rowsIn index rows =
    case List.drop index rows |> List.head of
        Just (Row _ inner) ->
            inner

        Nothing ->
            []


sameRow : List Row -> List Row -> Int -> Maybe Int
sameRow old new index =
    case List.drop index old |> List.head of
        Just (Row label _) ->
            let
                before =
                    List.take index old |> List.filter (\(Row other _) -> other == label) |> List.length

                places =
                    List.indexedMap Tuple.pair new
                        |> List.filter (\( _, Row other _ ) -> other == label)
                        |> List.map Tuple.first
            in
            case List.drop before places |> List.head of
                Just now ->
                    Just now

                Nothing ->
                    if List.length old == List.length new && List.isEmpty places then
                        Just index

                    else
                        List.reverse places |> List.head

        Nothing ->
            Nothing


{-| How long a pointer move that would close an open submenu waits, in
milliseconds: about the time the pointer takes to cross a row or two on its way
to the submenu (Windows waits 400 ms before it switches submenus).
-}
submenuGrace : Float
submenuGrace =
    300


{-| A pointer move. One that stays inside the open submenus (an item of the
deepest open level, the row of an open submenu, a row that opens one more level)
happens at once. One that would close an open submenu (an item or a submenu row
of a level above it) waits `submenuGrace`, so that the pointer can cross other
rows on its way into the submenu without closing it: reaching the submenu, or any
key, drops the move that waits. This is the effect of the "safe triangle" of
Radix and React Aria without measuring the page.
-}
pointTo : Pointed -> MenuState -> ( MenuState, Cmd MenuMsg )
pointTo pointed (MenuState state) =
    let
        counter =
            state.pointerAt + 1

        counted =
            MenuState { state | pointerAt = counter }

        target =
            case pointed of
                OnItem level _ ->
                    level

                OnSubmenu path ->
                    path
    in
    if List.take (List.length state.path) target == state.path then
        ( settle pointed counted, Cmd.none )

    else
        ( counted
        , Process.sleep submenuGrace |> Task.perform (\_ -> HoverSettled counter pointed)
        )


{-| Carries out a pointer move: the item is highlighted and the submenus below
its level close, or the submenu opens with nothing in it highlighted (the
pointer back on the row of the submenu that is open keeps the highlight in it).
-}
settle : Pointed -> MenuState -> MenuState
settle pointed ((MenuState state) as current) =
    case pointed of
        OnItem level index ->
            MenuState { state | highlight = Index index, path = level, typed = "" }

        OnSubmenu path ->
            if path == state.path then
                current

            else
                MenuState { state | path = path, highlight = NoItem, typed = "" }


cancelPointer : MenuState -> MenuState
cancelPointer (MenuState state) =
    MenuState { state | pointerAt = state.pointerAt + 1 }


{-| Closes the menu and gives focus back to its button. The menu closes by itself
when the user picks an item, clicks outside it or presses `Escape`; `Tab` closes
it too, but lets focus move on to the next element instead.
-}
close : MenuState -> ( MenuState, Cmd MenuMsg )
close (MenuState state) =
    ( MenuState { state | open = False, highlight = NoItem, typed = "", path = [] }
    , if state.open then
        Internal.focus (triggerIdOf state.id) Noop

      else
        Cmd.none
    )


{-| The index of the highlighted item among the items that can be picked, or
`Nothing`: an index that is no longer one of them (the items changed while the
menu was open) highlights nothing.
-}
resolve : List Int -> Highlight -> Maybe Int
resolve enabledIndices highlight =
    case highlight of
        NoItem ->
            Nothing

        FirstItem ->
            List.head enabledIndices

        LastItem ->
            List.head (List.reverse enabledIndices)

        Index index ->
            if List.member index enabledIndices then
                Just index

            else
                Nothing


{-| A menu that is taller than its maximum height scrolls: when the keys move the
highlight, scroll the list so that the highlighted item can be seen.
-}
bringIntoView : String -> List Int -> List Int -> Int -> Cmd MenuMsg
bringIntoView id path enabledIndices index =
    Scroll.reveal
        { list = popupIdAt id path
        , item = optionId id path index
        , edge = Scroll.edge enabledIndices index
        }
        Noop


{-| The id of an item: `<id>-item-2` at the top, `<id>-item-2-0` for the first item
of the submenu of the third.
-}
optionId : String -> List Int -> Int -> String
optionId id path index =
    id ++ "-item-" ++ joinPath (path ++ [ index ])


headingId : String -> List Int -> Int -> String
headingId id path index =
    id ++ "-heading-" ++ joinPath (path ++ [ index ])


{-| The id of the open menu at this level: the menu itself at the top,
`<id>-popup-2` for the submenu of its third item.
-}
popupIdAt : String -> List Int -> String
popupIdAt id path =
    case path of
        [] ->
            popupId id

        _ ->
            popupId id ++ "-" ++ joinPath path


joinPath : List Int -> String
joinPath path =
    String.join "-" (List.map String.fromInt path)



-- ITEMS


{-| One entry of the menu (see `Klar.Menu.Item`): an action (`item`, `checkItem`,
`radioItem`), a link (`link`), a submenu, a separator or a heading; `withIcon`,
`withShortcut`, `withHint`, `newTab`, `danger` and `disabledItem` refine an action or a link.
-}
type Item msg
    = Action (ActionConfig msg)
    | Submenu (SubmenuConfig msg)
    | Separator
    | Heading String


type alias SubmenuConfig msg =
    { label : String
    , icon : Maybe Icon
    , disabled : Bool
    , items : List (Item msg)
    }


{-| A link item (`link`) is an action whose picking is the browser's: the same
row, icon, hint, shortcut, danger and disabled state, drawn as an `<a href>`.
-}
type alias ActionConfig msg =
    { label : String
    , does : Does msg
    , icon : Maybe Icon
    , shortcut : Maybe Keys
    , hint : Maybe String
    , danger : Bool
    , disabled : Bool
    , newTab : Bool
    , mark : Mark
    }


{-| What picking an action does: send the application's message, or follow a
link (which the browser does).
-}
type Does msg
    = Send msg
    | Follow Target


{-| Whether an action is a plain item, a check box (`menuitemcheckbox`) or one of
a set of choices (`menuitemradio`), and whether it is on.
-}
type Mark
    = Plain
    | Checkbox Bool
    | Radio Bool


{-| A menu entry that sends `msg` when picked: `Menu.item "Edit" EditOrder`. Keep
labels short; a long one is cut off with an ellipsis.
-}
item : String -> msg -> Item msg
item text msg =
    actionItem text (Send msg)


actionItem : String -> Does msg -> Item msg
actionItem text does =
    Action { label = text, does = does, icon = Nothing, shortcut = Nothing, hint = Nothing, danger = False, disabled = False, newTab = False, mark = Plain }


{-| See `Klar.Menu.link`.
-}
link : String -> Target -> Item msg
link text target =
    actionItem text (Follow target)


{-| An item that is on or off, with a check mark when it is on: "Show archived",
"Wrap lines". The state is the application's: give it whether it is on now, and
the message that turns it the other way. Picking it sends the message and closes
the menu, like any item. Screen readers hear a `menuitemcheckbox` that is checked
or not.

    Menu.checkItem "Show archived" model.showArchived (ShowArchived (not model.showArchived))

-}
checkItem : String -> Bool -> msg -> Item msg
checkItem text checked msg =
    mapAction (\action -> { action | mark = Checkbox checked }) (item text msg)


{-| One of a set of choices of which one is chosen, with a dot on the chosen one:
the density, the sort order. Put the set after a `heading`, which names the group
for screen readers, and give each item whether it is the chosen one and the
message that chooses it. Screen readers hear a `menuitemradio` that is checked or
not.

    Menu.items
        (Menu.heading "Density"
            :: List.map
                (\( density, name ) -> Menu.radioItem name (model.density == density) (DensityChosen density))
                [ ( Compact, "Compact" ), ( Normal, "Normal" ) ]
        )

-}
radioItem : String -> Bool -> msg -> Item msg
radioItem text chosen msg =
    mapAction (\action -> { action | mark = Radio chosen }) (item text msg)


{-| An item that opens a menu of its own beside it: "Export", "Move to". The arrow
to the right (or `Enter` or `Space`) opens it at its first item, the arrow to the
left or `Escape` closes it and goes back to its item, and the pointer opens it by
resting on its item (and leaves it open for 300 ms while it crosses other rows on
its way into it). Picking an item in it sends that item's message and closes
the whole menu. Its items can be anything a menu holds, submenus too, but keep to
one level where you can: every level is a step more for the keyboard. A submenu
with nothing to pick in it is drawn disabled. When the items
change while the menu is open (one that depends on permissions arrives late), the open
submenus and the highlight stay on the rows with the same label, wherever they stand now.

    Menu.items
        [ Menu.item "Edit" EditOrder
        , Menu.submenu "Export"
            [ Menu.item "CSV" (Export Csv)
            , Menu.item "Excel" (Export Excel)
            ]
        ]

`withIcon` and `disabledItem` work on it; `withShortcut`, `withHint` and `danger`
leave it as it is. Screen readers hear a `menuitem` that has a menu
(`aria-haspopup`), expanded or not.

-}
submenu : String -> List (Item msg) -> Item msg
submenu text entries =
    Submenu { label = text, icon = Nothing, disabled = False, items = entries }


{-| A thin line between two groups of items.
-}
separator : Item msg
separator =
    Separator


{-| A small caption above a group of items. It cannot be picked or highlighted.
The items after it, up to the next heading or separator, are a `group` that
screen readers name after it ("Danger zone").
-}
heading : String -> Item msg
heading =
    Heading


{-| An icon before the label of an action. This function and `withShortcut`,
`withHint`, `danger` and `disabledItem` change an action and leave a separator
or a heading as it is.

    Menu.item "Edit" EditOrder |> Menu.withIcon Icon.edit

-}
withIcon : Icon -> Item msg -> Item msg
withIcon icon entry =
    case entry of
        Submenu sub ->
            Submenu { sub | icon = Just icon }

        _ ->
            mapAction (\action -> { action | icon = Just icon }) entry


{-| The keyboard shortcut of the action, drawn as small key caps at the right of
the item, for the keyboard of `settings`, and announced to screen readers as
`aria-keyshortcuts`. It is the same typed value that
[Klar.Shortcut](Klar-Shortcut) listens to, so the hint cannot disagree with the
shortcut; the menu only shows it, the application installs the shortcut.

    Menu.item "Duplicate" DuplicateOrder
        |> Menu.withShortcut (Shortcut.mod (Shortcut.char 'd'))

-}
withShortcut : Keys -> Item msg -> Item msg
withShortcut keys =
    mapAction (\action -> { action | shortcut = Just keys })


{-| Right-aligned gray text after the label, for a short note that is not a
shortcut ("3 left", "Beta"). It is part of the item's name for screen readers.
Use `withShortcut` for a keyboard shortcut.
-}
withHint : String -> Item msg -> Item msg
withHint hint =
    mapAction (\action -> { action | hint = Just hint })


{-| Red text, for destructive actions.
-}
danger : Item msg -> Item msg
danger =
    mapAction (\action -> { action | danger = True })


{-| Visible but not pickable (an action or a submenu): the arrow keys skip it, it is never highlighted,
and a click on it does nothing (the menu stays open).
-}
disabledItem : Item msg -> Item msg
disabledItem entry =
    case entry of
        Submenu sub ->
            Submenu { sub | disabled = True }

        _ ->
            mapAction (\action -> { action | disabled = True }) entry


{-| See `Klar.Menu.newTab`.
-}
newTab : Item msg -> Item msg
newTab =
    mapAction (\action -> { action | newTab = True })


mapAction : (ActionConfig msg -> ActionConfig msg) -> Item msg -> Item msg
mapAction change entry =
    case entry of
        Action action ->
            Action (change action)

        other ->
            other



-- THE OPEN MENU


{-| What the open menu needs. `sideKeys` are for a menu of a menubar: the arrow to
the left at the top level goes to the menu before, the arrow to the right on an
item without a submenu to the menu after.
-}
type alias PopupConfig msg =
    { items : List (Item msg)
    , alignEnd : Bool
    , settings : Settings
    , sideKeys : Maybe { previous : msg, next : msg }
    }


{-| The click-away layer and the open menu in it.
-}
viewPopup : (MenuMsg -> msg) -> PopupConfig msg -> MenuState -> Html msg
viewPopup toOuter config given =
    let
        rows =
            rowsOf config.items

        (MenuState state) =
            relocate rows given

        -- every message says which rows its indices count in
        toMsg inner =
            toOuter (Among rows inner)

        -- the open submenus that still exist (the items may have changed while open)
        openPath =
            validPath config.items state.path

        -- a highlight made for a level that is no longer drawn highlights nothing
        highlight =
            if openPath == state.path then
                state.highlight

            else
                NoItem

        -- the rows of the deepest open level that can be picked: the keys act on them
        enabled =
            pickable (itemsAt config.items openPath)

        enabledIndices =
            List.map Tuple.first enabled

        highlighted =
            resolve enabledIndices highlight

        highlightedPick =
            enabled
                |> List.filter (\( index, _ ) -> Just index == highlighted)
                |> List.head
                |> Maybe.map Tuple.second

        -- While letters are being typed, a space is part of the text ("save a").
        typing =
            state.typed /= ""

        -- An action sends its message and lets the key go on to the layer, which
        -- closes the menu; a submenu opens and keeps the key.
        activateKeys =
            case ( highlighted, highlightedPick ) of
                ( Just index, Just (PickSubmenu sub) ) ->
                    let
                        descend =
                            toMsg (Descend (openPath ++ [ index ]) (firstPickable sub.items))
                    in
                    ( "Enter", descend, True )
                        :: ( "ArrowRight", descend, True )
                        :: (if typing then
                                []

                            else
                                [ ( " ", descend, True ) ]
                           )

                ( _, Just (PickAction action) ) ->
                    case action.does of
                        Send msg ->
                            ( "Enter", msg, False )
                                :: (if typing then
                                        []

                                    else
                                        [ ( " ", msg, False ) ]
                                   )

                        -- Enter is the browser's: it follows the focused link,
                        -- and its click reaches the layer, which closes the menu.
                        -- Space does not follow a link, and must not close the menu.
                        Follow _ ->
                            if typing then
                                []

                            else
                                [ ( " ", toMsg Noop, True ) ]

                ( Nothing, _ ) ->
                    -- a submenu the pointer opened: the keys go into it, and must
                    -- not close the whole menu
                    if List.isEmpty openPath then
                        []

                    else
                        let
                            enter =
                                toMsg (Descend openPath (List.head enabledIndices |> Maybe.map Index |> Maybe.withDefault FirstItem))
                        in
                        [ ( "Enter", enter, True ), ( " ", enter, True ), ( "ArrowRight", enter, True ) ]

                _ ->
                    []

        -- In a submenu, the arrow to the left and Escape close it alone.
        ascendKeys =
            if List.isEmpty openPath then
                []

            else
                [ ( "ArrowLeft", toMsg (Ascend openPath), True ), ( "Escape", toMsg (Ascend openPath), True ) ]

        -- In a menubar: the arrow to the left at the top level and the arrow to the
        -- right on a row without a submenu (taken by activateKeys before) go to the
        -- menu beside this one.
        sideKeys =
            case config.sideKeys of
                Just side ->
                    (if List.isEmpty openPath then
                        [ ( "ArrowLeft", side.previous, True ) ]

                     else
                        []
                    )
                        ++ [ ( "ArrowRight", side.next, True ) ]

                Nothing ->
                    []

        navigationKeys =
            List.filterMap identity
                [ Just ( "ArrowDown", toMsg (Step 1 enabledIndices), False )
                , Just ( "ArrowUp", toMsg (Step -1 enabledIndices), False )
                , Maybe.map (\i -> ( "Home", toMsg (Jump i enabledIndices), False )) (List.head enabledIndices)
                , Maybe.map (\i -> ( "End", toMsg (Jump i enabledIndices), False )) (List.head (List.reverse enabledIndices))
                ]

        labelled =
            List.map
                (\( index, pick ) ->
                    ( index
                    , case pick of
                        PickAction action ->
                            action.label

                        PickSubmenu sub ->
                            sub.label
                    )
                )
                enabled

        -- A highlighted link has keyboard focus (see `followFocus`), and Enter
        -- follows it: the browser's default, which no handler may prevent.
        linkHighlighted =
            case highlightedPick of
                Just (PickAction action) ->
                    isLink action

                _ ->
                    False

        -- what the menu does with the highlighted row when it gets focus
        handover =
            if highlight == FirstItem || highlight == LastItem then
                Just
                    (\index ->
                        Pin index
                            (if linkHighlighted then
                                Just (optionId state.id openPath index)

                             else
                                Nothing
                            )
                    )

            else if linkHighlighted then
                Just (\index -> FocusItem (optionId state.id openPath index))

            else
                Nothing

        -- the highlighted item, or the item of the deepest open submenu when the
        -- pointer opened it and nothing in it is highlighted yet
        activeId =
            case ( highlighted, List.reverse openPath ) of
                ( Just index, _ ) ->
                    Just (optionId state.id openPath index)

                ( Nothing, last :: above ) ->
                    Just (optionId state.id (List.reverse above) last)

                ( Nothing, [] ) ->
                    Nothing

        context =
            { toMsg = toMsg
            , id = state.id
            , level = []
            , openPath = openPath
            , highlighted = highlighted
            , settings = config.settings
            }
    in
    Html.div
        [ Internal.cls [ "klar-layer" ]
        , Events.onClick (toMsg Close)

        -- The menu handles Escape, so it prevents the default: a drawer, a page
        -- handler or an Escape shortcut ignores a key whose default is prevented.
        -- Tab closes the menu but lets focus move on.
        , Event.preventDefaultOn "keydown"
            (Decode.oneOf
                [ keyBindings
                    (( "Escape", toMsg Close )
                        :: (if linkHighlighted then
                                []

                            else
                                [ ( "Enter", toMsg Close ) ]
                           )
                        ++ (if typing then
                                []

                            else
                                [ ( " ", toMsg Close ) ]
                           )
                    )
                , Internal.keyEvent
                    |> Decode.andThen
                        (\event ->
                            if event.key == "Tab" && not (event.ctrl || event.meta || event.alt) then
                                Decode.succeed ( toMsg CloseQuiet, False )

                            else
                                Decode.fail "not a key of the menu"
                        )
                ]
            )
        ]
        [ Html.div
            [ Internal.cls
                [ "klar-popup"
                , "klar-menu__popup"
                , if config.alignEnd then
                    "klar-popup--end"

                  else
                    ""
                ]
            , Attr.id (popupId state.id)
            , Attr.tabindex -1
            , Attr.attribute "role" "menu"
            , Attr.attribute "aria-labelledby" (triggerIdOf state.id)
            , Internal.attrMaybe (Attr.attribute "aria-activedescendant") activeId

            -- The menu gets focus as it opens: the first or the last item is known now,
            -- and stays the highlighted one. It gets focus (it opens, or focus comes
            -- back to it) with a link highlighted: the link takes focus, so that
            -- Enter follows it. Not when focus comes back from one of its own rows:
            -- that is the pointer moving the highlight (see `followFocus`).
            , Event.on "focus"
                (case ( handover, highlighted ) of
                    ( Just hand, Just index ) ->
                        Decode.oneOf [ Decode.at [ "relatedTarget", "id" ] Decode.string, Decode.succeed "" ]
                            |> Decode.andThen
                                (\from ->
                                    if String.startsWith (state.id ++ "-item-") from then
                                        Decode.fail "focus came from a row of the menu"

                                    else
                                        Decode.succeed (toMsg (hand index))
                                )

                    _ ->
                        Decode.fail "nothing to pin and no link highlighted"
                )
            , Event.custom "keydown"
                (Decode.oneOf
                    [ linkEnter (toMsg Noop)
                        (case ( linkHighlighted, highlighted ) of
                            ( True, Just index ) ->
                                Just { menu = popupId state.id, row = optionId state.id openPath index, focusLink = toMsg (FocusItem (optionId state.id openPath index)) }

                            _ ->
                                Nothing
                        )
                    , popupKeyBindings (activateKeys ++ ascendKeys ++ sideKeys ++ navigationKeys)
                    , typeAhead typing (\letter -> toMsg (Type letter labelled))
                        |> Decode.map (\( message, prevent ) -> { message = message, stopPropagation = False, preventDefault = prevent })
                    ]
                )
            ]
            (viewEntries context (List.indexedMap Tuple.pair config.items))
        , Internal.viewIf state.linkFocus
            (focusGuard state.id
                (toMsg
                    (FocusItem
                        (case ( linkHighlighted, highlighted ) of
                            ( True, Just index ) ->
                                optionId state.id openPath index

                            _ ->
                                popupId state.id
                        )
                    )
                )
            )
        ]


{-| Brings focus back to the highlighted link, or to the menu, after the items changed
under it: the `<a>` that has focus is now another item, or went away and left focus on
the body. Neither has an event, so the stylesheet animates this element while focus is
in the wrong place (`css/Core.css`), and its `animationstart` is the message. Drawn only
while a key may have put focus on a row (`linkFocus`). Focus that the application has
moved out of the menu is left where it is.
-}
focusGuard : String -> msg -> Html msg
focusGuard id misplaced =
    Html.span
        [ Internal.cls [ "klar-menu__guard" ]
        , Attr.attribute "aria-hidden" "true"
        , Event.on "animationstart"
            (Decode.map2 Tuple.pair
                (Decode.field "animationName" Decode.string)
                (Decode.oneOf
                    [ Decode.at [ "target", "ownerDocument", "activeElement" ]
                        (Decode.map2 Tuple.pair (Decode.field "tagName" Decode.string) (Decode.field "id" Decode.string))
                    , Decode.succeed ( "BODY", "" )
                    ]
                )
                |> Decode.andThen
                    (\( name, ( tag, active ) ) ->
                        if name == "klar-focus-lost" && (tag == "BODY" || active == popupId id || String.startsWith (id ++ "-item-") active) then
                            Decode.succeed misplaced

                        else
                            Decode.fail "focus is where it should be"
                    )
            )
        ]
        []


{-| `Enter` with a link highlighted. On the link itself (it has focus) the
browser follows it: the default stays, but the key goes no further, so an
`Enter` shortcut of the page or of a dialog around the menu does not run too.
On the menu (the pointer highlighted the link, or the key came before focus
reached it) the link takes focus, and the next `Enter` follows it. On another
row (the items changed under the focus, and `focusGuard` has not run yet) the same
happens, with or without `Ctrl`: the browser would follow a link that is not the
highlighted one.
-}
linkEnter : msg -> Maybe { menu : String, row : String, focusLink : msg } -> Decoder { message : msg, stopPropagation : Bool, preventDefault : Bool }
linkEnter noop highlightedLink =
    case highlightedLink of
        Just link_ ->
            Internal.keyEvent
                |> Decode.andThen
                    (\event ->
                        if event.key /= "Enter" then
                            Decode.fail "not Enter"

                        else
                            Decode.oneOf [ Decode.at [ "target", "id" ] Decode.string, Decode.succeed link_.row ]
                                |> Decode.andThen
                                    (\target ->
                                        let
                                            modified =
                                                event.ctrl || event.meta || event.alt || event.shift
                                        in
                                        if modified && (target == link_.row || target == link_.menu) then
                                            Decode.fail "not a plain Enter"

                                        else if target == link_.row then
                                            Decode.succeed { message = noop, stopPropagation = True, preventDefault = False }

                                        else
                                            Decode.succeed { message = link_.focusLink, stopPropagation = True, preventDefault = True }
                                    )
                    )

        Nothing ->
            Decode.fail "no link highlighted"


{-| What a highlighted row does when picked: an action sends its message, a
submenu opens.
-}
type Pick msg
    = PickAction (ActionConfig msg)
    | PickSubmenu (SubmenuConfig msg)


isLink : ActionConfig msg -> Bool
isLink action =
    case action.does of
        Follow _ ->
            True

        Send _ ->
            False


{-| The rows of a level that can be picked, with their index: an action that is
not disabled and a submenu that can open. A separator, a heading and a disabled
row are skipped. The one filter for the keys, the highlight and `firstPickable`.
-}
pickable : List (Item msg) -> List ( Int, Pick msg )
pickable items =
    items
        |> List.indexedMap Tuple.pair
        |> List.filterMap
            (\( index, entry ) ->
                case entry of
                    Action action ->
                        if action.disabled then
                            Nothing

                        else
                            Just ( index, PickAction action )

                    Submenu sub ->
                        if canOpen sub then
                            Just ( index, PickSubmenu sub )

                        else
                            Nothing

                    _ ->
                        Nothing
            )


{-| The first row of a level that can be picked: where a submenu opened with the
keyboard puts its highlight. An index and not `FirstItem`, so that focus can
follow it onto a link at once. If the items of the open submenu change so that
this index can no longer be picked, nothing is highlighted until a key moves the
highlight (as for any `Index`).
-}
firstPickable : List (Item msg) -> Highlight
firstPickable entries =
    pickable entries
        |> List.head
        |> Maybe.map (\( index, _ ) -> Index index)
        |> Maybe.withDefault FirstItem


{-| The keys of the open menu: the default is always prevented, and a key that
the menu has dealt with all by itself (a submenu that opens or closes) does not go
on to the click-away layer, which would close the whole menu.
-}
popupKeyBindings : List ( String, msg, Bool ) -> Decoder { message : msg, stopPropagation : Bool, preventDefault : Bool }
popupKeyBindings bindings =
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                if event.ctrl || event.meta || event.alt || event.shift then
                    Decode.fail "a key with a modifier"

                else
                    case List.filter (\( name, _, _ ) -> name == event.key) bindings of
                        ( _, message, stop ) :: _ ->
                            Decode.succeed { message = message, stopPropagation = stop, preventDefault = True }

                        [] ->
                            Decode.fail "not a key of the menu"
            )


{-| The part of a path of open submenus that still leads to submenus that can be
opened.
-}
validPath : List (Item msg) -> List Int -> List Int
validPath entries path =
    case path of
        [] ->
            []

        index :: rest ->
            case List.drop index entries |> List.head of
                Just (Submenu sub) ->
                    if canOpen sub then
                        index :: validPath sub.items rest

                    else
                        []

                _ ->
                    []


{-| A submenu opens when it is not disabled and has something to pick.
-}
canOpen : SubmenuConfig msg -> Bool
canOpen sub =
    not sub.disabled
        && List.any
            (\entry ->
                case entry of
                    Action action ->
                        not action.disabled

                    Submenu inner ->
                        canOpen inner

                    _ ->
                        False
            )
            sub.items


{-| The items of the level at the end of a valid path.
-}
itemsAt : List (Item msg) -> List Int -> List (Item msg)
itemsAt entries path =
    case path of
        [] ->
            entries

        index :: rest ->
            case List.drop index entries |> List.head of
                Just (Submenu sub) ->
                    itemsAt sub.items rest

                _ ->
                    entries


{-| The keys of the open menu, with the browser default prevented. The names are
those of `Internal.onKeys`: `"ArrowDown"`, `"Enter"`, `" "`.
-}
keyBindings : List ( String, msg ) -> Decoder ( msg, Bool )
keyBindings bindings =
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                if event.ctrl || event.meta || event.alt || event.shift then
                    Decode.fail "a key with a modifier"

                else
                    case List.filter (\( name, _ ) -> name == event.key) bindings of
                        ( _, msg ) :: _ ->
                            Decode.succeed ( msg, True )

                        [] ->
                            Decode.fail "not a key of the menu"
            )


{-| A printable key without Ctrl, Cmd or Alt moves the highlight to the next item
whose label starts with the letters typed so far. A space is part of the text only
while letters are being typed (`typing`); otherwise it picks the highlighted item.
-}
typeAhead : Bool -> (String -> msg) -> Decoder ( msg, Bool )
typeAhead typing toMsg =
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                if event.ctrl || event.meta || event.alt || String.length event.key /= 1 || (event.key == " " && not typing) then
                    Decode.fail "not a letter"

                else
                    Decode.succeed ( toMsg event.key, True )
            )


type alias Context msg =
    { toMsg : MenuMsg -> msg
    , id : String

    -- the level being drawn (the path of submenus to it) and the open submenus
    , level : List Int
    , openPath : List Int

    -- the highlighted index in the deepest open level
    , highlighted : Maybe Int
    , settings : Settings
    }


{-| Is this row of the level being drawn the highlighted one?
-}
isHighlighted : Context msg -> Int -> Bool
isHighlighted context index =
    context.level == context.openPath && context.highlighted == Just index


{-| The entries in order. A heading and the items after it, up to the next
heading or separator, are one `group` named by the heading.
-}
viewEntries : Context msg -> List ( Int, Item msg ) -> List (Html msg)
viewEntries context entries =
    case entries of
        [] ->
            []

        ( index, Heading text ) :: rest ->
            let
                ( inGroup, after ) =
                    leadingActions [] rest
            in
            Html.div
                [ Internal.cls [ "klar-menu__group" ]
                , Attr.attribute "role" "group"
                , Attr.attribute "aria-labelledby" (headingId context.id context.level index)
                ]
                (Html.div
                    [ Internal.cls [ "klar-menu__heading" ]
                    , Attr.id (headingId context.id context.level index)

                    -- the group is named by it; read on its own it would be read twice
                    , Attr.attribute "aria-hidden" "true"
                    ]
                    [ Html.text text ]
                    :: List.map (viewEntry context) inGroup
                )
                :: viewEntries context after

        entry :: rest ->
            viewEntry context entry :: viewEntries context rest


leadingActions : List ( Int, Item msg ) -> List ( Int, Item msg ) -> ( List ( Int, Item msg ), List ( Int, Item msg ) )
leadingActions taken entries =
    case entries of
        (( _, Action _ ) as entry) :: rest ->
            leadingActions (entry :: taken) rest

        (( _, Submenu _ ) as entry) :: rest ->
            leadingActions (entry :: taken) rest

        _ ->
            ( List.reverse taken, entries )


viewEntry : Context msg -> ( Int, Item msg ) -> Html msg
viewEntry context ( index, entry ) =
    case entry of
        Separator ->
            Html.div [ Internal.cls [ "klar-menu__separator" ], Attr.attribute "role" "separator" ] []

        Heading text ->
            Html.div [ Internal.cls [ "klar-menu__heading" ], Attr.attribute "role" "presentation" ] [ Html.text text ]

        Submenu sub ->
            viewSubmenu context index sub

        Action action ->
            let
                -- a link to another site opens in a new tab, as `Klar.Link` does, and so
                -- does a page of the application that asks for it (`newTab`)
                opensTab =
                    case action.does of
                        Follow target ->
                            (action.newTab || Destination.opensInNewTab target) && Destination.canOpenInNewTab target && not action.disabled

                        Send _ ->
                            False

                ( element, picking ) =
                    case action.does of
                        Send msg ->
                            ( Html.div
                            , [ if action.disabled then
                                    Internal.onClickStop (context.toMsg Noop)

                                else
                                    Events.onClick msg
                              ]
                            )

                        -- The click is the browser's (Ctrl and the middle button open
                        -- a new tab, `Browser.application` reports it to
                        -- `onUrlRequest`, except a link with a target, which the
                        -- browser opens itself); it bubbles to the layer, which closes the
                        -- menu. `tabindex="-1"`: the link takes focus from the menu
                        -- (see `followFocus`) but is not a stop of `Tab`.
                        Follow target ->
                            ( Html.a
                            , if action.disabled then
                                -- no `href`; `target` keeps `Browser.application` from
                                -- reporting the click (see `Destination.inactiveAttributes`)
                                [ Attr.attribute "target" "_self", Internal.onClickStop (context.toMsg Noop) ]

                              else
                                [ Destination.hrefAttribute target
                                , Attr.tabindex -1
                                , Internal.attrIf opensTab (Attr.attribute "target" "_blank")
                                , Internal.attrIf opensTab (Attr.attribute "rel" "noopener noreferrer")
                                , Internal.attrMaybe (Attr.attribute "download") (Destination.fileName target)
                                ]
                            )
            in
            element
                ([ Internal.cls
                    [ "klar-menu__item"
                    , if isHighlighted context index then
                        "klar-menu__item--highlighted"

                      else
                        ""
                    , if action.danger then
                        "klar-menu__item--danger"

                      else
                        ""
                    , if action.disabled then
                        "klar-menu__item--disabled"

                      else
                        ""
                    ]
                 , Attr.id (optionId context.id context.level index)
                 , case action.mark of
                    Plain ->
                        Attr.attribute "role" "menuitem"

                    Checkbox _ ->
                        Attr.attribute "role" "menuitemcheckbox"

                    Radio _ ->
                        Attr.attribute "role" "menuitemradio"
                 , case action.mark of
                    Plain ->
                        Internal.noAttr

                    Checkbox on ->
                        Attr.attribute "aria-checked"
                            (if on then
                                "true"

                             else
                                "false"
                            )

                    Radio on ->
                        Attr.attribute "aria-checked"
                            (if on then
                                "true"

                             else
                                "false"
                            )
                 , Internal.attrIf action.disabled (Attr.attribute "aria-disabled" "true")
                 , Internal.attrMaybe (Attr.attribute "aria-keyshortcuts")
                    (action.shortcut |> Maybe.andThen (Aria.keyShortcuts { mac = Settings.platform context.settings == Settings.mac }))

                 -- A disabled item is never highlighted, not even under the pointer.
                 , if action.disabled then
                    Internal.noAttr

                   else
                    Events.onMouseEnter (context.toMsg (Hover (OnItem context.level index)))
                 ]
                    ++ picking
                )
                [ Html.span [ Internal.cls [ "klar-menu__icon" ] ]
                    [ case action.mark of
                        Checkbox True ->
                            Icon.view Icon.check

                        Radio True ->
                            Html.span [ Internal.cls [ "klar-menu__dot" ], Attr.attribute "aria-hidden" "true" ] []

                        _ ->
                            Internal.viewMaybe Icon.view action.icon
                    ]
                , Html.span [ Internal.cls [ "klar-menu__label" ], Internal.attrIf (String.length action.label > 28) (Attr.title action.label) ]
                    [ Html.text action.label
                    , Internal.viewIf opensTab
                        (Html.span [ Internal.cls [ "klar-sr-only" ] ]
                            [ Html.text (" " ++ Locale.pick (Settings.locale context.settings) Destination.opensInNewTabText) ]
                        )
                    ]
                , Internal.viewMaybe
                    (\hint -> Html.span [ Internal.cls [ "klar-menu__hint" ] ] [ Html.text hint ])
                    action.hint
                , Internal.viewMaybe
                    (\keys ->
                        -- the item says it with aria-keyshortcuts; its name stays the label
                        Html.span [ Internal.cls [ "klar-menu__hint", "klar-menu__keys" ], Attr.attribute "aria-hidden" "true" ]
                            [ Kbd.view [ Kbd.small, Kbd.settings context.settings ] keys ]
                    )
                    action.shortcut

                -- the arrow of a link to another site, as on a `Klar.Link`
                , Internal.viewIf opensTab
                    (Html.span [ Internal.cls [ "klar-menu__external" ], Attr.attribute "aria-hidden" "true" ] [ Icon.sized Icon.Small Icon.externalLink ])
                ]


{-| The next enabled index after `current` in direction `step` (wraps around).
-}
neighbour : Int -> List Int -> Int -> Maybe Int
neighbour step enabledIndices current =
    case enabledIndices of
        [] ->
            Nothing

        _ ->
            let
                ordered =
                    if step > 0 then
                        enabledIndices

                    else
                        List.reverse enabledIndices

                beyond =
                    ordered
                        |> List.filter
                            (\i ->
                                if step > 0 then
                                    i > current

                                else
                                    i < current
                            )
            in
            case beyond of
                first :: _ ->
                    Just first

                [] ->
                    List.head ordered


{-| A submenu: its row, and beside it, while it is open, its own menu. The two are
in one wrapper, the anchor of the menu beside it. Keyboard focus stays on the top
menu, which points at the highlighted row of the deepest level with
`aria-activedescendant`.
-}
viewSubmenu : Context msg -> Int -> SubmenuConfig msg -> Html msg
viewSubmenu context index sub =
    let
        path =
            context.level ++ [ index ]

        disabled =
            not (canOpen sub)

        isOpen_ =
            not disabled && List.take (List.length path) context.openPath == path

        rowId =
            optionId context.id context.level index
    in
    Html.div
        [ Internal.cls [ "klar-anchor", "klar-anchor--block", "klar-menu__sub" ]
        , Attr.attribute "role" "none"
        ]
        [ Html.div
            [ Internal.cls
                [ "klar-menu__item"
                , if isHighlighted context index || isOpen_ then
                    "klar-menu__item--highlighted"

                  else
                    ""
                , if disabled then
                    "klar-menu__item--disabled"

                  else
                    ""
                ]
            , Attr.id rowId
            , Attr.attribute "role" "menuitem"
            , Attr.attribute "aria-haspopup" "menu"
            , Attr.attribute "aria-expanded"
                (if isOpen_ then
                    "true"

                 else
                    "false"
                )
            , Internal.attrIf isOpen_ (Attr.attribute "aria-controls" (popupIdAt context.id path))
            , Internal.attrIf disabled (Attr.attribute "aria-disabled" "true")

            -- a click opens it and is kept from the layer, which would close the menu
            , if disabled then
                Internal.onClickStop (context.toMsg Noop)

              else
                Internal.onClickStop (context.toMsg (Descend path NoItem))
            , if disabled then
                Internal.noAttr

              else
                Events.onMouseEnter (context.toMsg (Hover (OnSubmenu path)))
            ]
            [ Html.span [ Internal.cls [ "klar-menu__icon" ] ] [ Internal.viewMaybe Icon.view sub.icon ]
            , Html.span [ Internal.cls [ "klar-menu__label" ], Internal.attrIf (String.length sub.label > 28) (Attr.title sub.label) ] [ Html.text sub.label ]
            , Html.span [ Internal.cls [ "klar-menu__chevron" ], Attr.attribute "aria-hidden" "true" ] [ Icon.view Icon.chevronRight ]
            ]
        , if isOpen_ then
            Html.div
                [ Internal.cls [ "klar-popup", "klar-menu__popup", "klar-menu__popup--sub" ]
                , Attr.id (popupIdAt context.id path)
                , Attr.attribute "role" "menu"
                , Attr.attribute "aria-labelledby" rowId
                ]
                (viewEntries { context | level = path } (List.indexedMap Tuple.pair sub.items))

          else
            Html.text ""
        ]
