# Klar.CopyField

A read-only text with a Copy button: an invitation link, an API key's id, an order reference that a person pastes somewhere else.

Import: `import Klar.CopyField as CopyField` | Group: Inputs

Types: `Msg`, `State`, `Attribute`

## Signatures

```elm
view : (Msg -> msg) -> List (Attribute msg) -> String -> State -> Html msg

-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State
update : (String -> Cmd Msg) -> Msg -> State -> ( State, Cmd Msg )

-- Attributes
type Attribute msg  -- opaque: no constructors are exposed
label : String -> Attribute msg
labelHidden : Attribute msg
hint : String -> Attribute msg
settings : Settings.Settings -> Attribute msg
```

## Documentation

A read-only text with a Copy button: an invitation link, an API key's id, an order
reference that a person pastes somewhere else.

Use when: the person needs an exact text from the application in their clipboard.
Do not use when: the text is long source or a payload to read (use `Klar.CodeBlock`), or
the person edits it (use `Klar.TextInput`).
Quick path: a port, `init`, `update` with the port, `view` with the text

A browser only lets JavaScript write to the clipboard, and a package has no JavaScript,
so the button copies through a port of the application: declare
`port copyToClipboard : String -> Cmd msg` in a `port module`, give it to `update`, and
subscribe to it with one line of JavaScript:

    import Klar.CopyField as CopyField

    type alias Model =
        { acceptLink : CopyField.State }

    init : Model
    init =
        { acceptLink = CopyField.init "invite-accept-link" }

    -- update
    AcceptLinkMsg inner ->
        let
            ( acceptLink, cmd ) =
                CopyField.update copyToClipboard inner model.acceptLink
        in
        ( { model | acceptLink = acceptLink }, Cmd.map AcceptLinkMsg cmd )

    -- view
    CopyField.view AcceptLinkMsg
        [ CopyField.label "Accept link"
        , CopyField.hint "Send it to the person you invited. It works once."
        , CopyField.settings model.settings
        ]
        invitation.acceptUrl
        model.acceptLink

```js
const app = Elm.Main.init({ node: document.getElementById("app") });
app.ports.copyToClipboard?.subscribe(text => navigator.clipboard?.writeText(text));
```

`navigator.clipboard` exists only on `https://` pages and on `localhost`. The port is
called during the click, so the browser counts it as the person's own action (Elm calls
it in the click handler; if another message of the application was handled in the same
event, a tick later, still within the browser's few seconds of user activation). The
field cannot know whether the browser then wrote the text ("Copied" means the text went
to the port); where it refuses, selecting the text and the browser's own copy still work.

**What the person sees and hears.** The button says "Copy"; after a press it says
"Copied" with a check mark for two seconds, and a live region says "Copied" for screen
readers (on a second press within the two seconds its text changes, so that it can be
read again). The button is described by the field's label ("Copy, Accept link"), so
several copy fields on a page can be told apart. The text itself is in a read-only
input: a mouse press in it while it does not have the focus selects all of it and
focuses it; once it has the focus, the mouse selects as usual (a part, a word). The
browser's own copy (Ctrl+C, Cmd+C, the context menu) works on it with or without the
port, and that copy is announced as "Copied" too. Keyboard: Tab reaches the input (the
browser selects all of it) and then the button; Enter or Space presses it.

The state holds only the feedback (whether "Copied" is showing); the text comes from
your model at every `view`, so a new link needs no setter. The built-in texts ("Copy",
"Copied") follow `settings`.

### `view`

```elm
view : (Msg -> msg) -> List (Attribute msg) -> String -> State -> Html msg
```

Draws the field: the label, the text in a read-only input with the Copy button at
its end, the hint and a live region. The `String` is the text to show and copy, from
your model.

    CopyField.view AcceptLinkMsg
        [ CopyField.label "Accept link", CopyField.settings model.settings ]
        "https://example.com/invitations/7f3a/accept"
        model.acceptLink

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

The state of a copy field: whether "Copied" is showing. Make one with `init`, keep
it in your model and give it to `view` and `update`.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

The messages of a copy field: the Copy button (with the text to copy), a copy by
the browser's own command, a mouse press in the text, its focus and the end of the
"Copied" feedback. `view` wraps them with the function you give it; hand them to
`update`.

### `init`

```elm
init : String -> State
```

A copy field that shows "Copy". The `String` is the DOM id of the input; it must be
unique on the page, because the label and hint point at it.

### `update`

```elm
update : (String -> Cmd Msg) -> Msg -> State -> ( State, Cmd Msg )
```

Moves the field on after one of its messages. The first argument is the
application's port (`port copyToClipboard : String -> Cmd msg`): a press of the button
sends the text through it. Pass the `Cmd` on with `Cmd.map`.

## Attributes

### `Attribute`

```elm
type Attribute msg  -- opaque: no constructors are exposed
```

A setting of a copy field. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.

### `label`

```elm
label : String -> Attribute msg
```

The label shown above the field, and the name screen readers read for the input.
Give every copy field a label, or hide it with `labelHidden`.

### `labelHidden`

```elm
labelHidden : Attribute msg
```

Hides the label from the eye but keeps it for screen readers, for a field whose
purpose is clear from what is around it.

### `hint`

```elm
hint : String -> Attribute msg
```

A short help text under the field, read by screen readers with the input: where
the text goes, how long it is valid.

### `settings`

```elm
settings : Settings.Settings -> Attribute msg
```

The shared settings of the application; the field reads its language from them
("Copy" and "Copied"). The default is English.
