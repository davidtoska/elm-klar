# Klar.Menubar

A row of menus, as at the top of a desktop application: "File", "Edit", "View".

Import: `import Klar.Menubar as Menubar` | Group: Actions

Types: `Msg`, `Menu`, `State`, `Attribute`

## Signatures

```elm
-- View
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg

-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State
update : Msg -> State -> ( State, Cmd Msg )
isOpen : State -> Bool
close : State -> ( State, Cmd Msg )
triggerId : State -> String

-- Menus
type Menu msg  -- opaque: no constructors are exposed
menu : String -> List (Menu.Item msg) -> Menu msg

-- Attributes
type Attribute msg  -- opaque: no constructors are exposed
ariaLabel : String -> Attribute msg
menus : List (Menu msg) -> Attribute msg
settings : Settings.Settings -> Attribute msg
```

## Documentation

A row of menus, as at the top of a desktop application: "File", "Edit",
"View". Each name opens a menu made of the same items as a
[Klar.Menu](Klar.Menu.md): actions, check and radio items, headings, separators
and submenus.

Use when: a screen has many commands that belong in a few named groups, as in an editor or a designer.
Do not use when: there are a few actions (use `Klar.Menu` or buttons), or the row is navigation between pages (use `Klar.Tabs` or `Klar.SideNav`).
Quick path: `init`, `update`, `view`, `menu`

    import Klar.Menu as Menu
    import Klar.Menubar as Menubar

    -- model:   bar : Menubar.State        (Menubar.init "editor-menus")

    -- update
    MenubarMsg m ->
        let
            ( bar, cmd ) =
                Menubar.update m model.bar
        in
        ( { model | bar = bar }, Cmd.map MenubarMsg cmd )

    -- view
    Menubar.view MenubarMsg
        [ Menubar.ariaLabel "Order editor"
        , Menubar.menus
            [ Menubar.menu "File"
                [ Menu.item "New order" NewOrder
                , Menu.submenu "Export"
                    [ Menu.item "CSV" (Export Csv)
                    , Menu.item "Excel" (Export Excel)
                    ]
                ]
            , Menubar.menu "View"
                [ Menu.checkItem "Show archived" model.showArchived (ShowArchived (not model.showArchived)) ]
            ]
        ]
        model.bar

Picking an item sends the item's own message and closes the menu.

**Keyboard** (the WAI-ARIA menubar pattern). The bar is one stop for `Tab`: the
arrows to the left and right move between the names (and wrap around), `Home`
and `End` go to the first and the last, and typing a letter goes to the next name
that starts with it. `Enter`, `Space` and the arrow down open a menu at its first
item, the arrow up at its last one. In an open menu the keys are those of
`Klar.Menu`, and in addition the arrow to the left (at the top level of the menu)
and the arrow to the right (on an item without a submenu) open the menu beside it.
`Escape` closes the menu and puts focus back on its name; `Tab` closes it and
moves on. While a menu is open, the pointer resting on another name opens that
one instead.

**Screen readers** get a `menubar` named by `ariaLabel`, with a `menuitem` for each
name that has a menu (`aria-haspopup`), expanded or not.

A name whose menu has nothing to pick still opens it (empty): leave such a name
out instead. If an item opens a dialog, name the menu's name as the opener
(`Modal.open (Menubar.triggerId model.bar)`), as with `Klar.Menu`.

The menubar has no built-in text, so there is no language to set: the names
and the items come from your application.

## View

### `view`

```elm
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
```

The bar and, while one is open, its menu; `toMsg` wraps the messages of the
menubar.

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

The state of a menubar: which name has the keyboard and which menu is open.
Create it with `init` and keep it in your model.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

The messages of the menubar. Wrap it in a constructor of your own message
type and hand it to `update`.

### `init`

```elm
init : String -> State
```

A menubar with every menu closed. The id must be unique on the page; the ids
of the names and of the menus start with it.

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Moves the keyboard between the names, opens and closes the menus, and moves
the highlight in the open one. Picking an item does not go through here: it
sends the message of the item.

### `isOpen`

```elm
isOpen : State -> Bool
```

Is one of the menus open?

### `close`

```elm
close : State -> ( State, Cmd Msg )
```

Closes the open menu, if any, and gives focus back to its name.

### `triggerId`

```elm
triggerId : State -> String
```

The DOM id of the name of the menu that is open, or was open last. Give it to
`Modal.open` (or `Drawer.open`, `ConfirmDialog.open`) when an item opens a
dialog, so that focus goes back to that name when the dialog closes.

    OpenExportDialog ->
        ( { model | export = Modal.open (Menubar.triggerId model.bar) model.export }, Cmd.none )

## Menus

### `Menu`

```elm
type Menu msg  -- opaque: no constructors are exposed
```

One name of the bar and the menu it opens. The items are those of
[Klar.Menu](Klar.Menu.md).

### `menu`

```elm
menu : String -> List (Menu.Item msg) -> Menu msg
```

A name and its items: `Menubar.menu "File" [ Menu.item "New order" NewOrder ]`.
Keep the names to one short word where you can.

## Attributes

### `Attribute`

```elm
type Attribute msg  -- opaque: no constructors are exposed
```

A setting of a menubar. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.

### `ariaLabel`

```elm
ariaLabel : String -> Attribute msg
```

The name of the bar for screen readers, such as "Order editor"; it is not
shown. Every menubar needs one.

### `menus`

```elm
menus : List (Menu msg) -> Attribute msg
```

The menus, from left to right.

### `settings`

```elm
settings : Settings.Settings -> Attribute msg
```

The settings of the application (`Klar.Settings`): the keyboard that the
shortcuts of `Menu.withShortcut` are drawn and announced for, and the language of
the "(opens in a new tab)" text of a `Menu.link`.
