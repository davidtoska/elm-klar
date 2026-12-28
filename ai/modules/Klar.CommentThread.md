# Klar.CommentThread

A reply thread with safe Markdown, exact timestamps and a draft that survives failed posting, refreshes and late acknowledgements.

Import: `import Klar.CommentThread as Thread` | Group: Text and change

Types: `Msg`, `State`, `Comment`, `Attribute`, `Submission`

## Signatures

```elm
view :
    (Msg -> msg)
    -> List (Attribute id msg)
    -> { label : String, ids : Ids.Ids id, comments : Remote.Remote (List (Comment id)) }
    -> State
    -> Html msg

-- Comments
type Comment id  -- opaque: no constructors are exposed
comment : { id : id, author : String, body : String, at : Time.Posix } -> Comment id
event : { id : id, text : String, at : Time.Posix } -> Comment id
replyTo : id -> Comment id -> Comment id
internal : Bool -> Comment id -> Comment id
edited : Time.Posix -> Comment id -> Comment id
removed : Comment id -> Comment id
resolved : Bool -> Comment id -> Comment id
authorHref : Link.Target -> Comment id -> Comment id
authorImage : String -> Comment id -> Comment id

-- Local state
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State
update : Msg -> State -> ( State, Cmd Msg )
draft : State -> String
setDraft : String -> State -> State
setReplyTo : Ids.Ids id -> Maybe id -> State -> State
reset : State -> State
commentId : Ids.Ids id -> id -> State -> String

-- Posting
type Submission id  -- opaque: no constructors are exposed
submission : Ids.Ids id -> State -> Maybe (Submission id)
submissionBody : Submission id -> String
submissionParent : Submission id -> Maybe id
acknowledge : Submission id -> State -> State

-- Attributes
type Attribute id msg  -- opaque: no constructors are exposed
onSubmit : (Submission id -> msg) -> Attribute id msg
allowReplies : Bool -> Attribute id msg
sending : Bool -> Attribute id msg
errorMaybe : Maybe String -> Attribute id msg
maxLength : Int -> Attribute id msg
onResolve : (id -> Bool -> msg) -> Attribute id msg
actions : (id -> List (Html msg)) -> Attribute id msg
menu : (id -> List (Menu.Item msg)) -> Attribute id msg
editing :
    Maybe { id : id, editor : Html msg, onSave : msg, onCancel : msg, saving : Bool, error : Maybe String }
    -> Attribute id msg
onLoadMore : msg -> Attribute id msg
onRetry : msg -> Attribute id msg
settings : Settings.Settings -> Attribute id msg
```

## Documentation

A reply thread with safe Markdown, exact timestamps and a draft that survives
failed posting, refreshes and late acknowledgements.

Use when: people discuss a case, order or document and need replies in context.
Do not use when: the history is only immutable system changes with no discussion (use `Klar.AuditLog`; a few status changes between comments are `event` lines here), or the comments are a flat list with no replies, such as the comments under an article (compose [Klar.RemoteView](Klar.RemoteView.md) with [Klar.Card](Klar.Card.md)). This component has no author link: for comments with profile links, render each comment yourself inside a `Card` with a [Klar.Link](Klar.Link.md) on the author's name.
Quick path: `comment`, `init`, `update`, `view`, `acknowledge`

    import Klar.CommentThread as Thread

    -- model: { thread : Thread.State } -- Thread.init "order-discussion"
    -- update:
    ThreadMsg inner ->
        let
            ( thread, cmd ) =
                Thread.update inner model.thread
        in
        ( { model | thread = thread }, Cmd.map ThreadMsg cmd )

    -- view:
    Thread.view ThreadMsg [ Thread.onSubmit PostComment ]
        { label = "Order discussion", ids = commentIds, comments = model.comments }
        model.thread

`PostComment` receives an opaque `Submission`: send `submissionBody` and
`submissionParent` to your backend. On failure keep the draft and show `errorMaybe`.
On success append the server's comment and call `acknowledge sentSubmission`.
It clears only the exact draft that was sent. A person may keep writing while a
post is pending; a late answer never clears that newer work. Use `sending True`
to prevent a second post while the first is outstanding. The application owns
request tickets and permissions; this component never sends anything itself.

Comments arrive as a flat list. `replyTo` groups replies beneath their parents;
roots and siblings retain input order. Missing parents are labelled. Cycles and
duplicate ids are visibly reported and every record remains visible. Deep chains
stop indenting after three levels, keeping the reply context readable on narrow
screens. Supply unique ids in normal use. Markdown cannot load images or run HTML.
Removed comments keep their place and replies but their body is never rendered.
Markdown headings start at h3, fitting a discussion under a page or card's h2.

The optional composer stays mounted in every remote state. It keeps raw input,
including whitespace and text over the limit; invalid text is never truncated.
Posting needs nonblank, valid-length text and current data. A reply to a comment
that disappeared is blocked until the person changes its target. Plain Enter
always inserts a newline: only clicking Post submits. Mentions are ordinary text;
the library does not infer recipients or notify anyone.

Give each thread a unique `init` id. Use `reset` when switching to another record:
it invalidates outstanding draft acknowledgements. The root id is a stable focus
target for the application's retry/load-more handlers (`Klar.focus`).

**Ids.** The ids are made from the `init` id: the root `section` has it, the
composer's text area has `<id>-draft` (the `init` id plus `-draft`; `"order-discussion"`
gives `"order-discussion-draft"`) and each comment's article has `commentId`.
Move the cursor to the composer, for a page shortcut such as `m` (`Klar.Shortcut`),
with `Klar.focus (threadId ++ "-draft") NoOp`, where `threadId` is the id given to
`init`. The text area is there only with `onSubmit`, and stays mounted in every
remote state and while the preview is shown (hidden then, so focus it after
switching back to Write).

**Long comments.** A long comment body is cut after six lines, with a "Show more"
button under it ("Vis mer" in Norwegian, from `settings`), as in
[Klar.ShowMore](Klar.ShowMore.md); "Show less" closes it again. The button has
`aria-expanded` and `aria-controls` naming the cut body, and keeps the focus when
pressed. The whole text is always in the page (screen readers and find-in-page
reach it, and the body opens when they do). Which comments are open is kept in
this `State`, so it needs no wiring beyond `update`; `acknowledge` keeps them
open, `reset` closes them. Only bodies over 280 characters or with six line
breaks are candidates, and a candidate gets the button only when the page
measures it taller than the cut (when it is drawn, when its text changes in
place, and after each press). The button names the author ("Show more of the
comment by Kari"), so a list of buttons is not N times the same. A comment is
not measured again when only its width changes (a window resize or a side panel
that opens): until it is pressed, a body that now fits keeps its button and fade,
and nothing is hidden. There is no function to measure again after a resize;
the thread measures again when the comments change. After a resize the app does
nothing: a body that now needs the cut but was measured to fit is shown whole
(nothing is hidden) and stays whole until its text changes. The cut is not configurable.

**Kinds of entry.** A `comment` is a public reply. `internal True` marks an
internal note (a helpdesk note only staff see): it gets a tinted box, an
"Internal note" label and the accessible name "Internal note by ...", so it is
never told apart by colour alone. An `event` is a compact line written by the
system ("Ada changed status to Closed"): plain text with its time, no Markdown,
no reply, resolve, menu or edit. Which entries a person may see is decided by
the application before it builds the list.

    import Klar.CommentThread as Thread
    import Time

    type Kind
        = Public
        | Note
        | StatusChange

    type alias Entry =
        { id : String, kind : Kind, author : String, body : String, at : Time.Posix }

    threadComments : List Entry -> List (Thread.Comment String)
    threadComments entries =
        entries
            |> List.map
                (\entry ->
                    case entry.kind of
                        StatusChange ->
                            Thread.event { id = entry.id, text = entry.body, at = entry.at }

                        _ ->
                            Thread.comment { id = entry.id, author = entry.author, body = entry.body, at = entry.at }
                                |> Thread.internal (entry.kind == Note)
                )

**Per-comment menu and editing.** `menu` adds a "more" button to each comment
that opens a [Klar.Menu](Klar.Menu.md) with your items; its state lives in this
thread's `State` (one menu open at a time), so the menu needs no wiring of its
own. Its accessible name names the kind, the author and the time. While a comment
is being edited, the application gives `editing` the comment's id and its own
editor (a `Klar.TextArea` or `Klar.MarkdownEditor` whose text the application
keeps); the thread draws it in place of the body with Save and Cancel:

    import Klar.Icon as Icon
    import Klar.Menu as Menu
    import Klar.TextArea as TextArea

    -- model: editingId : Maybe CommentId, editText : String, savingEdit : Bool, editError : Maybe String
    Thread.view ThreadMsg
        [ Thread.onSubmit PostComment
        , Thread.menu
            (\id ->
                [ Menu.item "Edit" (StartEdit id) |> Menu.withIcon Icon.edit
                , Menu.item "Copy link" (CopyLink id) |> Menu.withIcon Icon.link
                , Menu.separator
                , Menu.item "Delete" (AskDelete id) |> Menu.danger |> Menu.withIcon Icon.trash
                ]
            )
        , Thread.editing
            (model.editingId
                |> Maybe.map
                    (\id ->
                        { id = id
                        , editor = TextArea.view [ TextArea.id "edit-comment", TextArea.label "Comment", TextArea.value model.editText, TextArea.onInput EditText, TextArea.settings model.settings ]
                        , onSave = SaveEdit id model.editText
                        , onCancel = CancelEdit
                        , saving = model.savingEdit
                        , error = model.editError
                        }
                    )
            )
        ]
        { label = "Order discussion", ids = commentIds, comments = model.comments }
        model.thread

    -- update: StartEdit id -> ( { model | editingId = Just id, editText = bodyOf id }, Klar.focus "edit-comment" NoOp )
    -- SaveEdit carries the id and text it sends, so a late answer cannot be applied to another edit.
    -- After saving or cancelling, return focus to the comment:
    --   Klar.focus (Thread.commentId commentIds id model.thread) NoOp

Mark the saved comment `edited` with the server's time. Only offer Edit to
comments the person may edit. A delete confirmation and permissions belong to
the application.

### `view`

```elm
view :
    (Msg -> msg)
    -> List (Attribute id msg)
    -> { label : String, ids : Ids.Ids id, comments : Remote.Remote (List (Comment id)) }
    -> State
    -> Html msg
```

A named remote history and optional composer. The root id from `init` is
stable in every remote state. Replies and Markdown heading ids are scoped to it.

## Comments

### `Comment`

```elm
type Comment id  -- opaque: no constructors are exposed
```

A comment's content, context and moderation state. Build it with `comment`.

### `comment`

```elm
comment : { id : id, author : String, body : String, at : Time.Posix } -> Comment id
```

A top-level public comment with exact source text and an instant. No text is
parsed or changed until it is rendered; raw HTML remains text.

### `event`

```elm
event : { id : id, text : String, at : Time.Posix } -> Comment id
```

A compact line written by the system, such as "Ada changed status to Closed",
with its time. The text is plain (never Markdown) and the application writes it
in the reader's language. An event has no author line, Reply, Resolve, `menu`,
`actions` or `editing`; `internal`, `edited`, `removed` and `resolved` do not
change it. It keeps its place in the list and may itself be a `replyTo` target.

### `replyTo`

```elm
replyTo : id -> Comment id -> Comment id
```

Marks a comment as a reply to an application id. Missing parents stay visible.

### `internal`

```elm
internal : Bool -> Comment id -> Comment id
```

Marks a comment as an internal note (`True`) or a public reply (`False`, the
default). An internal note has a tinted box, a visible "Internal note" label and
the accessible name "Internal note by ...". The application decides who may see
it; the thread shows every entry it is given.

### `edited`

```elm
edited : Time.Posix -> Comment id -> Comment id
```

Shows when the comment was edited, without changing its creation time.

### `removed`

```elm
removed : Comment id -> Comment id
```

Hides a removed comment's body and keeps its identity and replies in place.
The author and timestamps remain; remove those upstream if they must be redacted.

### `resolved`

```elm
resolved : Bool -> Comment id -> Comment id
```

The application's resolved state. It adds a visible label and never hides replies.
False by default; `onResolve` asks the application to change it.

### `authorHref`

```elm
authorHref : Link.Target -> Comment id -> Comment id
```

Makes the author name a link to the given `Klar.Link.Target` (for example a user profile).

### `authorImage`

```elm
authorImage : String -> Comment id -> Comment id
```

Sets an avatar image URL for the comment author. Falls back to initials when absent.

## Local state

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

A raw draft, optional reply key, acknowledgement revision, the comment menu
that is open (at most one) and which long comments are opened with "Show more".
No records or functions are stored in the state.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

Internal draft, preview, focus, comment-menu and "Show more" interactions.
Route through `update`.

### `init`

```elm
init : String -> State
```

An empty draft. The string is the DOM id of the thread's root, unique on the
page; the composer's text area gets `<id>-draft` (see the module documentation).

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Updates the local draft or reply target. Reply controls move focus to the
composer; returning to a parent moves focus to that comment's stable article.

### `draft`

```elm
draft : State -> String
```

Exactly the draft text, including leading/trailing spaces and incomplete Markdown.

### `setDraft`

```elm
setDraft : String -> State -> State
```

Sets draft text explicitly and invalidates acknowledgements for an earlier draft.
Setting the same text leaves its revision alone.

### `setReplyTo`

```elm
setReplyTo : Ids.Ids id -> Maybe id -> State -> State
```

Sets or clears the reply target without changing the text or moving focus.
Changing the target invalidates an earlier submission's acknowledgement.

### `reset`

```elm
reset : State -> State
```

Clears the draft and target, preserving the DOM id and invalidating pending
acknowledgements. Long comments that were opened with "Show more" start closed
again. Use when beginning a different record's discussion.

### `commentId`

```elm
commentId : Ids.Ids id -> id -> State -> String
```

The DOM id of a comment's `article` (of an event's line), unique on the page
and the same in every remote state. Give it to `Klar.focus` after Save or Cancel
of `editing` takes the editor away, name it as the opener of a dialog opened from
the comment's `menu` (`ConfirmDialog.open`, `Modal.open`), or use it as the
fragment of a "Copy link" address. A duplicate id's second record has a different
id of its own.

## Posting

### `Submission`

```elm
type Submission id  -- opaque: no constructors are exposed
```

An immutable snapshot of the body, parent and draft revision that was posted.

### `submission`

```elm
submission : Ids.Ids id -> State -> Maybe (Submission id)
```

Captures a nonblank draft and decodes its parent with your ids. Returns
Nothing for blank text or an undecodable parent. This pure accessor does not check
the current catalogue, length limit or remote freshness; `view` checks those too.

### `submissionBody`

```elm
submissionBody : Submission id -> String
```

The exact submitted text. It is not trimmed or reformatted.

### `submissionParent`

```elm
submissionParent : Submission id -> Maybe id
```

The parent application id; Nothing means a top-level comment.

### `acknowledge`

```elm
acknowledge : Submission id -> State -> State
```

Clears a successfully posted draft only when its instance and revision still
match. If the person typed or changed target meanwhile, their newer draft survives.

## Attributes

### `Attribute`

```elm
type Attribute id msg  -- opaque: no constructors are exposed
```

Optional thread interactions. Reading is enabled by default; posting is opt-in.

### `onSubmit`

```elm
onSubmit : (Submission id -> msg) -> Attribute id msg
```

Adds the draft composer and explicit post button. Receives an exact snapshot;
the application sends it, updates comments and acknowledges success. Absent by default.
The composer's text area has the DOM id `<id>-draft` (the `init` id plus `-draft`),
so `Klar.focus (threadId ++ "-draft") NoOp` puts the cursor in it.

### `allowReplies`

```elm
allowReplies : Bool -> Attribute id msg
```

Shows or hides the Reply button on comments when `onSubmit` is set. Defaults to `True`.
Set to `False` for flat comment lists that still have a composer.

### `sending`

```elm
sending : Bool -> Attribute id msg
```

Marks a pending post and blocks another submit. The draft stays editable so
the next comment can be written while the current one is sent. False by default.

### `errorMaybe`

```elm
errorMaybe : Maybe String -> Attribute id msg
```

A posting error announced above the composer. The draft is kept for retry.
Nothing by default. This is separate from failures to load comment history.

### `maxLength`

```elm
maxLength : Int -> Attribute id msg
```

The draft limit, default 10,000 UTF-16 code units, matching native text controls.
Over-limit text remains editable and is shown with an error, never truncated.
Configuration below zero means zero.

### `onResolve`

```elm
onResolve : (id -> Bool -> msg) -> Attribute id msg
```

Adds Resolve/Reopen controls. Receives the comment id and requested new state;
the application supplies `resolved` data and handles permissions/persistence.
These controls are disabled while history is stale or refreshing.

### `actions`

```elm
actions : (id -> List (Html msg)) -> Attribute id msg
```

Additional per-comment actions, keyed by your own id, drawn as visible
controls after Reply and Resolve. Empty by default. Use it for one or two
actions that deserve a visible button; put the rest in `menu`. Permission checks
and edit/delete confirmation belong to the application.

### `menu`

```elm
menu : (id -> List (Menu.Item msg)) -> Attribute id msg
```

A "more" menu on each comment, keyed by your own id: a
[Klar.Menu](Klar.Menu.md) of your items, such as Edit, Copy link and Delete (the
same idea as `Table.rowActions`). No menu by default. Use `actions` for one or
two actions that deserve visible buttons and `menu` for the rest.

A comment whose list is empty gets no button, and so do events, `removed`
comments, the second record of a duplicate id and the comment being edited.
The button's accessible name names the kind, the author and the time ("Actions
for comment by Ada, 2026-12-14 10:02 UTC"; two comments by one person in the same
minute share that name). The keyboard is the menu's own. The thread keeps the
menu's state (one open at a time), so it needs no wiring beyond `update`. The
language of the "(opens in a new tab)" text of a `Menu.link` comes from `settings`.

An item that opens a dialog names the comment as the opener, so focus goes back
to the comment's article when the dialog closes (the menu button itself is not
exposed; after a delete the article remains, showing that it was removed):

    AskDelete id ->
        let
            ( confirm, cmd ) =
                ConfirmDialog.open (Thread.commentId commentIds id model.thread) model.confirm
        in
        ( { model | confirm = confirm, deleting = Just id }, Cmd.map ConfirmMsg cmd )

### `editing`

```elm
editing :
    Maybe { id : id, editor : Html msg, onSave : msg, onCancel : msg, saving : Bool, error : Maybe String }
    -> Attribute id msg
```

The comment being edited and the application's editor for it, or Nothing (the
default). The thread draws `editor` in place of the comment's body, in a group
named "Edit comment by ..." ("Edit internal note by ..." for a note), then an
alert region with `error` (a failed save, announced when it arrives; Nothing
when there is none) and Save (`onSave`) and Cancel (`onCancel`) buttons. The
application keeps the text, sends it, and on success marks the comment `edited`
and sets `editing Nothing`; on failure it keeps editing with `error` set.

`saving` is a save that is outstanding: Save shows it is busy, and Save and Cancel
are blocked until the answer arrives (Save is also blocked while the history is
stale or refreshing). Reply, Resolve, `actions` and the `menu` of that comment
are hidden while it is edited.

The editor is drawn only while its comment is loaded, is not an event or
`removed`, and is the first record of its id. If the comment goes away or is
removed while it is edited (another person deleted it, a refresh), the editor
and the text in it are no longer drawn and focus falls to the page. The thread
cannot end editing for you: when your data marks the edited comment removed or
drops it, set `editing Nothing`, tell the person, and `Klar.focus` the
`commentId` (a removed comment keeps its article). Focus the editor when editing
starts and `commentId` when it ends.

### `onLoadMore`

```elm
onLoadMore : msg -> Attribute id msg
```

Adds a load-more action, including when no comments are loaded. Append the
response and focus the thread root in its handler if the button will disappear.

### `onRetry`

```elm
onRetry : msg -> Attribute id msg
```

Retry for loading failures and stale history. Absent by default.

### `settings`

```elm
settings : Settings.Settings -> Attribute id msg
```

The language of the built-in text (`Settings.withLocale`; English without it) and the
time zone for creation and edit times and retained-data notices. Defaults to UTC.
