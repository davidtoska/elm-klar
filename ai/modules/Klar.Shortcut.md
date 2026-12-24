# Klar.Shortcut

Global keyboard shortcuts for the whole application, including sequences of two keys such as `g` then `m`.

Import: `import Klar.Shortcut as Shortcut` | Group: Data and utilities

Types: `Msg`, `State`, `Shortcut`, `Keys`

## Signatures

```elm
-- Defining shortcuts
type Shortcut msg  -- opaque: no constructors are exposed
shortcut : Keys -> String -> String -> msg -> Shortcut msg
map : (a -> b) -> Shortcut a -> Shortcut b
inInputs : Shortcut msg -> Shortcut msg
repeats : Shortcut msg -> Shortcut msg
keysOf : Shortcut msg -> Keys
groupOf : Shortcut msg -> String
labelOf : Shortcut msg -> String
firesInInputs : Shortcut msg -> Bool
conflicts : List (Shortcut msg) -> List { keys : Keys, label : String, hiddenBy : String }

-- Keys
type alias Keys = Internal.Keys.Keys
char : Char -> Keys
function : Int -> Keys
escape : Keys
enter : Keys
tab : Keys
space : Keys
backspace : Keys
delete : Keys
home : Keys
end : Keys
pageUp : Keys
pageDown : Keys
up : Keys
down : Keys
left : Keys
right : Keys
mod : Keys -> Keys
alt : Keys -> Keys
shift : Keys -> Keys
sequence : List Keys -> Keys

-- Wiring
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : State
update : List (Shortcut msg) -> Msg -> State -> ( State, Maybe msg )
listen : (Msg -> msg) -> List (Shortcut msg) -> State -> Html.Attribute msg
subscription : (Msg -> msg) -> List (Shortcut msg) -> State -> Sub msg
```

## Documentation

Global keyboard shortcuts for the whole application, including sequences of
two keys such as `g` then `m`.

Use when: the application needs global keyboard shortcuts, including sequences of two keys.
Do not use when: a key only matters inside one component (use that component's own key handling).
Quick path: `init`, `listen`, `subscription`, `update`

A shortcut is the keys, a group and a label (which
[Klar.ShortcutHelp](Klar.ShortcutHelp.md) lists) and the message to send. Keep all
shortcuts in one list and give that list to `listen`, `subscription` and
`update`; `conflicts` finds the shortcuts in it that can never fire.

    import Klar.Shortcut as Shortcut

    type Msg
        = OpenPalette
        | GoToOrders
        | OpenHelp

    shortcuts : List (Shortcut.Shortcut Msg)
    shortcuts =
        [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) "Navigation" "Open the command palette" OpenPalette
            |> Shortcut.inInputs
        , Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'o' ]) "Navigation" "Go to orders" GoToOrders
        , Shortcut.shortcut (Shortcut.char '?') "Help" "Show the keyboard shortcuts" OpenHelp
        ]

**Keys** are values of the opaque type `Keys`, built from the keys themselves,
so a misspelled key name cannot happen. `char 'k'` is a letter, a digit or a
symbol (`char '?'`, `char '/'`, `char '+'`), and the named keys are `escape`,
`enter`, `tab`, `space`, `backspace`, `delete`, `home`, `end`, `pageUp`,
`pageDown`, the arrows `up`, `down`, `left` and `right`, and `function 2` for F2.
`mod` is Ctrl (or Cmd on a Mac) and is put around keys: `mod (char 'k')`,
`shift enter`, `alt up`, `mod (shift (char 'n'))`. A symbol is written as it is
typed: the key for a question mark is simply `char '?'`. `shift` with a symbol or
a digit names a key by its place instead: `shift (char '.')` is Shift and the
period key, whatever it types (`>` on a US keyboard, `:` on a Norwegian one); see `shift`. A **sequence** is several keys one after the other:
`sequence [ char 'g', char 'o' ]` means `g`, then `o`, each within 1.2 seconds of
the one before. A key that is a shortcut by itself cannot also start a sequence.

**Wiring**, once, at the root of the application:

    -- model
    { shortcuts : Shortcut.State } -- Shortcut.init

    -- view: your own root element listens, and takes focus so that it keeps it
    -- (with Overlay.host or AppShell.shortcuts the root already has tabindex -1: add none)
    Html.div
        [ Shortcut.listen ShortcutMsg shortcuts model.shortcuts
        , Attr.tabindex -1
        ]
        [ page ]

    -- subscriptions
    Shortcut.subscription ShortcutMsg shortcuts model.shortcuts

    -- update
    ShortcutMsg m ->
        let
            ( state, fired ) =
                Shortcut.update shortcuts m model.shortcuts

            next =
                { model | shortcuts = state }
        in
        case fired of
            Just msg ->
                update msg next

            Nothing ->
                ( next, Cmd.none )

`listen` is an attribute of an element, so that it can stop the browser's own
action for the keys (Ctrl+K, `/`). With [Klar.AppShell](Klar.AppShell.md), give
`AppShell.shortcuts` this attribute:

    AppShell.shortcuts (Shortcut.listen ShortcutMsg shortcuts model.shortcuts)

**Shortcuts of one page**: a key press reaches only the element that has focus and the
elements around it, so `listen` on a page's own element hears nothing while focus is on an
ancestor, and after a navigation the `AppShell` puts focus on its content area, which is an
ancestor of the page. Do not put `listen` on the page: keep the page's shortcuts in the same root
list, built from the route (`globalShortcuts ++ pageShortcuts`), and give that one list to
`AppShell.shortcuts`, `subscription` and `update`. A page that is a module of its own keeps
its list in its own messages, and the root lifts it with `map`, as it does with `Html.map`:
`List.map (Shortcut.map PageMsg) Page.shortcuts`. Recipe 27 in `website/RECIPES.md` shows it.

With [Klar.Overlay](Klar.Overlay.md), put it in the `attributes` of `Overlay.host`,
which already has `tabindex -1`: add none of your own. Keep `subscription` in either setup as well:
`subscription` catches the key presses that happen while nothing has focus, so
that shortcuts keep working after a dialog has closed. A subscription cannot
prevent the browser's own action, so a key pressed while nothing has focus
reaches the browser as well (Ctrl+K there also does what the browser does with
it, such as moving to the address bar).

**When shortcuts fire**: while the user types in a text field, a text area, a
select or any editable element, a shortcut fires only if it is marked
`inInputs`, also when it uses Ctrl, Alt or Cmd. A checkbox, a radio button and a
slider hold no text: there every shortcut fires, except on the keys that work the
control (Space, `Enter`, the arrows, `Home`, `End`, `PageUp` and `PageDown`). Keys pressed inside a modal
dialog ([Klar.Modal](Klar.Modal.md), [Klar.Drawer](Klar.Drawer.md) or the
[command palette](Klar.CommandPalette.md)) or inside an open popup (a menu, a
context menu, the list of a select), but not in a field, only reach shortcuts
with Ctrl, Alt or Cmd (not Ctrl+A or Cmd+A, which select everything) and those
marked `inInputs`: a sequence like `g o` must not take the user away behind an
open dialog. `Escape` in a popup is the popup's own and never fires a shortcut.
Everywhere else every shortcut fires.

**Turning single-key shortcuts off** (a setting for people who trigger them by
accident, or use speech input; WCAG 2.1.4): there is no question to ask a
`Shortcut` whether its key is a character, and none is needed. Keep the shortcuts
that are a bare character (`char '?'`, `sequence [ char 'g', char 'o' ]`) in
their own list, and give `listen`, `subscription` and `update` the same
combined list each time, built from the setting:

    type Msg
        = OpenPalette
        | OpenHelp

    modifierShortcuts : List (Shortcut.Shortcut Msg)
    modifierShortcuts =
        [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) "Navigation" "Open the command palette" OpenPalette
            |> Shortcut.inInputs
        ]

    characterKeys : List (Shortcut.Shortcut Msg)
    characterKeys =
        [ Shortcut.shortcut (Shortcut.char '?') "Help" "Show the keyboard shortcuts" OpenHelp ]

    shortcutsFor : { settings | singleKeyShortcuts : Bool } -> List (Shortcut.Shortcut Msg)
    shortcutsFor { singleKeyShortcuts } =
        if singleKeyShortcuts then
            modifierShortcuts ++ characterKeys

        else
            modifierShortcuts

[Klar.ShortcutHelp](Klar.ShortcutHelp.md) then lists only what is on. Do not tell the
two apart with `firesInInputs`: it says that the shortcut is marked `inInputs`,
which is a different question, and holds for a character key marked `inInputs`
as well.

**Data grid cells**: on an editable cell of a [Klar.DataGrid](Klar.DataGrid.md),
typing a letter starts editing the cell, so a plain printable key (a letter, a
digit, a symbol or the space bar, with Shift at most) pressed there is text, as in
a field: it fires only a shortcut marked `inInputs`. Ctrl, Alt and Cmd
combinations, and keys like the arrows, `Enter` and `F2`, fire as everywhere
else on a cell, but not while its edit box is open: that is a text box, so a save
shortcut such as `mod (char 's')` that must work while a cell is being edited
is marked `inInputs`. A read-only cell of a data grid and the cells of a [Klar.Table](Klar.Table.md)
are not typing targets.

**Keys that are already taken** never fire a shortcut: a key that a component
handled (an arrow in a menu, `Escape` that closes a dialog, `Enter` in the
command palette) prevents its default action, and a shortcut ignores a key press
whose default action was prevented. The `Enter` or `Escape` that ends the
composition of an input method (Japanese, Chinese, Korean) is never a shortcut
either. Holding a key down does not repeat a shortcut, unless it is marked
`repeats` (one that moves through rows, say), and the repeats of a held key that
fired a shortcut do not reach the browser either (holding Ctrl+S never saves the
page).

**Keyboards**: a symbol typed with AltGr, such as `[` from AltGr and the eight
key of a German keyboard, counts as the plain symbol and not as Ctrl+Alt; in a
field it is text that never fires a shortcut. With Ctrl, Alt or Cmd held, a
letter or a digit is also found by the place of its key, so `mod (char 'k')`
fires on a Russian or Greek layout, and `alt (char 'a')` fires for Option and A
on a Mac (where the key types "å"). Option with a symbol types another
character on a Mac, so `alt` with a symbol (`alt (char '/')`) fires only on a
PC. On a Mac `mod` is Cmd; Ctrl counts as `mod` too, except in a text field,
where Ctrl+A, Ctrl+E and Ctrl+K keep their editing meaning.

**Showing the keys**: give the same `Keys` to [Klar.Kbd](Klar.Kbd.md), which writes
them for a PC or a Mac. This module finds out from each key press whether the
keyboard is a Mac's, but a view cannot: read the platform once into the settings
(`Settings.withPlatform (Settings.platformFromUserAgent flags.userAgent)`) and give
the settings to everything that shows keys (`Kbd.settings`, `Tooltip.settings`,
`Menu.settings`, `CommandPalette.settings`, `ShortcutHelp.settings`), or a Mac user
sees "Ctrl K" for a shortcut that fires on ⌘ K.

## Defining shortcuts

### `Shortcut`

```elm
type Shortcut msg  -- opaque: no constructors are exposed
```

One keyboard shortcut: keys, a group and a label for the help sheet, and the
message to send. The type is opaque, so that it can grow; make one with `shortcut`
and read it with `keysOf`, `groupOf` and `labelOf`.

### `shortcut`

```elm
shortcut : Keys -> String -> String -> msg -> Shortcut msg
```

A shortcut. The arguments are the keys, the group, the label and the message
to send. The group and the label are for [Klar.ShortcutHelp](Klar.ShortcutHelp.md),
so write them for people.

    Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) "Navigation" "Open the command palette" OpenPalette

    Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'o' ]) "Navigation" "Go to orders" GoToOrders

`mod` is Ctrl, or Cmd on a Mac. The help sheet, the command palette and
[Klar.Kbd](Klar.Kbd.md) write it for the keyboard of the `settings` they are given.

### `map`

```elm
map : (a -> b) -> Shortcut a -> Shortcut b
```

The same shortcut with another message: the keys, the group, the label, `inInputs` and
`repeats` stay. Use it to lift the shortcuts of a page into the messages of the application,
beside `Html.map` and `Cmd.map`:

    type Msg
        = OpenHelp
        | PageMsg PageMsg

    type PageMsg
        = EditOrder

    pageShortcuts : List (Shortcut.Shortcut PageMsg)
    pageShortcuts =
        [ Shortcut.shortcut (Shortcut.char 'e') "Orders" "Edit the order" EditOrder ]

    shortcuts : List (Shortcut.Shortcut Msg)
    shortcuts =
        Shortcut.shortcut (Shortcut.char '?') "Help" "Show the keyboard shortcuts" OpenHelp
            :: List.map (Shortcut.map PageMsg) pageShortcuts

### `inInputs`

```elm
inInputs : Shortcut msg -> Shortcut msg
```

Lets the shortcut fire while the user types in a field (a text field, a text
area, a select or an editable element), and inside a modal dialog. Without it
the shortcut does not fire while the user types, not even with Ctrl, Alt or Cmd,
and inside a dialog only combinations with Ctrl, Alt or Cmd (except Ctrl+A)
fire. Use it for keys that make sense while typing, like `escape` or
`mod (char 'k')`. A character typed with AltGr never fires a shortcut in a field,
with or without this.

    Shortcut.shortcut Shortcut.escape "Navigation" "Close" CloseMenu
        |> Shortcut.inInputs

### `repeats`

```elm
repeats : Shortcut msg -> Shortcut msg
```

Lets the shortcut fire again and again while its key is held down, as the
arrows do: for a shortcut that moves (to the next row, the next page). Without it
a held key fires once. A held key never starts or completes a sequence.

    Shortcut.shortcut (Shortcut.char 'j') "Orders" "Next order" NextOrder
        |> Shortcut.repeats

### `keysOf`

```elm
keysOf : Shortcut msg -> Keys
```

The keys of a shortcut.

### `groupOf`

```elm
groupOf : Shortcut msg -> String
```

The heading a shortcut is listed under in the help sheet.

### `labelOf`

```elm
labelOf : Shortcut msg -> String
```

What a shortcut does, as written for the help sheet.

### `firesInInputs`

```elm
firesInInputs : Shortcut msg -> Bool
```

Whether the shortcut was marked with `inInputs`.

### `conflicts`

```elm
conflicts : List (Shortcut msg) -> List { keys : Keys, label : String, hiddenBy : String }
```

The shortcuts of a list that can never fire, each with the label of the one
that takes its keys first: a second shortcut with the same keys (unless only the
second is marked `inInputs`, which then still fires in fields), and a sequence
that begins with the keys of another shortcut (`g` alone hides `g o`). An empty
list means that every shortcut can fire, which a test of the application can
check when it puts lists together:

    Shortcut.conflicts (History.shortcuts [ History.settings (Settings.default |> Settings.withLocale Locale.en) ] historyMessages ++ shortcuts) == []

## Keys

### `Keys`

```elm
type alias Keys = Internal.Keys.Keys
```

The keys of a shortcut: one key, a key with modifiers, or a sequence of them.
Build them with `char`, the named keys, `mod`, `alt`, `shift` and `sequence`, and
show them with [Klar.Kbd](Klar.Kbd.md). The type is opaque: two `Keys` can be
compared with `==`.

### `char`

```elm
char : Char -> Keys
```

A letter, a digit or a symbol: `char 'k'`, `char '?'`, `char '/'`. Letters are
not case sensitive (`char 'K'` is `char 'k'`); use `shift` for the shifted key
(`shift (char 'k')`, `shift (char '.')`).

### `function`

```elm
function : Int -> Keys
```

A function key, `function 1` to `function 12`. A number outside that range is
taken as the nearest one.

### `escape`

```elm
escape : Keys
```

The Escape key.

### `enter`

```elm
enter : Keys
```

The Enter key.

### `tab`

```elm
tab : Keys
```

The Tab key.

### `space`

```elm
space : Keys
```

The space bar.

### `backspace`

```elm
backspace : Keys
```

The Backspace key.

### `delete`

```elm
delete : Keys
```

The Delete key.

### `home`

```elm
home : Keys
```

The Home key.

### `end`

```elm
end : Keys
```

The End key.

### `pageUp`

```elm
pageUp : Keys
```

The Page Up key.

### `pageDown`

```elm
pageDown : Keys
```

The Page Down key.

### `up`

```elm
up : Keys
```

The up arrow.

### `down`

```elm
down : Keys
```

The down arrow.

### `left`

```elm
left : Keys
```

The left arrow.

### `right`

```elm
right : Keys
```

The right arrow.

### `mod`

```elm
mod : Keys -> Keys
```

Ctrl, or Cmd on a Mac, held with the keys: `mod (char 'k')`. On a sequence it
applies to every key of the sequence.

### `alt`

```elm
alt : Keys -> Keys
```

Alt (Option on a Mac) held with the keys: `alt up`. With a letter or a digit
it fires on every keyboard; with a symbol (`alt (char '/')`) only on a PC, as
Option with a symbol types another character on a Mac.

### `shift`

```elm
shift : Keys -> Keys
```

Shift held with the keys: `shift enter`, `mod (shift (char 'n'))`.

With a symbol or a digit it names the key by its place, as the symbol printed on
it without Shift on a US keyboard: `shift (char '.')` fires for Shift and the
period key, whether that types `>` (US) or `:` (Norwegian, German), and
`shift (char '1')` for Shift and the 1 key. Keys that are in the same place on
most layouts (`.`, `,` and the digits) are the safe choice; `/`, `;`, `[` and
the like sit elsewhere outside the US. A symbol written without `shift`
(`char '?'`, `char '>'`) still fires for whatever key types it.

    approveAllKeys : Shortcut.Keys
    approveAllKeys =
        Shortcut.shift (Shortcut.char '.')

### `sequence`

```elm
sequence : List Keys -> Keys
```

Several keys one after the other, each within 1.2 seconds of the one before:
`sequence [ char 'g', char 'o' ]`. A sequence of one is that key, and an empty
list is a key that is never pressed.

## Wiring

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

What the shortcuts hold on to between key presses: the keys of a sequence
that is waiting for its next key, when the last of them was pressed, and the
last key that fired a shortcut (whose repeats a held key sends). Make one with
`init` and keep it in your model.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

A message from `listen` or `subscription`. Wrap it in one of your own
messages and pass it to `update`.

It carries the key press itself, not a decision taken in the view: `update`
decides with the state of the model, so the second key of a sequence that comes
before the page has been drawn again (fast typing, or a page busy drawing a large
view) still completes the sequence. When any shortcut is a sequence, every key
press (not a held one) outside a field, a dialog and a popup sends one (a wrong key must end a
sequence under way);
`update` then gives back the same state and `Nothing`.

### `init`

```elm
init : State
```

The state to start with, when no sequence is under way.

### `update`

```elm
update : List (Shortcut msg) -> Msg -> State -> ( State, Maybe msg )
```

Applies a message from `listen` or `subscription`. The result is the new
state and, when a shortcut fired, the message of that shortcut: handle it like
any other message of your application (see the wiring at the top of this page).
Give it the same list of shortcuts as `listen`. When two shortcuts have the same
keys, the one that fires is the first of the list that may fire where the key
was pressed (in a field, the first one marked `inInputs`).

### `listen`

```elm
listen : (Msg -> msg) -> List (Shortcut msg) -> State -> Html.Attribute msg
```

An attribute for the focusable root element of the application (give it
`tabindex -1`). It hears the key presses of everything inside the element and
prevents the browser's own action for the ones that trigger a shortcut, so
Ctrl+K does not reach the browser, also not while the keys are held down. A key
that only starts a sequence is not prevented, and a key that an element inside
has already handled (its default action is prevented) is left alone.

Which shortcut fires is decided in `update`, with the state in the model, so a
sequence typed before the page is drawn again (`g` and `o` between two frames:
fast typing, or a page busy drawing a large view) still fires, and a wrong key in
between (`g q o`) still ends it. Whether the browser's action is prevented must
be known at once, so it is read from the `State` given here, the one of the last
drawn view. A letter, digit or symbol that ends a sequence (the `o` of `g o`) is
always prevented where the sequence could fire (never in a field, where it is
text): there it has no use but the browser's quick find. Any other key that ends a sequence (Ctrl+S in `mod+k mod+s`, `space`,
`enter`, `tab`, an arrow) is prevented only while the drawn view has the sequence
under way: alone it keeps its browser action (Ctrl+S saves, `space` scrolls), and
so can a second key typed before the page is drawn again.

Put it on the root element of the application only (or give it to `AppShell.shortcuts`): on
an element deeper in the page it hears only the key presses made while focus is inside that
element, never while focus is on an ancestor such as the shell's content area. A shortcut that
belongs to one page goes in the root list while that page is shown.

    Html.div
        [ Shortcut.listen ShortcutMsg shortcuts model.shortcuts
        , Attr.tabindex -1
        ]
        [ page ]

### `subscription`

```elm
subscription : (Msg -> msg) -> List (Shortcut msg) -> State -> Sub msg
```

Catches the key presses that happen while nothing has focus (the target is
the page itself), so that shortcuts keep working after a dialog has closed and
focus was lost. Key presses on a focused element are left to `listen`.

It is not a way to hear keys on its own: alone it hears nothing while a field, a button
or the `AppShell` content area has focus. Give the same list to `listen` on the root
(`AppShell.shortcuts (Shortcut.listen ...)`), and put a page's own keys in that one
list (`globalShortcuts ++ pageShortcuts`, see "Shortcuts of one page" above).
