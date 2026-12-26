module Klar.Layout exposing
    ( stack, row, grid, container
    , Attribute, gap, padding, fill, grow, width, fillRest, maxWidth, maxHeight, scroll
    , alignStart, alignCenter, alignEnd, alignStretch, alignBaseline, justifyCenter, justifyEnd, justifyBetween, wrap
    , columns, minColumn, columnSpan
    , id, ariaLabel
    , spacer, divider, dividerLabelled, dividerVertical
    )

{-| Layout primitives: vertical stacks, horizontal rows and grids, with spacing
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


# Layouts

@docs stack, row, grid, container


# Spacing and size

@docs Attribute, gap, padding, fill, grow, width, fillRest, maxWidth, maxHeight, scroll


# Alignment

@docs alignStart, alignCenter, alignEnd, alignStretch, alignBaseline, justifyCenter, justifyEnd, justifyBetween, wrap


# Grid columns

@docs columns, minColumn, columnSpan


# Names

@docs id, ariaLabel


# Separators

@docs spacer, divider, dividerLabelled, dividerVertical

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Internal as Internal


{-| A setting of a layout. Make them with the functions below and pass a list to
`stack`, `row`, `grid` or `container`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config -> Config)


type alias Config =
    { gap : Int
    , align : String
    , justify : String
    , wrap : Bool
    , padding : Int
    , fill : Bool
    , grow : Bool
    , width : Maybe Int
    , fillRest : Bool
    , columns : Maybe Int
    , minColumn : Maybe Int
    , columnSpan : Maybe Int
    , maxWidth : Maybe Int
    , maxHeight : Maybe Int
    , scroll : Bool
    , id : Maybe String
    , ariaLabel : Maybe String
    }


defaults : Config
defaults =
    { gap = 3
    , align = ""
    , justify = ""
    , wrap = False
    , padding = 0
    , fill = False
    , grow = False
    , width = Nothing
    , fillRest = False
    , columns = Nothing
    , minColumn = Nothing
    , columnSpan = Nothing
    , maxWidth = Nothing
    , maxHeight = Nothing
    , scroll = False
    , id = Nothing
    , ariaLabel = Nothing
    }


configure : List (Attribute msg) -> Config
configure attributes =
    List.foldl (\(Attribute change) config -> change config) defaults attributes



-- ATTRIBUTES


{-| The space between the children, on the 4px scale: `gap 2` is 8px. The
default is 3 (12px). It applies to `stack`, `row` and `grid`.
-}
gap : Int -> Attribute msg
gap n =
    Attribute (\config -> { config | gap = n })


{-| The space between the edge of the element and its children, on the same
scale as `gap`. The default is 0 (none).
-}
padding : Int -> Attribute msg
padding n =
    Attribute (\config -> { config | padding = n })


{-| Aligns the children at the start of the cross axis: at the top of a row, at
the left edge of a stack. On a `container` it makes a narrow column at the left
edge of its parent (see `container`).
-}
alignStart : Attribute msg
alignStart =
    Attribute (\config -> { config | align = "start" })


{-| Centers the children on the cross axis: vertically in a row, horizontally
in a stack. This is the default of a `row`.
-}
alignCenter : Attribute msg
alignCenter =
    Attribute (\config -> { config | align = "center" })


{-| Aligns the children at the end of the cross axis: at the bottom of a row,
at the right edge of a stack.
-}
alignEnd : Attribute msg
alignEnd =
    Attribute (\config -> { config | align = "end" })


{-| Stretches the children to fill the cross axis: as tall as the row, as wide as
the stack. This is the default of a `stack`.
-}
alignStretch : Attribute msg
alignStretch =
    Attribute (\config -> { config | align = "stretch" })


{-| Lines up the first line of text of every child, which looks right when the
children have different sizes. Rows only.
-}
alignBaseline : Attribute msg
alignBaseline =
    Attribute (\config -> { config | align = "baseline" })


{-| Centers the children along the main axis: horizontally in a row, vertically
in a stack that is taller than its content. Rows and stacks only.
-}
justifyCenter : Attribute msg
justifyCenter =
    Attribute (\config -> { config | justify = "center" })


{-| Packs the children at the end of the main axis: at the right end of a row,
at the bottom of a stack that is taller than its content. Rows and stacks only.
-}
justifyEnd : Attribute msg
justifyEnd =
    Attribute (\config -> { config | justify = "end" })


{-| Spreads the children along the main axis, with the first at the start, the
last at the end and the free space shared between them. Rows and stacks only.
To push just one child away, use `spacer`.
-}
justifyBetween : Attribute msg
justifyBetween =
    Attribute (\config -> { config | justify = "between" })


{-| Lets the children of a row continue on a new line when they do not fit
instead of being squeezed. Rows only. A child with `grow` has no width of its own and is
squeezed first: for parts that should share a line and then stack, use
[`grid`](#grid) with `minColumn`.
-}
wrap : Attribute msg
wrap =
    Attribute (\config -> { config | wrap = True })


{-| Makes the element as wide as its parent.
-}
fill : Attribute msg
fill =
    Attribute (\config -> { config | fill = True })


{-| Lets the element take the space that is left over in the `row` or `stack`
it sits in. Give it to the part that should flex, such as the main column next
to a fixed sidebar.

    Layout.row [ Layout.gap 4, Layout.alignStart ]
        [ sidebar
        , Layout.stack [ Layout.grow ] [ content ]
        ]

-}
grow : Attribute msg
grow =
    Attribute (\config -> { config | grow = True })


{-| Gives the element a fixed width in pixels, in a `row`, a `stack` or a `grid`; its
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

-}
width : Int -> Attribute msg
width px =
    Attribute (\config -> { config | width = Just (max 16 px) })


{-| Makes a `stack` as tall as the room that is left in its parent, and hands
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

-}
fillRest : Attribute msg
fillRest =
    Attribute (\config -> { config | fillRest = True })


{-| A `grid` with this many equal columns. There is always at least one column:
0 and negative numbers count as 1. With `minColumn` as well, `columns` is the
most columns the grid has: `columns 3, minColumn 320` has 3 columns where each
gets at least 320 pixels, then 2, then 1 on a narrow screen (see `columnSpan`).
-}
columns : Int -> Attribute msg
columns n =
    Attribute (\config -> { config | columns = Just (max 1 n) })


{-| A responsive `grid`: as many columns as fit, each at least this many pixels
wide, sharing the free space between them. Columns that would be empty collapse
(`auto-fit`), so two children in a wide grid share the whole row. On a screen narrower than one column
there is a single column of full width. A grid with neither `columns` nor
`minColumn` behaves like `minColumn 240`. The smallest width is 16 pixels:
smaller numbers (and 0 and negative numbers) count as 16. Together with `columns`
it caps the count: see `columns`.
-}
minColumn : Int -> Attribute msg
minColumn px =
    Attribute (\config -> { config | minColumn = Just (max 16 px) })


{-| How many columns the element takes in the `grid` it sits in: a chart over two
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

-}
columnSpan : Int -> Attribute msg
columnSpan n =
    Attribute (\config -> { config | columnSpan = Just (max 1 n) })


{-| The maximum width of a `container`, in pixels. The default is 1440. Other
layouts ignore it.
-}
maxWidth : Int -> Attribute msg
maxWidth px =
    Attribute (\config -> { config | maxWidth = Just px })


{-| Limits the height to this many pixels and scrolls the content that does not
fit: a scroll area for lists and panels. It works on every layout. By default
the layout grows with its content.

A scroll area can take the keyboard focus (`tabindex="0"`), so that keyboard
users can scroll it with the arrow keys; give it an `ariaLabel`, so that a screen
reader says what it is when it gets there. Layouts without `maxHeight` or `scroll`
are not focusable.

-}
maxHeight : Int -> Attribute msg
maxHeight px =
    Attribute (\config -> { config | maxHeight = Just px })


{-| Scrolls the content that does not fit in the height the layout gets from its
parent: with `fillRest` or `grow`, a panel beside a table that is as tall as the
window and scrolls on its own. Like `maxHeight` (which scrolls by itself), the area
takes the keyboard focus; give it an `ariaLabel`.

    Layout.row [ Layout.alignStretch, Layout.fillRest ]
        [ Layout.stack [ Layout.width 280, Layout.scroll, Layout.ariaLabel "Customers" ] customerList
        , Layout.stack [ Layout.grow ] [ table ]
        ]

-}
scroll : Attribute msg
scroll =
    Attribute (\config -> { config | scroll = True })


{-| The DOM id of the layout element: the target of a link in the page (`#totals`) or
of an `aria-labelledby` of your own. `Klar.focus` works with this id only when the layout
is a scroll area (`maxHeight` or `scroll`), which takes the keyboard focus. Any other
layout takes none: send focus to a control in it, or to a `Card` (`Card.id`).
-}
id : String -> Attribute msg
id value =
    Attribute (\config -> { config | id = Just value })


{-| A name that only a screen reader hears. It makes the layout a named region
(`role="region"`), which a screen reader lists with the landmarks of the page: use it
for a scroll area (`maxHeight`, `scroll`), whose focus would otherwise land on an
element with no name, and for a panel a person should be able to jump to. An empty
text is no name.

    Layout.stack [ Layout.maxHeight 320, Layout.ariaLabel "Recent orders" ] rows

-}
ariaLabel : String -> Attribute msg
ariaLabel value =
    Attribute (\config -> { config | ariaLabel = Internal.nonEmpty value })



-- VIEWS


{-| Lays the children out vertically, one below the other. By default the
children are stretched to the width of the stack; `alignStart`, `alignCenter`
and `alignEnd` let them keep their natural width.

    Layout.stack [ Layout.gap 2 ] [ Text.heading "Shipping", Text.paragraph "Two days." ]

-}
stack : List (Attribute msg) -> List (Html msg) -> Html msg
stack attributes children =
    let
        config =
            configure attributes
    in
    Html.div (commonAttributes "klar-stack" [] [] config) children


{-| Lays the children out next to each other, centered vertically unless you say
otherwise. Add `wrap` to let them continue on the next line.

Each child must be an element. A bare `Text.text` is not: two of them side by side run
together with no gap. Write `Text.secondary "Closed"`, `Text.paragraph "Closed"` or the like.

    Layout.row [ Layout.gap 2 ] [ Button.view [] "Cancel", Button.view [ Button.primary ] "Save" ]

-}
row : List (Attribute msg) -> List (Html msg) -> Html msg
row attributes children =
    let
        config =
            configure attributes
    in
    Html.div (commonAttributes "klar-row" [] [] config) children


{-| Lays the children out in a CSS grid. Use `columns n` for a fixed number of
equal columns or `minColumn px` for a responsive grid that adds and removes
columns as the space changes. Give both for at most `n` columns that stack on a
narrow screen, a `columnSpan` element included (see `columnSpan`).

    Layout.grid [ Layout.columns 3, Layout.gap 4 ] cards

-}
grid : List (Attribute msg) -> List (Html msg) -> Html msg
grid attributes children =
    let
        config =
            configure attributes

        template =
            case ( config.columns, config.minColumn ) of
                -- At most n columns of at least px each: a column is a third (with
                -- n = 3) of the grid, or px if that is wider, or the whole grid if
                -- the grid is narrower than px. `auto-fill` and not `auto-fit`, so
                -- that a grid with fewer children than columns keeps the empty
                -- columns, as `columns n` alone does. The 0.1px slack is larger than
                -- the 0.05px of the count in the stylesheet, so at an exact fit the
                -- grid never has fewer columns than its children count (a span
                -- over too many columns would make an extra column and overflow).
                ( Just n, Just px ) ->
                    if n > 1 then
                        "repeat(auto-fill, minmax(min(100%, max("
                            ++ String.fromInt px
                            ++ "px, (100% - "
                            ++ String.fromInt (n - 1)
                            ++ " * var(--klar-gap)) / "
                            ++ String.fromInt n
                            ++ ") - 0.1px), 1fr))"

                    else
                        "repeat(1, minmax(0, 1fr))"

                ( Just n, Nothing ) ->
                    "repeat(" ++ String.fromInt n ++ ", minmax(0, 1fr))"

                -- `min(..., 100%)`: a column never gets wider than the grid,
                -- so a narrow screen gets one full-width column instead of
                -- a column that sticks out and scrolls the page sideways
                ( Nothing, Just px ) ->
                    "repeat(auto-fit, minmax(min(" ++ String.fromInt px ++ "px, 100%), 1fr))"

                ( Nothing, Nothing ) ->
                    "repeat(auto-fit, minmax(min(240px, 100%), 1fr))"

        -- How many columns a `columnSpan` inside may take. A class and not a custom
        -- property on the grid itself: a grid inside a grid would hide the count of
        -- the grid it sits in from its own `columnSpan`. The stylesheet has a rule for
        -- 1 to 24 columns; a responsive grid counts as one. A grid with both
        -- `columns` and `minColumn` (klar-grid--fit) has a number of columns that
        -- changes with its width: the stylesheet counts them from the width of the
        -- grid (a size container) with --klar-fit-min and --klar-fit-cols.
        ( spanLimit, fitDeclarations ) =
            case ( config.columns, config.minColumn ) of
                ( Just n, Just px ) ->
                    if n > 1 then
                        ( "klar-grid--fit"
                        , [ ( "--klar-fit-min", String.fromInt px ++ "px" )
                          , ( "--klar-fit-cols", String.fromInt n )
                          ]
                        )

                    else
                        ( "klar-grid--cols-1", [] )

                ( Just n, Nothing ) ->
                    ( "klar-grid--cols-" ++ String.fromInt (min 24 n), [] )

                ( Nothing, _ ) ->
                    ( "klar-grid--cols-1", [] )

        drawGrid c =
            Html.div
                (commonAttributes "klar-grid"
                    [ spanLimit ]
                    (( "--klar-grid-template", template ) :: fitDeclarations)
                    c
                )
                children
    in
    case ( fitDeclarations, config.columnSpan ) of
        -- A grid with --klar-fit-min and --klar-fit-cols of its own and a span in
        -- the grid around it: the span goes on a wrapper. On the grid itself, the
        -- outer grid's count of its columns (`.klar-grid--fit > *`) would read the
        -- inner grid's values, which the outer grid's own width does not match.
        ( _ :: _, Just n ) ->
            Html.div [ Internal.cls [ "klar-span" ], Internal.styleVars [ ( "--klar-span", String.fromInt n ) ] ]
                [ drawGrid { config | columnSpan = Nothing } ]

        _ ->
            drawGrid config


{-| An empty, flexible element that pushes the elements after it to the far end
of a `row`.

    Layout.row [] [ Text.heading "Orders", Layout.spacer, newOrderButton ]

-}
spacer : Html msg
spacer =
    Html.span [ Internal.cls [ "klar-spacer" ] ] []


{-| A centered page column with a maximum width (`maxWidth`, 1440px by default)
and 24px of padding on both sides.

    Layout.container [] [ pageContent ]

With `alignStart` it sits at the left edge of its parent instead, without side
padding: a narrow column of limited width.

    Layout.container [ Layout.maxWidth 640, Layout.alignStart ] [ form ]

-}
container : List (Attribute msg) -> List (Html msg) -> Html msg
container attributes children =
    let
        config =
            configure attributes
    in
    Html.div (commonAttributes "klar-container" [] [] config) children


{-| A thin horizontal line (an `hr` element) across the full width.
-}
divider : Html msg
divider =
    Html.hr [ Internal.cls [ "klar-divider" ] ] []


{-| A thin horizontal line with a label in the middle, such as "or" between two
groups of options.

    Layout.dividerLabelled "or"

-}
dividerLabelled : String -> Html msg
dividerLabelled label =
    Html.div [ Internal.cls [ "klar-divider", "klar-divider--labelled" ] ]
        [ Html.span [ Internal.cls [ "klar-divider__label" ] ] [ Html.text label ] ]


{-| A thin vertical line between groups in a `row`, such as the groups of buttons
of a toolbar or a filter row. It is as tall as the row, and a screen reader hears it
as a separator.

    Layout.row [ Layout.gap 2 ] [ boldButton, italicButton, Layout.dividerVertical, undoButton ]

-}
dividerVertical : Html msg
dividerVertical =
    Html.span
        [ Internal.cls [ "klar-divider-v" ]
        , Attr.attribute "role" "separator"
        , Attr.attribute "aria-orientation" "vertical"
        ]
        []



-- INTERNAL


commonAttributes : String -> List String -> List ( String, String ) -> Config -> List (Html.Attribute msg)
commonAttributes block extraClasses extra config =
    let
        scrolls =
            config.scroll || config.maxHeight /= Nothing

        declarations =
            extra
                ++ List.filterMap identity
                    [ Just ( "--klar-gap", spaceVar config.gap )
                    , if config.padding > 0 then
                        Just ( "--klar-pad", spaceVar config.padding )

                      else
                        Nothing
                    , config.maxWidth |> Maybe.map (\w -> ( "--klar-max-w", String.fromInt w ++ "px" ))
                    , case config.maxHeight of
                        Just h ->
                            Just ( "--klar-max-h", String.fromInt h ++ "px" )

                        -- set, so that a scroll area never inherits the limit of one around it
                        Nothing ->
                            if config.scroll then
                                Just ( "--klar-max-h", "none" )

                            else
                                Nothing
                    , config.width |> Maybe.map (\w -> ( "--klar-fixed-w", String.fromInt w ++ "px" ))
                    , config.columnSpan |> Maybe.map (\n -> ( "--klar-span", String.fromInt n ))
                    ]
    in
    [ Internal.cls
        (block
            :: extraClasses
            ++ [ if config.align /= "" then
                    block ++ "--align-" ++ config.align

                 else
                    ""
               , if config.justify /= "" then
                    block ++ "--justify-" ++ config.justify

                 else
                    ""
               , if config.wrap then
                    block ++ "--wrap"

                 else
                    ""
               , if config.fill then
                    "klar-fill"

                 else
                    ""
               , if config.grow then
                    "klar-grow"

                 else
                    ""
               , if config.columnSpan /= Nothing then
                    "klar-span"

                 else
                    ""
               , if config.width /= Nothing then
                    "klar-fixed-w"

                 else
                    ""
               , if config.fillRest then
                    "klar-fill-rest"

                 else
                    ""
               , if config.padding > 0 then
                    "klar-padded"

                 else
                    ""
               , if scrolls then
                    "klar-scroll"

                 else
                    ""
               ]
        )
    , Internal.styleVars declarations

    -- A scroll area must be reachable with the keyboard, or its content cannot
    -- be read without a mouse.
    , Internal.attrIf scrolls (Attr.tabindex 0)
    , Internal.idMaybe config.id
    , Internal.attrIf (config.ariaLabel /= Nothing) (Attr.attribute "role" "region")
    , Internal.attrMaybe (Attr.attribute "aria-label") config.ariaLabel
    ]


spaceVar : Int -> String
spaceVar n =
    if n <= 0 then
        "0px"

    else
        "var(--klar-space-" ++ String.fromInt (clampStep n) ++ ")"


clampStep : Int -> Int
clampStep n =
    if n == 7 then
        6

    else if n == 9 then
        8

    else if n == 11 then
        10

    else
        min 12 n
