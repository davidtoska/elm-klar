# Klar.Stepper

The steps of a wizard or a checkout flow, laid out horizontally or vertically.

Import: `import Klar.Stepper as Stepper` | Group: Navigation

Types: `Step`, `Attribute`

## Signatures

```elm
-- Views
view : List (Attribute msg) -> List Step -> Html msg
progress : List (Attribute msg) -> List Step -> Html msg

-- Steps
type Step  -- opaque: no constructors are exposed
step : String -> Step
withDescription : String -> Step -> Step
withHref : Link.Target -> Step -> Step
withCount : Int -> Step -> Step
failed : Step -> Step
disabledStep : Step -> Step

-- Attributes
type Attribute msg  -- opaque: no constructors are exposed
current : Int -> Attribute msg
onSelect : (Int -> msg) -> Attribute msg
nonLinear : Attribute msg
vertical : Attribute msg
small : Attribute msg
ariaLabel : String -> Attribute msg
settings : Settings.Settings -> Attribute msg
```

## Documentation

The steps of a wizard or a checkout flow, laid out horizontally or vertically.

Use when: the user needs to see where they are in the steps of a wizard or a checkout flow, or in a chain of related documents (Order, Delivery, Invoice) that are pages of their own.
Do not use when: you need switchable views of the same thing (use `Klar.Tabs`), a plain progress measure (use `Klar.Progress`) or a hierarchy rather than a sequence (use `Klar.Breadcrumbs`).

    import Klar.Link as Link
    import Klar.Stepper as Stepper

    steps : List Stepper.Step
    steps =
        [ Stepper.step "Customer"
        , Stepper.step "Shipping"
            |> Stepper.withDescription "Address and carrier"
        , Stepper.step "Payment"
            |> Stepper.failed
        , Stepper.step "Review"
        ]

    -- in the view
    Stepper.view
        [ Stepper.current model.step
        , Stepper.onSelect GoToStep
        ]
        steps

The stepper only shows where the user is. It keeps no state and decides nothing:
your model holds the index of the current step, and `onSelect` reports a click on
another step.

Steps are numbered from 0. The step with the index given to `current` is the
current one, the steps before it are complete and the ones after it are upcoming.
Mark exceptions on the step itself: `failed` (validation did not pass) and
`disabledStep` (not available yet). With `onSelect` the steps up to the current one
become buttons, so the user can go back but not skip ahead past a step that is not done;
add `nonLinear` when any step may be opened (your `update` then decides what a jump
ahead does).

The steps are an ordered list. The current step has `aria-current="step"`, and a
step that is complete, failed or disabled is also announced in words ("completed",
"has errors", "unavailable"), because the marker alone does not reach screen
readers.

A chain of documents is a stepper of links with counts. Each page renders the
chain with its own `current`; no `onSelect` is needed:

    Stepper.view [ Stepper.current 1 ]
        [ Stepper.step "Order" |> Stepper.withHref (Link.internal "/orders/17")
        , Stepper.step "Delivery" |> Stepper.withHref (Link.internal "/orders/17/delivery") |> Stepper.withCount 2
        , Stepper.step "Invoice" |> Stepper.withHref (Link.internal "/orders/17/invoice") |> Stepper.withCount 1
        ]

A step with `withHref` is a link and wins over `onSelect` (see `withHref`). A chain
of documents is not progress, so a link step before the current one is not marked
completed: it keeps its number and is not announced as "completed".

A row in a narrow container shows the label of the current step only (see `view`).
`progress` is the matching one-line summary, "Step 2 of 5", a good companion there or
above a form:

    Stepper.progress [ Stepper.current model.step ] steps

The built-in text follows `settings` (English by default).

## Views

### `view`

```elm
view : List (Attribute msg) -> List Step -> Html msg
```

The steps, connected by thin lines, as an ordered list. A horizontal row follows
the width of its container: when there is not about 126px for each step (a wizard on a
phone, in a drawer or a narrow card), only the current step shows its label and its
description and the others are their markers, with the label in the tooltip and for
screen readers. No attribute is needed for it. A label that does not fit is cut with an
ellipsis, and a row with more markers than fit scrolls sideways (without `onSelect` the row can take the keyboard focus, so that it
can be scrolled with the arrow keys; with it, the step buttons scroll into view as they
get focus); a vertical list wraps long labels and descriptions instead.

### `progress`

```elm
progress : List (Attribute msg) -> List Step -> Html msg
```

A one-line summary such as "Step 2 of 5", followed by the label of the current
step, as a polite live region so that screen readers announce the change. Takes
the same attributes and steps as `view`, but only `current` and `settings` matter;
a `current` outside the list is moved to the nearest step.

    Stepper.progress [ Stepper.current model.step ] steps

## Steps

### `Step`

```elm
type Step  -- opaque: no constructors are exposed
```

One step of the flow. Make it with `step` and refine it with
`withDescription`, `failed` and `disabledStep`.

### `step`

```elm
step : String -> Step
```

A step with a label. Whether it is complete, current or upcoming follows from
its place in the list and from `current`. The marker shows the number of the step
(counting from 1), or a check mark once the step is complete.

    Stepper.step "Shipping"

### `withDescription`

```elm
withDescription : String -> Step -> Step
```

A line of small gray text under the label, for a hint about what the step
holds.

### `withHref`

```elm
withHref : Link.Target -> Step -> Step
```

Makes the step a real link (`<a href>`), for a chain of documents where every
step is a page of its own (Order, Delivery, Invoice). The link can be opened in a
new tab and followed with the keyboard, and the current step is the link with
`aria-current="step"`.

A step with an `href` is always a link, whatever `current`, `nonLinear` and
`onSelect` say: if both are given, the link wins and `onSelect` is not called for
that step (the other steps still use `onSelect`). A step marked with `disabledStep`
is never a link. In a `Browser.application` the click arrives as a `UrlRequest`. A target that
opens a new tab (a page on another site, from `Link.external`) gets the text
"(opens in a new tab)" for screen readers, as `Klar.Link` does (it follows `settings`).

A link step is a document, not a stage: before the current step it is not marked
completed (no check mark, no "completed" read out).

    Stepper.step "Delivery"
        |> Stepper.withHref (Link.internal "/orders/17/delivery")

### `withCount`

```elm
withCount : Int -> Step -> Step
```

A count shown after the label (documents in the step, open items). It is part
of the accessible name: "Delivery, 2". The number is written in the language of
`settings` (as in `Klar.Accordion` and `Klar.Tree`), 0 is shown, and the count
sits outside the part of the label that is cut with an ellipsis. Put the unit in
the label when it matters.

    Stepper.step "Delivery"
        |> Stepper.withCount 2

### `failed`

```elm
failed : Step -> Step
```

Marks the step as having a problem: a red marker with an exclamation mark, and
"has errors" read out for screen readers. The step keeps its red marker whether
it is before, at or after the current step, and the current step keeps
`aria-current="step"` even when it has failed.

### `disabledStep`

```elm
disabledStep : Step -> Step
```

A step that cannot be opened (yet): drawn muted, with "unavailable" read out
for screen readers, and a disabled button when `onSelect` is used. It takes
precedence over `failed` and over the position of the step.

## Attributes

### `Attribute`

```elm
type Attribute msg  -- opaque: no constructors are exposed
```

A setting of the stepper. Make them with the functions below and pass a list
to `view` or `progress`; later attributes win over earlier ones. The `msg` is
your message type, used by `onSelect`.

### `current`

```elm
current : Int -> Attribute msg
```

The index of the current step, counting from 0 (default 0). The steps before
it are complete and the steps after it are upcoming. An index outside the list is
moved to the nearest step, in `view` and in `progress` alike, so an index past the
end makes the last step the current one.

### `onSelect`

```elm
onSelect : (Int -> msg) -> Attribute msg
```

Turns the steps up to the current one into buttons that send their index
(counting from 0) when they are clicked or activated with the keyboard: the user can
go back to a step that is done. The steps after the current one are not buttons unless
`nonLinear` is given. Steps marked with `disabledStep` stay disabled; without
`onSelect` no step is clickable.

    Stepper.onSelect GoToStep

### `nonLinear`

```elm
nonLinear : Attribute msg
```

With `onSelect`, every step that is not disabled is a button, also the ones after
the current step, for a wizard whose steps can be filled in any order (or one whose
`update` checks the steps on the way, like the steps of [Klar.Form](Klar.Form.md)). The
default lets the user go back only.

### `vertical`

```elm
vertical : Attribute msg
```

Stacks the steps from top to bottom, for sidebars and steps with long
descriptions. The default is a horizontal row.

### `small`

```elm
small : Attribute msg
```

Smaller markers, 20px instead of 26px, for tight spaces.

### `ariaLabel`

```elm
ariaLabel : String -> Attribute msg
```

The accessible name of the list of steps. Default "Progress" (in the language
of `settings`).

### `settings`

```elm
settings : Settings.Settings -> Attribute msg
```

The settings of the application (`Klar.Settings`), which give the language of the built-in text: the name of the list, the status read out
for a step ("completed", "has errors", "unavailable") and the "Step 2 of 5"
summary of `progress`. English by default.
