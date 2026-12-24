# Klar.UploadQueue

A local file-transfer workbench: validated file staging, an explicit add action, and an application-controlled queue with exact byte progress.

Import: `import Klar.UploadQueue as UploadQueue` | Group: Files and media

Types: `Msg`, `State`, `Status`, `Upload`, `Attribute`, `FileInfo`

## Signatures

```elm
view :
    (Msg -> msg)
    -> List (Attribute id msg)
    -> { label : String, ids : Ids.Ids id, uploads : List (Upload id), onAdd : List File.File -> msg }
    -> State
    -> Html msg

-- Staging
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State
update : Msg -> State -> ( State, Cmd Msg )
files : State -> List FileInfo
rawFiles : State -> List File.File
rejected : State -> List ( FileInfo, FileDrop.Problem )
canAdd : List (Attribute id msg) -> State -> Bool
clear : State -> State

-- Focus
focusNext : State -> Ids.Ids id -> List (Upload id) -> id -> msg -> Cmd msg

-- Queue entries
type Upload id  -- opaque: no constructors are exposed
type alias FileInfo = FileDrop.FileInfo
upload : { id : id, file : FileInfo } -> Upload id
withStatus : Status -> Upload id -> Upload id
withPreview : String -> Upload id -> Upload id

-- Transfer states
type Status  -- opaque: no constructors are exposed
pending : Status
transferring : { sent : Int, total : Maybe Int } -> Status
completed : Status
failed : Remote.Problem -> Status
cancelled : Status

-- Attributes
type Attribute id msg  -- opaque: no constructors are exposed
accept : List String -> Attribute id msg
maxSize : Int -> Attribute id msg
maxFiles : Int -> Attribute id msg
disabled : Bool -> Attribute id msg
addImmediately : Attribute id msg
onStart : (id -> msg) -> Attribute id msg
onStartAll : (List id -> msg) -> Attribute id msg
onRetryAll : msg -> Attribute id msg
onRetry : (id -> msg) -> Attribute id msg
onCancel : (id -> msg) -> Attribute id msg
onRemove : (id -> msg) -> Attribute id msg
settings : Settings.Settings -> Attribute id msg
```

## Documentation

A local file-transfer workbench: validated file staging, an explicit add
action, and an application-controlled queue with exact byte progress.

Use when: users upload several files and need to inspect validation, progress, failures and cancellation per file.
Do not use when: choosing attachments is the whole task; use `Klar.FileDrop`.
Quick path: `init`, `update`, `view`, `upload`, `withStatus`

    import Klar.UploadQueue as UploadQueue

    -- model: { uploadPicker : UploadQueue.State } -- UploadQueue.init "order-files"
    -- update:
    UploadPickerMsg inner ->
        let
            ( uploadPicker, cmd ) =
                UploadQueue.update inner model.uploadPicker
        in
        ( { model | uploadPicker = uploadPicker }, Cmd.map UploadPickerMsg cmd )

    -- view:
    UploadQueue.view UploadPickerMsg
        [ UploadQueue.accept [ ".pdf", "image/*" ]
        , UploadQueue.maxSize 10000000
        , UploadQueue.maxFiles 5
        , UploadQueue.onStart StartUpload
        , UploadQueue.onRetry RetryUpload
        , UploadQueue.onCancel CancelUpload
        , UploadQueue.onRemove RemoveUpload
        ]
        { label = "Order attachments", ids = uploadIds
        , uploads = model.uploads, onAdd = AddFilesToQueue
        }
        model.uploadPicker

**Nothing to upload, nothing drawn.** While there are no `uploads` the view is only the
file chooser (with what was chosen, and its button "Add files to queue"), so it fits in a
reply box or a dialog with one file. The summary and the rows come with the first upload.

**The application owns transmission.** `onAdd` receives the accepted browser
`File` values only after the person clicks "Add files to queue" (or at once, with
`addImmediately`: see "One tap" below). Give them your
own ids, keep the files in your model, add `upload` values and `clear` the staging
state. No request starts until your application starts one. The component reads
neither file contents nor HTTP, and performs no automatic retry. Metadata in the
queue is separate from source `File` values; persisting metadata cannot restore a
browser file after a reload.

The queue is local data, so it is a plain list rather than `Remote`. Each transfer
has its own explicit status. Use `RemoteView` around separately fetched upload
history if that is part of the page. Queue ids must be unique; duplicate keys
keep every row visible but disable ambiguous transfer actions with an explicit warning.

**Progress is bytes, not completion.** `transferring` draws exact sent/total byte
counts, without rounding a nearly finished upload to 100%. Unknown totals are
indeterminate. A zero-byte transfer waits for confirmation. Sending every byte
still says "Waiting for confirmation" until the application supplies `completed`.
Negative counts and sent counts exceeding the total remain visible as invalid
reports; they are never quietly clamped into a successful-looking bar.

**Validation and focus.** Staging reuses `Klar.FileDrop`, including extension/MIME,
size, count and duplicate checks, and keeps rejected selections visible. Removing
another staged file can resolve duplicate and count-limit rejections. Staging is
bound to the rules under which it began. Changing a rule disables adding that
batch, with an explicit message to clear it and choose files again. Files remain
visible; no selection is discarded or silently reinterpreted. `canAdd` exposes
the same check for application submission controls.
The add action is unavailable until rejections are resolved and actual browser
files exist. Limits apply to each staged batch, not completed queue history.
A failed row's reason (the problem's title and explanation) has the id
`<queue id>-<key>-problem`, and its buttons name it
with `aria-describedby`, so a screen reader says why it failed at the button. Row
buttons have stable ids `<queue id>-<key>-start`, `-retry`, `-cancel` and `-remove`.
The region's `init` id is a stable focus target: when a retry/start/cancel action
disappears after your update, run `Klar.focus "order-files" NoOp` in that handler;
after removing a row use `focusNext`, which goes to the neighbouring row. The view's
"Clear selection" action restores focus to its file chooser; the pure `clear`
function does not move focus. "Add files to queue" keeps focus after the press while
the queue has uploads (it then waits, dimmed, for the next choice). When your `onAdd`
puts nothing in `uploads` it goes away: run `Klar.focus "<init id>-choose" NoOp`.
"Add files to queue" reads "Add file to queue" when one file is chosen.

**One tap.** On a phone, choosing a photo is the decision; a second press of
"Add files to queue" is one step too many. With `addImmediately`, files that are
chosen, dropped or pasted go straight to `onAdd` when the whole batch is accepted,
and the add button is hidden while staging is empty. Your `onAdd` handler is the
same: keep the files, add `upload` values, `clear` the staging (required: it also
ends the drop zone's drag highlight, because the drop went to `onAdd`, not to
staging) and, if you like, start the transfers there. As without the attribute, take each
file's name, size and type from the `File` that `onAdd` receives, not from `files`
(see `view`). Also return
`Klar.focus "<init id>-choose" NoOp`, the file chooser: after a press of "Add
files to queue" that button goes away, and focus must not fall to the page. A
batch with a rejected file stays in staging, shown with its reasons as without
the attribute; once the person removes the rejected files (or clears the
selection and chooses again) the "Add files to queue" button adds the rest; files
chosen meanwhile join that staging and are added with it. `maxFiles` limits what
is staged at once; files already in the queue are not counted. The queue's live
region then also ends with how many files are in the queue ("3 files in the
queue"), after any failure it says, so a screen reader hears every arrival.

    UploadQueue.view UploadPickerMsg
        [ UploadQueue.accept [ "image/*" ]
        , UploadQueue.addImmediately
        , UploadQueue.onRetry StartUpload
        , UploadQueue.onCancel CancelUpload
        , UploadQueue.onRemove RemoveUpload
        , UploadQueue.settings model.settings
        ]
        { label = "Delivery photos"
        , ids = uploadIds
        , uploads = model.uploads
        , onAdd = AddAndStart
        }
        model.uploadPicker

**Image preview.** Give an upload a preview URL with `withPreview` and its row
shows a small square thumbnail (40 px, cropped to fill). The application makes the URL
(`File.toUrl` in a command, or a thumbnail link from the server); the library reads no file.
`File.toUrl` reads the whole file into memory as a `data:` URL about a third larger than
the file, and keeps it in your model, so preview only small images (a few MB) and use a
server thumbnail for the rest. The file name is already in the row, so the image is
decorative (`alt=""`).

    UploadQueue.upload { id = id, file = info } |> UploadQueue.withPreview dataUrl

**Totals and announcements.** The summary bar is text: how many files there are and
how many have each status, without the statuses that no file has ("3 files · 1 waiting ·
2 completed"), the bytes sent of the bytes expected ("12 MB of 40 MB"; rows with unknown, zero or invalid
totals are left out, and nothing is said when no bytes are expected) and, when
staging has rejected files, "2 rejected". It is there while there are uploads. When bytes are expected, an overall
progress bar (`role="progressbar"`, `aria-valuenow`, `aria-valuemin`, `aria-valuemax`
and `aria-valuetext` "12 MB of 40 MB") sits below the text. A transferring row also shows its percent,
rounded down, so 1199 of 1200 bytes never reads 100%. The queue has exactly one
live region (`role="status"`, hidden from sight, always in the page). It says the
latest failure (and how many more), else an invalid progress report, else that all
files completed. Rows and the summary are not live regions, so one change is spoken once.

### `view`

```elm
view :
    (Msg -> msg)
    -> List (Attribute id msg)
    -> { label : String, ids : Ids.Ids id, uploads : List (Upload id), onAdd : List File.File -> msg }
    -> State
    -> Html msg
```

Draws validated staging and the controlled queue. `label` names the region;
`ids` writes unique application ids; `onAdd` receives actual accepted files only
after an explicit click, or as soon as they are chosen with `addImmediately`. It
does not also clear staging or start a request.

In both modes, make each `upload`'s `FileInfo` from the `File` values that `onAdd`
receives: `{ name = File.name file, size = File.size file, mime = File.mime file }`.
Do not read `files` in that handler: it is the staging before this choice, not the
files `onAdd` carries (with `addImmediately` it is usually empty).

## Staging

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

The file chooser's local state. Queue entries and source files are application data.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

File-staging interactions. Route them through `update`.

### `init`

```elm
init : String -> State
```

Creates empty staging. The string is a DOM id unique on the page and the
stable queue focus target; the file chooser uses this id with `-choose` appended.

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Updates staging and keeps file-picker focus after removing or clearing files.
Transfer status and requests remain in your application's update.

### `files`

```elm
files : State -> List FileInfo
```

Metadata of accepted staged files, in selection order. Rejected files are excluded.
It describes the staging, not the files an `onAdd` carries (see `view`).

### `rawFiles`

```elm
rawFiles : State -> List File.File
```

Actual accepted browser files, without reading them. Only these are eligible
for the explicit add-to-queue action.

### `rejected`

```elm
rejected : State -> List ( FileInfo, FileDrop.Problem )
```

Every rejected staged file and its `Klar.FileDrop.Problem`, in selection order.

### `canAdd`

```elm
canAdd : List (Attribute id msg) -> State -> Bool
```

Whether staging can be added under the current rules: actual browser files
exist, no rejected selections remain, the original policy still matches and the
component is enabled. Use this alongside `rawFiles` for a custom submit action.

### `clear`

```elm
clear : State -> State
```

Clears only staging; it never removes queued transfers or moves focus. Call
after copying `rawFiles` to your model. The view's clear action also restores focus.

## Focus

### `focusNext`

```elm
focusNext : State -> Ids.Ids id -> List (Upload id) -> id -> msg -> Cmd msg
```

Moves focus after your application removes a row, because the button that was
clicked is gone. Focus goes to the first button of the next row, else of the row
before it, else to the queue (`init` id), and at last to the start of the page. Give it
the uploads as they were **before** you removed the row, and the id that goes.

A `Cancel` keeps the row but replaces its Cancel button with Retry and Remove, so
the focused button is gone there too: send focus to the queue with
`Klar.focus "<init id>" NoOp`.

    -- update:
    RemoveUpload id ->
        ( { model | uploads = List.filter (\u -> u.id /= id) model.uploads }
        , UploadQueue.focusNext model.uploadPicker ids (List.map toUpload model.uploads) id NoOp
        )

## Queue entries

### `Upload`

```elm
type Upload id  -- opaque: no constructors are exposed
```

One application-identified transfer, with immutable file metadata and a status.

### `FileInfo`

```elm
type alias FileInfo = FileDrop.FileInfo
```

The file's name, byte size and MIME type. This is metadata, not a browser file.

### `upload`

```elm
upload : { id : id, file : FileInfo } -> Upload id
```

Creates a pending transfer from an application id and file metadata. Keep
its browser `File` separately in your own model.

### `withStatus`

```elm
withStatus : Status -> Upload id -> Upload id
```

Replaces a transfer's status after your application receives new information.
The component does not start, retry, finish or cancel a transfer by itself.

### `withPreview`

```elm
withPreview : String -> Upload id -> Upload id
```

Gives the row a thumbnail: a URL the browser can show as an image, such as the
result of `File.toUrl` (a `data:` URL that holds the whole file in memory: use it for
small images only) or a link to a thumbnail on your server. The thumbnail is 40 px
square, cropped to fill, and decorative because the file name is in the row. An empty
URL shows no thumbnail, and without one the row has the file icon. The URL must stay
valid while the row is shown.

    UploadQueue.upload { id = 1, file = info }
        |> UploadQueue.withPreview "/thumbnails/shelf-photo.png"

## Transfer states

### `Status`

```elm
type Status  -- opaque: no constructors are exposed
```

A transfer's explicit state. Use the constructors below; the set can grow
without adding public union constructors.

### `pending`

```elm
pending : Status
```

Waiting for an explicit start action. This is a new upload's default state.

### `transferring`

```elm
transferring : { sent : Int, total : Maybe Int } -> Status
```

Bytes sent and optional total bytes, supplied by your transport. Unknown or
zero totals are indeterminate; inconsistent reports stay visibly invalid. Even a
fully sent transfer waits for `completed` before it is called complete.

### `completed`

```elm
completed : Status
```

The server has confirmed completion. No transfer actions remain except removal.

### `failed`

```elm
failed : Remote.Problem -> Status
```

A transfer failed. The row shows the problem's title and explanation
(`Remote.title`, `Remote.detail`) as its reason, which its buttons name with
`aria-describedby`. Retry appears only if an `onRetry` callback is supplied
and `Remote.isRetryable` says trying again can help.

To show the server's own messages, such as the field messages of a 422, make them
the problem's explanation with `Remote.withDetail` where you build the problem. The
explanation keeps its line breaks, so messages joined with `"\n"` are shown one per
line:

    -- the body of a 422, kept with Remote.withBody: { ..., "fields": { "date": "The date is in a closed period" } }
    case Remote.extension "fields" (Decode.dict Decode.string) problem of
        Just fields ->
            if Dict.isEmpty fields then
                UploadQueue.failed problem

            else
                UploadQueue.failed (Remote.withDetail (String.join "\n" (Dict.values fields)) problem)

        Nothing ->
            UploadQueue.failed problem

The member's name is your backend's; the library reads no body by itself. A blank
explanation hides it, as everywhere a `Remote.Problem` is drawn.

### `cancelled`

```elm
cancelled : Status
```

Cancellation was confirmed by the application. An explicit retry is available
when supplied; a cancel click itself does not manufacture this state.

## Attributes

### `Attribute`

```elm
type Attribute id msg  -- opaque: no constructors are exposed
```

Optional staging rules and transfer actions. Later attributes win.

### `accept`

```elm
accept : List String -> Attribute id msg
```

Allowed extensions (`.pdf`), MIME types or groups (`image/*`) for staging.
Defaults to all file types. Native selection and drops use the same rules.

### `maxSize`

```elm
maxSize : Int -> Attribute id msg
```

Maximum staged file size in bytes, inclusive. No limit by default. A negative
limit accepts no files; it is never silently converted into an unlimited value.

### `maxFiles`

```elm
maxFiles : Int -> Attribute id msg
```

Maximum accepted files in one staged batch, not the length of queue history.
No limit by default. A limit of one uses FileDrop's replace-on-next-choice mode.

### `disabled`

```elm
disabled : Bool -> Attribute id msg
```

Disables file selection and every action while `True`. Statuses stay visible.
Defaults to `False`.

### `addImmediately`

```elm
addImmediately : Attribute id msg
```

Sends chosen, dropped or pasted files straight to `onAdd`, with no
"Add files to queue" press: one tap for a photo on a phone. Off by default, so
staging waits for the explicit add.

Files go to `onAdd` only when the batch they make would be added by the button:
every file accepted, real browser files, the rules unchanged, not `disabled`.
Otherwise they stay in staging with their reasons, and the button (shown again
while staging has files) adds them once the rejected ones are removed. Removing a
staged file never adds by itself. The view does not keep the files: your `onAdd`
handler does, as without the attribute. It must call `clear`, which also ends the
drop zone's drag highlight (the drop went to `onAdd`, so staging never saw it end),
and it should move focus to the file chooser, `<init id>-choose`, because after a
press of "Add files to queue" that button is gone. While this is on, the queue's
live region ends with how many files the queue holds ("3 files in the queue"),
also after a failure it says, so the arrival of every file is heard.

Files that go straight to `onAdd` never enter staging, so `files` does not
describe them: build each `FileInfo` from the `File` values `onAdd` receives
(`File.name`, `File.size`, `File.mime`; see `view`), as below.

    import File exposing (File)

    UploadQueue.addImmediately

    -- model: { uploads : List (UploadQueue.Upload Int), sources : Dict Int File, nextId : Int, ... }
    -- update:
    AddAndStart chosen ->
        let
            numbered =
                List.indexedMap (\i file -> ( model.nextId + i, file )) chosen

            -- from the File, not from UploadQueue.files (the staging)
            info file =
                { name = File.name file, size = File.size file, mime = File.mime file }
        in
        ( { model
            | uploads = model.uploads ++ List.map (\( id, file ) -> UploadQueue.upload { id = id, file = info file }) numbered
            , sources = Dict.union model.sources (Dict.fromList numbered)
            , nextId = model.nextId + List.length chosen
            , uploadPicker = UploadQueue.clear model.uploadPicker
          }
        , Cmd.batch (Klar.focus "delivery-photos-choose" NoOp :: List.map startRequest numbered)
        )

### `onStart`

```elm
onStart : (id -> msg) -> Attribute id msg
```

Adds a start action to pending transfers. The callback receives the application id.

### `onStartAll`

```elm
onStartAll : (List id -> msg) -> Attribute id msg
```

Adds a bulk start action sending only pending ids in queue order. Disabled
when none are pending; retries never join this action.

### `onRetryAll`

```elm
onRetryAll : msg -> Attribute id msg
```

Adds a "Try all again" button to the summary bar, shown only while two or
more transfers have failed with a problem that can be retried (`Remote.isRetryable`). It sends your message and no ids: your application
retries its own failed files, as it does for `onRetry`.

    UploadQueue.onRetryAll RetryFailed

    -- update:
    RetryFailed ->
        ( { model | uploads = List.map restartIfFailed model.uploads }, Cmd.none )

### `onRetry`

```elm
onRetry : (id -> msg) -> Attribute id msg
```

Adds retry to retryable failures and confirmed cancellations. Nothing retries
automatically, and retrying sends only the application's upload id.

### `onCancel`

```elm
onCancel : (id -> msg) -> Attribute id msg
```

Adds a cancel request to active transfers. Keep the transfer active until
your transport confirms cancellation or completion.

### `onRemove`

```elm
onRemove : (id -> msg) -> Attribute id msg
```

Adds removal to pending and terminal transfers. Active transfers must be
cancelled before removal, so no running request is silently forgotten.

### `settings`

```elm
settings : Settings.Settings -> Attribute id msg
```

The settings of the application (`Klar.Settings`): the language of the built-in text and numbers, English by default.
