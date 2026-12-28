# Klar.ShowMore

Long content cut to a few lines, with a "Show more" button that shows the rest in place: a long product description, the body of a comment, the notes on an order.

Import: `import Klar.ShowMore as ShowMore` | Group: Data display

Types: `Msg`, `State`, `Attribute`

## Signatures

```elm
-- View
view : (Msg -> msg) -> List Attribute -> State -> List (Html msg) -> Html msg

-- Attributes
type Attribute  -- opaque: no constructors are exposed
lines : Int -> Attribute
maxHeight : Int -> Attribute
moreLabel : String -> Attribute
lessLabel : String -> Attribute
settings : Settings.Settings -> Attribute

-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State
update : Msg -> State -> ( State, Cmd Msg )
measure : State -> Cmd Msg

-- Reading and setting
isExpanded : State -> Bool
setExpanded : Bool -> State -> State
```

## Documentation

Long content cut to a few lines, with a "Show more" button that shows the rest in
place: a long product description, the body of a comment, the notes on an order.

Use when: one block of long text or content should take little room until the user asks for the rest.
Do not use when: the content is several sections with headings of their own (use `Klar.Accordion`), or a single line that may be cut with an ellipsis (use `Klar.Text.truncated`).
Quick path: `init`, `update`, `view`, `measure`

    import Browser.Events
    import Klar.ShowMore as ShowMore
    import Klar.Text as Text

    -- model: notes : ShowMore.State
    -- init:  notes = ShowMore.init "order-notes"
    -- update
    NotesMsg m ->
        let
            ( notes, cmd ) =
                ShowMore.update m model.notes
        in
        ( { model | notes = notes }, Cmd.map NotesMsg cmd )

    -- the window changed size: the text may wrap to more or fewer lines
    Resized ->
        ( model, Cmd.map NotesMsg (ShowMore.measure model.notes) )

    -- subscriptions
    Browser.Events.onResize (\_ _ -> Resized)

    -- view
    ShowMore.view NotesMsg
        [ ShowMore.lines 3, ShowMore.settings model.settings ]
        model.notes
        [ Text.paragraph order.notes ]

The content is cut to `lines` lines (4 by default) or to a `maxHeight` in pixels, and
fades out at the cut edge. The button under it, "Show more" and "Show less" (in the
language of `settings`, or your own `moreLabel` and `lessLabel`), only appears when the
content is taller than that.

**Measuring.** Whether the content is taller is read from the page. The block measures
itself when it is put in the page (also when it was in a hidden tab and becomes
visible), so a block that is drawn needs nothing more. Run `measure` yourself when the
content of a block that stays in the page changes (a text that was loaded or edited)
and when the width it has may change (a window resize, as above, or a side panel that
opens). Until a measurement comes back the button is shown, and content that was
measured to fit is not cut at all, so a missed measurement never hides content without
a button. A click on the button measures again by itself. When the block shows another
record (another order), give it a new `init`, so the new content starts closed instead
of inheriting the open state of the last one.

**Accessibility.** The whole content is always in the page; it is only cut from view. So
screen readers read all of it, and the find-in-page of the browser finds text in the cut
part. When find-in-page or the Tab key reaches something in the cut part, the content
opens by itself, so what is found or focused is never hidden. The button has
`aria-expanded` and `aria-controls` (the content, whose id is the id of the state), and
keeps the focus when it is pressed. After "Show less" the button is scrolled back into
view, also inside a scrolling panel, a drawer or a dialog. If a measurement shows that
the content fits after all while the button has the focus, the button goes away and the
focus moves to the content. Nothing moves or animates.

## View

### `view`

```elm
view : (Msg -> msg) -> List Attribute -> State -> List (Html msg) -> Html msg
```

The block: the content, cut while the block is closed, and the button under it
when the content is taller than the cut. The first argument wraps the block's `Msg` in
your own message type.

    ShowMore.view NotesMsg [ ShowMore.settings model.settings ] model.notes [ Text.paragraph notes ]

## Attributes

### `Attribute`

```elm
type Attribute  -- opaque: no constructors are exposed
```

A setting of the block. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.

### `lines`

```elm
lines : Int -> Attribute
```

Cut the content after this many lines. The default is 4, the smallest value 1. A
line is the line height of the block itself (the text style around it), not of the
text inside: a heading, a larger font or a picture in the content takes more room than
one line, so use `maxHeight` for such content.

### `maxHeight`

```elm
maxHeight : Int -> Attribute
```

Cut the content at this height in pixels instead of after a number of lines, for
content that is not plain text (a list, pictures, a table). The smallest value is 1.

### `moreLabel`

```elm
moreLabel : String -> Attribute
```

The text of the button while the block is closed, instead of "Show more". Say what
opens when it helps: "Show all notes".

### `lessLabel`

```elm
lessLabel : String -> Attribute
```

The text of the button while the block is open, instead of "Show less".

### `settings`

```elm
settings : Settings.Settings -> Attribute
```

The settings of the application (`Klar.Settings`): the language of the button,
"Show more" and "Show less" ("Vis mer", "Vis mindre"). English by default, see
[Klar.Locale](Klar.Locale.md).

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

The state of one cut block: its DOM id, whether it is open, whether the content was
measured to be taller than the cut, and whether its button has the focus. Keep one in
your model for each block.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

The messages of the block: the button was pressed or focused, the block was put in
the page, the content was measured, or something in the cut part was found or focused.
Wrap it in a constructor of your own (`NotesMsg ShowMore.Msg`), pass that to `view`, and
hand the messages to `update`.

### `init`

```elm
init : String -> State
```

A closed block, not measured yet; it measures itself when it is drawn. The `String`
is the DOM id of the content, unique on the page; the button is `id ++ "-toggle"`.

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Opens and closes the block and keeps what a measurement found. The `Cmd` measures
the block when it is put in the page and again after a toggle, scrolls the button back
into view after "Show less", moves the focus to the content when the focused button goes
away, and opens the block (one frame later) when find-in-page or the focus reached its
cut part; map it with your message constructor.

### `measure`

```elm
measure : State -> Cmd Msg
```

Reads from the page whether the content is taller than the cut, which decides
whether the button is shown. It waits one frame, so it works in the same `update` that
changes the content. The block measures itself when it is put in the page; run this when
the content of a block that stays in the page changes and when its width may change
(see the module documentation). A block that is not in the page is left as it is.

## Reading and setting

### `isExpanded`

```elm
isExpanded : State -> Bool
```

Whether the block is open.

### `setExpanded`

```elm
setExpanded : Bool -> State -> State
```

Opens (`True`) or closes (`False`) the block from the application, for instance to
open it when a search matched a word in it.
