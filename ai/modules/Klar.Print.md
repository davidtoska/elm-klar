# Klar.Print

Print layout primitives: a printable document page with a screen-only toolbar, named portrait and landscape `@page` orientations, visibility helpers, page-break markers, and printable tables.

Import: `import Klar.Print as Print` | Group: Pages and flow

Types: `Attribute`, `Orientation`

## Signatures

```elm
-- Page
type Orientation = Portrait | Landscape
type Attribute msg  -- opaque: no constructors are exposed
page : List (Attribute msg) -> List (Html msg) -> Html msg
orientation : Orientation -> Attribute msg
back : Link.Target -> String -> Attribute msg
onPrint : msg -> Attribute msg
actions : List (Html msg) -> Attribute msg
settings : Settings.Settings -> Attribute msg

-- Visibility and page breaks
hide : List (Html msg) -> Html msg
only : List (Html msg) -> Html msg
breakBefore : List (Html msg) -> Html msg
breakAfter : List (Html msg) -> Html msg
keepTogether : List (Html msg) -> Html msg

-- Tables
table : String -> List (Html msg) -> Html msg
row : List (Html msg) -> Html msg
caption : String -> Html msg
```

## Documentation

Print layout primitives: a printable document page with a screen-only toolbar,
named portrait and landscape `@page` orientations, visibility helpers, page-break
markers, and printable tables.

Use when: an application renders invoices, reports, transcripts, or rosters meant to be
printed or saved as PDF via `window.print()`.
Do not use when: displaying interactive data tables on screen (use `Klar.Table`).
Quick path: `page`, `onPrint`, `orientation`, `hide`, `keepTogether`, `table`, `row`

    import Klar.Print as Print

    Print.page
        [ Print.onPrint PrintClicked
        , Print.orientation Print.Portrait
        , Print.settings model.settings
        ]
        [ Print.table "Invoice lines"
            [ Print.caption "Lines"
            , Html.tbody [] [ Print.row [ Html.td [] [ Html.text "Widget" ] ] ]
            ]
        ]

## Page

### `Orientation`

```elm
type Orientation = Portrait | Landscape
```

The page orientation used when printing (`@page klar-print-portrait` or
`@page klar-print-landscape`).

### `Attribute`

```elm
type Attribute msg  -- opaque: no constructors are exposed
```

A setting for `page`. Later attributes win over earlier ones.

### `page`

```elm
page : List (Attribute msg) -> List (Html msg) -> Html msg
```

Renders a printable page with a screen-only toolbar (`klar-print__bar`) and the
document content (`klar-print__doc`).

### `orientation`

```elm
orientation : Orientation -> Attribute msg
```

Sets the printed page orientation. Defaults to `Portrait`.

### `back`

```elm
back : Link.Target -> String -> Attribute msg
```

Adds a back link on the left side of the screen-only print bar.

### `onPrint`

```elm
onPrint : msg -> Attribute msg
```

Adds a primary Print button in the screen-only bar that sends this message (for
example, to trigger your `window.print()` port).

### `actions`

```elm
actions : List (Html msg) -> Attribute msg
```

Adds extra screen-only actions next to the Print button.

### `settings`

```elm
settings : Settings.Settings -> Attribute msg
```

Supplies the application `Settings` for localized built-in button labels.

## Visibility and page breaks

### `hide`

```elm
hide : List (Html msg) -> Html msg
```

Hides content on paper while keeping it visible on screen.

### `only`

```elm
only : List (Html msg) -> Html msg
```

Shows content only when printing, hiding it on screen.

### `breakBefore`

```elm
breakBefore : List (Html msg) -> Html msg
```

Starts a new printed page before its children.

### `breakAfter`

```elm
breakAfter : List (Html msg) -> Html msg
```

Starts a new printed page after its children.

### `keepTogether`

```elm
keepTogether : List (Html msg) -> Html msg
```

Keeps its children together on a single printed page when possible.

## Tables

### `table`

```elm
table : String -> List (Html msg) -> Html msg
```

A print-friendly table labelled for screen readers.

### `row`

```elm
row : List (Html msg) -> Html msg
```

A table row that avoids splitting across printed pages.

### `caption`

```elm
caption : String -> Html msg
```

A styled caption for a printable `table`.
