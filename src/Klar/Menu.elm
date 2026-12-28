module Klar.Menu exposing
    ( view
    , State, Msg, init, update, isOpen, open, close, triggerId
    , Item, item, link, checkItem, radioItem, submenu, separator, heading, withIcon, withShortcut, withHint, newTab, danger, disabledItem
    , Attribute, items, label, kebab, trigger, alignEnd, settings
    )

{-| A dropdown menu opened from a button. Used for actions that do not deserve
their own button: row actions, "more", user menus.

Use when: a few actions do not deserve their own buttons: row actions, "more", user menus.
Do not use when: the popup holds any content (as `Klar.Popover`), opens on right-click (as `Klar.ContextMenu`) or has a main action (as `Klar.SplitButton`).
Quick path: `init`, `update`, `view`, `isOpen`

Where a [Klar.Popover](Klar-Popover) holds any content, a menu is a list of
actions that closes as soon as one is picked. For a menu that opens where the
user right-clicks, use a [Klar.ContextMenu](Klar-ContextMenu).

    import Klar.Icon as Icon
    import Klar.Menu as Menu
    import Klar.Shortcut as Shortcut

    -- model:   rowMenu : Menu.State        (Menu.init "order-actions")

    -- update
    MenuMsg m ->
        let
            ( menu, cmd ) =
                Menu.update m model.rowMenu
        in
        ( { model | rowMenu = menu }, Cmd.map MenuMsg cmd )

    -- view
    Menu.view MenuMsg
        [ Menu.label "Actions"
        , Menu.items
            [ Menu.item "Edit" EditOrder |> Menu.withIcon Icon.edit
            , Menu.item "Duplicate" DuplicateOrder |> Menu.withShortcut (Shortcut.mod (Shortcut.char 'd'))
            , Menu.separator
            , Menu.item "Delete" DeleteOrder |> Menu.danger |> Menu.withIcon Icon.trash
            ]
        ]
        model.rowMenu

Clicking an item sends the item's own message and closes the menu; clicking a
`link` follows it and closes the menu.

**Keyboard.** The button opens the menu with `Enter`, `Space` or `ArrowDown` with
the first item highlighted, and with `ArrowUp` with the last one; a click with
the pointer opens it with nothing highlighted. Focus moves into the menu: the
arrow keys move the highlight (and wrap around), `Home` and `End` jump to the
first and last item, typing a letter jumps to the next item whose label starts
with the letters typed (a space typed right after letters is part of the text),
`Enter` or `Space` pick the highlighted item (`Enter` follows a `link` that has
focus; after the pointer highlighted a link, the first `Enter` moves focus to it and
the second follows it; `Space` does nothing on one), and `Escape` or `Tab` close the
menu. The menu prevents the default of the `Escape` it handles, so a drawer
around it or an `Escape` shortcut can ignore that key. A click anywhere outside the menu closes it
too. When the menu closes, it gives focus back to its button, except after `Tab`
and `Shift+Tab`: they leave the menu like any other element, `Tab` for the next
element on the page and `Shift+Tab` for the button. Disabled items are skipped. A
long menu scrolls, and the keys scroll the highlighted item into view (the
pointer does not: an item under it can be seen).

**Submenus.** A `submenu` opens beside its item with the arrow to the right,
`Enter` or `Space` (at its first item) or the pointer resting on it (with nothing
highlighted); the arrow to the left or `Escape` closes it and highlights its item
again, and only the submenu closes. On its way into an open submenu the pointer
may cross other rows of the menu: the submenu stays open for 300 ms while it does,
and closes only if the pointer stays outside it. The keys and type-ahead act on the deepest open
submenu. Focus stays on the menu itself, which names the highlighted item, in
whatever submenu, with `aria-activedescendant`, except on a `link` that the keys
highlight: the link takes focus while it is highlighted, so that `Enter` follows it.

**Screen readers** get a `menu` named after its button, with `menuitem` entries;
the items under a `heading` are a `group` named after the heading, and a
shortcut (`withShortcut`) is announced as `aria-keyshortcuts`.

Every menu needs a `State` and an id of its own. The labels come from your
application; the only built-in text is the "(opens in a new tab)" of a `link` to
another site, in the language of `settings`.
[Klar.Modal](Klar-Modal) describes the rules that all popups share.

**Going to another page.** An entry that leads to a page ("Open", "Invoice",
"Settings" in a user menu) is a `link` with a [Klar.Link](Klar-Link) `Target`:
a real `<a href>`, so `Ctrl`+click, the middle button and `Ctrl+Enter` open it in
a new tab, and in a `Browser.application` a plain click or `Enter` reaches your
`onUrlRequest` like any other link (one with `newTab` is left to the browser, which
opens the tab). No message of your own is needed:

    Menu.items
        [ Menu.link "Settings" (Link.internal "/settings")
        , Menu.item "Sign out" SignOut
        ]

Following the link closes the menu and gives focus back to its button. When that
button goes away with the page (a row menu), send focus to the new page with
[`AppShell.goToContent`](Klar-AppShell#goToContent) where you handle the new
address. Links and actions are found by the same keys in the same menu: the
keyboard focus stays on the menu, which names the highlighted entry with
`aria-activedescendant`, and moves onto a link while the keys highlight it, so
that `Enter` follows it.

If an item opens a dialog, give the dialog to
[`Overlay.host`](Klar-Overlay#host) and name the menu's button as the opener
(`Modal.open (Menu.triggerId model.rowMenu)`): the page behind the dialog is then
`inert`, so closing the menu, which gives focus back to its button, cannot take
focus away from the dialog, and focus goes back to the button when the dialog
closes.


# View

@docs view


# State

@docs State, Msg, init, update, isOpen, open, close, triggerId


# Items

@docs Item, item, link, checkItem, radioItem, submenu, separator, heading, withIcon, withShortcut, withHint, newTab, danger, disabledItem


# Attributes

@docs Attribute, items, label, kebab, trigger, alignEnd, settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode exposing (Decoder)
import Klar.Button as Button
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Link as Link
import Klar.Menu.Core exposing (Highlight(..), MenuMsg(..), MenuState(..), openRevealing, popupId, triggerIdOf)
import Klar.Menu.Popup as Popup
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut exposing (Keys)



-- STATE


{-| The state of one menu: whether it is open and which item is highlighted.
Create it with `init`, keep it in your model (one per menu), and change it with
`open`, `close` and `update`. It is opaque; a compiler message may call it
`Klar.Menu.Core.MenuState`, which is this same type.
-}
type alias State =
    MenuState


{-| A closed menu. The id must be unique on the page; the ids of the button, the
popup and the items start with it (the button's is `triggerId`).
-}
init : String -> State
init id =
    MenuState { id = id, open = False, highlight = NoItem, typed = "", typedAt = 0, path = [], rows = [], pointerAt = 0, linkFocus = False }


{-| Is the menu open?
-}
isOpen : State -> Bool
isOpen (MenuState state) =
    state.open


{-| The DOM id of the button that opens the menu. Give it to `Modal.open` (or
`Drawer.open`, `ConfirmDialog.open`) when an item opens a dialog, so that focus
goes back to the button when the dialog closes.

    OpenDeleteDialog ->
        ( { model | confirm = ConfirmDialog.open (Menu.triggerId model.rowMenu) model.confirm }, Cmd.none )

-}
triggerId : State -> String
triggerId (MenuState state) =
    triggerIdOf state.id


{-| The messages of the menu (opening, closing, moving the highlight). Wrap it in
a constructor of your own message type, such as `MenuMsg Menu.Msg`, and hand it
to `update`. A compiler message may call it `Klar.Menu.Core.MenuMsg`, which is
this same type.
-}
type alias Msg =
    MenuMsg


{-| Handles opening and closing the menu and moving the highlight, and scrolls a
long menu to the highlighted item. Map its command into your own message with
`Cmd.map`. Picking an item does not go through here: it sends the message of the
item.
-}
update : Msg -> State -> ( State, Cmd Msg )
update =
    Popup.update


{-| Opens the menu with the first item that can be picked highlighted, as the
keyboard opens it, and moves keyboard focus into it. Use it to open the menu from
your own code, from a keyboard shortcut for example.

The menu opens beside its button, so the command first brings the button into view
when it is not: it scrolls the page and every scrolling box around the button (an
`AppShell` main area, a table, a drawer) as the browser does for an element that
takes focus, and then puts focus in the menu, which is drawn next to the visible
button. A button already in view scrolls nothing. A mouse user therefore sees the
menu that the shortcut opened even when its button was scrolled away. Run the
command (`Cmd.map`) for this; the state alone only marks the menu open.

To scroll, the button takes the focus for one animation frame before the menu
does (Elm has no other way to scroll an element into view in every box around it).
In that frame its focus ring can show and a screen reader can start to name the
button; the menu then takes the focus and is read.

The browser decides what counts as out of view, and Elm cannot ask it which
scrolling boxes hide the button, so the command does not test first: it always
lets the browser bring the button into view. A button in a sticky part of a
scrolling box (a column that stays at the right edge of a wide table while the
rest scrolls sideways) can make the box scroll sideways even though the button was
already on screen. Open such a menu from the user's own click or key on its button
where you can.

-}
open : State -> ( State, Cmd Msg )
open =
    openRevealing


{-| Closes the menu and gives focus back to its button. The menu closes by itself
when the user picks an item, clicks outside it or presses `Escape`; `Tab` closes
it too, but lets focus move on to the next element instead.
-}
close : State -> ( State, Cmd Msg )
close =
    Popup.close



-- ITEMS


{-| One entry of the menu: an action, a link, a submenu, a separator or a heading.
Make them with `item` (or `checkItem`, `radioItem`), `link`, `submenu`, `separator`
and `heading`, and refine an action or a link with `withIcon`, `withShortcut`,
`withHint`, `danger` and `disabledItem` (a link also with `newTab`). Every component that takes menu items
([Klar.ContextMenu](Klar-ContextMenu), [Klar.Menubar](Klar-Menubar),
[Klar.SplitButton](Klar-SplitButton), `Table.rowActions`, `CommentThread.menu`)
draws a `link` the same way. It is opaque; a compiler message may call it `Klar.Menu.Popup.Item`, which is
this same type.
-}
type alias Item msg =
    Popup.Item msg


{-| A menu entry that sends `msg` when picked: `Menu.item "Edit" EditOrder`. Keep
labels short; a long one is cut off with an ellipsis.
-}
item : String -> msg -> Item msg
item =
    Popup.item


{-| A menu entry that is a real link (`<a role="menuitem" href>`) to a
[Klar.Link](Klar-Link) `Target`: a page of the application, another site, a file
to save. Use it where the entry leads to a page that people may want in a new
tab ("Open", "Invoice"); use `item` for an action.

    Table.rowActions
        (\order ->
            [ Menu.link "Open" (Link.internal ("/orders/" ++ order.id)) |> Menu.withIcon Icon.arrowRight
            , Menu.link "Invoice (PDF)" (Link.serverFile { url = "/api/orders/" ++ order.id ++ "/invoice.pdf", fileName = "invoice.pdf" })
                |> Menu.withIcon Icon.fileText
            , Menu.item "Archive" (Archive order.id)
            ]
        )

A click, or `Enter` on the highlighted link, follows it as the browser follows
any link, and closes the menu: in a `Browser.application` it reaches your
`onUrlRequest`, like every other link (see [Klar.Link](Klar-Link)); a link with
`newTab` is left to the browser, which opens it in a new tab. `Ctrl` or
`Cmd` with a click or `Enter`, and the middle button, open it in a new tab (a
click with `Ctrl` is a click, and closes the menu; the middle button makes no
click, and the menu stays open). `Space`, which follows no link, does nothing on
it. The `Enter` that follows a link goes no further than the menu, so an `Enter`
shortcut of the page or of a dialog around it does not run as well.

The link takes keyboard focus while the keys highlight it; the keys of the menu
work the same. The pointer highlights a link without moving focus to it (that
would scroll a half-hidden row under the pointer): `Enter` then first moves focus
to the link, and a second `Enter` follows it. As with `Klar.Link`, a link to another site opens in a new tab, with
an arrow at the right and "(opens in a new tab)" for screen readers, in the
language of `settings`, and a `download` target saves its file. A page of the
application opens in a new tab with `newTab`.

`withIcon`, `withShortcut`, `withHint`, `danger` and `disabledItem` work on it as on
`item`; a disabled link has no `href`. A link item needs no message, and sends
none: picking it does not go through `update` or your own messages.

-}
link : String -> Link.Target -> Item msg
link =
    Popup.link


{-| An item that is on or off, with a check mark when it is on: "Show archived",
"Wrap lines". The state is the application's: give it whether it is on now, and
the message that turns it the other way. Picking it sends the message and closes
the menu, like any item. Screen readers hear a `menuitemcheckbox` that is checked
or not.

    Menu.checkItem "Show archived" model.showArchived (ShowArchived (not model.showArchived))

-}
checkItem : String -> Bool -> msg -> Item msg
checkItem =
    Popup.checkItem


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
radioItem =
    Popup.radioItem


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
submenu =
    Popup.submenu


{-| A thin line between two groups of items.
-}
separator : Item msg
separator =
    Popup.separator


{-| A small caption above a group of items. It cannot be picked or highlighted.
The items after it, up to the next heading or separator, are a `group` that
screen readers name after it ("Danger zone").
-}
heading : String -> Item msg
heading =
    Popup.heading


{-| An icon before the label of an action. This function and `withShortcut`,
`withHint`, `danger` and `disabledItem` change an action or a `link` and leave a
separator or a heading as it is.

    Menu.item "Edit" EditOrder |> Menu.withIcon Icon.edit

-}
withIcon : Icon -> Item msg -> Item msg
withIcon =
    Popup.withIcon


{-| The keyboard shortcut of the action, drawn as small key caps at the right of
the item, for the keyboard of `settings`, and announced to screen readers as
`aria-keyshortcuts`. It is the same typed value that
[Klar.Shortcut](Klar-Shortcut) listens to, so the hint cannot disagree with the
shortcut; the menu only shows it, the application installs the shortcut.

    Menu.item "Duplicate" DuplicateOrder
        |> Menu.withShortcut (Shortcut.mod (Shortcut.char 'd'))

-}
withShortcut : Keys -> Item msg -> Item msg
withShortcut =
    Popup.withShortcut


{-| Right-aligned gray text after the label, for a short note that is not a
shortcut ("3 left", "Beta"). It is part of the item's name for screen readers.
Use `withShortcut` for a keyboard shortcut.
-}
withHint : String -> Item msg -> Item msg
withHint =
    Popup.withHint


{-| Opens a `link` in a new tab (`target="_blank"` with `rel="noopener noreferrer"`),
marked with the arrow at the right and "(opens in a new tab)" for screen readers,
in the language of `settings`, as a link to another site always is. Use it for a
page of your own application that the user should keep beside the one they work
on, such as a print view. It is the same idea as `Link.newTab` and `Button.newTab`.
It changes only a link to a page of the application or of the web: an action
(`item`), a submenu, a disabled link, an email or telephone link and a file link
(`Link.download`, `Link.serverFile`) stay as they are. The default is a link in
the same tab.

    Menu.items
        [ Menu.link "Print" (Link.internal "/print/orders/10001") |> Menu.newTab
        , Menu.item "Archive" (Archive "10001")
        ]

-}
newTab : Item msg -> Item msg
newTab =
    Popup.newTab


{-| Red text, for destructive actions.
-}
danger : Item msg -> Item msg
danger =
    Popup.danger


{-| Visible but not pickable (an action, a link or a submenu): the arrow keys skip it, it is never highlighted,
and a click on it does nothing (the menu stays open). A disabled `link` has no `href`.
-}
disabledItem : Item msg -> Item msg
disabledItem =
    Popup.disabledItem



-- ATTRIBUTES


{-| A setting of a menu. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type alias Config msg =
    { label : String
    , kebabLabel : Maybe String
    , items : List (Item msg)
    , triggerAttrs : List (Button.Attribute msg)
    , alignEnd : Bool
    , settings : Settings
    }


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { label = ""
        , kebabLabel = Nothing
        , items = []
        , triggerAttrs = []
        , alignEnd = False
        , settings = Settings.default
        }
        attributes


{-| Text on the button that opens the menu, followed by a small down arrow. It is
not used with `kebab`; without a label or `kebab` the button has no accessible
name. The menu is named after its button for screen readers.
-}
label : String -> Attribute msg
label text =
    Attribute (\config -> { config | label = text })


{-| An icon-only "more" button with three vertical dots instead of the text
button. The `String` is its accessible name and its tooltip, so it must say what
the menu is for, such as "Order actions". The button looks like a `ghost` button
unless you style it with `trigger`.
-}
kebab : String -> Attribute msg
kebab accessibleName =
    Attribute (\config -> { config | kebabLabel = Just accessibleName })


{-| The entries of the menu, from top to bottom. The default is an empty menu. A
menu taller than 26rem (or than the window) scrolls.
-}
items : List (Item msg) -> Attribute msg
items value =
    Attribute (\config -> { config | items = value })


{-| Style the button: `Menu.trigger [ Button.ghost, Button.small ]`. The
attributes add up when you use it more than once. The id, the expanded state and
the click and key handlers of the button belong to the menu; do not give it a
`Button.onClick`, which would take the click from the menu. A button made
`Button.ariaDisabled`, `Button.loading` or `Button.disabled` does not open the
menu, with the pointer or the keyboard.
-}
trigger : List (Button.Attribute msg) -> Attribute msg
trigger value =
    Attribute (\config -> { config | triggerAttrs = config.triggerAttrs ++ value })


{-| Align the menu's right edge with the button's right edge, so that the menu
extends to the left. Use it for a button near the right edge of the window or of
a table.
-}
alignEnd : Attribute msg
alignEnd =
    Attribute (\config -> { config | alignEnd = True })


{-| The settings of the application (`Klar.Settings`): the keyboard that the
shortcuts of `withShortcut` are drawn and announced for (`Settings.withPlatform`: a
PC by default, with Ctrl, Alt, Shift, or a Mac, with ⌘ ⌥ ⇧), and the language of
the "(opens in a new tab)" that screen readers hear after a `link` to another
site (English by default).

    Menu.settings model.settings

-}
settings : Settings -> Attribute msg
settings value =
    Attribute (\config -> { config | settings = value })



-- VIEW


{-| The button and, while open, the menu; `toMsg` wraps the messages of the menu.
Where the browser supports CSS anchor positioning, the menu is never clipped by a
table or a dialog and flips above the button when there is no room below; other
browsers get plain positioning. Picking an item sends its own message and closes
the menu.
-}
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
view toMsg attributes ((MenuState state) as current) =
    let
        config =
            configure attributes

        triggerBase =
            [ Button.id (triggerIdOf state.id)
            , Button.expanded state.open
            , Button.htmlAttrs
                [ Attr.attribute "aria-haspopup" "menu"

                -- the popup exists only while the menu is open
                , Internal.attrIf state.open (Attr.attribute "aria-controls" (popupId state.id))
                , Event.on "click" (whenActive (triggerClick toMsg))
                , Event.preventDefaultOn "keydown" (whenActive (triggerKeys toMsg))
                ]
            ]

        triggerView =
            case config.kebabLabel of
                Just accessibleName ->
                    Button.iconOnly (Button.ghost :: config.triggerAttrs ++ triggerBase) Icon.moreVertical accessibleName

                Nothing ->
                    Button.view (Button.iconRight Icon.chevronDown :: config.triggerAttrs ++ triggerBase) config.label
    in
    Html.div [ Internal.cls [ "klar-anchor", "klar-menu" ] ]
        [ triggerView
        , if state.open then
            Popup.viewPopup toMsg { items = config.items, alignEnd = config.alignEnd, settings = config.settings, sideKeys = Nothing } current

          else
            Html.text ""
        ]


{-| A click on the button. A click made with the keyboard (`Enter` or `Space`,
which the browser turns into a click with `detail` 0) opens the menu with the
first item highlighted, as the keyboard does; a click with the pointer highlights
nothing.
-}
triggerClick : (Msg -> msg) -> Decoder msg
triggerClick toMsg =
    Decode.oneOf [ Decode.field "detail" Decode.int, Decode.succeed 1 ]
        |> Decode.map
            (\detail ->
                toMsg
                    (Toggle
                        (if detail == 0 then
                            FirstItem

                         else
                            NoItem
                        )
                    )
            )


{-| `ArrowDown` opens the menu at the first item, `ArrowUp` at the last one.
-}
triggerKeys : (Msg -> msg) -> Decoder ( msg, Bool )
triggerKeys toMsg =
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                if event.ctrl || event.meta || event.alt || event.shift then
                    Decode.fail "a key with a modifier"

                else
                    case event.key of
                        "ArrowDown" ->
                            Decode.succeed ( toMsg (OpenWith FirstItem), True )

                        "ArrowUp" ->
                            Decode.succeed ( toMsg (OpenWith LastItem), True )

                        _ ->
                            Decode.fail "not a key of the button"
            )


{-| The handlers of the button are its own (`Button.htmlAttrs`), so they run
whatever the button looks like: they read from the button itself whether it is
drawn unavailable (`Button.ariaDisabled`, `Button.loading`), and then do nothing.
-}
whenActive : Decoder a -> Decoder a
whenActive decoder =
    Decode.oneOf [ Decode.at [ "currentTarget", "className" ] Decode.string, Decode.succeed "" ]
        |> Decode.andThen
            (\className ->
                let
                    names =
                        String.words className
                in
                if List.member "klar-button--disabled" names || List.member "klar-button--loading" names then
                    Decode.fail "the button is unavailable"

                else
                    decoder
            )
