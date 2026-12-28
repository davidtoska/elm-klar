module Klar.CommentThread exposing
    ( view
    , Comment, comment, event, replyTo, internal, edited, removed, resolved, authorHref, authorImage
    , State, init, Msg, update, draft, setDraft, setReplyTo, reset, commentId
    , Submission, submission, submissionBody, submissionParent, acknowledge
    , Attribute, onSubmit, allowReplies, sending, errorMaybe, maxLength, onResolve, actions, menu, editing, onLoadMore, onRetry, settings
    )

{-| A reply thread with safe Markdown, exact timestamps and a draft that survives
failed posting, refreshes and late acknowledgements.

Use when: people discuss a case, order or document and need replies in context.
Do not use when: the history is only immutable system changes with no discussion (use `Klar.AuditLog`; a few status changes between comments are `event` lines here), or the comments are a flat list with no replies, such as the comments under an article (compose [Klar.RemoteView](Klar-RemoteView) with [Klar.Card](Klar-Card)). This component has no author link: for comments with profile links, render each comment yourself inside a `Card` with a [Klar.Link](Klar-Link) on the author's name.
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
[Klar.ShowMore](Klar-ShowMore); "Show less" closes it again. The button has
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
that opens a [Klar.Menu](Klar-Menu) with your items; its state lives in this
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

@docs view


# Comments

@docs Comment, comment, event, replyTo, internal, edited, removed, resolved, authorHref, authorImage


# Local state

@docs State, init, Msg, update, draft, setDraft, setReplyTo, reset, commentId


# Posting

@docs Submission, submission, submissionBody, submissionParent, acknowledge


# Attributes

@docs Attribute, onSubmit, allowReplies, sending, errorMaybe, maxLength, onResolve, actions, menu, editing, onLoadMore, onRetry, settings

-}

import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.CommentThread.Structure as Structure
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Collection as Collection
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.ShowMore as ShowMore
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Time


{-| A comment's content, context and moderation state. Build it with `comment`.
-}
type Comment id
    = Comment
        { id : id
        , author : String
        , authorHref : Maybe Link.Target
        , authorImage : Maybe String
        , body : String
        , at : Time.Posix
        , parent : Maybe id
        , editedAt : Maybe Time.Posix
        , removed : Bool
        , resolved : Bool
        , kind : Kind
        }


type Kind
    = Public
    | Note
    | Event


{-| A top-level public comment with exact source text and an instant. No text is
parsed or changed until it is rendered; raw HTML remains text.
-}
comment : { id : id, author : String, body : String, at : Time.Posix } -> Comment id
comment data =
    Comment { id = data.id, author = data.author, authorHref = Nothing, authorImage = Nothing, body = data.body, at = data.at, parent = Nothing, editedAt = Nothing, removed = False, resolved = False, kind = Public }


{-| A compact line written by the system, such as "Ada changed status to Closed",
with its time. The text is plain (never Markdown) and the application writes it
in the reader's language. An event has no author line, Reply, Resolve, `menu`,
`actions` or `editing`; `internal`, `edited`, `removed` and `resolved` do not
change it. It keeps its place in the list and may itself be a `replyTo` target.
-}
event : { id : id, text : String, at : Time.Posix } -> Comment id
event data =
    Comment { id = data.id, author = "", authorHref = Nothing, authorImage = Nothing, body = data.text, at = data.at, parent = Nothing, editedAt = Nothing, removed = False, resolved = False, kind = Event }


{-| Marks a comment as an internal note (`True`) or a public reply (`False`, the
default). An internal note has a tinted box, a visible "Internal note" label and
the accessible name "Internal note by ...". The application decides who may see
it; the thread shows every entry it is given.
-}
internal : Bool -> Comment id -> Comment id
internal value (Comment data) =
    case data.kind of
        Event ->
            Comment data

        _ ->
            Comment
                { data
                    | kind =
                        if value then
                            Note

                        else
                            Public
                }


{-| Marks a comment as a reply to an application id. Missing parents stay visible.
-}
replyTo : id -> Comment id -> Comment id
replyTo parent (Comment data) =
    Comment { data | parent = Just parent }


{-| Shows when the comment was edited, without changing its creation time.
-}
edited : Time.Posix -> Comment id -> Comment id
edited at (Comment data) =
    Comment { data | editedAt = Just at }


{-| Hides a removed comment's body and keeps its identity and replies in place.
The author and timestamps remain; remove those upstream if they must be redacted.
-}
removed : Comment id -> Comment id
removed (Comment data) =
    Comment { data | removed = True }


{-| The application's resolved state. It adds a visible label and never hides replies.
False by default; `onResolve` asks the application to change it.
-}
resolved : Bool -> Comment id -> Comment id
resolved value (Comment data) =
    Comment { data | resolved = value }


{-| Makes the author name a link to the given `Klar.Link.Target` (for example a user profile).
-}
authorHref : Link.Target -> Comment id -> Comment id
authorHref target (Comment data) =
    Comment { data | authorHref = Just target }


{-| Sets an avatar image URL for the comment author. Falls back to initials when absent.
-}
authorImage : String -> Comment id -> Comment id
authorImage url (Comment data) =
    Comment { data | authorImage = Just url }


{-| A raw draft, optional reply key, acknowledgement revision, the comment menu
that is open (at most one) and which long comments are opened with "Show more".
No records or functions are stored in the state.
-}
type State
    = State
        { id : String
        , draft : String
        , reply : Maybe String
        , preview : Bool
        , revision : Int
        , menu : Maybe ( String, Menu.State )
        , bodies : Dict.Dict String ShowMore.State
        }


{-| An empty draft. The string is the DOM id of the thread's root, unique on the
page; the composer's text area gets `<id>-draft` (see the module documentation).
-}
init : String -> State
init id =
    State { id = id, draft = "", reply = Nothing, preview = False, revision = 0, menu = Nothing, bodies = Dict.empty }


{-| Internal draft, preview, focus, comment-menu and "Show more" interactions.
Route through `update`.
-}
type Msg
    = Draft String
    | Reply String
    | StartNew
    | Preview Bool
    | FocusComment String
    | CommentMenu String Menu.Msg
    | Body String ShowMore.Msg
    | NoOp


{-| Updates the local draft or reply target. Reply controls move focus to the
composer; returning to a parent moves focus to that comment's stable article.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    case msg of
        Draft text ->
            ( setDraft text (State state), Cmd.none )

        Reply key ->
            ( State { state | reply = Just key, preview = False, revision = state.revision + 1 }
            , Internal.focus (state.id ++ "-draft") NoOp
            )

        StartNew ->
            ( State { state | reply = Nothing, preview = False, revision = state.revision + 1 }
            , Internal.focus (state.id ++ "-draft") NoOp
            )

        Preview value ->
            ( State { state | preview = value }, Cmd.none )

        FocusComment domId ->
            ( State state, Internal.focus domId NoOp )

        CommentMenu key inner ->
            let
                current =
                    case state.menu of
                        Just ( open, _ ) ->
                            open == key

                        Nothing ->
                            False

                ( next, cmd ) =
                    Menu.update inner (menuState state key)
            in
            if current || Menu.isOpen next then
                ( State { state | menu = Just ( key, next ) }, Cmd.map (CommentMenu key) cmd )

            else
                -- a late message (a type-ahead timeout, a hover) from a menu that is no
                -- longer the open one must not close the menu that is open now
                ( State state, Cmd.none )

        Body bodyId inner ->
            let
                ( next, cmd ) =
                    ShowMore.update inner (bodyState state.bodies bodyId)
            in
            ( State { state | bodies = Dict.insert bodyId next state.bodies }, Cmd.map (Body bodyId) cmd )

        NoOp ->
            ( State state, Cmd.none )


{-| Exactly the draft text, including leading/trailing spaces and incomplete Markdown.
-}
draft : State -> String
draft (State state) =
    state.draft


{-| Sets draft text explicitly and invalidates acknowledgements for an earlier draft.
Setting the same text leaves its revision alone.
-}
setDraft : String -> State -> State
setDraft text (State state) =
    if text == state.draft then
        State state

    else
        State { state | draft = text, revision = state.revision + 1 }


{-| Sets or clears the reply target without changing the text or moving focus.
Changing the target invalidates an earlier submission's acknowledgement.
-}
setReplyTo : Ids id -> Maybe id -> State -> State
setReplyTo ids parent (State state) =
    let
        key =
            Maybe.map (Ids.toKey ids) parent
    in
    if key == state.reply then
        State state

    else
        State { state | reply = key, revision = state.revision + 1 }


{-| Clears the draft and target, preserving the DOM id and invalidating pending
acknowledgements. Long comments that were opened with "Show more" start closed
again. Use when beginning a different record's discussion.
-}
reset : State -> State
reset (State state) =
    State { state | draft = "", reply = Nothing, preview = False, revision = state.revision + 1, menu = Nothing, bodies = Dict.empty }


{-| The DOM id of a comment's `article` (of an event's line), unique on the page
and the same in every remote state. Give it to `Klar.focus` after Save or Cancel
of `editing` takes the editor away, name it as the opener of a dialog opened from
the comment's `menu` (`ConfirmDialog.open`, `Modal.open`), or use it as the
fragment of a "Copy link" address. A duplicate id's second record has a different
id of its own.
-}
commentId : Ids id -> id -> State -> String
commentId ids id (State state) =
    domIdOf state.id (Ids.toKey ids id)


domIdOf : String -> String -> String
domIdOf threadId key =
    threadId ++ "-comment-" ++ Internal.percentEncode key


{-| The id of a long comment's cut body (the `Klar.ShowMore` content; its button
is this plus "-toggle", its probe this plus "-probe"). Its own prefix keeps it
apart from articles and menus, and "-" is encoded in the key, so no suffix can
produce another body's id. The second record of a duplicate id has its own.
-}
bodyIdOf : String -> String -> Maybe Int -> String
bodyIdOf threadId key duplicate =
    case duplicate of
        Just index ->
            threadId ++ "-body-duplicate-" ++ String.fromInt index

        Nothing ->
            threadId ++ "-body-" ++ String.replace "-" "%2D" (Internal.percentEncode key)


{-| The "Show more" state of the body with this id: the one kept, or a closed one.
-}
bodyState : Dict.Dict String ShowMore.State -> String -> ShowMore.State
bodyState bodies bodyId =
    Dict.get bodyId bodies |> Maybe.withDefault (ShowMore.init bodyId)


{-| A body is cut with "Show more" only when it may be long: over this many
characters or with this many line breaks. Shorter bodies are drawn as before,
so no button flashes on short comments before the measurement; a candidate is
measured in the page and gets the button only when it is taller than `bodyLines`.
-}
longBody : String -> Bool
longBody body =
    String.length body > 280 || List.length (String.indexes "\n" body) >= bodyLines


{-| The cut of a long comment, in lines of the comment's text.
-}
bodyLines : Int
bodyLines =
    6


{-| The base id of a comment's menu. Its own prefix keeps it apart from the
articles' ids, and "-" is encoded in the key, so the suffixes Menu adds
("-trigger", "-popup" ...) can never produce another menu's id.
-}
menuIdOf : String -> String -> String
menuIdOf threadId key =
    threadId ++ "-menu-" ++ String.replace "-" "%2D" (Internal.percentEncode key)


{-| The menu of the comment with this key: the open one, or a closed one with its
own id (so every trigger has a unique, stable id).
-}
menuState : { a | id : String, menu : Maybe ( String, Menu.State ) } -> String -> Menu.State
menuState state key =
    case state.menu of
        Just ( open, current ) ->
            if open == key then
                current

            else
                Menu.init (menuIdOf state.id key)

        Nothing ->
            Menu.init (menuIdOf state.id key)


{-| An immutable snapshot of the body, parent and draft revision that was posted.
-}
type Submission id
    = Submission { body : String, parent : Maybe id, instance : String, revision : Int }


{-| Captures a nonblank draft and decodes its parent with your ids. Returns
Nothing for blank text or an undecodable parent. This pure accessor does not check
the current catalogue, length limit or remote freshness; `view` checks those too.
-}
submission : Ids id -> State -> Maybe (Submission id)
submission ids (State state) =
    let
        build parent =
            Submission { body = state.draft, parent = parent, instance = state.id, revision = state.revision }
    in
    if String.trim state.draft == "" then
        Nothing

    else
        case state.reply of
            Nothing ->
                Just (build Nothing)

            Just key ->
                Ids.fromKey ids key |> Maybe.map (Just >> build)


{-| The exact submitted text. It is not trimmed or reformatted.
-}
submissionBody : Submission id -> String
submissionBody (Submission sent) =
    sent.body


{-| The parent application id; Nothing means a top-level comment.
-}
submissionParent : Submission id -> Maybe id
submissionParent (Submission sent) =
    sent.parent


{-| Clears a successfully posted draft only when its instance and revision still
match. If the person typed or changed target meanwhile, their newer draft survives.
-}
acknowledge : Submission id -> State -> State
acknowledge (Submission sent) ((State state) as original) =
    if sent.instance == state.id && sent.revision == state.revision then
        -- the same discussion goes on: comments opened with "Show more" stay open
        case reset original of
            State cleared ->
                State { cleared | bodies = state.bodies }

    else
        original


{-| Optional thread interactions. Reading is enabled by default; posting is opt-in.
-}
type Attribute id msg
    = Attribute (Config id msg -> Config id msg)


type alias Config id msg =
    { onSubmit : Maybe (Submission id -> msg)
    , allowReplies : Bool
    , sending : Bool
    , error : Maybe String
    , maxLength : Int
    , onResolve : Maybe (id -> Bool -> msg)
    , actions : id -> List (Html msg)
    , menu : id -> List (Menu.Item msg)
    , editing : Maybe { id : id, editor : Html msg, onSave : msg, onCancel : msg, saving : Bool, error : Maybe String }
    , onLoadMore : Maybe msg
    , onRetry : Maybe msg
    , locale : Locale
    , settings : Settings
    }


{-| Adds the draft composer and explicit post button. Receives an exact snapshot;
the application sends it, updates comments and acknowledges success. Absent by default.
The composer's text area has the DOM id `<id>-draft` (the `init` id plus `-draft`),
so `Klar.focus (threadId ++ "-draft") NoOp` puts the cursor in it.
-}
onSubmit : (Submission id -> msg) -> Attribute id msg
onSubmit toMsg =
    Attribute (\c -> { c | onSubmit = Just toMsg })


{-| Shows or hides the Reply button on comments when `onSubmit` is set. Defaults to `True`.
Set to `False` for flat comment lists that still have a composer.
-}
allowReplies : Bool -> Attribute id msg
allowReplies value =
    Attribute (\c -> { c | allowReplies = value })


{-| Marks a pending post and blocks another submit. The draft stays editable so
the next comment can be written while the current one is sent. False by default.
-}
sending : Bool -> Attribute id msg
sending value =
    Attribute (\c -> { c | sending = value })


{-| A posting error announced above the composer. The draft is kept for retry.
Nothing by default. This is separate from failures to load comment history.
-}
errorMaybe : Maybe String -> Attribute id msg
errorMaybe value =
    Attribute (\c -> { c | error = value })


{-| The draft limit, default 10,000 UTF-16 code units, matching native text controls.
Over-limit text remains editable and is shown with an error, never truncated.
Configuration below zero means zero.
-}
maxLength : Int -> Attribute id msg
maxLength value =
    Attribute (\c -> { c | maxLength = max 0 value })


{-| Adds Resolve/Reopen controls. Receives the comment id and requested new state;
the application supplies `resolved` data and handles permissions/persistence.
These controls are disabled while history is stale or refreshing.
-}
onResolve : (id -> Bool -> msg) -> Attribute id msg
onResolve toMsg =
    Attribute (\c -> { c | onResolve = Just toMsg })


{-| Additional per-comment actions, keyed by your own id, drawn as visible
controls after Reply and Resolve. Empty by default. Use it for one or two
actions that deserve a visible button; put the rest in `menu`. Permission checks
and edit/delete confirmation belong to the application.
-}
actions : (id -> List (Html msg)) -> Attribute id msg
actions render =
    Attribute (\c -> { c | actions = render })


{-| A "more" menu on each comment, keyed by your own id: a
[Klar.Menu](Klar-Menu) of your items, such as Edit, Copy link and Delete (the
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

-}
menu : (id -> List (Menu.Item msg)) -> Attribute id msg
menu render =
    Attribute (\c -> { c | menu = render })


{-| The comment being edited and the application's editor for it, or Nothing (the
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

-}
editing : Maybe { id : id, editor : Html msg, onSave : msg, onCancel : msg, saving : Bool, error : Maybe String } -> Attribute id msg
editing value =
    Attribute (\c -> { c | editing = value })


{-| Adds a load-more action, including when no comments are loaded. Append the
response and focus the thread root in its handler if the button will disappear.
-}
onLoadMore : msg -> Attribute id msg
onLoadMore msg =
    Attribute (\c -> { c | onLoadMore = Just msg })


{-| Retry for loading failures and stale history. Absent by default.
-}
onRetry : msg -> Attribute id msg
onRetry msg =
    Attribute (\c -> { c | onRetry = Just msg })


{-| The language of the built-in text (`Settings.withLocale`; English without it) and the
time zone for creation and edit times and retained-data notices. Defaults to UTC.
-}
settings : Settings -> Attribute id msg
settings value =
    Attribute (\c -> { c | settings = value, locale = Settings.locale value })


{-| A named remote history and optional composer. The root id from `init` is
stable in every remote state. Replies and Markdown heading ids are scoped to it.
-}
view : (Msg -> msg) -> List (Attribute id msg) -> { label : String, ids : Ids id, comments : Remote (List (Comment id)) } -> State -> Html msg
view toMsg attributes data ((State state) as original) =
    let
        c =
            List.foldl (\(Attribute change) acc -> change acc)
                { onSubmit = Nothing, allowReplies = True, sending = False, error = Nothing, maxLength = 10000, onResolve = Nothing, actions = always [], menu = always [], editing = Nothing, onLoadMore = Nothing, onRetry = Nothing, locale = Locale.default, settings = Settings.default }
                attributes

        pick en nb =
            Locale.pick c.locale { en = en, nb = nb }

        key =
            Ids.toKey data.ids

        loaded =
            Remote.toMaybe data.comments |> Maybe.withDefault []

        known =
            List.foldr (\(Comment item) acc -> Dict.insert (key item.id) item acc) Dict.empty loaded

        anchorId value =
            domIdOf state.id value

        timeText at =
            Settings.dateTime (Settings.withLocale c.locale c.settings) at

        safe =
            Remote.toMaybe data.comments /= Nothing && not (Remote.isRefreshing data.comments) && not (Remote.isStale data.comments)

        parentExists =
            case state.reply of
                Just target ->
                    Dict.member target known

                Nothing ->
                    True

        excessive =
            String.length state.draft > c.maxLength

        render comments =
            let
                rows =
                    Structure.arrange (List.map (\((Comment item) as whole) -> { key = key item.id, parent = Maybe.map key item.parent, value = whole }) comments)

                row placed =
                    let
                        (Comment item) =
                            placed.value

                        domId =
                            case placed.suffix of
                                Nothing ->
                                    anchorId placed.key

                                Just index ->
                                    state.id ++ "-duplicate-" ++ String.fromInt index

                        warning =
                            case placed.link of
                                Structure.Missing ->
                                    Just (pick "Reply to a comment outside the loaded history" "Svar på en kommentar utenfor innlastet historikk")

                                Structure.Cycle ->
                                    Just (pick "Reply chain contains a cycle" "Svarkjeden inneholder en sirkel")

                                Structure.Duplicate ->
                                    Just (pick "Duplicate comment id" "Duplisert kommentar-ID")

                                _ ->
                                    Nothing

                        parentContext =
                            placed.parent |> Maybe.andThen (\parent -> Dict.get parent known |> Maybe.map (Tuple.pair parent))

                        duplicate =
                            placed.link == Structure.Duplicate

                        isNote =
                            item.kind == Note

                        -- "Comment by Ada" / "Internal note by Ada": the kind is in the name, not only in the tint
                        described =
                            if isNote then
                                pick "Internal note by " "Intern merknad fra " ++ item.author

                            else
                                pick "Comment by " "Kommentar fra " ++ item.author

                        edit =
                            c.editing
                                |> Maybe.andThen
                                    (\current ->
                                        if key current.id == placed.key && not duplicate && not item.removed then
                                            Just current

                                        else
                                            Nothing
                                    )

                        -- never `==` on the record: it holds Html and messages
                        beingEdited =
                            case edit of
                                Just _ ->
                                    True

                                Nothing ->
                                    False

                        menuItems =
                            if duplicate || beingEdited || item.removed then
                                []

                            else
                                c.menu item.id

                        rowAttrs =
                            [ Internal.cls [ "klar-comment-thread__row" ], Internal.styleVars [ ( "--klar-comment-depth", String.fromInt (min 3 placed.depth) ) ] ]
                    in
                    if item.kind == Event then
                        ( domId
                        , Html.li rowAttrs
                            [ Html.div [ Attr.id domId, Attr.tabindex -1, Internal.cls [ "klar-comment-thread__event" ] ]
                                [ Html.span [ Internal.cls [ "klar-comment-thread__event-text" ] ] [ Html.text item.body ]
                                , Html.span [ Internal.cls [ "klar-comment-thread__time" ] ] [ Html.text (timeText item.at) ]
                                , case warning of
                                    Just text ->
                                        Html.span [ Internal.cls [ "klar-comment-thread__notice" ] ] [ Html.text text ]

                                    Nothing ->
                                        Html.text ""
                                ]
                            ]
                        )

                    else
                        ( domId
                        , Html.li rowAttrs
                            [ Html.article
                                [ Attr.id domId
                                , Attr.tabindex -1
                                , Attr.attribute "aria-label" described
                                , Internal.cls
                                    (if isNote then
                                        [ "klar-comment-thread__comment", "klar-comment-thread__comment--internal" ]

                                     else
                                        [ "klar-comment-thread__comment" ]
                                    )
                                ]
                                [ Html.div [ Internal.cls [ "klar-comment-thread__byline" ] ]
                                    [ Avatar.view
                                        (Avatar.extraSmall
                                            :: Avatar.decorative
                                            :: (case item.authorImage of
                                                    Just src ->
                                                        [ Avatar.image src ]

                                                    Nothing ->
                                                        []
                                               )
                                        )
                                        item.author
                                    , case item.authorHref of
                                        Just target ->
                                            Link.view [ Link.standalone ] target item.author

                                        Nothing ->
                                            Html.strong [] [ Html.text item.author ]
                                    , Html.span [ Internal.cls [ "klar-comment-thread__time" ] ] [ Html.text (timeText item.at) ]
                                    , case item.editedAt of
                                        Just at ->
                                            Html.span [ Internal.cls [ "klar-comment-thread__time" ] ] [ Html.text (pick "Edited " "Redigert " ++ timeText at) ]

                                        Nothing ->
                                            Html.text ""
                                    , if isNote then
                                        Badge.view [ Badge.tone Theme.Warning, Badge.icon Icon.lock ] (pick "Internal note" "Intern merknad")

                                      else
                                        Html.text ""
                                    , if item.resolved then
                                        Badge.view [] (pick "Resolved" "Løst")

                                      else
                                        Html.text ""
                                    , if List.isEmpty menuItems then
                                        Html.text ""

                                      else
                                        Menu.view (CommentMenu placed.key >> toMsg)
                                            [ Menu.kebab
                                                ((if isNote then
                                                    pick "Actions for internal note by " "Handlinger for intern merknad fra "

                                                  else
                                                    pick "Actions for comment by " "Handlinger for kommentar fra "
                                                 )
                                                    ++ item.author
                                                    ++ ", "
                                                    ++ timeText item.at
                                                )
                                            , Menu.trigger [ Button.small ]
                                            , Menu.alignEnd
                                            , Menu.settings c.settings
                                            , Menu.items menuItems
                                            ]
                                            (menuState state placed.key)
                                    ]
                                , case warning of
                                    Just text ->
                                        Html.p [ Internal.cls [ "klar-comment-thread__notice" ] ] [ Html.text text ]

                                    Nothing ->
                                        Html.text ""
                                , case parentContext of
                                    Just ( parentKey, parent ) ->
                                        if duplicate then
                                            Html.text ""

                                        else
                                            Button.view [ Button.small, Button.link, Button.onClick (toMsg (FocusComment (anchorId parentKey))) ]
                                                (if parent.kind == Event then
                                                    pick "In reply to an update" "Som svar på en hendelse"

                                                 else
                                                    pick "In reply to " "Som svar til " ++ parent.author
                                                )

                                    Nothing ->
                                        Html.text ""
                                , if item.removed then
                                    Html.p [ Internal.cls [ "klar-comment-thread__removed" ] ] [ Html.text (pick "This comment was removed" "Denne kommentaren er fjernet") ]

                                  else
                                    case edit of
                                        Just current ->
                                            Html.div
                                                [ Internal.cls [ "klar-comment-thread__editor" ]
                                                , Attr.attribute "role" "group"
                                                , Attr.attribute "aria-label"
                                                    ((if isNote then
                                                        pick "Edit internal note by " "Rediger intern merknad fra "

                                                      else
                                                        pick "Edit comment by " "Rediger kommentar fra "
                                                     )
                                                        ++ item.author
                                                    )
                                                ]
                                                [ current.editor
                                                , -- the alert region is drawn with the editor, empty without an error, so a
                                                  -- failed save that arrives later is announced (AGENTS.md rule 4)
                                                  -- klar-live: one-shot drawn empty when the editor opens; only its text changes while the editor stays
                                                  Html.div [ Attr.attribute "role" "alert" ]
                                                    [ case current.error of
                                                        Just message ->
                                                            Html.div [ Internal.cls [ "klar-comment-thread__error" ] ] [ Html.text message ]

                                                        Nothing ->
                                                            Html.text ""
                                                    ]
                                                , Html.div [ Internal.cls [ "klar-comment-thread__actions" ] ]
                                                    [ Button.view [ Button.small, Button.primary, Button.loading current.saving, Button.ariaDisabled (not safe), Button.onClick current.onSave ] (pick "Save" "Lagre")
                                                    , Button.view [ Button.small, Button.ghost, Button.ariaDisabled current.saving, Button.onClick current.onCancel ] (pick "Cancel" "Avbryt")
                                                    ]
                                                ]

                                        Nothing ->
                                            let
                                                body =
                                                    Markdown.view [ Markdown.settings c.settings, Markdown.idPrefix (domId ++ "-md-"), Markdown.headingOffset 2 ] item.body
                                            in
                                            if longBody item.body then
                                                let
                                                    bodyId =
                                                        bodyIdOf state.id placed.key placed.suffix
                                                in
                                                -- The key is the text: an edit that arrives in place puts a new
                                                -- block in the page, which measures itself again.
                                                Keyed.node "div"
                                                    []
                                                    [ ( item.body
                                                      , ShowMore.view (Body bodyId >> toMsg)
                                                            [ ShowMore.lines bodyLines
                                                            , ShowMore.settings c.settings
                                                            , ShowMore.moreLabel
                                                                ((if isNote then
                                                                    pick "Show more of the internal note by " "Vis mer av den interne merknaden fra "

                                                                  else
                                                                    pick "Show more of the comment by " "Vis mer av kommentaren fra "
                                                                 )
                                                                    ++ item.author
                                                                )
                                                            , ShowMore.lessLabel
                                                                ((if isNote then
                                                                    pick "Show less of the internal note by " "Vis mindre av den interne merknaden fra "

                                                                  else
                                                                    pick "Show less of the comment by " "Vis mindre av kommentaren fra "
                                                                 )
                                                                    ++ item.author
                                                                )
                                                            ]
                                                            (bodyState state.bodies bodyId)
                                                            [ body ]
                                                      )
                                                    ]

                                            else
                                                body
                                , Html.div [ Internal.cls [ "klar-comment-thread__actions" ] ]
                                    (if duplicate || beingEdited then
                                        []

                                     else
                                        (case c.onSubmit of
                                            Just _ ->
                                                if c.allowReplies then
                                                    [ Button.view [ Button.small, Button.ghost, Button.onClick (toMsg (Reply placed.key)) ] (pick "Reply" "Svar") ]

                                                else
                                                    []

                                            Nothing ->
                                                []
                                        )
                                            ++ (case c.onResolve of
                                                    Just callback ->
                                                        [ Button.view [ Button.small, Button.ghost, Button.ariaDisabled (not safe), Button.onClick (callback item.id (not item.resolved)) ]
                                                            (if item.resolved then
                                                                pick "Reopen" "Åpne igjen"

                                                             else
                                                                pick "Resolve" "Marker som løst"
                                                            )
                                                        ]

                                                    Nothing ->
                                                        []
                                               )
                                            ++ c.actions item.id
                                    )
                                ]
                            ]
                        )

                commentCount =
                    List.length (List.filter (\(Comment item) -> item.kind /= Event) comments)
            in
            Html.div []
                [ Html.div [ Internal.cls [ "klar-comment-thread__count" ], Attr.attribute "role" "status" ]
                    [ Html.text
                        (Format.int c.locale commentCount
                            ++ " "
                            ++ Format.plural c.locale
                                commentCount
                                (Locale.pick c.locale
                                    { en = { one = "loaded comment", other = "loaded comments" }
                                    , nb = { one = "innlastet kommentar", other = "innlastede kommentarer" }
                                    }
                                )
                        )
                    ]
                , Keyed.ol [ Internal.cls [ "klar-comment-thread__list" ] ] (List.map row rows)
                , Collection.more c.locale c.onLoadMore
                ]

        composer =
            case c.onSubmit of
                Nothing ->
                    Html.text ""

                -- klar-live: verified the composer exists when the application gave onSubmit, which does not change while the thread is on screen
                Just submit ->
                    Html.div [ Internal.cls [ "klar-comment-thread__composer" ] ]
                        [ Html.div [ Internal.cls [ "klar-comment-thread__target" ] ]
                            [ case state.reply of
                                Nothing ->
                                    Html.strong [] [ Html.text (pick "New comment" "Ny kommentar") ]

                                Just target ->
                                    Html.span []
                                        [ Html.text
                                            (Dict.get target known
                                                |> Maybe.map
                                                    (\item ->
                                                        if item.kind == Event then
                                                            pick "Replying to an update" "Svarer på en hendelse"

                                                        else
                                                            pick "Replying to " "Svarer til " ++ item.author
                                                    )
                                                |> Maybe.withDefault (pick "Reply target is unavailable" "Kommentaren du svarer på er utilgjengelig")
                                            )
                                        ]
                            , if state.reply == Nothing then
                                Html.text ""

                              else
                                Button.view [ Button.small, Button.ghost, Button.onClick (toMsg StartNew) ] (pick "Start a new comment instead" "Skriv en ny kommentar i stedet")
                            ]
                        , -- the alert region is drawn from the first view, empty without an error, so that a
                          -- failure that arrives is announced (AGENTS.md rule 4); the box is inside it
                          Html.div [ Attr.attribute "role" "alert" ]
                            [ case c.error of
                                Just message ->
                                    Html.div [ Internal.cls [ "klar-comment-thread__error" ] ] [ Html.text message ]

                                Nothing ->
                                    Html.text ""
                            ]
                        , Html.div [ Internal.cls [ "klar-comment-thread__actions" ] ]
                            [ Button.view [ Button.small, Button.pressed (not state.preview), Button.onClick (toMsg (Preview False)) ] (pick "Write" "Skriv")
                            , Button.view [ Button.small, Button.pressed state.preview, Button.onClick (toMsg (Preview True)) ] (pick "Preview" "Forhåndsvis")
                            ]
                        , Html.div [ Attr.hidden state.preview ]
                            [ TextArea.view
                                [ TextArea.id (state.id ++ "-draft")
                                , TextArea.label (pick "Comment" "Kommentar")
                                , TextArea.hint (pick "Markdown supported. Enter inserts a new line." "Markdown støttes. Enter setter inn en ny linje.")
                                , TextArea.value state.draft
                                , TextArea.onInput (Draft >> toMsg)
                                , TextArea.minRows 3
                                , TextArea.maxRows 10
                                , TextArea.settings c.settings
                                , TextArea.errorMaybe
                                    (if excessive then
                                        Just (pick "Comment exceeds the character limit" "Kommentaren overskrider tegngrensen")

                                     else
                                        Nothing
                                    )
                                ]
                            ]
                        , Html.div [ Attr.hidden (not state.preview), Internal.cls [ "klar-comment-thread__preview" ], Attr.attribute "role" "region", Attr.attribute "aria-label" (pick "Comment preview" "Forhåndsvisning av kommentar"), Attr.tabindex 0 ]
                            [ if not state.preview then
                                Html.text ""

                              else if String.trim state.draft == "" then
                                Html.text (pick "Nothing to preview" "Ingenting å forhåndsvise")

                              else
                                Markdown.view [ Markdown.settings c.settings, Markdown.idPrefix (state.id ++ "-preview-md-"), Markdown.headingOffset 2 ] state.draft
                            ]
                        , Html.div [ Internal.cls [ "klar-comment-thread__footer" ] ]
                            [ Html.span
                                [ Internal.cls [ "klar-comment-thread__time" ]
                                , Attr.attribute "aria-live"
                                    (if excessive then
                                        "polite"

                                     else
                                        "off"
                                    )
                                ]
                                [ Html.text (Format.int c.locale (String.length state.draft) ++ " / " ++ Format.int c.locale c.maxLength) ]
                            , -- never `disabled`: the button has the focus when it sends, when the box
                              -- is empty after the send and while the comments are read again
                              case submission data.ids original of
                                Just sent ->
                                    Button.view [ Button.primary, Button.loading c.sending, Button.ariaDisabled (excessive || not safe || not parentExists), Button.onClick (submit sent) ] (pick "Post comment" "Publiser kommentar")

                                Nothing ->
                                    Button.view [ Button.primary, Button.ariaDisabled True ] (pick "Post comment" "Publiser kommentar")
                            ]
                        , if safe then
                            Html.text ""

                          else
                            Html.p [ Internal.cls [ "klar-comment-thread__notice" ] ] [ Html.text (pick "Load current comments before posting" "Last gjeldende kommentarer før du publiserer") ]
                        ]
    in
    Html.section [ Attr.id state.id, Attr.tabindex -1, Attr.attribute "aria-label" data.label, Internal.cls [ "klar-comment-thread" ] ]
        [ Html.div [ Internal.cls [ "klar-comment-thread__history" ] ]
            (Collection.view { locale = c.locale, settings = c.settings, onRetry = c.onRetry, onLoadMore = c.onLoadMore } (pick "No comments yet" "Ingen kommentarer ennå") data.comments render)
        , composer
        ]
