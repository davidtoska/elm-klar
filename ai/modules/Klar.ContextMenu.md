# Klar.ContextMenu

The menu that opens where the user right-clicks.

Import: `import Klar.ContextMenu as ContextMenu` | Group: Overlays

Types: `Msg`, `State`, `Attribute`

## Signatures

```elm
-- View
view :
    (Msg a -> msg)
    -> List (Attribute a msg)
    -> (a -> List (Menu.Item msg))
    -> State a
    -> Html msg

-- Attributes
type Attribute a msg  -- opaque: no constructors are exposed
ariaLabel : String -> Attribute a msg
settings : Settings.Settings -> Attribute a msg

-- Elements that open the menu
area : (Msg a -> msg) -> State a -> { id : String, target : a } -> List (Html msg) -> Html msg
attrs : (Msg a -> msg) -> State a -> a -> List (Html.Attribute msg)

-- State
type State a  -- opaque: no constructors are exposed
type Msg a  -- opaque: no constructors are exposed
init : String -> State a
update : Msg a -> State a -> ( State a, Cmd (Msg a) )
isOpen : State a -> Bool
target : State a -> Maybe a
openFor : String -> a -> State a -> ( State a, Cmd (Msg a) )
close : State a -> ( State a, Cmd (Msg a) )
```

## Documentation

The menu that opens where the user right-clicks. One menu serves many
elements (the cards of a board, the items of a list): each element says what it
stands for, and the menu is built from that.

Use when: one menu must open where the user right-clicks and serve many elements, such as the cards of a board or the items of a list.
Do not use when: the menu opens from a button only (use `Klar.Menu`), or the elements are the rows of a `Klar.Table` (its row menu already opens on a right-click and the context menu key) or the nodes of a `Klar.Tree`.
Quick path: `init`, `area`, `view`, `update`, `close`

    import Klar.ContextMenu as ContextMenu
    import Klar.Menu as Menu

    -- model:   context : ContextMenu.State Order      (ContextMenu.init "order-context")

    -- every card (right click, or the context menu key, opens the menu)
    ContextMenu.area ContextMsg model.context { id = "order-" ++ order.id, target = order } [ cardContent ]

    -- or, on a row of a Klar.ListItem list (the li stays a child of the ul)
    ListItem.view [ ListItem.id ("order-" ++ order.id), ListItem.onClick (OpenOrder order), ListItem.contextMenu ContextMsg model.context order ] order.number

    -- or, on an element you build yourself
    Html.li (Attr.id ("order-" ++ order.id) :: Attr.tabindex 0 :: Attr.attribute "aria-keyshortcuts" "Shift+F10" :: ContextMenu.attrs ContextMsg model.context order) (orderLine order)

    -- once, anywhere: the menu. The items come from the order that was clicked.
    ContextMenu.view ContextMsg
        [ ContextMenu.ariaLabel "Order actions" ]
        (\order ->
            [ Menu.item "Open" (OpenOrder order) |> Menu.withIcon Icon.externalLink
            , Menu.item "Edit" (EditOrder order) |> Menu.withIcon Icon.edit
            , Menu.separator
            , Menu.item "Delete" (AskDelete order) |> Menu.withIcon Icon.trash |> Menu.danger
            ]
        )
        model.context

    -- update
    ContextMsg m ->
        let
            ( context, cmd ) =
                ContextMenu.update m model.context
        in
        ( { model | context = context }, Cmd.map ContextMsg cmd )

The items are the ones of [Klar.Menu](Klar.Menu.md) (`Menu.item`, `Menu.separator`,
`Menu.heading`, `Menu.checkItem`, `Menu.submenu`, `Menu.danger`, `Menu.withIcon` ...), and the
keyboard works as in a menu: arrows, `Home`, `End`, `Enter` or `Space` to pick,
`Escape` or `Tab` to close (focus goes back to the element). A long menu
scrolls, and the keys keep the highlighted item in view. A click outside closes
it (a right-click too, without opening another menu), and so does the mouse
wheel, except over a menu that scrolls. Where the browser supports CSS anchor
positioning, the menu opens towards the free side near the edges of the window.
The menu's name for a screen reader is `ariaLabel` ("Actions" by default, in the
language of `settings`). [Klar.Modal](Klar.Modal.md) describes the rules that all
popups share.

**On a touch screen** a finger held still for half a second (550 ms, moving less
than 10px) marks the element and opens the menu when it lifts, as Windows does:
iOS sends no `contextmenu` for a long press, and opening on the lift keeps the
click that follows from closing the menu at once. The element (an `area`, a
`ListItem.contextMenu` row or one with `attrs`) also cancels that click, so a long
press on a row that opens on a click opens only the menu. A context menu is never
the only way to an action: touch users find it late, if at all; a visible "⋯"
button (`openFor`) is the way for them.

**The browser's own menu** stays where it is needed: a right-click in a text
field, a text area or an editable element inside an area opens the browser's
menu (paste, spelling), and so does a right-click with `Shift` held, anywhere.

The value `a` identifies the element (a record, an id). It is compared with
`==` to mark the right-clicked element as active, so it must not contain
functions.

For the keyboard, an `area` can take focus (`Tab`, so each one is one more tab
stop); the context menu key or `Shift+F10` opens the menu for it and focus
returns to it when the menu closes. An `area` is a `div`, so it never goes
between a `ul` and its `li`: the rows of a [Klar.ListItem](Klar.ListItem.md) list
take `ListItem.contextMenu`, which puts `attrs` on the row's `li` (and the key
on the element of the row that takes the focus). In a long list that has its own arrow-key
focus, put `attrs` on the items instead and give them `tabindex` yourself. A
"⋯" button or a keyboard shortcut opens the same menu with `openFor`.

**In a browser test** press the real right button, down and up, over the element: the
browser then sends `contextmenu` itself (Windows on the release, macOS and Linux on the
press). Chrome's DevTools protocol does it with `Input.dispatchMouseEvent`,
`mousePressed` and then `mouseReleased`, both with `button: "right"`; in Playwright it is
`click({ button: "right" })`. A plain `contextmenu` event made with `dispatchEvent` says
nothing of a right button and counts as the context menu key, which opens the menu with
its first item highlighted. The menu is the element with `role="menu"`.

When a menu item opens a dialog, give the dialog to
[`Overlay.host`](Klar.Overlay.md#host): the page behind it is then `inert`, so closing
the menu cannot take focus back from the dialog (the same holds for
[Klar.Menu](Klar.Menu.md)).

## View

### `view`

```elm
view :
    (Msg a -> msg)
    -> List (Attribute a msg)
    -> (a -> List (Menu.Item msg))
    -> State a
    -> Html msg
```

The menu: render it once, anywhere (it shows nothing while closed). The
function makes the items from what was right-clicked (the `a`), when the menu
opens. The menu opens at the pointer; where the browser supports CSS anchor
positioning it flips towards the free side near the edges of the window.

    ContextMenu.view ContextMsg [ ContextMenu.ariaLabel "Order actions" ] orderActions model.context

## Attributes

### `Attribute`

```elm
type Attribute a msg  -- opaque: no constructors are exposed
```

A setting of the context menu. Make them with the functions below and pass a
list to `view`; later attributes win over earlier ones. The `a` is the type of
what the menu is opened for.

### `ariaLabel`

```elm
ariaLabel : String -> Attribute a msg
```

The name of the menu that a screen reader says when it opens, such as "Order
actions". The default is "Actions" (in the language of `settings`).

### `settings`

```elm
settings : Settings.Settings -> Attribute a msg
```

The settings of the application (`Klar.Settings`): the language of the default
name of the menu (English by default, see [Klar.Locale](Klar.Locale.md); the items are
your own text) and the keyboard that the shortcuts of the items (`Menu.withShortcut`)
are drawn and announced for (`Settings.withPlatform`: a PC by default, with Ctrl,
Alt, Shift, or a Mac, with ⌘ ⌥ ⇧). The same language is used for the "(opens in a
new tab)" text of a `Menu.link`.

    ContextMenu.settings model.settings

## Elements that open the menu

### `area`

```elm
area : (Msg a -> msg) -> State a -> { id : String, target : a } -> List (Html msg) -> Html msg
```

A box that opens the menu for `target` when it, or anything inside it, is
right-clicked. It can take focus with `Tab` (the context menu key or `Shift+F10`
then opens the menu, which `aria-keyshortcuts` tells a screen reader), and it is
highlighted while the menu is open for it. The `id` must be unique on the page:
it lets the box take focus back when the menu closes.

### `attrs`

```elm
attrs : (Msg a -> msg) -> State a -> a -> List (Html.Attribute msg)
```

Attributes that make an element open the menu for `what` when it is
right-clicked, or when the context menu key (or `Shift+F10`) is pressed on it;
the browser's own context menu is suppressed, except in a text field and with
`Shift` held. When the menu closes, focus goes back to the element that had
focus when it opened, or else to the element that carries these attributes,
provided that element has an `id`. For the keyboard the element must be able to
take focus (add `tabindex` yourself; an `area` and a `ListItem.contextMenu` row
have it already), and the element that has the focus should say
`aria-keyshortcuts="Shift+F10"`, which a screen reader reads out in its own
language (an `area` and a `ListItem.contextMenu` row do). With nested elements only the innermost one
opens its menu. A long press of a finger opens it too, when the finger lifts, and
the click that follows is cancelled (see "On a touch screen" above). While the
menu is open for `what`, or a long press on it is armed, the element has the
class `klar-context-area--active` (tinted, outlined in Windows high contrast).

    Html.li
        (Attr.id ("order-" ++ order.id)
            :: Attr.tabindex 0
            :: Attr.attribute "aria-keyshortcuts" "Shift+F10"
            :: ContextMenu.attrs ContextMsg model.context order
        )
        (orderLine order)

The rows of a [Klar.ListItem](Klar.ListItem.md) list take them through
`ListItem.contextMenu`.

## State

### `State`

```elm
type State a  -- opaque: no constructors are exposed
```

The state of the context menu: whether it is open, which element it was
opened for (the `a`) and where on the screen. Create it with `init`, keep it in
your model, and change it with `close` and `update`.

### `Msg`

```elm
type Msg a  -- opaque: no constructors are exposed
```

The messages of the context menu. Wrap it in a constructor of your own
message type, such as `ContextMsg (ContextMenu.Msg Order)`, and hand it to
`update`.

### `init`

```elm
init : String -> State a
```

A closed menu. The id must be unique on the page; the ids of the parts of the
menu start with it.

### `update`

```elm
update : Msg a -> State a -> ( State a, Cmd (Msg a) )
```

Handles opening at the pointer, the menu keys and closing. Map its command
into your own message with `Cmd.map`.

### `isOpen`

```elm
isOpen : State a -> Bool
```

Is the menu open?

### `target`

```elm
target : State a -> Maybe a
```

What the menu was opened for (the `target` of the `area`, or the value given
to `attrs` or `openFor`), while it is open; `Nothing` when it is closed.

### `openFor`

```elm
openFor : String -> a -> State a -> ( State a, Cmd (Msg a) )
```

Opens the menu for `what` just below the element with this DOM id, as if it had
been right-clicked there: for a "⋯" button in a card, or a keyboard shortcut
that opens the menu of the selected item. Focus goes back to that element when
the menu closes. Nothing happens if no element has the id.

    OpenCardMenu order ->
        let
            ( context, cmd ) =
                ContextMenu.openFor ("order-" ++ order.id ++ "-more") order model.context
        in
        ( { model | context = context }, Cmd.map ContextMsg cmd )

### `close`

```elm
close : State a -> ( State a, Cmd (Msg a) )
```

Closes the menu and gives focus back to the element it was opened from (or,
if that element has no id, to the start of the page content of an
[`AppShell`](Klar.AppShell.md) or [`Overlay.host`](Klar.Overlay.md#host), so that
focus does not fall to the top of the page). The menu closes by itself when the
user picks an item, clicks outside it or presses `Escape`; call this when
something else should close it.
