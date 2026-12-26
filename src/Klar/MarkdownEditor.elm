module Klar.MarkdownEditor exposing
    ( view
    , State, init, value, setValue, focus, insert, Msg, update
    , Attribute, label, labelHidden, hint, error, errorMaybe, required, optionalText
    , rows, placeholder, maxLength, disabled, readOnly, onFocus, onBlur, onCtrlEnter
    , tabbed, sideBySide, preview, previewWith, syntaxHelp, settings
    , toolbar, Tool, bold, italic, code, link, heading, quote, bulletList, numberedList, taskList, separator
    , wrapTool, insertTool
    )

{-| A text area for Markdown with a toolbar and a live preview: the editor of a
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
[Klar.Markdown](Klar-Markdown), so everything that is true there is true here: raw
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
[Klar.Menu](Klar-Menu) beside the editor or a [Klar.CommandPalette](Klar-CommandPalette),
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


# View

@docs view


# State

@docs State, init, value, setValue, focus, insert, Msg, update


# Label, hint and error

@docs Attribute, label, labelHidden, hint, error, errorMaybe, required, optionalText


# The text area

@docs rows, placeholder, maxLength, disabled, readOnly, onFocus, onBlur, onCtrlEnter


# Layout and preview

@docs tabbed, sideBySide, preview, previewWith, syntaxHelp, settings


# Toolbar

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
reached with Tab, one after the other, as in [Klar.Toolbar](Klar-Toolbar).

@docs toolbar, Tool, bold, italic, code, link, heading, quote, bulletList, numberedList, taskList, separator
@docs wrapTool, insertTool

-}

import Browser.Dom as Dom
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Lazy as Lazy
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Field as Field
import Klar.Field.Config as FieldConfig
import Klar.Icon as Icon exposing (Icon)
import Klar.Icon.Editor as EditorIcon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Locale as Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.MarkdownEditor.Edit as Edit exposing (Action(..), Selection)
import Klar.Settings as Settings exposing (Settings)
import Klar.Tabs as Tabs
import Klar.Toolbar as Toolbar
import Process
import Task



-- STATE


{-| What the editor remembers: the text, where its selection is, the parsed text for
the preview, the last changes of the buttons (for `Ctrl Z`) and which tab is shown
when the layout has tabs. Make one with `init`, keep it in your model and give it to
`view` and `update`.
-}
type State
    = State
        { id : String
        , value : String
        , selection : Selection
        , document : Markdown.Document

        -- The text the preview of `previewWith` shows: the value, as of the last parse.
        , shown : String
        , stale : Bool
        , ticket : Int
        , restore : Maybe Restore
        , history : History
        , tabs : Tabs.State String
        }


{-| The selection that the text area is told to show, and a flip that makes the
same selection a new value for the browser every time (see `restoreAttributes`).
-}
type alias Restore =
    { selection : Selection
    , flip : Bool
    }


type alias Entry =
    { before : Edit.Edit
    , after : Edit.Edit
    }


type alias History =
    { past : List Entry
    , future : List Entry
    }


{-| A text of this many characters or fewer is parsed for the preview at every key
press; a longer one after a pause.
-}
immediateLimit : Int
immediateLimit =
    8000


{-| The most changes of the buttons that can be undone.
-}
historyLimit : Int
historyLimit =
    20


{-| An editor with no text. The `String` is the DOM id of the text area and the
prefix of the ids of the parts around it: it must be unique on the page.

    MarkdownEditor.init "order-description"

-}
init : String -> State
init id =
    State
        { id = id
        , value = ""
        , selection = { start = 0, end = 0 }
        , document = Markdown.parse ""
        , shown = ""
        , stale = False
        , ticket = 0
        , restore = Nothing
        , history = { past = [], future = [] }
        , tabs = Tabs.init (id ++ "-tabs") "write"
        }


{-| The text. This is what the user typed, with line breaks as `\n`.
-}
value : State -> String
value (State state) =
    state.value


{-| Replaces the text, for example with the one that was saved, or empty after a
save. The caret goes to the end, as in any text area, and the changes that `Ctrl Z`
could undo are forgotten. Line breaks written as `\r\n` or `\r` become `\n`, because a
text area cannot hold them.
-}
setValue : String -> State -> State
setValue text (State state) =
    let
        normal =
            lineBreaks text
    in
    State
        { state
            | value = normal
            , selection = { start = String.length normal, end = String.length normal }
            , document = Markdown.parse normal
            , shown = normal
            , stale = False
            , history = { past = [], future = [] }
        }


{-| Moves the keyboard focus to the text area, for example when a dialog with the
editor opens. When the editor has tabs and the Preview tab is shown, the Write tab
is shown first, because a text area that is not shown cannot take the focus. Map the
command with your message constructor.
-}
focus : State -> Cmd Msg
focus _ =
    Task.perform (\_ -> Focus) (Task.succeed ())


{-| Puts a text chosen while the application runs in place of the selection of the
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
[Klar.Menu](Klar-Menu) that was picked from gives the focus to its own button as it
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

-}
insert : String -> State -> ( State, Cmd Msg )
insert text (State state) =
    if text == "" then
        ( State state, Cmd.none )

    else
        let
            ( next, cmd ) =
                act { linkText = "" }
                    (Insert (lineBreaks text))
                    state.selection
                    { state | tabs = Tabs.setActive "write" state.tabs }
        in
        ( next, Cmd.batch [ cmd, focusLater state.id ] )


{-| Focuses the text area one frame after `Internal.focus` does (the first
`Dom.focus` of the chain repeats the one of `replace`; the second is the one that
counts). `Klar.Menu` sends the message of an item before its own `Close`, which
gives the focus to the menu button in the next frame, after the focus of `replace`;
a second focus a frame later is the last word. `Klar.CommandPalette` closes before
the message of its item, so there the first focus is enough.
-}
focusLater : String -> Cmd Msg
focusLater id =
    Dom.focus id
        |> Task.andThen (\_ -> Dom.focus id)
        |> Task.attempt (\_ -> Noop)



-- MESSAGES AND UPDATE


type alias Reading =
    { value : String
    , selection : Selection
    }


{-| What happens in the editor: the text changes, the selection moves, a button or
a shortcut is used, a pause ends, a tab is chosen. Wrap it in a constructor of your
own message type, give that constructor to `view` and hand the messages you get back
to `update`.
-}
type Msg
    = Changed String Selection
    | Moved String Selection
    | Acted Edit.Placeholders Action (Maybe Reading)
    | Shortcut Edit.Placeholders Action Reading
    | Undo
    | Redo
    | Settled Int
    | TabsMsg (Tabs.Msg String)
    | Focus
    | Noop


{-| Handles the messages of the editor. The `Cmd` gives the keyboard focus back to
the text area after a button, waits for the pause of a long text, and moves the focus
of the tabs, so map it with your message constructor.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    case msg of
        Changed text selection ->
            -- typing ends what could be redone
            { state | value = text, selection = selection, history = { past = state.history.past, future = [] } }
                |> refreshPreview

        Moved text selection ->
            -- the text of the event is the text of the text area; when the browser has not
            -- caught up with a change that was just made, its selection is not ours
            if text == state.value then
                ( State { state | selection = selection }, Cmd.none )

            else
                ( State state, Cmd.none )

        Acted placeholders action reading ->
            act placeholders action (selectionOf state.value state.selection reading) state

        Shortcut placeholders action reading ->
            act placeholders action (selectionOf state.value state.selection (Just reading)) state

        Undo ->
            case state.history.past of
                entry :: older ->
                    if state.value == entry.after.text then
                        replace entry.before { state | history = { past = older, future = entry :: state.history.future } }

                    else
                        ( State state, Cmd.none )

                [] ->
                    ( State state, Cmd.none )

        Redo ->
            case state.history.future of
                entry :: newer ->
                    if state.value == entry.before.text then
                        replace entry.after { state | history = { past = entry :: state.history.past, future = newer } }

                    else
                        ( State state, Cmd.none )

                [] ->
                    ( State state, Cmd.none )

        Settled ticket ->
            if ticket == state.ticket && state.stale then
                ( State { state | document = Markdown.parse state.value, shown = state.value, stale = False }, Cmd.none )

            else
                ( State state, Cmd.none )

        TabsMsg tabsMsg ->
            let
                ( tabs, cmd ) =
                    Tabs.update tabsMsg state.tabs
            in
            ( State { state | tabs = tabs }, Cmd.map TabsMsg cmd )

        Focus ->
            ( State { state | tabs = Tabs.setActive "write" state.tabs }, Internal.focus state.id Noop )

        Noop ->
            ( State state, Cmd.none )


type alias Fields =
    { id : String
    , value : String
    , selection : Selection
    , document : Markdown.Document
    , shown : String
    , stale : Bool
    , ticket : Int
    , restore : Maybe Restore
    , history : History
    , tabs : Tabs.State String
    }


{-| The selection a change starts from: the one the text area had when the button
was pressed, when it had the focus (the page can say), otherwise the last one seen.
-}
selectionOf : String -> Selection -> Maybe Reading -> Selection
selectionOf text remembered reading =
    case reading of
        Just read ->
            if read.value == text then
                read.selection

            else
                remembered

        Nothing ->
            remembered


act : Edit.Placeholders -> Action -> Selection -> Fields -> ( State, Cmd Msg )
act placeholders action selection state =
    let
        before =
            { text = state.value, selection = Edit.clampSelection state.value selection }

        after =
            Edit.apply placeholders action before
    in
    if after == before then
        ( State { state | selection = after.selection }, Internal.focus state.id Noop )

    else
        replace after
            { state
                | history =
                    { past = { before = before, after = after } :: List.take (historyLimit - 1) state.history.past
                    , future = []
                    }
            }


{-| Puts a text and a selection in the text area.
-}
replace : Edit.Edit -> Fields -> ( State, Cmd Msg )
replace edit state =
    let
        flip =
            case state.restore of
                Just restore ->
                    not restore.flip

                Nothing ->
                    False

        ( State next, cmd ) =
            refreshPreview
                { state
                    | value = edit.text
                    , selection = edit.selection
                    , restore = Just { selection = edit.selection, flip = flip }
                }
    in
    ( State next, Cmd.batch [ cmd, Internal.focus state.id Noop ] )


{-| Reads the text again for the preview: at once when it is short, after a pause
when it is long, so that typing never waits for the parser.
-}
refreshPreview : Fields -> ( State, Cmd Msg )
refreshPreview state =
    if String.length state.value <= immediateLimit then
        ( State { state | document = Markdown.parse state.value, shown = state.value, stale = False }, Cmd.none )

    else
        let
            ticket =
                state.ticket + 1
        in
        ( State { state | stale = True, ticket = ticket }
        , Process.sleep 250 |> Task.perform (\_ -> Settled ticket)
        )



-- ATTRIBUTES


{-| A setting of the editor. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type Layout
    = ResponsiveLayout
    | TabsLayout
    | SideBySideLayout


type alias Config msg =
    { field : Field.Config
    , placeholder : String
    , rows : Int
    , maxLength : Maybe Int
    , disabled : Bool
    , readOnly : Bool
    , onFocus : Maybe msg
    , onBlur : Maybe msg
    , onCtrlEnter : Maybe msg
    , layout : Layout
    , preview : List (Markdown.Attribute msg)
    , previewText : Maybe (String -> String)
    , syntaxHelp : Bool
    , tools : List Tool
    , locale : Locale
    }


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { field = Field.empty
        , placeholder = ""
        , rows = 12
        , maxLength = Nothing
        , disabled = False
        , readOnly = False
        , onFocus = Nothing
        , onBlur = Nothing
        , onCtrlEnter = Nothing
        , layout = ResponsiveLayout
        , preview = []
        , previewText = Nothing
        , syntaxHelp = False
        , tools = defaultTools
        , locale = Locale.default
        }
        attributes


updateField : (Field.Config -> Field.Config) -> Attribute msg
updateField change =
    Attribute (\config -> { config | field = change config.field })


{-| The label above the editor. Clicking it focuses the text area and screen readers
read it as the name of the text area. Give every editor a label, or hide it with
`labelHidden`.
-}
label : String -> Attribute msg
label text =
    updateField (Field.setLabel text)


{-| Hides the `label` visually but keeps it for screen readers.
-}
labelHidden : Attribute msg
labelHidden =
    updateField Field.setLabelHidden


{-| Help text under the editor, for example what the text is for. Screen readers read
it together with the label.
-}
hint : String -> Attribute msg
hint text =
    updateField (Field.setHint text)


{-| Shows an error message under the editor and marks it invalid. Screen readers
read the message with the editor (`aria-describedby`); it is not announced on its own. An editor with a `maxLength` shows its own
error when the text is too long, unless you give one. To show an error only
sometimes, use `errorMaybe`.
-}
error : String -> Attribute msg
error text =
    updateField (Field.setError (Just text))


{-| Like `error`, but takes a `Maybe`: `Just message` shows the message and `Nothing`
shows none.
-}
errorMaybe : Maybe String -> Attribute msg
errorMaybe maybe =
    updateField (Field.setError maybe)


{-| Marks the field as required: an asterisk after the label and `aria-required` on
the text area. This checks nothing: look at the text yourself and show an `error`.
-}
required : Attribute msg
required =
    updateField (Field.setRequired True)


{-| Text such as `"(optional)"` after the label of a field that is not `required`.
By default nothing is shown.
-}
optionalText : String -> Attribute msg
optionalText text =
    updateField (Field.setOptionalText text)


{-| The height of the text area and of the preview, in lines of text. Default 12,
and never less than 3. The text scrolls inside the editor, so the page does not
change height as the text grows.
-}
rows : Int -> Attribute msg
rows lines =
    Attribute (\config -> { config | rows = max 3 lines })


{-| Text shown in the empty text area, for example an example of what to write. It is
not a substitute for the `label`. Default: none.
-}
placeholder : String -> Attribute msg
placeholder text =
    Attribute (\config -> { config | placeholder = text })


{-| Shows a counter such as `120/2000` under the editor at the end of the line with
the hint. It turns amber when the limit is near, and red when the text is longer,
with the error "The text is longer than 2000 characters." (unless you give an error of
your own). Nothing is cut off, and the user can still type and paste: a limit that
silently loses a pasted text is not honest. Check the length before you save.
-}
maxLength : Int -> Attribute msg
maxLength limit =
    Attribute (\config -> { config | maxLength = Just limit })


{-| While `True` the editor is dimmed and cannot be focused or changed. Default
`False`. The preview still shows the text.
-}
disabled : Bool -> Attribute msg
disabled isDisabled =
    Attribute (\config -> { config | disabled = isDisabled })


{-| While `True` the user can focus the text, select it and read the preview, but
the text cannot be changed and the toolbar is off. Default `False`.
-}
readOnly : Bool -> Attribute msg
readOnly isReadOnly =
    Attribute (\config -> { config | readOnly = isReadOnly })


{-| Sends this message when the text area gets the focus.
-}
onFocus : msg -> Attribute msg
onFocus msg =
    Attribute (\config -> { config | onFocus = Just msg })


{-| Sends this message when the text area loses the focus: a good moment to check
the text, so that an error does not appear while the user is still typing.

A field that is taken off the page while it has the focus sends nothing: save what is typed
from `onInput`, or when the page changes.

-}
onBlur : msg -> Attribute msg
onBlur msg =
    Attribute (\config -> { config | onBlur = Just msg })


{-| Sends this message when the user presses Ctrl+Enter (Cmd+Enter on a Mac) in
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

-}
onCtrlEnter : msg -> Attribute msg
onCtrlEnter msg =
    Attribute (\config -> { config | onCtrlEnter = Just msg })


{-| Always two tabs, "Write" and "Preview", also when the container is wide. Use it
for a narrow place that is not narrow enough for the editor to notice, or when you
want one thing at a time. Without it and without `sideBySide` the layout follows the
width of the container: tabs below 40em, side by side above.
-}
tabbed : Attribute msg
tabbed =
    Attribute (\config -> { config | layout = TabsLayout })


{-| Always the text area and the preview side by side, also in a narrow container.
-}
sideBySide : Attribute msg
sideBySide =
    Attribute (\config -> { config | layout = SideBySideLayout })


{-| Attributes for the preview, which is a [Klar.Markdown](Klar-Markdown) view:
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

-}
preview : List (Markdown.Attribute msg) -> Attribute msg
preview attributes =
    Attribute (\config -> { config | preview = attributes })


{-| Changes the text before the preview shows it, so that the preview can show what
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

-}
previewWith : (String -> String) -> Attribute msg
previewWith change =
    Attribute (\config -> { config | previewText = Just change })


{-| A line under the editor, "Markdown is supported", that opens a short list of the
syntax. Off by default.
-}
syntaxHelp : Attribute msg
syntaxHelp =
    Attribute (\config -> { config | syntaxHelp = True })


{-| The settings of the application (`Klar.Settings`), which give the language of the built-in text: the buttons, the tabs, the preview, the count
and the error of the limit. Default `Locale.default`, which is English. Texts you
give yourself are shown as they are.
-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })



-- THE TOOLS


{-| A button of the toolbar, or a `separator` between groups of them. Make them with
the functions below and give a list to `toolbar`. The set of built-in tools may grow.
-}
type Tool
    = ActionTool Action
    | CustomTool { label : String, icon : Icon, action : Action }
    | SeparatorTool


{-| The tools of the toolbar, in this order. A `separator` starts a new group; one at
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

-}
toolbar : List Tool -> Attribute msg
toolbar tools =
    Attribute (\config -> { config | tools = tools })


defaultTools : List Tool
defaultTools =
    [ bold, italic, code, link, separator, heading, quote, separator, bulletList, numberedList, taskList ]


{-| Bold, `**text**`, also with `Ctrl B` (`Cmd B` on a Mac). Pressed again on the
bold text, it takes the marks off.
-}
bold : Tool
bold =
    ActionTool Bold


{-| Italic, `*text*`, also with `Ctrl I` (`Cmd I`). A toggle, like `bold`.
-}
italic : Tool
italic =
    ActionTool Italic


{-| Code in a line, `` `text` ``. A toggle, like `bold`.
-}
code : Tool
code =
    ActionTool Code


{-| A link, `[text](https://)`, also with `Ctrl K` (`Cmd K`). The selected words
become the words of the link and the address is selected, to be typed over; a
selected address becomes the address. On a whole link that is selected it takes the
link out and leaves its words.
-}
link : Tool
link =
    ActionTool Link


{-| A heading on the lines of the selection: `##`, then `###`, `####` and none again.
-}
heading : Tool
heading =
    ActionTool Heading


{-| A quote, `>` in front of the lines of the selection. A toggle.
-}
quote : Tool
quote =
    ActionTool Quote


{-| A bulleted list, `-` in front of the lines of the selection. A toggle; it takes
the place of another kind of list marker.
-}
bulletList : Tool
bulletList =
    ActionTool BulletList


{-| A numbered list, `1.`, `2.` ... in front of the lines of the selection. A toggle.
-}
numberedList : Tool
numberedList =
    ActionTool NumberedList


{-| A task list, `- [ ]` in front of the lines of the selection. A toggle.
-}
taskList : Tool
taskList =
    ActionTool TaskList


{-| A line between two groups of tools.
-}
separator : Tool
separator =
    SeparatorTool


{-| A tool of your own that puts `before` and `after` around the selection: a template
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

-}
wrapTool : { label : String, icon : Icon, before : String, after : String } -> Tool
wrapTool given =
    CustomTool
        { label = labelOr (given.before ++ "…" ++ given.after) given.label
        , icon = given.icon
        , action = Wrap (lineBreaks given.before) (lineBreaks given.after)
        }


{-| A tool of your own that puts a text in place of the selection, as pasting it
would, with the caret after it: a template variable, a signature, a block to fill in.
The `label` is required: it is the name of the button for screen readers and its
tooltip. An empty label is replaced by the text (its first 40 characters), so the
button is never without a name.

    MarkdownEditor.insertTool { label = "Order number", icon = Icon.hash, text = "{{order.number}}" }

-}
insertTool : { label : String, icon : Icon, text : String } -> Tool
insertTool given =
    CustomTool
        { label = labelOr (String.left 40 given.text) given.label
        , icon = given.icon
        , action = Insert (lineBreaks given.text)
        }


{-| The label of a tool of the application, or, when it has none, what the tool writes:
an icon button with no name is a button a screen reader cannot tell about.
-}
labelOr : String -> String -> String
labelOr fallback given =
    if String.trim given /= "" then
        given

    else if String.trim fallback /= "" then
        String.trim fallback

    else
        "…"


{-| Line breaks as a text area has them (see `setValue`).
-}
lineBreaks : String -> String
lineBreaks text =
    text |> String.replace "\u{000D}\n" "\n" |> String.replace "\u{000D}" "\n"



-- TEXTS


type alias Texts =
    { formatting : String
    , bold : String
    , italic : String
    , code : String
    , link : String
    , heading : String
    , quote : String
    , bullets : String
    , numbers : String
    , tasks : String
    , write : String
    , preview : String
    , views : String
    , nothing : String
    , linkText : String
    , tooLong : Int -> String
    , nearLimit : Int -> String
    , counted : Int -> Int -> String
    }


texts : Locale -> Texts
texts lang =
    let
        pick nb en =
            Locale.pick lang { nb = nb, en = en }
    in
    { formatting = pick "Formatering" "Formatting"
    , bold = pick "Fet" "Bold"
    , italic = pick "Kursiv" "Italic"
    , code = pick "Kode" "Code"
    , link = pick "Lenke" "Link"
    , heading = pick "Overskrift" "Heading"
    , quote = pick "Sitat" "Quote"
    , bullets = pick "Punktliste" "Bulleted list"
    , numbers = pick "Nummerert liste" "Numbered list"
    , tasks = pick "Oppgaveliste" "Task list"
    , write = pick "Skriv" "Write"
    , preview = pick "Forhåndsvisning" "Preview"
    , views = pick "Skriv eller forhåndsvis" "Write or preview"
    , nothing = pick "Ingenting å forhåndsvise ennå." "Nothing to preview yet."
    , linkText = pick "tekst" "text"
    , tooLong =
        \limit ->
            pick
                ("Teksten er lengre enn " ++ String.fromInt limit ++ " tegn.")
                ("The text is longer than " ++ String.fromInt limit ++ " characters.")
    , nearLimit =
        \limit ->
            pick
                ("Teksten nærmer seg grensen på " ++ String.fromInt limit ++ " tegn.")
                ("The text is close to the limit of " ++ String.fromInt limit ++ " characters.")
    , counted =
        \length limit ->
            pick
                (String.fromInt length ++ " av " ++ String.fromInt limit ++ " tegn")
                (String.fromInt length ++ " of " ++ String.fromInt limit ++ " characters")
    }



-- VIEW


{-| The editor: a label, a toolbar, the text area and the preview, a hint and an
error. The first argument wraps the editor's messages in your own type.

    MarkdownEditor.view DescriptionMsg [ MarkdownEditor.label "Description" ] model.description

-}
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
view toMsg attributes (State state) =
    let
        config =
            configure attributes

        words =
            texts config.locale

        length =
            String.length state.value

        over =
            case config.maxLength of
                Just limit ->
                    length - limit

                Nothing ->
                    0

        builtInError =
            over > 0 && FieldConfig.error config.field == Nothing

        field =
            let
                base =
                    Field.setId state.id config.field
            in
            case ( builtInError, config.maxLength ) of
                ( True, Just limit ) ->
                    -- the words do not change while the text is too long, so the alert
                    -- is heard once, not at every key; the counter says by how much
                    Field.setError (Just (words.tooLong limit)) base

                _ ->
                    base

        showingPreview =
            Tabs.active state.tabs == "preview"

        inactive =
            config.disabled || config.readOnly

        groups =
            toolGroups config.tools

        hasToolbar =
            not (List.isEmpty groups)

        box =
            Html.div
                [ Internal.cls
                    [ "klar-mdeditor"
                    , case config.layout of
                        ResponsiveLayout ->
                            ""

                        TabsLayout ->
                            "klar-mdeditor--tabs"

                        SideBySideLayout ->
                            "klar-mdeditor--split"
                    , if showingPreview then
                        "klar-mdeditor--showing-preview"

                      else
                        ""
                    , if config.disabled then
                        "klar-mdeditor--disabled"

                      else
                        ""
                    , if FieldConfig.error field /= Nothing then
                        "klar-mdeditor--invalid"

                      else
                        ""
                    , if state.stale then
                        "klar-mdeditor--stale"

                      else
                        ""
                    , if hasToolbar then
                        ""

                      else
                        "klar-mdeditor--no-toolbar"
                    ]
                , Internal.styleVars [ ( "--klar-mdeditor-rows", String.fromInt config.rows ) ]
                ]
                [ Html.div [ Internal.cls [ "klar-mdeditor__bar" ] ]
                    [ Html.div [ Internal.cls [ "klar-mdeditor__tabs" ] ]
                        [ Tabs.view (TabsMsg >> toMsg)
                            [ Tabs.tabs [ Tabs.tab "write" words.write, Tabs.tab "preview" words.preview ]
                            , Tabs.ariaLabel words.views
                            , Tabs.small
                            ]
                            state.tabs
                        ]
                    , if hasToolbar then
                        Html.div [ Internal.cls [ "klar-mdeditor__toolbar" ] ] [ viewToolbar toMsg words state.id inactive groups ]

                      else
                        Html.text ""
                    ]
                , Html.div [ Internal.cls [ "klar-mdeditor__panes" ] ]
                    [ Html.div [ Internal.cls [ "klar-mdeditor__pane", "klar-mdeditor__pane--write" ] ]
                        [ viewControl toMsg config words field state ]
                    , viewPreview config words state
                    ]
                , if config.syntaxHelp then
                    viewHelp config.locale

                  else
                    Html.text ""
                ]
    in
    case config.maxLength of
        Just limit ->
            -- klar-live: verified maxLength is set by the application and does not change while the editor is on screen
            Field.viewWithAside field (viewCounter words builtInError length limit) box

        Nothing ->
            Field.view field box


{-| The counter under the editor. The count changes at every key, so it is not
announced: a polite status next to it, always there, speaks only when the text
crosses a boundary (close to the limit, over it when no error of its own says so, and
back), and its words stay the same in between.
-}
viewCounter : Texts -> Bool -> Int -> Int -> Html msg
viewCounter words errorSaysSo length limit =
    let
        remaining =
            limit - length

        near =
            remaining <= max 10 (limit // 10)

        announcement =
            if remaining < 0 then
                if errorSaysSo then
                    ""

                else
                    words.tooLong limit

            else if near then
                words.nearLimit limit

            else
                ""
    in
    Html.span
        [ Internal.cls
            [ "klar-textarea__counter"
            , if remaining < 0 then
                "klar-textarea__counter--over"

              else if near then
                "klar-textarea__counter--near"

              else
                ""
            ]
        ]
        [ Html.span [ Attr.attribute "aria-hidden" "true" ] [ Html.text (String.fromInt length ++ "/" ++ String.fromInt limit) ]
        , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (words.counted length limit) ]
        , Html.span [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ] [ Html.text announcement ]
        ]



-- THE TEXT AREA


{-| The text area. It is a plain `textarea` with the attributes of a field, because
the editor needs two things that `Klar.TextArea` cannot give it: handlers for the
events that report the selection, and the properties that set it.
-}
viewControl : (Msg -> msg) -> Config msg -> Texts -> Field.Config -> { a | value : String, restore : Maybe Restore, history : History } -> Html msg
viewControl toMsg config words field state =
    let
        placeholders =
            { linkText = words.linkText }

        reading =
            readingDecoder

        canUndo =
            case state.history.past of
                entry :: _ ->
                    state.value == entry.after.text

                [] ->
                    False

        canRedo =
            case state.history.future of
                entry :: _ ->
                    state.value == entry.before.text

                [] ->
                    False

        -- Ctrl Enter works in a read-only editor too, as in `Klar.TextArea`; the
        -- shortcuts that change the text only in an editable one
        keyDecoders =
            List.filterMap identity
                [ Maybe.map ctrlEnterDecoder config.onCtrlEnter
                , if config.disabled || config.readOnly then
                    Nothing

                  else
                    Just (shortcutDecoder toMsg placeholders (shortcutsOf config.tools) canUndo canRedo |> Decode.map Tuple.first)
                ]
    in
    Html.textarea
        (Field.controlAttributes field
            ++ [ Internal.cls [ "klar-mdeditor__control" ]
               , Attr.value state.value
               , Attr.placeholder config.placeholder
               , Attr.rows config.rows
               , Attr.disabled config.disabled
               , Attr.readonly config.readOnly
               , Attr.attribute "autocomplete" "off"
               , Event.on "input" (Decode.map (\r -> toMsg (Changed r.value r.selection)) reading)
               , Event.on "keyup" (Decode.map (\r -> toMsg (Moved r.value r.selection)) reading)
               , Event.on "mouseup" (Decode.map (\r -> toMsg (Moved r.value r.selection)) reading)
               , Event.on "select" (Decode.map (\r -> toMsg (Moved r.value r.selection)) reading)
               , Event.onFocusOut (Decode.map (\r -> toMsg (Moved r.value r.selection)) reading)
               , case keyDecoders of
                    [] ->
                        Internal.noAttr

                    _ ->
                        -- a key of the editor is handled completely: it goes no further, so
                        -- the shortcut of the application on the same keys (Ctrl K opens a command
                        -- palette, Ctrl Enter sends) does not fire as well. One keydown handler
                        -- for all of them: a second one on the element would replace the first.
                        Event.custom "keydown"
                            (Decode.oneOf keyDecoders
                                |> Decode.map (\message -> { message = message, stopPropagation = True, preventDefault = True })
                            )
               , Internal.attrMaybe Events.onFocus config.onFocus
               , Internal.attrMaybe (Decode.succeed >> Event.onBlur) config.onBlur
               ]
            -- these come after `value`: the browser puts the caret at the end when it
            -- gets a new value, and the selection is set after that
            ++ restoreAttributes state.restore
        )
        []


{-| The properties that give the text area a selection. Elm sets a property when
its value is not the one it set before, so the same selection a second time would
be ignored. The value is therefore written as a number one time and as the same
number in a string the next: the browser reads both alike, Elm sees a change.

The properties are never taken away again once they are there. Elm would put a
property that goes away back to `null`, which for a selection is 0.

`selectionEnd` is set first: setting `selectionStart` after the end is before
the old start would otherwise move the end.

-}
restoreAttributes : Maybe Restore -> List (Html.Attribute msg)
restoreAttributes maybe =
    case maybe of
        Nothing ->
            []

        Just restore ->
            let
                number n =
                    if restore.flip then
                        Encode.string (String.fromInt n)

                    else
                        Encode.int n
            in
            [ Attr.property "selectionEnd" (number restore.selection.end)
            , Attr.property "selectionStart" (number restore.selection.start)
            ]


readingDecoder : Decoder Reading
readingDecoder =
    Decode.map2 Reading
        (Decode.at [ "target", "value" ] Decode.string)
        (Decode.map2 Selection
            (Decode.at [ "target", "selectionStart" ] Decode.int)
            (Decode.at [ "target", "selectionEnd" ] Decode.int)
        )


{-| Ctrl or Cmd with B, I or K are bold, italic and link, while that tool is in the
toolbar (`shortcuts`); Z and Y undo and redo the last changes of the buttons while that
is what the text is. Any other key is left to
the browser: the handler fails, so the default is not prevented. A key that is handled
is not passed on either (see the call): an application that has Ctrl K for something of
its own gets the link of the editor while the cursor is in the text.
-}
shortcutDecoder : (Msg -> msg) -> Edit.Placeholders -> List Action -> Bool -> Bool -> Decoder ( msg, Bool )
shortcutDecoder toMsg placeholders shortcuts canUndo canRedo =
    let
        formattingIf action =
            if List.member action shortcuts then
                formatting toMsg placeholders action

            else
                Decode.fail "the tool is not in the toolbar"
    in
    Decode.map5
        (\key ctrl meta shift alt -> { key = key, modifier = ctrl || meta, shift = shift, alt = alt })
        (Decode.map2 shortcutLetter
            (Decode.field "key" Decode.string)
            (Decode.oneOf [ Decode.field "code" Decode.string, Decode.succeed "" ])
        )
        (Decode.field "ctrlKey" Decode.bool)
        (Decode.field "metaKey" Decode.bool)
        (Decode.field "shiftKey" Decode.bool)
        (Decode.field "altKey" Decode.bool)
        |> Decode.andThen
            (\event ->
                Internal.composing
                    |> Decode.andThen
                        (\composing ->
                            if composing || not event.modifier || event.alt then
                                Decode.fail "not a shortcut"

                            else
                                case ( event.key, event.shift ) of
                                    ( "b", False ) ->
                                        formattingIf Bold

                                    ( "i", False ) ->
                                        formattingIf Italic

                                    ( "k", False ) ->
                                        formattingIf Link

                                    ( "z", False ) ->
                                        if canUndo then
                                            Decode.succeed ( toMsg Undo, True )

                                        else
                                            Decode.fail "the browser undoes"

                                    ( "z", True ) ->
                                        if canRedo then
                                            Decode.succeed ( toMsg Redo, True )

                                        else
                                            Decode.fail "the browser redoes"

                                    ( "y", False ) ->
                                        if canRedo then
                                            Decode.succeed ( toMsg Redo, True )

                                        else
                                            Decode.fail "the browser redoes"

                                    _ ->
                                        Decode.fail "not a shortcut"
                        )
            )


{-| Ctrl+Enter or Cmd+Enter, with no Alt and not the Enter that ends a composition,
as in `Klar.TextArea`. It fails for any other key, so a plain Enter is the browser's
new line.
-}
ctrlEnterDecoder : msg -> Decoder msg
ctrlEnterDecoder msg =
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                if event.key == "Enter" && (event.ctrl || event.meta) && not event.alt then
                    Decode.succeed msg

                else
                    Decode.fail "not Ctrl+Enter"
            )


{-| The letter of a shortcut in lower case. On a keyboard that does not write Latin
letters (Russian, Greek) Ctrl B gives the key "и", so the physical key (`code`, "KeyB")
is read instead, and the shortcuts work on every layout.
-}
shortcutLetter : String -> String -> String
shortcutLetter key physical =
    let
        lower =
            String.toLower key
    in
    if String.length lower == 1 && String.all (\c -> c >= 'a' && c <= 'z') lower then
        lower

    else if String.startsWith "Key" physical && String.length physical == 4 then
        String.toLower (String.dropLeft 3 physical)

    else
        lower


formatting : (Msg -> msg) -> Edit.Placeholders -> Action -> Decoder ( msg, Bool )
formatting toMsg placeholders action =
    Decode.map (\read -> ( toMsg (Shortcut placeholders action read), True )) readingDecoder



-- THE TOOLBAR


{-| The tools in groups: a separator ends a group, and a group with no tool in it
(a separator at an end, two in a row) is left out.
-}
toolGroups : List Tool -> List (List Tool)
toolGroups tools =
    let
        close current groups =
            if List.isEmpty current then
                groups

            else
                List.reverse current :: groups
    in
    tools
        |> List.foldl
            (\tool ( current, groups ) ->
                case tool of
                    SeparatorTool ->
                        ( [], close current groups )

                    _ ->
                        ( tool :: current, groups )
            )
            ( [], [] )
        |> (\( current, groups ) -> close current groups)
        |> List.reverse


{-| The built-in tools whose keyboard shortcut is on: those in the toolbar.
-}
shortcutsOf : List Tool -> List Action
shortcutsOf tools =
    List.filterMap
        (\tool ->
            case tool of
                ActionTool action ->
                    if shortcutKeys action /= "" then
                        Just action

                    else
                        Nothing

                _ ->
                    Nothing
        )
        tools


viewToolbar : (Msg -> msg) -> Texts -> String -> Bool -> List (List Tool) -> Html msg
viewToolbar toMsg words id inactive groups =
    let
        button action icon name shortcut =
            Button.iconOnly
                [ Button.ghost
                , Button.small
                , Button.disabled inactive
                , Button.title
                    (case shortcut of
                        Just key ->
                            name ++ " (Ctrl/Cmd+" ++ key ++ ")"

                        Nothing ->
                            name
                    )
                , Button.htmlAttrs
                    [ -- the text area keeps the focus (and so its selection) while the mouse is
                      -- on a button; the button reads the selection from the focused element
                      Internal.onMouseDownPrevent (toMsg Noop)
                    , Event.on "click" (Decode.map (\read -> toMsg (Acted { linkText = words.linkText } action read)) (focusedReading id))
                    , Internal.attrMaybe (\_ -> Attr.attribute "aria-keyshortcuts" (shortcutKeys action)) shortcut
                    ]
                ]
                icon
                name

        viewTool tool =
            case tool of
                ActionTool action ->
                    let
                        look =
                            builtIn words action
                    in
                    button action look.icon look.name look.shortcut

                CustomTool custom ->
                    button custom.action custom.icon custom.label Nothing

                SeparatorTool ->
                    Html.text ""
    in
    Toolbar.view [ Toolbar.ariaLabel words.formatting, Toolbar.small, Toolbar.plain ]
        (groups
            |> List.map (\group -> Toolbar.group (List.map viewTool group))
            |> List.intersperse Toolbar.separator
        )


{-| The icon, the name and the shortcut letter of a built-in tool.
-}
builtIn : Texts -> Action -> { icon : Icon, name : String, shortcut : Maybe String }
builtIn words action =
    case action of
        Bold ->
            { icon = Icon.bold, name = words.bold, shortcut = Just "B" }

        Italic ->
            { icon = Icon.italic, name = words.italic, shortcut = Just "I" }

        Code ->
            { icon = Icon.code, name = words.code, shortcut = Nothing }

        Link ->
            { icon = Icon.link, name = words.link, shortcut = Just "K" }

        Heading ->
            { icon = Icon.heading, name = words.heading, shortcut = Nothing }

        Quote ->
            { icon = EditorIcon.quote, name = words.quote, shortcut = Nothing }

        BulletList ->
            { icon = Icon.list, name = words.bullets, shortcut = Nothing }

        NumberedList ->
            { icon = Icon.listOrdered, name = words.numbers, shortcut = Nothing }

        TaskList ->
            { icon = EditorIcon.listTodo, name = words.tasks, shortcut = Nothing }

        Wrap _ _ ->
            -- only a tool of the application wraps; it brings its own look
            { icon = Icon.braces, name = "", shortcut = Nothing }

        Insert _ ->
            { icon = Icon.braces, name = "", shortcut = Nothing }


shortcutKeys : Action -> String
shortcutKeys action =
    case action of
        Bold ->
            "Control+B Meta+B"

        Italic ->
            "Control+I Meta+I"

        Link ->
            "Control+K Meta+K"

        _ ->
            ""


{-| The text area, if it is the element that has the focus: the page's active
element. A button that is pressed with the mouse does not take the focus (see
`onMouseDownPrevent`), so the selection of the text area is read, whatever it was
doing since the last event. A button that is pressed with the keyboard has the
focus itself; then there is nothing to read and the last selection seen is used.
-}
focusedReading : String -> Decoder (Maybe Reading)
focusedReading id =
    Decode.oneOf
        [ Decode.at [ "target", "ownerDocument", "activeElement" ]
            (Decode.field "id" Decode.string
                |> Decode.andThen
                    (\found ->
                        if found == id then
                            Decode.map Just
                                (Decode.map2 Reading
                                    (Decode.field "value" Decode.string)
                                    (Decode.map2 Selection (Decode.field "selectionStart" Decode.int) (Decode.field "selectionEnd" Decode.int))
                                )

                        else
                            Decode.succeed Nothing
                    )
            )
        , Decode.succeed Nothing
        ]



-- THE PREVIEW


viewPreview : Config msg -> Texts -> { a | id : String, value : String, shown : String, document : Markdown.Document, stale : Bool } -> Html msg
viewPreview config words state =
    Html.div
        [ Internal.cls [ "klar-mdeditor__pane", "klar-mdeditor__pane--preview" ]
        , Attr.id (state.id ++ "-preview")
        , Attr.attribute "role" "group"
        , Attr.attribute "aria-label" words.preview
        , Attr.tabindex 0
        , Internal.attrIf state.stale (Attr.attribute "aria-busy" "true")
        ]
        [ if String.trim state.value == "" then
            Html.p [ Internal.cls [ "klar-mdeditor__empty" ] ] [ Html.text words.nothing ]

          else
            case config.previewText of
                Just change ->
                    Lazy.lazy5 previewOfText config.locale (state.id ++ "-md-") config.preview change state.shown

                Nothing ->
                    Lazy.lazy4 previewOf config.locale (state.id ++ "-md-") config.preview state.document
        ]


{-| The preview: the ids of its headings start with the id of the editor, so that the
text of the user cannot make an element with the id of a part of the field (the hint
that `aria-describedby` points at, the text area itself), and its headings are two
levels down, so that a `#` typed into a form is not an `h1` of the page. The
attributes of the application come later and so win.
-}
previewOf : Locale -> String -> List (Markdown.Attribute msg) -> Markdown.Document -> Html msg
previewOf lang prefix attributes document =
    Markdown.viewDocument (Markdown.idPrefix prefix :: Markdown.settings (Settings.default |> Settings.withLocale lang) :: Markdown.headingOffset previewHeadingOffset :: attributes) document


{-| The preview of `previewWith`: the changed text, read here and not in `update`.
-}
previewOfText : Locale -> String -> List (Markdown.Attribute msg) -> (String -> String) -> String -> Html msg
previewOfText lang prefix attributes change text =
    previewOf lang prefix attributes (Markdown.parse (change text))


{-| How many levels the headings of the preview are moved down by default.
-}
previewHeadingOffset : Int
previewHeadingOffset =
    2


viewHelp : Locale -> Html msg
viewHelp lang =
    let
        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        row syntax meaning =
            Html.li [ Internal.cls [ "klar-mdeditor__syntax" ] ]
                [ Html.code [] [ Html.text syntax ]
                , Html.span [] [ Html.text meaning ]
                ]
    in
    Html.details [ Internal.cls [ "klar-mdeditor__help" ] ]
        [ Html.summary [] [ Html.text (pick "Markdown støttes" "Markdown is supported") ]
        , Html.ul [ Internal.cls [ "klar-mdeditor__syntax-list" ] ]
            [ row "**bold**" (pick "fet" "bold")
            , row "*italic*" (pick "kursiv" "italic")
            , row "~~strike~~" (pick "gjennomstreket" "strikethrough")
            , row "`code`" (pick "kode i teksten" "code in a line")
            , row "[text](https://...)" (pick "lenke" "a link")
            , row "# Heading" (pick "overskrift, ## og ### er mindre" "a heading, ## and ### are smaller")
            , row "> quote" (pick "sitat" "a quote")
            , row "- item" (pick "punktliste" "a bulleted list")
            , row "1. item" (pick "nummerert liste" "a numbered list")
            , row "- [ ] task" (pick "oppgave, [x] er utført" "a task, [x] is done")
            , row "```" (pick "kodeblokk, avsluttes med ```" "a block of code, ends with ```")
            , row "| a | b |" (pick "tabell, med |---|---| på linjen under" "a table, with |---|---| on the line below")
            , row "---" (pick "skillelinje" "a dividing line")
            ]
        ]
