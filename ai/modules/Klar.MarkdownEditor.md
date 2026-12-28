# Klar.MarkdownEditor

A text area for Markdown with a toolbar and a live preview: the editor of a note, a description, a comment, or the instruction to a language model.

Import: `import Klar.MarkdownEditor as MarkdownEditor` | Group: Text and change

Types: `Msg`, `Tool`, `State`, `Attribute`

## Signatures

```elm
-- View
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg

-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State
value : State -> String
setValue : String -> State -> State
focus : State -> Cmd Msg
insert : String -> State -> ( State, Cmd Msg )
update : Msg -> State -> ( State, Cmd Msg )

-- Label, hint and error
type Attribute msg  -- opaque: no constructors are exposed
label : String -> Attribute msg
labelHidden : Attribute msg
hint : String -> Attribute msg
error : String -> Attribute msg
errorMaybe : Maybe String -> Attribute msg
required : Attribute msg
optionalText : String -> Attribute msg

-- The text area
rows : Int -> Attribute msg
placeholder : String -> Attribute msg
maxLength : Int -> Attribute msg
disabled : Bool -> Attribute msg
readOnly : Bool -> Attribute msg
onFocus : msg -> Attribute msg
onBlur : msg -> Attribute msg
onCtrlEnter : msg -> Attribute msg

-- Layout and preview
tabbed : Attribute msg
sideBySide : Attribute msg
preview : List (Markdown.Attribute msg) -> Attribute msg
previewWith : (String -> String) -> Attribute msg
syntaxHelp : Attribute msg
settings : Settings.Settings -> Attribute msg

-- Toolbar
type Tool  -- opaque: no constructors are exposed
toolbar : List Tool -> Attribute msg
bold : Tool
italic : Tool
code : Tool
link : Tool
heading : Tool
quote : Tool
bulletList : Tool
numberedList : Tool
taskList : Tool
separator : Tool
wrapTool : { label : String, icon : Icon.Icon, before : String, after : String } -> Tool
insertTool : { label : String, icon : Icon.Icon, text : String } -> Tool
```

## Documentation

A text area for Markdown with a toolbar and a live preview: the editor of a
note, a description, a comment, or the instruction to a language model.

Use when: the user writes Markdown and should see the result as it is typed.
Do not use when: the text is only shown, use `Klar.Markdown`, or when plain text is enough, use `Klar.TextArea`.
Quick path: `init`, `update`, `view`, `value`

    import Klar.MarkdownEditor as MarkdownEditor

    -- model: description : MarkdownEditor.State
    -- init:  MarkdownEditor.init "order-description"

    -- update
    DescriptionMsg m ->
        let
            ( description, cmd ) =
                MarkdownEditor.update m model.description
        in
        ( { model | description = description }, Cmd.map DescriptionMsg cmd )

    -- view
    MarkdownEditor.view DescriptionMsg
        [ MarkdownEditor.label "Description"
        , MarkdownEditor.hint "Shown on the packing slip."
        , MarkdownEditor.maxLength 2000
        ]
        model.description

The state holds the text: read it with `value` and compare it before and after an
update to react to a change, as with the other inputs; set it from outside with
`setValue`. The text is exactly what the user typed, with line breaks as `\n`.

**Writing and previewing.** On a wide container the text area and the preview are
side by side; on a narrow one there are two tabs, "Write" and "Preview". The
container decides, not the window, so an editor in a narrow column of a wide page
gets tabs. `tabbed` and `sideBySide` fix the layout. The preview is the view of
[Klar.Markdown](Klar.Markdown.md), so everything that is true there is true here: raw
HTML is shown as text, links are checked, images are not loaded unless you say so
with `preview`; the ids of its headings start with the id of the editor and `-md-`, so
that text written in the editor cannot make an element with the id of the label or
the hint of the field, and its headings are two levels down (a `#` is an `h3`), so
that the outline of the page has no `h1` inside a form (see `preview` to change it);
a heading still looks like its level in the text, as in `Markdown.view`.
The preview follows the text as it is typed; for a text of more than
8,000 characters it waits for a pause of a quarter of a second, so typing never
waits for it, and says that it is catching up (`aria-busy`). It is not announced to
screen readers, which would be noise.

The editor needs a width: it is as wide as the place it is in, and in a container that
is as wide as its content (a flex item without a width, an inline block, a table
cell) it falls back to a minimum of 16em. Give such a place a width.

**The toolbar** has bold, italic, code, link, heading, quote, bullet list, numbered
list and task list, unless you choose the tools with `toolbar` (see
[the toolbar](#toolbar)). They act on the selection, or on the lines it touches, and give
the selection back: the text that was selected stays selected, so a button pressed
twice undoes itself. Bold, italic and link also have the keyboard shortcuts
`Ctrl B`, `Ctrl I` and `Ctrl K` (`Cmd` on a Mac), on every keyboard layout (on one
that does not write Latin letters the physical key counts), while their tool is in the
toolbar. Those, and `Ctrl Z`, `Ctrl Y` and
`Ctrl Shift Z` while the text is exactly what the last button left (see below), and
`Ctrl Enter` (`Cmd Enter`) when you give `onCtrlEnter` (the usual key to send a
comment or a reply), are the only keys the text area takes over; every other key is
the browser's, so a plain Enter is always a new line. A key the
text area takes over goes no further: when the application has a shortcut of its own on
`Ctrl K` (a command palette), the cursor in the text gets the link and the palette does
not open as well. To send with `Ctrl Enter`, give the editor `onCtrlEnter SendReply`
rather than a page-level `Klar.Shortcut`.

**What cannot be done in plain Elm, and what is done about it.** A text area has a
selection, and an application cannot read or write it without JavaScript. The editor
reads it from the events of the text area (`selectionStart` and `selectionEnd` of
the event target), which is exact. It writes it by setting the same two properties
of the element when the text is changed by a button, in the same update as the new
text, so the caret is where the change leaves it and does not jump to the end, which
is what a browser does when a script gives a text area a new value. Two things
follow, and both are about the browser, not about this module:

  - Setting the text from a script makes the browser forget the undo history of the
    text area. The editor keeps the last 20 changes of the buttons and undoes them
    with `Ctrl Z` (and redoes them with `Ctrl Y` or `Ctrl Shift Z`) while the text is
    as that change left it. After typing, `Ctrl Z` is the browser's again, and when
    it has undone the typing it reaches the editor's changes again.
  - The scroll position of a long text after a button is the browser's choice.
  - A text area that is made again (the editor was left out of the view and put back)
    is given the selection of the last button change once, clamped to the text. The
    property cannot be taken away: Elm would write `null`, which for a selection is 0.

**The text is the user's.** The editor changes it only for a button, a shortcut
or an `insert` of the application, and never by itself. `maxLength` does not cut anything off: the counter turns red
and shows by how much, an error says that the text is longer than the limit, and the
browser's `maxlength` is not set, because that would cut off a pasted text without a
word. Check `String.length (MarkdownEditor.value state)` before you save. Screen
readers hear the limit when the text comes close to it and when it goes over, once
each time, not at every key.

**Text chosen at run time.** A tool of the toolbar writes a fixed text. A text the
application picks while it runs (a reply macro, a link to an article, a mention
chosen from a list of people) goes in with `insert`, at the caret or in place of the
selection, undoable with `Ctrl Z`. Let the user choose it in a
[Klar.Menu](Klar.Menu.md) beside the editor or a [Klar.CommandPalette](Klar.CommandPalette.md),
and call `insert` in the branch of the message the choice sends:

    -- view, beside the editor
    Menu.view MacroMenuMsg
        [ Menu.label "Insert macro"
        , Menu.items (List.map (\macro -> Menu.item macro.name (PickedMacro macro.text)) model.macros)
        ]
        model.macroMenu

    -- update
    PickedMacro text ->
        let
            ( reply, cmd ) =
                MarkdownEditor.insert text model.reply
        in
        ( { model | reply = reply }, Cmd.map ReplyMsg cmd )

The text goes where the caret was when the editor lost the focus to the menu, and
the focus and the caret come back to the text area after it; that focus wins over
any other move of the focus in the same update (see `insert`). A palette opened with
`Ctrl K` cannot be opened from inside the text, where `Ctrl K` is the link: open it
from a button or another key. A mention is inserted
as the text you choose (`"@ada "`, `"[Ada Lovelace](/people/12) "`); the editor does
not watch for an `@` typed in the text.

The accessible name of the text area is its label; the preview is a group named
"Preview" and takes the Tab key, so that it can be scrolled. All built-in text comes
in English and Norwegian Bokmål (`settings`).

## View

### `view`

```elm
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
```

The editor: a label, a toolbar, the text area and the preview, a hint and an
error. The first argument wraps the editor's messages in your own type.

    MarkdownEditor.view DescriptionMsg [ MarkdownEditor.label "Description" ] model.description

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

What the editor remembers: the text, where its selection is, the parsed text for
the preview, the last changes of the buttons (for `Ctrl Z`) and which tab is shown
when the layout has tabs. Make one with `init`, keep it in your model and give it to
`view` and `update`.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

What happens in the editor: the text changes, the selection moves, a button or
a shortcut is used, a pause ends, a tab is chosen. Wrap it in a constructor of your
own message type, give that constructor to `view` and hand the messages you get back
to `update`.

### `init`

```elm
init : String -> State
```

An editor with no text. The `String` is the DOM id of the text area and the
prefix of the ids of the parts around it: it must be unique on the page.

    MarkdownEditor.init "order-description"

### `value`

```elm
value : State -> String
```

The text. This is what the user typed, with line breaks as `\n`.

### `setValue`

```elm
setValue : String -> State -> State
```

Replaces the text, for example with the one that was saved, or empty after a
save. The caret goes to the end, as in any text area, and the changes that `Ctrl Z`
could undo are forgotten. Line breaks written as `\r\n` or `\r` become `\n`, because a
text area cannot hold them.

### `focus`

```elm
focus : State -> Cmd Msg
```

Moves the keyboard focus to the text area, for example when a dialog with the
editor opens. When the editor has tabs and the Preview tab is shown, the Write tab
is shown first, because a text area that is not shown cannot take the focus. Map the
command with your message constructor.

### `insert`

```elm
insert : String -> State -> ( State, Cmd Msg )
```

Puts a text chosen while the application runs in place of the selection of the
text area, as pasting it would, with the caret after it and the focus back in the
text area: a reply macro, a link to an article, a mention picked from a list. When
nothing is selected the text goes in at the caret; when the text area has never had
the focus, at the end of the text, where `setValue` and `init` leave the caret.

The selection is the last one the text area reported: it is read at every key, click
and selection, and when the text area loses the focus, so a menu, a command palette
or a dialog that takes the focus to pick the text still puts it where the caret was.
The change is undone with `Ctrl Z` and redone with `Ctrl Y`, like a button of the
toolbar. Line breaks written as `\r\n` or `\r` become `\n`. An empty text is no
change at all: no tab, no focus, no command. When the editor has tabs and the
Preview tab is shown, the Write tab is shown first. The editor does not check
`disabled` or `readOnly` (they are attributes of the view): do not call it for an
editor that is either. Map the command with your message constructor.

**The focus.** `insert` takes the focus for the text area a frame later than
anything else in the same update, so that it comes back to the text also when the
[Klar.Menu](Klar.Menu.md) that was picked from gives the focus to its own button as it
closes. It therefore wins over every other move of the focus in that update:

  - Call it only in the branch of a choice the user just made, never for a text that
    arrives by itself (a reply from the server, a timer): it would take the focus from
    wherever the user is.
  - A choice that also opens a dialog or a drawer, or moves the focus with
    `Klar.focus`, must not open it in the same update: insert the text, and open the
    dialog from a later message.
  - With a menu, the text area loses the focus to the menu button for a frame before
    it gets it back, so `onBlur` and `onFocus` are sent once more.

The update branch of the choice:

    PickedMacro text ->
        let
            ( reply, cmd ) =
                MarkdownEditor.insert text model.reply
        in
        ( { model | reply = reply }, Cmd.map ReplyMsg cmd )

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Handles the messages of the editor. The `Cmd` gives the keyboard focus back to
the text area after a button, waits for the pause of a long text, and moves the focus
of the tabs, so map it with your message constructor.

## Label, hint and error

### `Attribute`

```elm
type Attribute msg  -- opaque: no constructors are exposed
```

A setting of the editor. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.

### `label`

```elm
label : String -> Attribute msg
```

The label above the editor. Clicking it focuses the text area and screen readers
read it as the name of the text area. Give every editor a label, or hide it with
`labelHidden`.

### `labelHidden`

```elm
labelHidden : Attribute msg
```

Hides the `label` visually but keeps it for screen readers.

### `hint`

```elm
hint : String -> Attribute msg
```

Help text under the editor, for example what the text is for. Screen readers read
it together with the label.

### `error`

```elm
error : String -> Attribute msg
```

Shows an error message under the editor and marks it invalid. Screen readers
read the message with the editor (`aria-describedby`); it is not announced on its own. An editor with a `maxLength` shows its own
error when the text is too long, unless you give one. To show an error only
sometimes, use `errorMaybe`.

### `errorMaybe`

```elm
errorMaybe : Maybe String -> Attribute msg
```

Like `error`, but takes a `Maybe`: `Just message` shows the message and `Nothing`
shows none.

### `required`

```elm
required : Attribute msg
```

Marks the field as required: an asterisk after the label and `aria-required` on
the text area. This checks nothing: look at the text yourself and show an `error`.

### `optionalText`

```elm
optionalText : String -> Attribute msg
```

Text such as `"(optional)"` after the label of a field that is not `required`.
By default nothing is shown.

## The text area

### `rows`

```elm
rows : Int -> Attribute msg
```

The height of the text area and of the preview, in lines of text. Default 12,
and never less than 3. The text scrolls inside the editor, so the page does not
change height as the text grows.

### `placeholder`

```elm
placeholder : String -> Attribute msg
```

Text shown in the empty text area, for example an example of what to write. It is
not a substitute for the `label`. Default: none.

### `maxLength`

```elm
maxLength : Int -> Attribute msg
```

Shows a counter such as `120/2000` under the editor at the end of the line with
the hint. It turns amber when the limit is near, and red when the text is longer,
with the error "The text is longer than 2000 characters." (unless you give an error of
your own). Nothing is cut off, and the user can still type and paste: a limit that
silently loses a pasted text is not honest. Check the length before you save.

### `disabled`

```elm
disabled : Bool -> Attribute msg
```

While `True` the editor is dimmed and cannot be focused or changed. Default
`False`. The preview still shows the text.

### `readOnly`

```elm
readOnly : Bool -> Attribute msg
```

While `True` the user can focus the text, select it and read the preview, but
the text cannot be changed and the toolbar is off. Default `False`.

### `onFocus`

```elm
onFocus : msg -> Attribute msg
```

Sends this message when the text area gets the focus.

### `onBlur`

```elm
onBlur : msg -> Attribute msg
```

Sends this message when the text area loses the focus: a good moment to check
the text, so that an error does not appear while the user is still typing.

A field that is taken off the page while it has the focus sends nothing: save what is typed
from `onInput`, or when the page changes.

### `onCtrlEnter`

```elm
onCtrlEnter : msg -> Attribute msg
```

Sends this message when the user presses Ctrl+Enter (Cmd+Enter on a Mac) in
the text area, the usual key to send a comment or a reply. The key press is
cancelled and goes no further, so no new line is added and a page-level
`Klar.Shortcut` or a `keydown` handler higher up on the same keys does not fire as well; a plain Enter (and
Shift+Enter) still adds a new line, and the Enter that confirms a word in an
input method sends nothing. The toolbar shortcuts and undo keep working beside it.
The message carries nothing: read the text with `value`. Default: none. The same
attribute as `TextArea.onCtrlEnter`.

    MarkdownEditor.view ReplyMsg
        [ MarkdownEditor.label "Reply"
        , MarkdownEditor.onCtrlEnter SendReply
        ]
        model.reply

## Layout and preview

### `tabbed`

```elm
tabbed : Attribute msg
```

Always two tabs, "Write" and "Preview", also when the container is wide. Use it
for a narrow place that is not narrow enough for the editor to notice, or when you
want one thing at a time. Without it and without `sideBySide` the layout follows the
width of the container: tabs below 40em, side by side above.

### `sideBySide`

```elm
sideBySide : Attribute msg
```

Always the text area and the preview side by side, also in a narrow container.

### `preview`

```elm
preview : List (Markdown.Attribute msg) -> Attribute msg
```

Attributes for the preview, which is a [Klar.Markdown](Klar.Markdown.md) view:
`Markdown.images`, `Markdown.imagesFrom`, `Markdown.headingOffset` and the others.
The `settings` and the `idPrefix` of the preview are the editor's own, and its headings
are moved down two levels (`Markdown.headingOffset 2`: a `#` is an `h3`), because the
preview is part of a form on a page that has headings of its own. A `Markdown.settings`,
`Markdown.idPrefix` or `Markdown.headingOffset` in this list wins over them. The
offset changes only the elements, not the look (a heading is drawn by its level in the
text), so the preview looks like the result at any offset. Define
the list once (a constant) and the preview is not redrawn while the text waits for its
pause.

    MarkdownEditor.preview [ Markdown.imagesFrom hosts ]

### `previewWith`

```elm
previewWith : (String -> String) -> Attribute msg
```

Changes the text before the preview shows it, so that the preview can show what
the text will become: the `{{tenant}}` of a mail template as a sample name. Only the
preview changes; `value` and the text area keep what the user typed. The function
gets the whole text and is applied when the preview reads the text (at once for a
short text, after the pause for a long one, as without it), so keep it cheap and
pure, and define it once (a top-level function, not a lambda in `view`) so that the
preview is not parsed again on every redraw.

    sample : String -> String
    sample text =
        text
            |> String.replace "{{tenant}}" "Acme Ltd"
            |> String.replace "{{amount}}" "1,200.00"

    MarkdownEditor.view TemplateMsg [ MarkdownEditor.label "Mail", MarkdownEditor.previewWith sample ] model.template

### `syntaxHelp`

```elm
syntaxHelp : Attribute msg
```

A line under the editor, "Markdown is supported", that opens a short list of the
syntax. Off by default.

### `settings`

```elm
settings : Settings.Settings -> Attribute msg
```

The settings of the application (`Klar.Settings`), which give the language of the built-in text: the buttons, the tabs, the preview, the count
and the error of the limit. Default `Locale.default`, which is English. Texts you
give yourself are shown as they are.

## Toolbar

The toolbar is yours to choose: which tools, in what order, and where the separators
go. Without `toolbar` the editor has all the built-in tools (`toolbar` lists them).
An editor for the messages of an order, with two tools of the application:

    MarkdownEditor.toolbar
        [ MarkdownEditor.bold
        , MarkdownEditor.italic
        , MarkdownEditor.link
        , MarkdownEditor.separator
        , MarkdownEditor.bulletList
        , MarkdownEditor.separator
        , MarkdownEditor.insertTool { label = "Customer name", icon = Icon.user, text = "{{customer.name}}" }
        , MarkdownEditor.wrapTool { label = "Placeholder", icon = Icon.braces, before = "{{", after = "}}" }
        ]

A tool of your own is data, not a function: `wrapTool` puts two strings around the
selection (and takes them off again, as bold does), `insertTool` puts a text in place
of the selection. Both are undone with `Ctrl Z` like the built-in tools. Every tool is
an icon button with a name for screen readers and a tooltip: the built-in tools name
themselves in the language of `settings`, yours bring their `label`. The buttons are
reached with Tab, one after the other, as in [Klar.Toolbar](Klar.Toolbar.md).

### `Tool`

```elm
type Tool  -- opaque: no constructors are exposed
```

A button of the toolbar, or a `separator` between groups of them. Make them with
the functions below and give a list to `toolbar`. The set of built-in tools may grow.

### `toolbar`

```elm
toolbar : List Tool -> Attribute msg
```

The tools of the toolbar, in this order. A `separator` starts a new group; one at
the start or the end, or two in a row, draw nothing. `toolbar []` leaves the toolbar
out: on a narrow editor the tabs "Write" and "Preview" are still there, on a wide one
the bar goes away. A built-in tool with a keyboard shortcut (`bold`, `italic`, `link`)
has its shortcut only while it is in the toolbar, so the keys of an editor without
bold are the browser's. Default: all the built-in tools, as

    MarkdownEditor.toolbar
        [ MarkdownEditor.bold
        , MarkdownEditor.italic
        , MarkdownEditor.code
        , MarkdownEditor.link
        , MarkdownEditor.separator
        , MarkdownEditor.heading
        , MarkdownEditor.quote
        , MarkdownEditor.separator
        , MarkdownEditor.bulletList
        , MarkdownEditor.numberedList
        , MarkdownEditor.taskList
        ]

### `bold`

```elm
bold : Tool
```

Bold, `**text**`, also with `Ctrl B` (`Cmd B` on a Mac). Pressed again on the
bold text, it takes the marks off.

### `italic`

```elm
italic : Tool
```

Italic, `*text*`, also with `Ctrl I` (`Cmd I`). A toggle, like `bold`.

### `code`

```elm
code : Tool
```

Code in a line, `` `text` ``. A toggle, like `bold`.

### `link`

```elm
link : Tool
```

A link, `[text](https://)`, also with `Ctrl K` (`Cmd K`). The selected words
become the words of the link and the address is selected, to be typed over; a
selected address becomes the address. On a whole link that is selected it takes the
link out and leaves its words.

### `heading`

```elm
heading : Tool
```

A heading on the lines of the selection: `##`, then `###`, `####` and none again.

### `quote`

```elm
quote : Tool
```

A quote, `>` in front of the lines of the selection. A toggle.

### `bulletList`

```elm
bulletList : Tool
```

A bulleted list, `-` in front of the lines of the selection. A toggle; it takes
the place of another kind of list marker.

### `numberedList`

```elm
numberedList : Tool
```

A numbered list, `1.`, `2.` ... in front of the lines of the selection. A toggle.

### `taskList`

```elm
taskList : Tool
```

A task list, `- [ ]` in front of the lines of the selection. A toggle.

### `separator`

```elm
separator : Tool
```

A line between two groups of tools.

### `wrapTool`

```elm
wrapTool : { label : String, icon : Icon.Icon, before : String, after : String } -> Tool
```

A tool of your own that puts `before` and `after` around the selection: a template
variable, a shortcode, a mark of a Markdown dialect the built-in tools do not know.
Pressed again on the same text, it takes them off, as `bold` does; at a caret it puts
in the empty pair with the caret between. Unlike `bold` the pair goes around the whole
selection, also over several lines. With one side empty (`before = "@", after = ""`)
it is a toggle only for a mark inside the selection: an `@` the user typed in front of
the caret is left alone, and a new one goes in.

The `label` is required: it is the name of the button for screen readers and its
tooltip, in the language of the page. An empty label is replaced by the marks
(`{{…}}`), so the button is never without a name, but that name says little.

    MarkdownEditor.wrapTool { label = "Placeholder", icon = Icon.braces, before = "{{", after = "}}" }

### `insertTool`

```elm
insertTool : { label : String, icon : Icon.Icon, text : String } -> Tool
```

A tool of your own that puts a text in place of the selection, as pasting it
would, with the caret after it: a template variable, a signature, a block to fill in.
The `label` is required: it is the name of the button for screen readers and its
tooltip. An empty label is replaced by the text (its first 40 characters), so the
button is never without a name.

    MarkdownEditor.insertTool { label = "Order number", icon = Icon.hash, text = "{{order.number}}" }
