# Klar.Layout

Layout primitives: vertical stacks, horizontal rows and grids, with spacing from a fixed scale.

Import: `import Klar.Layout as Layout` | Group: Foundations

Types: `Attribute`

## Signatures

```elm
-- Layouts
stack : List (Attribute msg) -> List (Html msg) -> Html msg
row : List (Attribute msg) -> List (Html msg) -> Html msg
grid : List (Attribute msg) -> List (Html msg) -> Html msg
container : List (Attribute msg) -> List (Html msg) -> Html msg

-- Spacing and size
type Attribute msg  -- opaque: no constructors are exposed
gap : Int -> Attribute msg
padding : Int -> Attribute msg
fill : Attribute msg
grow : Attribute msg
width : Int -> Attribute msg
fillRest : Attribute msg
maxWidth : Int -> Attribute msg
maxHeight : Int -> Attribute msg
scroll : Attribute msg

-- Alignment
alignStart : Attribute msg
alignCenter : Attribute msg
alignEnd : Attribute msg
alignStretch : Attribute msg
alignBaseline : Attribute msg
justifyCenter : Attribute msg
justifyEnd : Attribute msg
justifyBetween : Attribute msg
wrap : Attribute msg

-- Grid columns
columns : Int -> Attribute msg
minColumn : Int -> Attribute msg
columnSpan : Int -> Attribute msg

-- Names
id : String -> Attribute msg
ariaLabel : String -> Attribute msg

-- Separators
spacer : Html msg
divider : Html msg
dividerLabelled : String -> Html msg
dividerVertical : Html msg
```

## Documentation

Layout primitives: vertical stacks, horizontal rows and grids, with spacing
from a fixed scale.

Use when: you arrange content in stacks, rows, grids or a page column with spacing from the design scale.
Do not use when: you need a frame for a whole application (as `Klar.AppShell`) or a grouped surface (as `Klar.Card`).
Quick path: `stack`, `row`, `grid`, `gap`, `grow`, `fillRest`, `spacer`

    import Klar.Layout as Layout
    import Klar.Text as Text

    Layout.stack [ Layout.gap 4 ]
        [ Text.title "Orders"
        , Layout.row [ Layout.gap 2, Layout.alignCenter ]
            [ searchField, Layout.spacer, newOrderButton ]
        , Layout.grid [ Layout.minColumn 240 ] (List.map viewOrderCard orders)
        ]

A `stack` puts its children below each other, a `row` next to each other and a
`grid` in columns. A `container` is a centered page column with a maximum width.
They are plain `div` elements that you configure with a list of attributes.
Not every attribute applies to every layout: `wrap` and `alignBaseline` are for
rows, `justifyCenter`, `justifyEnd` and `justifyBetween` for rows and stacks,
`columns` and `minColumn` for grids and `maxWidth` for containers. An attribute
that does not apply is ignored. `id`, `ariaLabel`, `padding`, `maxHeight` and
`scroll` apply to every layout.

Spacing uses the 4px scale of the design tokens in the stylesheet: step `n` is
the custom property `--klar-space-n`, so `gap 2` is 8px, `gap 4` is 16px and
`gap 6` is 24px. Valid steps are 0, 1, 2, 3, 4, 5, 6, 8, 10 and 12. Other
numbers are rounded down to the step below (7 becomes 6, 9 becomes 8, 11 becomes
10), numbers above 12 become 12 and numbers below 1 become 0.

## Layouts

### `stack`

```elm
stack : List (Attribute msg) -> List (Html msg) -> Html msg
```

Lays the children out vertically, one below the other. By default the
children are stretched to the width of the stack; `alignStart`, `alignCenter`
and `alignEnd` let them keep their natural width.

    Layout.stack [ Layout.gap 2 ] [ Text.heading "Shipping", Text.paragraph "Two days." ]

### `row`

```elm
row : List (Attribute msg) -> List (Html msg) -> Html msg
```

Lays the children out next to each other, centered vertically unless you say
otherwise. Add `wrap` to let them continue on the next line.

Each child must be an element. A bare `Text.text` is not: two of them side by side run
together with no gap. Write `Text.secondary "Closed"`, `Text.paragraph "Closed"` or the like.

    Layout.row [ Layout.gap 2 ] [ Button.view [] "Cancel", Button.view [ Button.primary ] "Save" ]

### `grid`

```elm
grid : List (Attribute msg) -> List (Html msg) -> Html msg
```

Lays the children out in a CSS grid. Use `columns n` for a fixed number of
equal columns or `minColumn px` for a responsive grid that adds and removes
columns as the space changes. Give both for at most `n` columns that stack on a
narrow screen, a `columnSpan` element included (see `columnSpan`).

    Layout.grid [ Layout.columns 3, Layout.gap 4 ] cards

### `container`

```elm
container : List (Attribute msg) -> List (Html msg) -> Html msg
```

A centered page column with a maximum width (`maxWidth`, 1440px by default)
and 24px of padding on both sides.

    Layout.container [] [ pageContent ]

With `alignStart` it sits at the left edge of its parent instead, without side
padding: a narrow column of limited width.

    Layout.container [ Layout.maxWidth 640, Layout.alignStart ] [ form ]

## Spacing and size

### `Attribute`

```elm
type Attribute msg  -- opaque: no constructors are exposed
```

A setting of a layout. Make them with the functions below and pass a list to
`stack`, `row`, `grid` or `container`; later attributes win over earlier ones.

### `gap`

```elm
gap : Int -> Attribute msg
```

The space between the children, on the 4px scale: `gap 2` is 8px. The
default is 3 (12px). It applies to `stack`, `row` and `grid`.

### `padding`

```elm
padding : Int -> Attribute msg
```

The space between the edge of the element and its children, on the same
scale as `gap`. The default is 0 (none).

### `fill`

```elm
fill : Attribute msg
```

Makes the element as wide as its parent.

### `grow`

```elm
grow : Attribute msg
```

Lets the element take the space that is left over in the `row` or `stack`
it sits in. Give it to the part that should flex, such as the main column next
to a fixed sidebar.

    Layout.row [ Layout.gap 4, Layout.alignStart ]
        [ sidebar
        , Layout.stack [ Layout.grow ] [ content ]
        ]

### `width`

```elm
width : Int -> Attribute msg
```

Gives the element a fixed width in pixels, in a `row`, a `stack` or a `grid`; its
height is that of its content. On a screen narrower than the width it shrinks to the
width of its parent. At least 16 pixels.

In a `row` it does not grow or shrink, so that the part next to it can `grow`: a tree, a
filter panel or a list beside the main area.

    Layout.row [ Layout.gap 4, Layout.alignStart ]
        [ Layout.stack [ Layout.width 240 ] [ locationTree ]
        , Layout.stack [ Layout.grow ] [ table ]
        ]

In a `stack` it is a narrow control at the start of the line, among children that are as
wide as the stack:

    Layout.stack [ Layout.gap 4 ]
        [ Layout.stack [ Layout.width 320 ] [ warehouseSelect ]
        , table
        ]

### `fillRest`

```elm
fillRest : Attribute msg
```

Makes a `stack` as tall as the room that is left in its parent, and hands
that height on to its children: the way to give a `Table.fillHeight` a table
that fills the rest of the page. Inside an `AppShell` the parent is the content
area, so the stack is as tall as the window under the top bar; in a flex column
of your own it takes what the other children leave. The stack can still grow
beyond that when its content cannot be squeezed.

    AppShell.view attributes
        [ Layout.stack [ Layout.fillRest ]
            [ PageHeader.view [ PageHeader.title "Inbox" ]
            , Table.view TableMsg [ Table.fillHeight, Table.columns columns, Table.remote model.orders ] model.table
            ]
        ]

It works where the parent is a flex column with a height: the content area of an
`AppShell` (with the stack as its direct child), another `fillRest` stack, or a
`container` that is given `fillRest` itself, which then hands the height on in the
same way:

    Layout.container [ Layout.fillRest ]
        [ Layout.stack [ Layout.fillRest ] [ header, table ] ]

Inside anything else (a plain `div`, a `Card`) the stack is as tall as its content.
For stacks and containers; without it a stack is as tall as its content. Add `scroll`
to make the rest of the height a scroll area of its own.

### `maxWidth`

```elm
maxWidth : Int -> Attribute msg
```

The maximum width of a `container`, in pixels. The default is 1440. Other
layouts ignore it.

### `maxHeight`

```elm
maxHeight : Int -> Attribute msg
```

Limits the height to this many pixels and scrolls the content that does not
fit: a scroll area for lists and panels. It works on every layout. By default
the layout grows with its content.

A scroll area can take the keyboard focus (`tabindex="0"`), so that keyboard
users can scroll it with the arrow keys; give it an `ariaLabel`, so that a screen
reader says what it is when it gets there. Layouts without `maxHeight` or `scroll`
are not focusable.

### `scroll`

```elm
scroll : Attribute msg
```

Scrolls the content that does not fit in the height the layout gets from its
parent: with `fillRest` or `grow`, a panel beside a table that is as tall as the
window and scrolls on its own. Like `maxHeight` (which scrolls by itself), the area
takes the keyboard focus; give it an `ariaLabel`.

    Layout.row [ Layout.alignStretch, Layout.fillRest ]
        [ Layout.stack [ Layout.width 280, Layout.scroll, Layout.ariaLabel "Customers" ] customerList
        , Layout.stack [ Layout.grow ] [ table ]
        ]

## Alignment

### `alignStart`

```elm
alignStart : Attribute msg
```

Aligns the children at the start of the cross axis: at the top of a row, at
the left edge of a stack. On a `container` it makes a narrow column at the left
edge of its parent (see `container`).

### `alignCenter`

```elm
alignCenter : Attribute msg
```

Centers the children on the cross axis: vertically in a row, horizontally
in a stack. This is the default of a `row`.

### `alignEnd`

```elm
alignEnd : Attribute msg
```

Aligns the children at the end of the cross axis: at the bottom of a row,
at the right edge of a stack.

### `alignStretch`

```elm
alignStretch : Attribute msg
```

Stretches the children to fill the cross axis: as tall as the row, as wide as
the stack. This is the default of a `stack`.

### `alignBaseline`

```elm
alignBaseline : Attribute msg
```

Lines up the first line of text of every child, which looks right when the
children have different sizes. Rows only.

### `justifyCenter`

```elm
justifyCenter : Attribute msg
```

Centers the children along the main axis: horizontally in a row, vertically
in a stack that is taller than its content. Rows and stacks only.

### `justifyEnd`

```elm
justifyEnd : Attribute msg
```

Packs the children at the end of the main axis: at the right end of a row,
at the bottom of a stack that is taller than its content. Rows and stacks only.

### `justifyBetween`

```elm
justifyBetween : Attribute msg
```

Spreads the children along the main axis, with the first at the start, the
last at the end and the free space shared between them. Rows and stacks only.
To push just one child away, use `spacer`.

### `wrap`

```elm
wrap : Attribute msg
```

Lets the children of a row continue on a new line when they do not fit
instead of being squeezed. Rows only. A child with `grow` has no width of its own and is
squeezed first: for parts that should share a line and then stack, use
[`grid`](#grid) with `minColumn`.

## Grid columns

### `columns`

```elm
columns : Int -> Attribute msg
```

A `grid` with this many equal columns. There is always at least one column:
0 and negative numbers count as 1. With `minColumn` as well, `columns` is the
most columns the grid has: `columns 3, minColumn 320` has 3 columns where each
gets at least 320 pixels, then 2, then 1 on a narrow screen (see `columnSpan`).

### `minColumn`

```elm
minColumn : Int -> Attribute msg
```

A responsive `grid`: as many columns as fit, each at least this many pixels
wide, sharing the free space between them. Columns that would be empty collapse
(`auto-fit`), so two children in a wide grid share the whole row. On a screen narrower than one column
there is a single column of full width. A grid with neither `columns` nor
`minColumn` behaves like `minColumn 240`. The smallest width is 16 pixels:
smaller numbers (and 0 and negative numbers) count as 16. Together with `columns`
it caps the count: see `columns`.

### `columnSpan`

```elm
columnSpan : Int -> Attribute msg
```

How many columns the element takes in the `grid` it sits in: a chart over two
columns next to two narrow tiles. It is at least 1 and never more than the columns of
the grid, so `columnSpan 4` in a grid of `columns 3` takes the whole row. A responsive
grid with only `minColumn` has no fixed count, so there every element takes one column.

For a span that stacks on a narrow screen, give the grid both `columns` and
`minColumn`. The grid then has as many columns as fit (at most `columns`), and a
spanned element takes at most the columns there are: in
`columns 3, minColumn 320` a `columnSpan 2` element takes 2 of 3 columns on a
wide screen, the whole row when only 2 fit, and on a phone, where 1 fits, every
element stacks in one column of full width. No width or resize handling in the
page is needed:

    Layout.grid [ Layout.columns 3, Layout.minColumn 320 ]
        [ Layout.stack [ Layout.columnSpan 2 ] [ detailsCard ]
        , sidePanel
        ]

Such a grid counts its columns from its own width (it is a CSS size container), so
it takes the full width of the place it is in, and inside a `row` it shares the row
with the elements beside it. It has no width of its own: in a place that is only as
wide as its content (a `Klar.Popover`, a dialog or table cell without a set width,
an inline element) it shrinks to nothing. There use `columns` alone, or give the
place a width. In a browser without CSS `round()` or container units (Chrome
before 125, Firefox before 118, Safari before 16) a spanned element in such a grid
takes the whole row at every width. A grid with both and a `columnSpan` of its own
is drawn inside a `div` that carries the span.
Give `columnSpan` to the layout that is the child of the grid, around
a card if the cell is a card, or to a grid inside the grid (a block of tiles over two
columns; its own `columns` are for what is inside it):

    Layout.grid [ Layout.columns 3 ]
        [ Layout.stack [ Layout.columnSpan 2 ] [ salesChartCard ]
        , ordersStatCard
        , Layout.grid [ Layout.columnSpan 2, Layout.columns 2 ] [ revenueTile, marginTile ]
        ]

## Names

### `id`

```elm
id : String -> Attribute msg
```

The DOM id of the layout element: the target of a link in the page (`#totals`) or
of an `aria-labelledby` of your own. `Klar.focus` works with this id only when the layout
is a scroll area (`maxHeight` or `scroll`), which takes the keyboard focus. Any other
layout takes none: send focus to a control in it, or to a `Card` (`Card.id`).

### `ariaLabel`

```elm
ariaLabel : String -> Attribute msg
```

A name that only a screen reader hears. It makes the layout a named region
(`role="region"`), which a screen reader lists with the landmarks of the page: use it
for a scroll area (`maxHeight`, `scroll`), whose focus would otherwise land on an
element with no name, and for a panel a person should be able to jump to. An empty
text is no name.

    Layout.stack [ Layout.maxHeight 320, Layout.ariaLabel "Recent orders" ] rows

## Separators

### `spacer`

```elm
spacer : Html msg
```

An empty, flexible element that pushes the elements after it to the far end
of a `row`.

    Layout.row [] [ Text.heading "Orders", Layout.spacer, newOrderButton ]

### `divider`

```elm
divider : Html msg
```

A thin horizontal line (an `hr` element) across the full width.

### `dividerLabelled`

```elm
dividerLabelled : String -> Html msg
```

A thin horizontal line with a label in the middle, such as "or" between two
groups of options.

    Layout.dividerLabelled "or"

### `dividerVertical`

```elm
dividerVertical : Html msg
```

A thin vertical line between groups in a `row`, such as the groups of buttons
of a toolbar or a filter row. It is as tall as the row, and a screen reader hears it
as a separator.

    Layout.row [ Layout.gap 2 ] [ boldButton, italicButton, Layout.dividerVertical, undoButton ]
