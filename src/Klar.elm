module Klar exposing
    ( stylesheet, stylesheetFor, css
    , focus, neighbour
    )

{-| **Klar** (Norwegian for "clear" and "ready") is a toolkit of interface
components for data-intensive applications: tables with thousands of rows,
searchable lists with thousands of options, filters, rules, dates, forms, dialogs.
It is calm, small-typed and exact, and it never leaves the user wondering what
state the data is in. It is plain Elm and plain CSS: besides the official `elm/*`
packages it needs nothing, and it has no ports and no JavaScript.

Use when: you start any application with Klar, to put its stylesheet on the page once.
Do not use when: you look for a component, each of which has its own module (`Klar.Button`, `Klar.Table`); this module holds only the stylesheet and `focus`.
Quick path: `stylesheet`, `stylesheetFor`, `focus`


# Start here

Install the package, then render the stylesheet once, anywhere in your view:

    import Html exposing (Html)
    import Klar
    import Klar.Button as Button

    type alias Model =
        {}

    type Msg
        = Save

    view : Model -> Html Msg
    view model =
        Html.div []
            [ Klar.stylesheet
            , Button.view [ Button.primary, Button.onClick Save ] "Save"
            ]

That is all the setup there is (with a theme of your choice it is `stylesheetFor`, see
"Styling"). The stylesheet is part of the package, so there is
nothing to link and nothing to bundle. It brings a small reset (box sizing, the page
font and background, links, tables, focus rings) and every rule of every component,
so Klar assumes that it owns the page. If your content security policy forbids inline
styles, put `Klar.css` (and `Theme.css` when theming) in a `<style nonce="...">`
element; Klar also uses inline style attributes (`style-src-attr 'unsafe-inline'`)
and data-URI icons/images (`img-src data:`).

Build a whole application from the parts: [Klar.AppShell](Klar-AppShell) is the
frame (top bar, side navigation, scrolling content), [Klar.PageHeader](Klar-PageHeader)
the top of a page, [Klar.Table](Klar-Table) the list of records,
[Klar.Drawer](Klar-Drawer) and [Klar.Form](Klar-Form) their editor.


# How the components work

**Attributes.** A component is drawn by a function that takes a list of attributes,
like `Html`, and what it must have:

    Button.view [ Button.primary, Button.icon Icon.save, Button.onClick Save ] "Save"

    Badge.view [ Badge.tone Success ] "Shipped"

The attributes are values of an opaque type that belongs to the module. Later
attributes win over earlier ones, so a list can be built from defaults and
overrides (state flags such as `loading`, `failed` and `remote` add up instead).

**Components with state.** A component that has a state of its own (a select that is
open, a table that is sorted, a date field with half-typed text) comes with `State`,
`Msg`, `update` and `view`, and is wired like any child in the Elm Architecture. The
state holds the value too; read it with a function and compare before and after
`update` to react to a change. There are no out-messages. Clicks and other things
that are not changes of the state are plain messages of your own:

    -- model
    { country : Select.State CountryCode } -- Select.init "country"

    -- update
    CountryMsg m ->
        let
            ( country, cmd ) =
                Select.update m model.country
        in
        ( { model | country = country }, Cmd.map CountryMsg cmd )

    -- view
    Select.view CountryMsg
        [ Select.label "Country", Select.options countries ]
        model.country

    -- reading the value
    Select.value model.country -- Maybe CountryCode, the id of the chosen option

**Ids.** The `String` given to `init` is the DOM id of the component and must be
unique on the page: labels, error messages and focus management are built on it,
and the ids inside the component are derived from it (`country-search`,
`country-listbox`). Two components with the same id on one page silently point at
each other's elements, and Elm cannot check that for you. Keep the ids in one
place, as values with a name, so that a page cannot use one twice by accident:

    -- PageIds.elm (or a record at the top of the page module)
    country : String
    country =
        "order-country"

    Select.init PageIds.country

A page that can be on screen twice (two drawers with the same form) needs a
different prefix for each. A text field that is given no `id` takes one from its
`label` (`Customer` becomes `klar-input-customer`), so two fields with the same
label on one page need an `id` each. A column of a [Klar.Table](Klar-Table) is
named with `Table.columnId`, and the same advice holds: name it once.

**Data from a backend.** Components that show data take a [Klar.Remote](Klar-Remote)
(`NotAsked | Loading | Loaded a | Failed Problem | Kept (Kept a)`) and draw the loading skeleton,
the failure with a retry button and the empty state themselves. A screen is correct in every
state without you writing the five cases every time. Data you already have stays on
the screen while it is refreshed (`Remote.refresh`), and when a refresh fails it is
marked "Old data from 14:05" with a retry (`Remote.refreshWith`), in every data
component. The body of a card, dialog or drawer does the same with
[Klar.RemoteView](Klar-RemoteView).

**Forms.** Every input accepts the same field attributes (`label`, `hint`, `error`,
`required` ...) and wraps itself in a [Klar.Field](Klar-Field). Validators in
[Klar.Validate](Klar-Validate) are plain functions. [Klar.Form](Klar-Form) holds a whole
form in one state (declared once with [Klar.Form.Spec](Klar-Form-Spec)): the values, the
rows of a repeating group, the step, what the server refused and whether anything changed.
[Klar.Form.Layout](Klar-Form-Layout) lays out sections, shows an error summary and the state
of the submit, for a form you wire by hand.

**Language.** Built-in text (placeholders, labels read by screen readers, month
names) is English by default and Norwegian Bokmål with `Locale.nb`; see
[Klar.Locale](Klar-Locale). Keep the language in the [Klar.Settings](Klar-Settings) of
the model, with the time zone, the time now and the theme. `AppShell.settings` gives it
to the shell (its text and `lang`); every other component with built-in text takes it
with its `settings` attribute, `X.settings model.settings`, which carries the language,
the zone and today (no component has a `locale` attribute of its own). Your own text
always comes from your application.

**Honest with input.** Nothing changes what the user typed behind their back. A
number outside its range stays in the field with an error; only an explicit action
moves it into range.

**Accessible by design.** Keyboard support and ARIA roles, properties and live
regions are built into every component, and focus never ends up nowhere after an
action. Where a component needs your help (a name for an icon-only button, an `id`
for a field) the documentation says so.


# Styling

The look is one of ten themes, each with a light and a dark mode, chosen in a
[Klar.Settings](Klar-Settings) and drawn by `stylesheetFor` in place of `stylesheet`:

    Klar.stylesheetFor (Settings.default |> Settings.withTheme Theme.ocean |> Settings.withMode Theme.System)

An application writes no CSS of its own. The design tokens (CSS custom properties such as
`--klar-primary`) are listed in [Klar.Theme](Klar-Theme) as a reference, with the vocabulary
components share (`Tone`, `Size`, `Density`).


# The modules

The modules are listed by group in the package's `elm.json` and on its page on
package.elm-lang.org, in the same order.


# The stylesheet

@docs stylesheet, stylesheetFor, css


# Focus

@docs focus, neighbour

-}

import Html exposing (Html)
import Html.Lazy
import Klar.Internal as Internal
import Klar.Internal.Css as Css
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


{-| The stylesheet of the package as an element: render it once, anywhere in your
view (`Browser.document` and `Browser.application` put it in the body). It is a
constant, so Elm skips it when it compares two renderings of the view.

    import Browser
    import Html exposing (Html)
    import Klar

    type alias Model =
        {}

    type Msg
        = NoOp

    view : Model -> Browser.Document Msg
    view model =
        { title = "Orders"
        , body = [ Klar.stylesheet, viewPage model ]
        }

    viewPage : Model -> Html Msg
    viewPage _ =
        Html.text "Orders"

-}
stylesheet : Html msg
stylesheet =
    Html.node "style" [] [ Html.text Css.css ]


{-| The stylesheet with the theme and the mode of the settings: the same element
as `stylesheet` and, after it, the colors of the theme. Use this one when the
application chooses a theme or lets the person choose light or dark.

    Klar.stylesheetFor model.settings

With the default settings it draws exactly what `stylesheet` does. The colors of the
theme are computed once for a theme and a mode, not on every view.

-}
stylesheetFor : Settings -> Html msg
stylesheetFor settings =
    Html.div [ Internal.cls [ "klar-settings" ] ]
        [ stylesheet
        , Html.Lazy.lazy2 Theme.style (Settings.theme settings) (Settings.mode settings)
        ]


{-| The same rules as text. Use it where the ready-made element does not fit: to
give the `<style>` element a `nonce` of your own. Draw `Theme.style` after it for a
theme other than the default.

    Html.node "style" [ Html.Attributes.attribute "nonce" model.nonce ] [ Html.text Klar.css ]

The rules are written for a whole page (the tokens are on `:root`, the reset on
`body`), so they do not work inside a shadow root.

-}
css : String
css =
    Css.css


{-| Moves keyboard focus to the element with this DOM id. The message is sent when it is
done, whether the element was found or not, so use one that changes nothing:

    Klar.focus "order-body" NoOp

It waits one frame, so it also works on an element that the same `update` creates. Use it
where an element that had focus goes away and the component cannot know where focus
should go next: after "Try again" of a region (`RemoteView.id`, `Stat.id`, `Chart.id`,
`Timeline.id`), on a status page that replaced the content (`StatusPage.id`), when a bulk
bar goes away (`BulkBar.id`), after an approval decision (`ApprovalFlow.id`), after a confirmed state-machine
event whose button went away or was disabled (`StateMachine.id`), after a save that replaced
a switch or a checkbox, or on the next tag after one was removed. Dialogs, drawers, the
palette, the shell and the table move focus themselves; never call it to focus the dialog
itself. When a dialog's opener is gone after a confirmed change, batch the dialog's `close`
with `Klar.focus` on the region that replaced it, in any order: a dialog, a drawer or a
popover that closes gives focus back only when focus is not on an element outside it already
([`Modal.close`](Klar-Modal#close)).

-}
focus : String -> msg -> Cmd msg
focus =
    Internal.focus


{-| Picks the element immediately after `target` in `items`, or the element immediately
before it when `target` is last. Returns `Nothing` when `target` is missing or is the
only item. Useful for moving keyboard focus after deleting or dismissing a row.

    Klar.neighbour "b" [ "a", "b", "c" ] -- Just "c"

    Klar.neighbour "c" [ "a", "b", "c" ] -- Just "b"

    Klar.neighbour "a" [ "a" ] -- Nothing

-}
neighbour : a -> List a -> Maybe a
neighbour target items =
    let
        go previous rest =
            case rest of
                [] ->
                    Nothing

                current :: after ->
                    if current == target then
                        case after of
                            next :: _ ->
                                Just next

                            [] ->
                                previous

                    else
                        go (Just current) after
    in
    go Nothing items
