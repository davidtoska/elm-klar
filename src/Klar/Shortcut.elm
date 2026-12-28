module Klar.Shortcut exposing
    ( Shortcut, shortcut, map, inInputs, repeats, keysOf, groupOf, labelOf, firesInInputs, conflicts
    , Keys, char, function, escape, enter, tab, space, backspace, delete, home, end, pageUp, pageDown, up, down, left, right
    , mod, alt, shift, sequence
    , State, init, Msg, update, listen, subscription
    )

{-| Global keyboard shortcuts for the whole application, including sequences of
two keys such as `g` then `m`.

Use when: the application needs global keyboard shortcuts, including sequences of two keys.
Do not use when: a key only matters inside one component (use that component's own key handling).
Quick path: `init`, `listen`, `subscription`, `update`

A shortcut is the keys, a group and a label (which
[Klar.ShortcutHelp](Klar-ShortcutHelp) lists) and the message to send. Keep all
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
action for the keys (Ctrl+K, `/`). With [Klar.AppShell](Klar-AppShell), give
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

With [Klar.Overlay](Klar-Overlay), put it in the `attributes` of `Overlay.host`,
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
dialog ([Klar.Modal](Klar-Modal), [Klar.Drawer](Klar-Drawer) or the
[command palette](Klar-CommandPalette)) or inside an open popup (a menu, a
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

[Klar.ShortcutHelp](Klar-ShortcutHelp) then lists only what is on. Do not tell the
two apart with `firesInInputs`: it says that the shortcut is marked `inInputs`,
which is a different question, and holds for a character key marked `inInputs`
as well.

**Data grid cells**: on an editable cell of a [Klar.DataGrid](Klar-DataGrid),
typing a letter starts editing the cell, so a plain printable key (a letter, a
digit, a symbol or the space bar, with Shift at most) pressed there is text, as in
a field: it fires only a shortcut marked `inInputs`. Ctrl, Alt and Cmd
combinations, and keys like the arrows, `Enter` and `F2`, fire as everywhere
else on a cell, but not while its edit box is open: that is a text box, so a save
shortcut such as `mod (char 's')` that must work while a cell is being edited
is marked `inInputs`. A read-only cell of a data grid and the cells of a [Klar.Table](Klar-Table)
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

**Showing the keys**: give the same `Keys` to [Klar.Kbd](Klar-Kbd), which writes
them for a PC or a Mac. This module finds out from each key press whether the
keyboard is a Mac's, but a view cannot: read the platform once into the settings
(`Settings.withPlatform (Settings.platformFromUserAgent flags.userAgent)`) and give
the settings to everything that shows keys (`Kbd.settings`, `Tooltip.settings`,
`Menu.settings`, `CommandPalette.settings`, `ShortcutHelp.settings`), or a Mac user
sees "Ctrl K" for a shortcut that fires on ⌘ K.


# Defining shortcuts

@docs Shortcut, shortcut, map, inInputs, repeats, keysOf, groupOf, labelOf, firesInInputs, conflicts


# Keys

@docs Keys, char, function, escape, enter, tab, space, backspace, delete, home, end, pageUp, pageDown, up, down, left, right
@docs mod, alt, shift, sequence


# Wiring

@docs State, init, Msg, update, listen, subscription

-}

import Browser.Events
import Html exposing (Attribute)
import Html.Events as Events
import Json.Decode as Decode exposing (Decoder)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Keys as Notation
import Klar.Settings as Settings


{-| One keyboard shortcut: keys, a group and a label for the help sheet, and the
message to send. The type is opaque, so that it can grow; make one with `shortcut`
and read it with `keysOf`, `groupOf` and `labelOf`.
-}
type Shortcut msg
    = Shortcut (Entry msg)


type alias Entry msg =
    { keys : String
    , group : String
    , label : String
    , msg : msg
    , inInputs : Bool
    , repeats : Bool
    }


unwrap : Shortcut msg -> Entry msg
unwrap (Shortcut entry) =
    entry


{-| A shortcut. The arguments are the keys, the group, the label and the message
to send. The group and the label are for [Klar.ShortcutHelp](Klar-ShortcutHelp),
so write them for people.

    Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) "Navigation" "Open the command palette" OpenPalette

    Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'o' ]) "Navigation" "Go to orders" GoToOrders

`mod` is Ctrl, or Cmd on a Mac. The help sheet, the command palette and
[Klar.Kbd](Klar-Kbd) write it for the keyboard of the `settings` they are given.

-}
shortcut : Keys -> String -> String -> msg -> Shortcut msg
shortcut (Notation.Keys keys) group label msg =
    Shortcut { keys = keys, group = group, label = label, msg = msg, inInputs = False, repeats = False }


{-| The same shortcut with another message: the keys, the group, the label, `inInputs` and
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

-}
map : (a -> b) -> Shortcut a -> Shortcut b
map change (Shortcut entry) =
    Shortcut
        { keys = entry.keys
        , group = entry.group
        , label = entry.label
        , msg = change entry.msg
        , inInputs = entry.inInputs
        , repeats = entry.repeats
        }


{-| Lets the shortcut fire while the user types in a field (a text field, a text
area, a select or an editable element), and inside a modal dialog. Without it
the shortcut does not fire while the user types, not even with Ctrl, Alt or Cmd,
and inside a dialog only combinations with Ctrl, Alt or Cmd (except Ctrl+A)
fire. Use it for keys that make sense while typing, like `escape` or
`mod (char 'k')`. A character typed with AltGr never fires a shortcut in a field,
with or without this.

    Shortcut.shortcut Shortcut.escape "Navigation" "Close" CloseMenu
        |> Shortcut.inInputs

-}
inInputs : Shortcut msg -> Shortcut msg
inInputs (Shortcut entry) =
    Shortcut { entry | inInputs = True }


{-| Lets the shortcut fire again and again while its key is held down, as the
arrows do: for a shortcut that moves (to the next row, the next page). Without it
a held key fires once. A held key never starts or completes a sequence.

    Shortcut.shortcut (Shortcut.char 'j') "Orders" "Next order" NextOrder
        |> Shortcut.repeats

-}
repeats : Shortcut msg -> Shortcut msg
repeats (Shortcut entry) =
    Shortcut { entry | repeats = True }


{-| The keys of a shortcut.
-}
keysOf : Shortcut msg -> Keys
keysOf (Shortcut entry) =
    Notation.Keys entry.keys


{-| The heading a shortcut is listed under in the help sheet.
-}
groupOf : Shortcut msg -> String
groupOf (Shortcut entry) =
    entry.group


{-| What a shortcut does, as written for the help sheet.
-}
labelOf : Shortcut msg -> String
labelOf (Shortcut entry) =
    entry.label


{-| Whether the shortcut was marked with `inInputs`.
-}
firesInInputs : Shortcut msg -> Bool
firesInInputs (Shortcut entry) =
    entry.inInputs


{-| The shortcuts of a list that can never fire, each with the label of the one
that takes its keys first: a second shortcut with the same keys (unless only the
second is marked `inInputs`, which then still fires in fields), and a sequence
that begins with the keys of another shortcut (`g` alone hides `g o`). An empty
list means that every shortcut can fire, which a test of the application can
check when it puts lists together:

    Shortcut.conflicts (History.shortcuts [ History.settings (Settings.default |> Settings.withLocale Locale.en) ] historyMessages ++ shortcuts) == []

-}
conflicts : List (Shortcut msg) -> List { keys : Keys, label : String, hiddenBy : String }
conflicts wrapped =
    let
        entries =
            List.map unwrap wrapped

        hides earlier later =
            let
                first =
                    Notation.steps earlier.keys

                second =
                    Notation.steps later.keys
            in
            if List.isEmpty first then
                -- an empty sequence is never pressed
                False

            else if first == second then
                earlier.inInputs || not later.inInputs

            else
                List.length first < List.length second && List.take (List.length first) second == first

        check ( index, later ) =
            entries
                |> List.indexedMap Tuple.pair
                |> List.filter (\( other, earlier ) -> other /= index && (other < index || List.length (Notation.steps earlier.keys) < List.length (Notation.steps later.keys)) && hides earlier later)
                |> List.head
                |> Maybe.map (\( _, earlier ) -> { keys = Notation.Keys later.keys, label = later.label, hiddenBy = earlier.label })
    in
    entries
        |> List.indexedMap Tuple.pair
        |> List.filterMap check



-- KEYS


{-| The keys of a shortcut: one key, a key with modifiers, or a sequence of them.
Build them with `char`, the named keys, `mod`, `alt`, `shift` and `sequence`, and
show them with [Klar.Kbd](Klar-Kbd). The type is opaque: two `Keys` can be
compared with `==`.
-}
type alias Keys =
    Notation.Keys


{-| A letter, a digit or a symbol: `char 'k'`, `char '?'`, `char '/'`. Letters are
not case sensitive (`char 'K'` is `char 'k'`); use `shift` for the shifted key
(`shift (char 'k')`, `shift (char '.')`).
-}
char : Char -> Keys
char c =
    case c of
        ' ' ->
            Notation.Keys "space"

        _ ->
            Notation.Keys (String.fromChar (Char.toLower c))


{-| A function key, `function 1` to `function 12`. A number outside that range is
taken as the nearest one.
-}
function : Int -> Keys
function n =
    Notation.Keys ("f" ++ String.fromInt (clamp 1 12 n))


{-| The Escape key.
-}
escape : Keys
escape =
    Notation.Keys "esc"


{-| The Enter key.
-}
enter : Keys
enter =
    Notation.Keys "enter"


{-| The Tab key.
-}
tab : Keys
tab =
    Notation.Keys "tab"


{-| The space bar.
-}
space : Keys
space =
    Notation.Keys "space"


{-| The Backspace key.
-}
backspace : Keys
backspace =
    Notation.Keys "backspace"


{-| The Delete key.
-}
delete : Keys
delete =
    Notation.Keys "delete"


{-| The Home key.
-}
home : Keys
home =
    Notation.Keys "home"


{-| The End key.
-}
end : Keys
end =
    Notation.Keys "end"


{-| The Page Up key.
-}
pageUp : Keys
pageUp =
    Notation.Keys "pageup"


{-| The Page Down key.
-}
pageDown : Keys
pageDown =
    Notation.Keys "pagedown"


{-| The up arrow.
-}
up : Keys
up =
    Notation.Keys "up"


{-| The down arrow.
-}
down : Keys
down =
    Notation.Keys "down"


{-| The left arrow.
-}
left : Keys
left =
    Notation.Keys "left"


{-| The right arrow.
-}
right : Keys
right =
    Notation.Keys "right"


{-| Ctrl, or Cmd on a Mac, held with the keys: `mod (char 'k')`. On a sequence it
applies to every key of the sequence.
-}
mod : Keys -> Keys
mod =
    withModifier "mod"


{-| Alt (Option on a Mac) held with the keys: `alt up`. With a letter or a digit
it fires on every keyboard; with a symbol (`alt (char '/')`) only on a PC, as
Option with a symbol types another character on a Mac.
-}
alt : Keys -> Keys
alt =
    withModifier "alt"


{-| Shift held with the keys: `shift enter`, `mod (shift (char 'n'))`.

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

-}
shift : Keys -> Keys
shift =
    withModifier "shift"


{-| Several keys one after the other, each within 1.2 seconds of the one before:
`sequence [ char 'g', char 'o' ]`. A sequence of one is that key, and an empty
list is a key that is never pressed.
-}
sequence : List Keys -> Keys
sequence list =
    Notation.Keys (String.join " " (List.map (\(Notation.Keys keys) -> keys) list))


withModifier : String -> Keys -> Keys
withModifier modifier (Notation.Keys keys) =
    Notation.Keys (keys |> String.words |> List.map (\step -> Notation.normalizeStep (modifier ++ "+" ++ step)) |> String.join " ")



-- STATE


{-| What the shortcuts hold on to between key presses: the keys of a sequence
that is waiting for its next key, when the last of them was pressed, and the
last key that fired a shortcut (whose repeats a held key sends). Make one with
`init` and keep it in your model.
-}
type State
    = State { pending : List String, at : Float, fired : String }


{-| The state to start with, when no sequence is under way.
-}
init : State
init =
    State { pending = [], at = 0, fired = "" }


{-| A message from `listen` or `subscription`. Wrap it in one of your own
messages and pass it to `update`.

It carries the key press itself, not a decision taken in the view: `update`
decides with the state of the model, so the second key of a sequence that comes
before the page has been drawn again (fast typing, or a page busy drawing a large
view) still completes the sequence. When any shortcut is a sequence, every key
press (not a held one) outside a field, a dialog and a popup sends one (a wrong key must end a
sequence under way);
`update` then gives back the same state and `Nothing`.

-}
type Msg
    = Pressed KeyInfo


{-| What a key press means for the state, as `decide` finds it.
-}
type Decision
    = Fired Int String
    | Pending (List String) Float
    | Cleared
    | Held


sequenceTimeout : Float
sequenceTimeout =
    1200


{-| Applies a message from `listen` or `subscription`. The result is the new
state and, when a shortcut fired, the message of that shortcut: handle it like
any other message of your application (see the wiring at the top of this page).
Give it the same list of shortcuts as `listen`. When two shortcuts have the same
keys, the one that fires is the first of the list that may fire where the key
was pressed (in a field, the first one marked `inInputs`).
-}
update : List (Shortcut msg) -> Msg -> State -> ( State, Maybe msg )
update wrapped (Pressed info) current =
    -- Decided here, with the state of the model, and not in the view's decoder,
    -- which holds the state of the last drawn view: two key presses can come
    -- between two frames.
    case decide wrapped current info of
        Just ( decision, _ ) ->
            apply wrapped decision current

        Nothing ->
            ( current, Nothing )


apply : List (Shortcut msg) -> Decision -> State -> ( State, Maybe msg )
apply wrapped decision (State state) =
    case decision of
        Fired index keys ->
            let
                shortcuts =
                    List.map unwrap wrapped

                -- the shortcut that `decide` chose, unless the list changed since
                chosen =
                    case List.drop index shortcuts of
                        found :: _ ->
                            if found.keys == keys then
                                Just found

                            else
                                firstWithKeys keys shortcuts

                        [] ->
                            firstWithKeys keys shortcuts
            in
            ( State { state | pending = [], fired = Notation.steps keys |> List.reverse |> List.head |> Maybe.withDefault "" }
            , Maybe.map .msg chosen
            )

        Pending keys time ->
            ( State { pending = keys, at = time, fired = "" }, Nothing )

        Cleared ->
            ( State { state | pending = [], fired = "" }, Nothing )

        Held ->
            -- the repeat of a key that fired: nothing happens, and the browser
            -- did not get it either
            ( State state, Nothing )


firstWithKeys : String -> List (Entry msg) -> Maybe (Entry msg)
firstWithKeys keys shortcuts =
    shortcuts
        |> List.filter (\candidate -> candidate.keys == keys)
        |> List.head



-- EVENTS


type alias KeyInfo =
    { key : String
    , code : String
    , ctrl : Bool
    , meta : Bool
    , alt : Bool
    , shift : Bool
    , repeat : Bool
    , time : Float
    , targetTag : String
    , targetType : String
    , editable : Bool
    , inModal : Bool
    , inPopup : Bool
    , inGridCell : Bool
    , handled : Bool
    , composing : Bool
    , mac : Bool
    }


keyInfo : Decoder KeyInfo
keyInfo =
    Decode.succeed KeyInfo
        |> andMap (Decode.field "key" Decode.string)
        |> andMap (optional "code" Decode.string "")
        |> andMap (Decode.field "ctrlKey" Decode.bool)
        |> andMap (Decode.field "metaKey" Decode.bool)
        |> andMap (Decode.field "altKey" Decode.bool)
        |> andMap (Decode.field "shiftKey" Decode.bool)
        |> andMap (optional "repeat" Decode.bool False)
        |> andMap (optional "timeStamp" Decode.float 0)
        |> andMap (Decode.oneOf [ Decode.at [ "target", "tagName" ] Decode.string, Decode.succeed "" ])
        |> andMap (Decode.oneOf [ Decode.at [ "target", "type" ] Decode.string, Decode.succeed "" ])
        |> andMap (Decode.oneOf [ Decode.at [ "target", "isContentEditable" ] Decode.bool, Decode.succeed False ])
        |> andMap (Decode.oneOf [ Decode.field "target" (insideModal 0), Decode.succeed False ])
        |> andMap (Decode.oneOf [ Decode.field "target" (insidePopup 0), Decode.succeed False ])
        |> andMap (Decode.oneOf [ Decode.field "target" (insideEditableGridCell 0), Decode.succeed False ])
        -- a component inside (a menu, a dialog, the palette) has handled the key
        |> andMap (optional "defaultPrevented" Decode.bool False)
        |> andMap Internal.composing
        |> andMap Notation.onMac


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    Decode.map2 (|>)


optional : String -> Decoder a -> a -> Decoder a
optional name decoder fallback =
    Decode.oneOf [ Decode.field name decoder, Decode.succeed fallback ]


{-| Is the node inside a modal dialog (`aria-modal="true"`: a `Modal`, a
`Drawer`, the command palette)? Walks up through `parentElement`.
-}
insideModal : Int -> Decoder Bool
insideModal depth =
    if depth > 40 then
        Decode.succeed False

    else
        Decode.oneOf
            [ Decode.field "ariaModal" Decode.string
                |> Decode.andThen
                    (\value ->
                        if value == "true" then
                            Decode.succeed True

                        else
                            Decode.fail "not modal"
                    )
            , Decode.field "parentElement" (Decode.lazy (\_ -> insideModal (depth + 1)))
            , Decode.succeed False
            ]


{-| Is the node inside an open popup (a menu, a context menu, the list of a
select or a date picker: `.klar-layer` or `.klar-popup`)? Walks up through
`parentElement`.
-}
insidePopup : Int -> Decoder Bool
insidePopup depth =
    if depth > 40 then
        Decode.succeed False

    else
        Decode.oneOf
            [ Decode.field "className" Decode.string
                |> Decode.andThen
                    (\names ->
                        let
                            tokens =
                                String.words names
                        in
                        if List.member "klar-layer" tokens || List.member "klar-popup" tokens then
                            Decode.succeed True

                        else
                            Decode.fail "keep climbing"
                    )
            , Decode.field "parentElement" (Decode.lazy (\_ -> insidePopup (depth + 1)))
            , Decode.succeed False
            ]


{-| Is the node inside an editable cell of a [Klar.DataGrid](Klar-DataGrid)
(the `klar-data-grid__cell` element, which has no `klar-data-grid__cell--read-only`
class)? A cell of a [Klar.Table](Klar-Table) is not one, and neither is a read-only
cell of a data grid. Walks up through `parentElement`.
-}
insideEditableGridCell : Int -> Decoder Bool
insideEditableGridCell depth =
    if depth > 40 then
        Decode.succeed False

    else
        Decode.oneOf
            [ Decode.field "className" Decode.string
                |> Decode.andThen
                    (\names ->
                        let
                            tokens =
                                String.words names
                        in
                        if List.member "klar-data-grid__cell" tokens then
                            Decode.succeed (not (List.member "klar-data-grid__cell--read-only" tokens))

                        else
                            Decode.fail "keep climbing"
                    )
            , Decode.field "parentElement" (Decode.lazy (\_ -> insideEditableGridCell (depth + 1)))
            , Decode.succeed False
            ]


{-| An attribute for the focusable root element of the application (give it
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

-}
listen : (Msg -> msg) -> List (Shortcut msg) -> State -> Attribute msg
listen toMsg shortcuts state =
    Event.preventDefaultOn "keydown"
        (keyInfo
            |> Decode.andThen
                (\info ->
                    case hear shortcuts state info of
                        Just { prevent } ->
                            Decode.succeed ( toMsg (Pressed info), prevent )

                        Nothing ->
                            Decode.fail "no shortcut"
                )
        )


{-| Whether a key press is worth a message, and if so whether the browser's own
action is prevented, with what the view's state makes of it (`decide`). The
decoder of a view knows only the state of that view, which can be a key press
behind (the next frame has not been drawn yet), so the message carries the press
and `update` decides again with the model. Here:

  - A press is heard when the view's state finds a meaning for it, when it is a
    later step of a sequence (a newer state may have the sequence under way), and,
    when any shortcut is a sequence, for every other press where a plain
    sequence can fire (not in a field, a dialog or a popup): a newer state may
    have a sequence under way that it ends, and `g q h` must not fire `g h`. A held key is heard only when the view's state finds a
    meaning for it.
  - The browser's action is prevented when the view's state says a shortcut fires
    (or a held key repeats one), and, whatever the state, for a printable
    character without Ctrl, Alt or Cmd that ends a sequence: outside a field
    (in a field it is text and never a step) such a key has no use but the
    browser's quick find (`/`, `'` and letters in Firefox). Every other key that
    ends a sequence (Ctrl+S, `space`, `enter`, `tab`, an arrow) is prevented only
    when the view's state has the sequence under way, so a lone Ctrl+S still
    saves and a lone `space` still scrolls.

-}
hear : List (Shortcut msg) -> State -> KeyInfo -> Maybe { decision : Maybe Decision, prevent : Bool }
hear shortcuts state info =
    if ignored info then
        Nothing

    else
        let
            ctx =
                context shortcuts info

            later =
                laterSteps ctx info

            printableLast =
                not ctx.typing
                    && (String.length info.key == 1)
                    && (info.key /= " ")
                    && List.any (\found -> found.last && not found.press.modified) later

            anySequence =
                List.any (\( _, candidate ) -> List.length (Notation.steps candidate.keys) > 1) ctx.entries

            -- where a plain sequence can fire: not in a field, a dialog or a popup
            other =
                anySequence && not ctx.typing && not info.repeat && not info.inModal && not info.inPopup
        in
        case decide shortcuts state info of
            Just ( decision, prevent ) ->
                Just { decision = Just decision, prevent = prevent || printableLast }

            Nothing ->
                if List.isEmpty later && not other then
                    Nothing

                else
                    Just { decision = Nothing, prevent = printableLast }


{-| The presses (a key may be named two ways, see `presses`) that are a step
after the first of a sequence that may fire where the key was pressed, and
whether that step is the last of the sequence. A held key never continues a
sequence.
-}
laterSteps : Context msg -> KeyInfo -> List { press : Press, last : Bool }
laterSteps ctx info =
    if info.repeat then
        []

    else
        ctx.presses
            |> List.filterMap
                (\press ->
                    let
                        positions =
                            ctx.entries
                                |> List.filter (\( _, candidate ) -> ctx.allowed press candidate)
                                |> List.concatMap
                                    (\( _, candidate ) ->
                                        let
                                            rest =
                                                List.drop 1 (Notation.steps candidate.keys)
                                        in
                                        List.indexedMap (\i step -> ( step, i == List.length rest - 1 )) rest
                                    )
                                |> List.filter (\( step, _ ) -> step == press.step)
                    in
                    if List.isEmpty positions then
                        Nothing

                    else
                        Just { press = press, last = List.any Tuple.second positions }
                )


{-| Catches the key presses that happen while nothing has focus (the target is
the page itself), so that shortcuts keep working after a dialog has closed and
focus was lost. Key presses on a focused element are left to `listen`.

It is not a way to hear keys on its own: alone it hears nothing while a field, a button
or the `AppShell` content area has focus. Give the same list to `listen` on the root
(`AppShell.shortcuts (Shortcut.listen ...)`), and put a page's own keys in that one
list (`globalShortcuts ++ pageShortcuts`, see "Shortcuts of one page" above).

-}
subscription : (Msg -> msg) -> List (Shortcut msg) -> State -> Sub msg
subscription toMsg shortcuts state =
    Browser.Events.onKeyDown
        (keyInfo
            |> Decode.andThen
                (\info ->
                    if info.targetTag == "BODY" || info.targetTag == "HTML" || info.targetTag == "" then
                        case hear shortcuts state info of
                            Just { decision } ->
                                if decision == Just Held then
                                    -- a subscription cannot stop the browser: no message
                                    Decode.fail "a held key"

                                else
                                    Decode.succeed (toMsg (Pressed info))

                            Nothing ->
                                Decode.fail "no shortcut"

                    else
                        Decode.fail "handled by listen"
                )
        )


{-| A name for a key press, and whether it was made with Ctrl, Alt or Cmd (and
not just typed with AltGr).
-}
type alias Press =
    { step : String
    , modified : Bool
    }


{-| What a key press means: the message to send, and whether the browser's
default action should be prevented.
-}
decide : List (Shortcut msg) -> State -> KeyInfo -> Maybe ( Decision, Bool )
decide wrapped (State state) info =
    if ignored info then
        Nothing

    else
        let
            { entries, presses, allowed } =
                context wrapped info

            -- the steps already pressed, unless the sequence has timed out
            earlier =
                if info.time - state.at < sequenceTimeout || info.time == 0 then
                    state.pending

                else
                    []

            outcome press =
                let
                    usable =
                        List.filter (\( _, candidate ) -> allowed press candidate && (candidate.repeats || not info.repeat)) entries

                    sofar =
                        earlier ++ [ press.step ]

                    matching wanted =
                        usable
                            |> List.filter (\( _, candidate ) -> Notation.steps candidate.keys == wanted)
                            |> List.head

                    -- does a longer sequence begin with these steps?
                    continues stepsPressed =
                        usable
                            |> List.any
                                (\( _, candidate ) ->
                                    let
                                        wanted =
                                            Notation.steps candidate.keys
                                    in
                                    List.length wanted > List.length stepsPressed && List.take (List.length stepsPressed) wanted == stepsPressed
                                )

                    sequenceMatch =
                        if List.isEmpty earlier || info.repeat then
                            Nothing

                        else
                            matching sofar
                in
                case ( sequenceMatch, matching [ press.step ] ) of
                    ( Just ( index, found ), _ ) ->
                        Just ( Fired index found.keys, True )

                    ( Nothing, Just ( index, found ) ) ->
                        Just ( Fired index found.keys, True )

                    ( Nothing, Nothing ) ->
                        if info.repeat then
                            -- a key held down never starts or continues a sequence
                            Nothing

                        else if continues sofar then
                            Just ( Pending sofar info.time, False )

                        else if continues [ press.step ] then
                            -- a wrong key in the middle of a sequence: start over with this one
                            Just ( Pending [ press.step ] info.time, False )

                        else
                            Nothing

            -- A held key sends its keydown again and again. A shortcut that
            -- does not repeat fired on the first one and fires nothing now, but
            -- the browser must not get the repeats either: Ctrl+S would save the
            -- page, Ctrl+K go to the address bar. The last key of a sequence
            -- counts only right after the sequence fired.
            heldDown press =
                List.any
                    (\( _, candidate ) ->
                        let
                            wanted =
                                Notation.steps candidate.keys
                        in
                        allowed press candidate
                            && (wanted
                                    == [ press.step ]
                                    || (state.fired == press.step && List.head (List.reverse wanted) == Just press.step)
                               )
                    )
                    entries
        in
        case firstJust outcome presses of
            Just found ->
                Just found

            Nothing ->
                if info.repeat && List.any heldDown presses then
                    Just ( Held, True )

                else if List.isEmpty state.pending || info.repeat then
                    Nothing

                else
                    Just ( Cleared, False )


{-| A key press that never means a shortcut: one a component has handled, one
that belongs to the composition of an input method, or a modifier by itself.
-}
ignored : KeyInfo -> Bool
ignored info =
    info.handled || info.composing || Notation.isModifierOnly info.key


{-| What a key press is, whatever the state: the shortcuts with their place in
the list, the names of the press, and which shortcuts may fire where it was made.
-}
type alias Context msg =
    { entries : List ( Int, Entry msg )
    , presses : List Press
    , allowed : Press -> Entry msg -> Bool

    -- the press is made in a field, an editable element, or (a plain printable
    -- key) on an editable cell of a data grid: there it is text
    , typing : Bool
    }


context : List (Shortcut msg) -> KeyInfo -> Context msg
context wrapped info =
    let
        -- On an editable cell of a data grid a plain printable key starts
        -- editing the cell: it is text, as in a field.
        typing =
            info.editable
                || isFormField info
                || (info.inGridCell && String.length info.key == 1 && not (info.ctrl || info.meta || info.alt))

        text =
            Notation.typedAsText info

        -- While the user types in a field only the shortcuts marked
        -- `inInputs` fire (with or without Ctrl, Alt or Cmd), and never for
        -- a character typed with AltGr: that is text. Plain keys are also
        -- for the page and not for a dialog or a popup, where `g m` would
        -- take the user away from it: there only combinations with Ctrl,
        -- Alt or Cmd get through, and Ctrl+A stays "select all". Escape in
        -- a popup closes the popup.
        allowed press candidate =
            if info.inPopup && press.step == "esc" then
                False

            else if typing then
                candidate.inInputs && not text

            else if info.inModal || info.inPopup then
                candidate.inInputs || (press.modified && press.step /= "mod+a")

            else
                True
    in
    { entries = List.indexedMap Tuple.pair (List.map unwrap wrapped)

    -- The press as its key names it, and then, with Ctrl, Alt or Cmd
    -- held, by the place of the key: Ctrl and the K key is `mod+k` on a
    -- Russian layout too, Option and A is `alt+a` on a Mac. A symbol with
    -- Shift is also named by its key: Shift and the period key is
    -- `shift+.` whether it types `>` (US) or `:` (Norwegian).
    , presses =
        let
            modified =
                (info.ctrl || info.meta || info.alt) && not text
        in
        { step = Notation.canonical typing info, modified = modified }
            :: (case Notation.physical typing info of
                    Just step ->
                        [ { step = step, modified = True } ]

                    Nothing ->
                        []
               )
            ++ (case Notation.shiftedSymbol typing info of
                    Just step ->
                        [ { step = step, modified = modified } ]

                    Nothing ->
                        []
               )
    , allowed = allowed
    , typing = typing
    }


firstJust : (a -> Maybe b) -> List a -> Maybe b
firstJust f list =
    case list of
        [] ->
            Nothing

        first :: rest ->
            case f first of
                Just found ->
                    Just found

                Nothing ->
                    firstJust f rest


{-| Is the key text, or a key the control itself uses? A checkbox, a radio button, a
slider and the other inputs without text only take the keys that work them, so a
letter pressed on one is a shortcut, as on a button.
-}
isFormField : KeyInfo -> Bool
isFormField info =
    case info.targetTag of
        "INPUT" ->
            not (List.member info.targetType [ "checkbox", "radio", "range", "color", "file", "button", "submit", "reset", "image" ])
                || List.member info.key [ " ", "Enter", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown" ]

        tag ->
            tag == "TEXTAREA" || tag == "SELECT"
