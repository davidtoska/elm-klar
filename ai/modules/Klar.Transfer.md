# Klar.Transfer

Two lists side by side, "Available" and "Chosen", and a way to move items from one to the other.

Import: `import Klar.Transfer as Transfer` | Group: Choosing

Types: `Msg`, `Order`, `State`, `Attribute`

## Signatures

```elm
-- State
type State id  -- opaque: no constructors are exposed
type Msg id  -- opaque: no constructors are exposed
init : String -> State id
update : Msg id -> State id -> ( State id, Cmd (Msg id) )
view : (Msg id -> msg) -> List (Attribute id msg) -> State id -> Html msg

-- Value
values : State id -> List id
setValues : Ids.Ids id -> List id -> State id -> State id
setOptions : Ids.Ids id -> List (Select.Option id) -> State id -> State id
clear : State id -> State id
query : State id -> String

-- Attributes
type Attribute id msg  -- opaque: no constructors are exposed
type Order  -- opaque: no constructors are exposed
options : Ids.Ids id -> List (Select.Option id) -> Attribute id msg
remote : Ids.Ids id -> Remote.Remote (List (Select.Option id)) -> Attribute id msg
onRetry : msg -> Attribute id msg
serverSearch : Attribute id msg
titles : { available : String, chosen : String } -> Attribute id msg
sourceOrder : Order
movedOrder : Order
order : Order -> Attribute id msg

-- Field
label : String -> Attribute id msg
labelHidden : Attribute id msg
hint : String -> Attribute id msg
error : String -> Attribute id msg
errorMaybe : Maybe String -> Attribute id msg
required : Attribute id msg
optionalText : String -> Attribute id msg

-- Behavior and looks
valueText : (id -> String) -> Attribute id msg
disabled : Bool -> Attribute id msg
readOnly : Bool -> Attribute id msg
visibleRows : Int -> Attribute id msg
settings : Settings.Settings -> Attribute id msg
```

## Documentation

Two lists side by side, "Available" and "Chosen", and a way to move items
from one to the other.

Use when: the user assigns many things to one thing, such as products to a promotion, users to a group or columns to an export.
Do not use when: the user picks a few values from a list (as `Klar.MultiSelect`) or values in a hierarchy (as `Klar.TreeSelect`).
Quick path: `init`, `update`, `view`, `options` (or `remote`), `values`, `setValues` (`setOptions` with `serverSearch`)

See also [Klar.MultiSelect](Klar.MultiSelect.md) and [Klar.TreeSelect](Klar.TreeSelect.md).

    import Klar.Picking as Picking
    import Klar.Select as Select
    import Klar.Transfer as Transfer

    -- model: one State per field; the String is a DOM id, unique on the page
    type alias Model =
        { products : Transfer.State ProductId }

    init =
        { products = Transfer.init "promotion-products" }

    -- update
    ProductsMsg inner ->
        let
            ( products, cmd ) =
                Transfer.update inner model.products
        in
        ( { model | products = products }, Cmd.map ProductsMsg cmd )

    -- view
    Transfer.view ProductsMsg
        [ Transfer.label "Products in the promotion"
        , Transfer.options productIds
            (List.map (\p -> Select.option p.id p.name |> Select.withDescription p.sku) products)
        , Transfer.titles { available = "All products", chosen = "In the promotion" }
        ]
        model.products

    -- reading the value
    Transfer.values model.products --> List ProductId

The items are `Select.Option` values, made with `Select.option` (see
[Klar.Select](Klar.Select.md)): a value of your own id type, a label, an
optional description, and `disabledOption` for an item that cannot be moved.
Ids are compared through their key (see `Ids.make` in
[Klar.Picking](Klar.Picking.md)), which keeps thousands of items fast. As in every
Klar field, the state holds the value and there are no out-messages: compare
`Transfer.values` before and after `update` to react.

An item is in one of the lists and never in both: "Available" is the source without
what is chosen. The chosen ids are kept in the order of the source by default, so
the same set gives the same value; `order movedOrder` keeps them in the order the
user moved them in instead (for a list of columns, say). Only a move changes the
order of the value: marking, filtering and looking never do. Ids that you set with
`setValues` are put in the order of the items at once when the field has seen the
items (it has once it was looked at), and otherwise kept as you gave them until the
first move, so give them in the order of the items to have the same value from the
start. An id that the source no longer has stays in "Chosen" with the text
"Unknown value" (or what `valueText` writes) and can be taken out; it is never
dropped quietly. An item that is disabled and chosen is locked: it stays in
"Chosen".

Each list has a filter box above it and a header check box that marks everything
that is shown (a dash when only some are marked), with the count ("3 of 120
selected"). Items are marked with a click or Space and moved with the arrow
buttons between the lists (">" moves the marked items, ">>" all that are shown
after the filter), with a double click, or with the keyboard. The filter only
hides: an item that is marked and hidden by the filter stays marked, and is not
moved by ">" while it is hidden (the count says how many marked items are shown).
Both lists show only
the rows that are visible (see [Klar.VirtualList](Klar.VirtualList.md)), so a source
with many thousands of items stays fast. On a narrow space the lists are stacked
and the buttons sit between them (the field fills the width of its container, so
put it in one that has a width). Right-to-left languages are not supported: the
keys for moving between the lists assume left-to-right text.

Keyboard: in each list Tab goes from the header check box to the filter box, to the
list, and on to the buttons and the other list; with `movedOrder` the four buttons
that rearrange "Chosen" come after its check box (they move the marked items, and
are unavailable while nothing is marked or the filter of "Chosen" has text). In a filter box Enter or ArrowDown
moves on to the list (and never submits a form). In a list ArrowDown and ArrowUp,
Home and End, and PageUp and PageDown move the highlight, and Shift with the arrows
marks a range from where the last mark was made (going back shrinks it). Space
marks or unmarks the highlighted item and Ctrl+A (Cmd+A on a Mac) marks all that are
shown. Enter moves the marked items to the other list (the highlighted item when
none is marked), Ctrl+ArrowRight in "Available" and Ctrl+ArrowLeft in "Chosen" (Cmd
on a Mac) do the same, and with Shift they move all that are shown. Typing letters
jumps to the next item that starts with them (an item that is disabled is skipped,
as it is by the arrow keys). In a `readOnly` field the keys that move the highlight
still work. `Klar.focus` with the id of `init` focuses the filter box of
"Available".

Accessibility: the field is a `group` with the label; each list is a `listbox` with
`aria-multiselectable`, with the highlighted row named by `aria-activedescendant`,
and its rows are `option`s with `aria-selected` for the mark. The move buttons have
names ("Move selected to “Chosen”"). After a move, and after the filter changed, a
polite live region says what happened ("3 items moved to “Chosen”", "12 shown in
“Available”"). The built-in text follows the language of `settings` and is
English by default (see [Klar.Locale](Klar.Locale.md)).

## State

### `State`

```elm
type State id  -- opaque: no constructors are exposed
```

Everything one transfer keeps track of: the chosen ids, the marks and the
filter text of each list, and which row is highlighted. Make it with `init`, keep
it in your model and pass it to `view` and `update`. The `id` is the type of your
ids.

### `Msg`

```elm
type Msg id  -- opaque: no constructors are exposed
```

The messages a transfer sends. Wrap it in a constructor of your own message
type (`ProductsMsg Transfer.Msg`), give that constructor to `view`, and pass the
messages you get back to `update`.

### `init`

```elm
init : String -> State id
```

A transfer with nothing chosen. The `String` is the DOM id of the field and
must be unique on the page. It is the id of the filter box of "Available", the
first control that is there in every state, so `Klar.focus "promotion-products"`
and the links of an error summary land in the field. The ids of the lists, the
other filter box and the rows are derived from it (`products-available`,
`products-chosen`, `products-chosen-filter` ...).

    Transfer.init "promotion-products"

### `update`

```elm
update : Msg id -> State id -> ( State id, Cmd (Msg id) )
```

Handles a message of the transfer and returns the new state with a command
(scrolling a list, clearing the type-ahead letters after a pause). Map the command
into your own message type with `Cmd.map`.

    ProductsMsg inner ->
        let
            ( products, cmd ) =
                Transfer.update inner model.products
        in
        ( { model | products = products }, Cmd.map ProductsMsg cmd )

### `view`

```elm
view : (Msg id -> msg) -> List (Attribute id msg) -> State id -> Html msg
```

The transfer. It takes the constructor that wraps the component's `Msg` in your
own message type, a list of attributes, and the state.

    Transfer.view ProductsMsg
        [ Transfer.label "Products in the promotion"
        , Transfer.options productIds productOptions
        ]
        model.products

Always give the field a `label`; `labelHidden` keeps it off the screen but
available to screen readers.

## Value

### `values`

```elm
values : State id -> List id
```

The chosen ids: in the order of the source (or the order of moving, see
`order`), and ids that the source does not have after the others. Ids set with
`setValues` are returned at once, also while the items are still loading.

### `setValues`

```elm
setValues : Ids.Ids id -> List id -> State id -> State id
```

Replaces the chosen ids from your code, for example to show a saved record.
Duplicates are dropped. An id that the items do not have is kept and shown as
"Unknown value".

    Transfer.setValues productIds [ sku1, sku2 ] model.products

### `setOptions`

```elm
setOptions : Ids.Ids id -> List (Select.Option id) -> State id -> State id
```

Sets the chosen items, with their labels: **despite the name, these are not the
items to choose from**. Every option given is put in "Chosen" and becomes part of
`values`, and what was chosen before is replaced. The items to choose from go to
`Transfer.options` (or `remote`) in `view` and nowhere else: passing them to
`setOptions` chooses every one of them, so a user who marks one row and moves it
changes the value by that row only, and the rest stay chosen. To open a field with
nothing chosen use `clear`.

It replaces the chosen items with these options and remembers their labels, so
"Chosen" shows them by name (not as "Unknown value") even when the items of "Available"
are only the latest hits of a `serverSearch`. Use it for saved values, as
`MultiSelect.setOptions` does. It takes the `Ids id` that the transfer is drawn with,
unlike `MultiSelect.setOptions`, because the transfer turns values into its keys with
them and the state has not seen your `Ids` yet. Pass the same `Ids` value you give
`Transfer.options` (make it once with `Ids.make`, or `Ids.list` for a known list, see [Klar.Ids](Klar.Ids.md)).

    Transfer.setOptions productIds [ Select.option sku1 "Coffee 1 kg" ] model.products

### `clear`

```elm
clear : State id -> State id
```

Removes everything from "Chosen": `values` is empty again, without regard to
what is locked.

### `query`

```elm
query : State id -> String
```

The text to fetch `serverSearch` items for: the "Available" box after a pause of 300 ms
in the typing. Fetch when it changes (see `serverSearch`).

## Attributes

Pass attributes to `view` in a list; later ones win over earlier ones.

### `Attribute`

```elm
type Attribute id msg  -- opaque: no constructors are exposed
```

A setting of a transfer. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.

### `Order`

```elm
type Order  -- opaque: no constructors are exposed
```

In which order the chosen ids are kept, given to `order`. It is one of
`sourceOrder` and `movedOrder`.

### `options`

```elm
options : Ids.Ids id -> List (Select.Option id) -> Attribute id msg
```

The items to choose from, as options of [Klar.Select](Klar.Select.md), with the
`Ids` that write their values as keys. The default is no items. Use `options` or
`remote`, not both: the later one wins.

    Transfer.options productIds [ Select.option sku1 "Coffee 1 kg", Select.option sku2 "Tea 500 g" ]

An option that is `disabledOption` can be seen but not moved. When two options have
the same key the first one is used. The lists draw the icon, the label and the
description of an option; its group, tone and color (which `Klar.Select` draws) are
not shown, so both lists are flat.

### `remote`

```elm
remote : Ids.Ids id -> Remote.Remote (List (Select.Option id)) -> Attribute id msg
```

The items from the backend, as a `Remote` (see [Klar.Remote](Klar.Remote.md)).
"Available" shows loading rows while the data is `Loading` or `NotAsked`, a compact
error with a retry button on `Failed` (see `onRetry`), and the items on `Loaded`.
Items that are `Kept` stay on screen and can be moved: "Available" is dimmed and
busy while they are refreshed, and says "Old data from 14:05" with a retry
(`onRetry`) above its list when the last refresh failed (the time is written in
the zone of `settings`). "Chosen" keeps showing what is chosen, with
"Loading ..." for the labels it does not know yet.

    Transfer.remote productIds model.products

### `onRetry`

```elm
onRetry : msg -> Attribute id msg
```

The message to send when the user presses the "Try again" button of the error
shown when the items (`remote`) failed to load. The button appears only for
problems that are worth retrying (network trouble, timeouts, server errors).

    Transfer.onRetry ReloadProducts

### `serverSearch`

```elm
serverSearch : Attribute id msg
```

The server does the searching in "Available". The box above that list no longer
filters: the list shows the `remote` items exactly as they come (what is chosen is still
taken out of it), and fetching is yours. Fetch when `Transfer.query` changes: it follows
the text of the "Available" box after a pause of 300 ms, so **write no debounce of your
own**, and drop an answer whose query is no longer the current one. `Remote.refresh`
keeps the last hits on screen, dimmed and busy, until the new ones arrive; `Loading` and
`Failed` (with `onRetry`) show as for any `remote`. The "Chosen" filter is unchanged and
local. Use it with `remote`: with `options` the "Available" box no longer filters either.
It implies `order movedOrder`, so the value does not depend on which hits were on screen.
Give saved values to `setOptions` (not `setValues`), so "Chosen" shows their labels while
the hits are only the latest ones. A row whose label is known is drawn as a normal row,
also when a later search no longer has it. The live region says how many items were
found ("12 shown in “Available”", in the language of `settings`) or that they could not be
fetched.

    -- in update
    ProductsMsg inner ->
        let
            ( products, cmd ) =
                Transfer.update inner model.products
        in
        if Transfer.query products /= Transfer.query model.products then
            ( { model | products = products, found = Remote.refresh model.found }
            , Cmd.batch [ Cmd.map ProductsMsg cmd, searchProducts (Transfer.query products) ]
            )

        else
            ( { model | products = products }, Cmd.map ProductsMsg cmd )

    -- in view
    Transfer.view ProductsMsg [ Transfer.serverSearch, Transfer.remote productIds model.found ] model.products

### `titles`

```elm
titles : { available : String, chosen : String } -> Attribute id msg
```

The titles of the two lists. The default is "Available" and "Chosen" (in the
language of `settings`). The titles name the lists for screen readers, label the
buttons and are used in the announcement after a move ("3 items moved to “In the
promotion”"), in quotes wherever a title is part of a sentence.

    Transfer.titles { available = "All products", chosen = "In the promotion" }

### `sourceOrder`

```elm
sourceOrder : Order
```

The chosen ids are kept in the order of the items, whatever the order in which
the user moved them. This is the default: after a move the same set of ids is always
the same value, so comparing the value before and after an update tells whether
anything changed. The value changes order only when the user moves items (or when
ids are set from the code and the field knows the items).

### `movedOrder`

```elm
movedOrder : Order
```

The chosen ids are kept in the order in which the user moved them, the newest
last: that order is the value, and `setValues` keeps the order it is given. Use it
when the order means something, such as the columns of an export. The user can
also rearrange "Chosen": the buttons in its header move the marked items up, down,
to the top or to the bottom, and Alt+ArrowUp and Alt+ArrowDown in the list do the
same (for the highlighted item when none is marked). The new place is announced
with the item ("Bergen moved to place 2 of 7"). Rearranging waits while the filter
of "Chosen" has text, since a step would jump over the items it hides.

### `order`

```elm
order : Order -> Attribute id msg
```

Sets the order of the chosen ids, see `Order`. The default is `sourceOrder`.

    Transfer.order Transfer.movedOrder

## Field

The label, hint and error around the field work the same in every Klar form
control.

### `label`

```elm
label : String -> Attribute id msg
```

The label above the field. It names the group for screen readers.

### `labelHidden`

```elm
labelHidden : Attribute id msg
```

Keeps the label for screen readers but does not draw it. It needs a `label`.

### `hint`

```elm
hint : String -> Attribute id msg
```

A short help text under the field. Screen readers read it with the group.

### `error`

```elm
error : String -> Attribute id msg
```

Shows an error message under the field. Screen readers read the message with
the field (`aria-describedby`); it is not announced on its own.

### `errorMaybe`

```elm
errorMaybe : Maybe String -> Attribute id msg
```

Like `error`, but takes a `Maybe`: `Nothing` shows no error. Handy with a
validation result.

### `required`

```elm
required : Attribute id msg
```

Marks the field as required: an asterisk after the label. It does not validate
anything; show a problem with `error`, for example when `values` is empty.

### `optionalText`

```elm
optionalText : String -> Attribute id msg
```

A text after the label of a field that is not `required`, such as
"(optional)".

## Behavior and looks

### `valueText`

```elm
valueText : (id -> String) -> Attribute id msg
```

How to write a chosen id that the items do not have, for example a product that
was removed. Without it the row says "Unknown value" (or the label that the
component saw when the id was moved).

    Transfer.valueText ProductId.toString

### `disabled`

```elm
disabled : Bool -> Attribute id msg
```

While `True` the field is dimmed and nothing can be marked or moved. The value
is kept. Pass a field of your model, for example while a form is saving. The
default is `False`.

### `readOnly`

```elm
readOnly : Bool -> Attribute id msg
```

While `True` the field shows its lists but does not let the user change them:
the lists can still be scrolled and read, also with the keyboard (the arrow keys,
Home, End, the Page keys and the letters move the highlight; nothing is marked or
moved), and they say `aria-readonly`. Unlike `disabled` it is not dimmed.
The two are independent; with both set the field is disabled. The default is
`False`.

### `visibleRows`

```elm
visibleRows : Int -> Attribute id msg
```

How many rows each list shows before it scrolls. The default is 10; numbers
below 4 or above 30 are brought into that range.

### `settings`

```elm
settings : Settings.Settings -> Attribute id msg
```

The settings of the application (`Klar.Settings`): the time zone of the time in
"Old data from 14:05" (see `remote`), and the language of the built-in text (the
titles, the filter boxes, the counts, the button names, the announcement after a
move and the labels for screen readers; English by default, see
[Klar.Locale](Klar.Locale.md)). Without it the time is written in UTC and ends in "UTC".

    Transfer.settings model.settings
