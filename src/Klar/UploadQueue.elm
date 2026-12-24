module Klar.UploadQueue exposing
    ( view
    , State, init, Msg, update, files, rawFiles, rejected, canAdd, clear
    , focusNext
    , Upload, upload, withStatus, withPreview, FileInfo
    , Status, pending, transferring, completed, failed, cancelled
    , Attribute, accept, maxSize, maxFiles, disabled, addImmediately, onStart, onStartAll, onRetryAll, onRetry, onCancel, onRemove, settings
    )

{-| A local file-transfer workbench: validated file staging, an explicit add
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

@docs view


# Staging

@docs State, init, Msg, update, files, rawFiles, rejected, canAdd, clear


# Focus

@docs focusNext


# Queue entries

@docs Upload, upload, withStatus, withPreview, FileInfo


# Transfer states

@docs Status, pending, transferring, completed, failed, cancelled


# Attributes

@docs Attribute, accept, maxSize, maxFiles, disabled, addImmediately, onStart, onStartAll, onRetryAll, onRetry, onCancel, onRemove, settings

-}

import File exposing (File)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Klar.Button as Button
import Klar.FileDrop as FileDrop
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.UploadQueue.Focus as Focus
import Klar.UploadQueue.Pick as Pick
import Set


{-| The file's name, byte size and MIME type. This is metadata, not a browser file.
-}
type alias FileInfo =
    FileDrop.FileInfo


{-| The file chooser's local state. Queue entries and source files are application data.
-}
type State
    = State { id : String, picker : FileDrop.State, policy : Maybe Policy, invalidated : Bool }


type alias Policy =
    { accept : List String, maxSize : Maybe Int, maxFiles : Maybe Int }


{-| Creates empty staging. The string is a DOM id unique on the page and the
stable queue focus target; the file chooser uses this id with `-choose` appended.
-}
init : String -> State
init id =
    State { id = id, picker = FileDrop.init (id ++ "-choose"), policy = Nothing, invalidated = False }


{-| File-staging interactions. Route them through `update`.
-}
type Msg
    = Picker Policy FileDrop.Msg
    | ClearStaging
    | NoOp


{-| Updates staging and keeps file-picker focus after removing or clearing files.
Transfer status and requests remain in your application's update.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    case msg of
        Picker rules inner ->
            let
                ( picker, cmd ) =
                    FileDrop.update inner state.picker

                wasEmpty =
                    pickerEmpty state.picker

                nowEmpty =
                    pickerEmpty picker

                changed =
                    ( FileDrop.values state.picker, FileDrop.rejected state.picker ) /= ( FileDrop.values picker, FileDrop.rejected picker )
            in
            ( State
                { state
                    | picker = picker
                    , policy =
                        if nowEmpty then
                            Nothing

                        else if wasEmpty then
                            Just rules

                        else
                            state.policy
                    , invalidated = not nowEmpty && not wasEmpty && (state.invalidated || (changed && state.policy /= Just rules))
                }
            , Cmd.map (Picker rules) cmd
            )

        ClearStaging ->
            ( clear (State state), Internal.focus (state.id ++ "-choose") NoOp )

        NoOp ->
            ( State state, Cmd.none )


{-| Metadata of accepted staged files, in selection order. Rejected files are excluded.
It describes the staging, not the files an `onAdd` carries (see `view`).
-}
files : State -> List FileInfo
files (State state) =
    FileDrop.values state.picker


{-| Actual accepted browser files, without reading them. Only these are eligible
for the explicit add-to-queue action.
-}
rawFiles : State -> List File
rawFiles (State state) =
    FileDrop.rawFiles state.picker


{-| Every rejected staged file and its `Klar.FileDrop.Problem`, in selection order.
-}
rejected : State -> List ( FileInfo, FileDrop.Problem )
rejected (State state) =
    FileDrop.rejected state.picker


pickerEmpty : FileDrop.State -> Bool
pickerEmpty picker =
    List.isEmpty (FileDrop.values picker) && List.isEmpty (FileDrop.rejected picker)


{-| Whether staging can be added under the current rules: actual browser files
exist, no rejected selections remain, the original policy still matches and the
component is enabled. Use this alongside `rawFiles` for a custom submit action.
-}
canAdd : List (Attribute id msg) -> State -> Bool
canAdd attributes ((State state) as staging) =
    let
        c =
            configure attributes
    in
    not c.disabled
        && not state.invalidated
        && state.policy
        == Just (policyOf c)
        && not (List.isEmpty (rawFiles staging))
        && List.isEmpty (rejected staging)


{-| Clears only staging; it never removes queued transfers or moves focus. Call
after copying `rawFiles` to your model. The view's clear action also restores focus.
-}
clear : State -> State
clear (State state) =
    State { state | picker = FileDrop.clear state.picker, policy = Nothing, invalidated = False }


{-| A transfer's explicit state. Use the constructors below; the set can grow
without adding public union constructors.
-}
type Status
    = Pending
    | Transferring { sent : Int, total : Maybe Int }
    | Completed
    | Failed Remote.Problem
    | Cancelled


{-| Waiting for an explicit start action. This is a new upload's default state.
-}
pending : Status
pending =
    Pending


{-| Bytes sent and optional total bytes, supplied by your transport. Unknown or
zero totals are indeterminate; inconsistent reports stay visibly invalid. Even a
fully sent transfer waits for `completed` before it is called complete.
-}
transferring : { sent : Int, total : Maybe Int } -> Status
transferring =
    Transferring


{-| The server has confirmed completion. No transfer actions remain except removal.
-}
completed : Status
completed =
    Completed


{-| A transfer failed. The row shows the problem's title and explanation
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

-}
failed : Remote.Problem -> Status
failed =
    Failed


{-| Cancellation was confirmed by the application. An explicit retry is available
when supplied; a cancel click itself does not manufacture this state.
-}
cancelled : Status
cancelled =
    Cancelled


{-| One application-identified transfer, with immutable file metadata and a status.
-}
type Upload id
    = Upload { id : id, file : FileInfo, status : Status, preview : Maybe String }


{-| Creates a pending transfer from an application id and file metadata. Keep
its browser `File` separately in your own model.
-}
upload : { id : id, file : FileInfo } -> Upload id
upload data =
    Upload { id = data.id, file = data.file, status = Pending, preview = Nothing }


{-| Replaces a transfer's status after your application receives new information.
The component does not start, retry, finish or cancel a transfer by itself.
-}
withStatus : Status -> Upload id -> Upload id
withStatus status (Upload data) =
    Upload { data | status = status }


{-| Gives the row a thumbnail: a URL the browser can show as an image, such as the
result of `File.toUrl` (a `data:` URL that holds the whole file in memory: use it for
small images only) or a link to a thumbnail on your server. The thumbnail is 40 px
square, cropped to fill, and decorative because the file name is in the row. An empty
URL shows no thumbnail, and without one the row has the file icon. The URL must stay
valid while the row is shown.

    UploadQueue.upload { id = 1, file = info }
        |> UploadQueue.withPreview "/thumbnails/shelf-photo.png"

-}
withPreview : String -> Upload id -> Upload id
withPreview url (Upload data) =
    Upload
        { data
            | preview =
                if String.trim url == "" then
                    Nothing

                else
                    Just url
        }


{-| Optional staging rules and transfer actions. Later attributes win.
-}
type Attribute id msg
    = Attribute (Config id msg -> Config id msg)


type alias Config id msg =
    { accept : List String
    , maxSize : Maybe Int
    , maxFiles : Maybe Int
    , disabled : Bool
    , addImmediately : Bool
    , onStart : Maybe (id -> msg)
    , onStartAll : Maybe (List id -> msg)
    , onRetryAll : Maybe msg
    , onRetry : Maybe (id -> msg)
    , onCancel : Maybe (id -> msg)
    , onRemove : Maybe (id -> msg)
    , locale : Locale
    }


configure : List (Attribute id msg) -> Config id msg
configure attributes =
    List.foldl (\(Attribute change) acc -> change acc)
        { accept = [], maxSize = Nothing, maxFiles = Nothing, disabled = False, addImmediately = False, onStart = Nothing, onStartAll = Nothing, onRetryAll = Nothing, onRetry = Nothing, onCancel = Nothing, onRemove = Nothing, locale = Locale.default }
        attributes


policyOf : Config id msg -> Policy
policyOf c =
    { accept = c.accept |> List.map (String.trim >> String.toLower) |> Set.fromList |> Set.toList
    , maxSize = c.maxSize
    , maxFiles = c.maxFiles
    }


{-| Allowed extensions (`.pdf`), MIME types or groups (`image/*`) for staging.
Defaults to all file types. Native selection and drops use the same rules.
-}
accept : List String -> Attribute id msg
accept patterns =
    Attribute (\c -> { c | accept = patterns })


{-| Maximum staged file size in bytes, inclusive. No limit by default. A negative
limit accepts no files; it is never silently converted into an unlimited value.
-}
maxSize : Int -> Attribute id msg
maxSize bytes =
    Attribute (\c -> { c | maxSize = Just bytes })


{-| Maximum accepted files in one staged batch, not the length of queue history.
No limit by default. A limit of one uses FileDrop's replace-on-next-choice mode.
-}
maxFiles : Int -> Attribute id msg
maxFiles count =
    Attribute (\c -> { c | maxFiles = Just count })


{-| Disables file selection and every action while `True`. Statuses stay visible.
Defaults to `False`.
-}
disabled : Bool -> Attribute id msg
disabled value =
    Attribute (\c -> { c | disabled = value })


{-| Sends chosen, dropped or pasted files straight to `onAdd`, with no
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

-}
addImmediately : Attribute id msg
addImmediately =
    Attribute (\c -> { c | addImmediately = True })


{-| Adds a start action to pending transfers. The callback receives the application id.
-}
onStart : (id -> msg) -> Attribute id msg
onStart toMsg =
    Attribute (\c -> { c | onStart = Just toMsg })


{-| Adds a bulk start action sending only pending ids in queue order. Disabled
when none are pending; retries never join this action.
-}
onStartAll : (List id -> msg) -> Attribute id msg
onStartAll toMsg =
    Attribute (\c -> { c | onStartAll = Just toMsg })


{-| Adds a "Try all again" button to the summary bar, shown only while two or
more transfers have failed with a problem that can be retried (`Remote.isRetryable`). It sends your message and no ids: your application
retries its own failed files, as it does for `onRetry`.

    UploadQueue.onRetryAll RetryFailed

    -- update:
    RetryFailed ->
        ( { model | uploads = List.map restartIfFailed model.uploads }, Cmd.none )

-}
onRetryAll : msg -> Attribute id msg
onRetryAll message =
    Attribute (\c -> { c | onRetryAll = Just message })


{-| Adds retry to retryable failures and confirmed cancellations. Nothing retries
automatically, and retrying sends only the application's upload id.
-}
onRetry : (id -> msg) -> Attribute id msg
onRetry toMsg =
    Attribute (\c -> { c | onRetry = Just toMsg })


{-| Adds a cancel request to active transfers. Keep the transfer active until
your transport confirms cancellation or completion.
-}
onCancel : (id -> msg) -> Attribute id msg
onCancel toMsg =
    Attribute (\c -> { c | onCancel = Just toMsg })


{-| Adds removal to pending and terminal transfers. Active transfers must be
cancelled before removal, so no running request is silently forgotten.
-}
onRemove : (id -> msg) -> Attribute id msg
onRemove toMsg =
    Attribute (\c -> { c | onRemove = Just toMsg })


{-| The settings of the application (`Klar.Settings`): the language of the built-in text and numbers, English by default.
-}
settings : Settings -> Attribute id msg
settings given =
    Attribute (\c -> { c | locale = Settings.locale given })


{-| Draws validated staging and the controlled queue. `label` names the region;
`ids` writes unique application ids; `onAdd` receives actual accepted files only
after an explicit click, or as soon as they are chosen with `addImmediately`. It
does not also clear staging or start a request.

In both modes, make each `upload`'s `FileInfo` from the `File` values that `onAdd`
receives: `{ name = File.name file, size = File.size file, mime = File.mime file }`.
Do not read `files` in that handler: it is the staging before this choice, not the
files `onAdd` carries (with `addImmediately` it is usually empty).

-}
view :
    (Msg -> msg)
    -> List (Attribute id msg)
    -> { label : String, ids : Ids id, uploads : List (Upload id), onAdd : List File -> msg }
    -> State
    -> Html msg
view toMsg attributes data ((State state) as staging) =
    let
        c =
            configure attributes

        pick en nb =
            Locale.pick c.locale { en = en, nb = nb }

        actualFiles =
            rawFiles staging

        hasStaging =
            not (List.isEmpty (files staging) && List.isEmpty (rejected staging))

        policyChanged =
            hasStaging && (state.invalidated || state.policy /= Just (policyOf c))

        rules =
            policyOf c

        -- with addImmediately, a choice that makes a ready batch goes to onAdd instead of staging
        pickerMsg inner =
            if c.addImmediately then
                let
                    ( next, _ ) =
                        update (Picker rules inner) staging

                    shape s =
                        { accepted = files s, count = List.length (files s) + List.length (rejected s) }
                in
                if Pick.addsAtOnce { before = shape staging, after = shape next, ready = canAdd attributes next } then
                    data.onAdd (rawFiles next)

                else
                    toMsg (Picker rules inner)

            else
                toMsg (Picker rules inner)

        pendingIds =
            List.filterMap
                (\(Upload item) ->
                    if item.status == Pending then
                        Just item.id

                    else
                        Nothing
                )
                data.uploads

        ambiguousIds =
            (data.uploads |> List.map (\(Upload item) -> Ids.toKey data.ids item.id) |> Set.fromList |> Set.size) /= List.length data.uploads

        failedCount =
            List.length (List.filter (\(Upload item) -> isRetryableFailure item.status) data.uploads)

        -- a status no file has is not mentioned
        count predicate word =
            case List.length (List.filter (\(Upload item) -> predicate item.status) data.uploads) of
                0 ->
                    Nothing

                n ->
                    Just (Format.int c.locale n ++ word)

        fileCount =
            List.length data.uploads

        summary =
            String.join " · "
                (List.filterMap identity
                    [ Just (Format.int c.locale fileCount ++ " " ++ Format.plural c.locale fileCount { one = pick "file" "fil", other = pick "files" "filer" })
                    , count ((==) Pending) (pick " waiting" " venter")
                    , count
                        (\status ->
                            case status of
                                Transferring _ ->
                                    True

                                _ ->
                                    False
                        )
                        (pick " transferring" " overføres")
                    , count
                        (\status ->
                            case status of
                                Failed _ ->
                                    True

                                _ ->
                                    False
                        )
                        (pick " failed" " feilet")
                    , count ((==) Completed) (pick " completed" " fullført")
                    , count ((==) Cancelled) (pick " cancelled" " avbrutt")
                    ]
                )
                ++ (case byteTotals data.uploads of
                        Just ( sent, total ) ->
                            " · " ++ Format.bytes c.locale sent ++ pick " of " " av " ++ Format.bytes c.locale total

                        Nothing ->
                            ""
                   )
                ++ (case List.length (rejected staging) of
                        0 ->
                            ""

                        n ->
                            " · " ++ Format.int c.locale n ++ pick " rejected" " avvist"
                   )

        row index (Upload item) =
            let
                rowKey =
                    if ambiguousIds then
                        "duplicate-row-" ++ String.fromInt index

                    else
                        Ids.toKey data.ids item.id

                rowId =
                    state.id ++ "-" ++ rowKey

                problemId =
                    rowId ++ "-problem"

                describedBy =
                    case item.status of
                        Failed _ ->
                            [ Button.htmlAttrs [ Attr.attribute "aria-describedby" problemId ] ]

                        _ ->
                            []

                action name maybeHandler label =
                    case maybeHandler of
                        Just handler ->
                            [ Button.view
                                ([ Button.small, Button.ghost, Button.id (rowId ++ "-" ++ name), Button.disabled (c.disabled || ambiguousIds), Button.ariaLabel (label ++ ": " ++ item.file.name), Button.onClick (handler item.id) ] ++ describedBy)
                                label
                            ]

                        Nothing ->
                            []

                actions =
                    case item.status of
                        Pending ->
                            action "start" c.onStart (pick "Start" "Start") ++ action "remove" c.onRemove (pick "Remove" "Fjern")

                        Transferring _ ->
                            action "cancel" c.onCancel (pick "Cancel" "Avbryt")

                        Failed problem ->
                            (if Remote.isRetryable problem then
                                action "retry" c.onRetry (pick "Retry" "Prøv igjen")

                             else
                                []
                            )
                                ++ action "remove" c.onRemove (pick "Remove" "Fjern")

                        Cancelled ->
                            action "retry" c.onRetry (pick "Retry" "Prøv igjen") ++ action "remove" c.onRemove (pick "Remove" "Fjern")

                        Completed ->
                            action "remove" c.onRemove (pick "Remove" "Fjern")
            in
            ( rowKey
            , Html.li [ Internal.cls [ "klar-upload-queue__item" ] ]
                [ Html.div [ Internal.cls [ "klar-upload-queue__file" ] ]
                    [ case item.preview of
                        Just url ->
                            Html.img [ Internal.cls [ "klar-upload-queue__preview" ], Attr.src url, Attr.alt "", Attr.attribute "loading" "lazy" ] []

                        Nothing ->
                            Icon.view Icon.file
                    , Html.div [ Internal.cls [ "klar-upload-queue__description" ] ]
                        [ Html.strong [ Internal.cls [ "klar-upload-queue__name" ] ] [ Html.text item.file.name ]
                        , Html.span [ Internal.cls [ "klar-upload-queue__meta" ] ]
                            [ Html.text
                                (Format.bytes c.locale item.file.size
                                    ++ (if item.file.mime == "" then
                                            ""

                                        else
                                            " · " ++ item.file.mime
                                       )
                                )
                            ]
                        ]
                    ]
                , viewStatus c.locale problemId item.file.name item.status
                , Html.div [ Internal.cls [ "klar-upload-queue__actions" ] ] actions
                ]
            )
    in
    Html.section [ Attr.id state.id, Attr.tabindex -1, Attr.attribute "aria-label" data.label, Internal.cls [ "klar-upload-queue" ] ]
        [ FileDrop.view pickerMsg
            ([ FileDrop.label (pick "Add files" "Legg til filer"), FileDrop.multiple, FileDrop.accept c.accept, FileDrop.disabled c.disabled, FileDrop.settings (Settings.default |> Settings.withLocale c.locale) ]
                ++ List.filterMap identity [ Maybe.map FileDrop.maxSize c.maxSize, Maybe.map FileDrop.maxFiles c.maxFiles ]
            )
            state.picker
        , Html.div [ Internal.cls [ "klar-upload-queue__staging-actions" ] ]
            [ if not hasStaging && (c.addImmediately || List.isEmpty data.uploads) then
                Html.text ""

              else
                Button.view
                    [ Button.primary
                    , Button.small
                    , Button.disabled (c.disabled || (hasStaging && not (canAdd attributes staging)))

                    -- after a press staging is empty: dimmed, but it keeps the focus
                    , Button.ariaDisabled (not hasStaging)
                    , Button.onClick (data.onAdd actualFiles)
                    ]
                    (Format.plural c.locale
                        (List.length (files staging))
                        { one = pick "Add file to queue" "Legg filen i køen", other = pick "Add files to queue" "Legg filer i køen" }
                    )
            , if hasStaging then
                Button.view [ Button.small, Button.disabled c.disabled, Button.onClick (toMsg ClearStaging) ] (pick "Clear selection" "Tøm utvalget")

              else
                Html.text ""
            ]
        , -- The same element in every state; only its text and look come and go.
          viewNotice policyChanged
            (pick "File rules changed. Clear the selection and choose files again before adding them." "Filreglene er endret. Tøm utvalget og velg filene på nytt før du legger dem til.")
        , Internal.viewIf (fileCount > 0) <|
            Html.div [ Internal.cls [ "klar-upload-queue__bar" ] ]
                [ Html.span [] [ Html.text summary ]
                , case byteTotals data.uploads of
                    Just ( sent, total ) ->
                        Html.progress
                            [ Internal.cls [ "klar-upload-queue__progress", "klar-upload-queue__progress--total" ]
                            , Attr.attribute "role" "progressbar"
                            , Attr.attribute "aria-label" (pick "All files" "Alle filer")
                            , Attr.attribute "aria-valuetext" (Format.bytes c.locale sent ++ pick " of " " av " ++ Format.bytes c.locale total)
                            , Attr.value (String.fromInt sent)
                            , Attr.max (String.fromInt total)
                            , Attr.attribute "aria-valuenow" (String.fromInt sent)
                            , Attr.attribute "aria-valuemin" "0"
                            , Attr.attribute "aria-valuemax" (String.fromInt total)
                            ]
                            []

                    Nothing ->
                        Html.text ""
                , case c.onStartAll of
                    Just handler ->
                        Button.view [ Button.small, Button.disabled (c.disabled || ambiguousIds || List.isEmpty pendingIds), Button.onClick (handler pendingIds) ] (pick "Start pending files" "Start ventende filer")

                    Nothing ->
                        Html.text ""
                , case c.onRetryAll of
                    Just message ->
                        if failedCount >= 2 then
                            Button.view [ Button.small, Button.disabled (c.disabled || ambiguousIds), Button.onClick message ] (pick "Try all again" "Prøv alle på nytt")

                        else
                            Html.text ""

                    Nothing ->
                        Html.text ""
                ]
        , viewNotice ambiguousIds
            (pick "Duplicate upload ids: transfer actions are unavailable. Every upload needs a unique id." "Dupliserte opplastings-ID-er: overføringshandlinger er utilgjengelige. Hver opplasting må ha en unik ID.")
        , -- The one live region of the queue: always in the page, so a change of its text is spoken once.
          Html.div [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ] [ Html.text (announcement c.locale c.addImmediately data.uploads) ]
        , if List.isEmpty data.uploads then
            Html.text ""

          else
            Keyed.ul [ Internal.cls [ "klar-upload-queue__list" ], Attr.attribute "aria-label" (pick "Transfer queue" "Overføringskø") ] (List.indexedMap row data.uploads)
        ]


isRetryableFailure : Status -> Bool
isRetryableFailure status =
    case status of
        Failed problem ->
            Remote.isRetryable problem

        _ ->
            False


{-| A message that is always in the page: an alert whose text is empty while there is nothing to say.
-}
viewNotice : Bool -> String -> Html msg
viewNotice show message =
    Html.div
        [ Internal.cls
            (if show then
                [ "klar-upload-queue__invalid" ]

             else
                []
            )
        , Attr.attribute "role" "alert"
        ]
        [ Html.text
            (if show then
                message

             else
                ""
            )
        ]


isInvalidReport : { sent : Int, total : Maybe Int } -> Bool
isInvalidReport report =
    report.sent < 0 || Maybe.map (\total -> total < 0 || report.sent > total) report.total == Just True


{-| The text of the queue's one live region. It follows the state of the queue, so it is
spoken when it changes: one failure with its reason, several as their count and the
first three file names (so a new failure always changes the text), else the
latest invalid progress report, else "all completed". With `addImmediately`, whose
files arrive with no press, it also ends with how many files the queue holds, so
every arrival changes the text, a failure or not. Progress ticks are never said.
-}
announcement : Locale -> Bool -> List (Upload id) -> String
announcement lang sayCount uploads =
    let
        said =
            statusText lang uploads

        queueCount =
            Format.int lang (List.length uploads)
                ++ " "
                ++ Format.plural lang
                    (List.length uploads)
                    (Locale.pick lang
                        { en = { one = "file in the queue", other = "files in the queue" }
                        , nb = { one = "fil i køen", other = "filer i køen" }
                        }
                    )
    in
    if not sayCount || List.isEmpty uploads || List.all (\(Upload item) -> item.status == Completed) uploads then
        said

    else if said == "" then
        queueCount

    else
        said ++ ". " ++ queueCount


statusText : Locale -> List (Upload id) -> String
statusText lang uploads =
    let
        pick en nb =
            Locale.pick lang { en = en, nb = nb }

        failures =
            List.filterMap
                (\(Upload item) ->
                    case item.status of
                        Failed problem ->
                            Just { name = item.file.name, problem = problem }

                        _ ->
                            Nothing
                )
                uploads

        shownNames =
            3

        invalid =
            List.filterMap
                (\(Upload item) ->
                    case item.status of
                        Transferring report ->
                            if isInvalidReport report then
                                Just (item.file.name ++ ": " ++ pick "Invalid progress report" "Ugyldig fremdriftsrapport")

                            else
                                Nothing

                        _ ->
                            Nothing
                )
                uploads
    in
    case failures of
        [ one ] ->
            one.name ++ ": " ++ pick "Failed: " "Feilet: " ++ Remote.title lang one.problem

        _ :: _ :: _ ->
            pick "Failed uploads (" "Feilede opplastinger ("
                ++ Format.int lang (List.length failures)
                ++ "): "
                ++ String.join ", " (List.map .name (List.take shownNames failures))
                ++ (if List.length failures > shownNames then
                        pick " and " " og " ++ Format.int lang (List.length failures - shownNames) ++ pick " more" " til"

                    else
                        ""
                   )

        [] ->
            case List.reverse invalid of
                latest :: _ ->
                    latest

                [] ->
                    if not (List.isEmpty uploads) && List.all (\(Upload item) -> item.status == Completed) uploads then
                        pick "All files completed (" "Alle filer fullført (" ++ Format.int lang (List.length uploads) ++ ")"

                    else
                        ""


{-| Bytes sent and bytes expected over the rows whose numbers can be trusted. A row
with an unknown, zero or invalid total in progress is left out, and so are a file of
unknown size and a cancelled or failed file (it is no longer expected). Nothing when no
bytes are expected.
-}
byteTotals : List (Upload id) -> Maybe ( Int, Int )
byteTotals uploads =
    let
        part (Upload item) =
            case item.status of
                Transferring report ->
                    case report.total of
                        Just total ->
                            if isInvalidReport report then
                                ( 0, 0 )

                            else
                                ( report.sent, total )

                        Nothing ->
                            ( 0, 0 )

                Completed ->
                    ( max 0 item.file.size, max 0 item.file.size )

                Pending ->
                    ( 0, max 0 item.file.size )

                Cancelled ->
                    ( 0, 0 )

                Failed _ ->
                    ( 0, 0 )

        parts =
            List.map part uploads

        allSent =
            List.sum (List.map Tuple.first parts)

        allTotal =
            List.sum (List.map Tuple.second parts)
    in
    if allTotal > 0 then
        Just ( allSent, allTotal )

    else
        Nothing


{-| Moves focus after your application removes a row, because the button that was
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

-}
focusNext : State -> Ids id -> List (Upload id) -> id -> msg -> Cmd msg
focusNext state idCodec uploads removed done =
    Internal.focusFirst (focusTargets state idCodec uploads removed) done


focusTargets : State -> Ids id -> List (Upload id) -> id -> List String
focusTargets (State state) idCodec uploads removed =
    Focus.targets
        { queueId = state.id
        , keys = List.map (\(Upload item) -> Ids.toKey idCodec item.id) uploads
        , removed = Ids.toKey idCodec removed
        }


viewStatus : Locale -> String -> String -> Status -> Html msg
viewStatus lang problemId fileName status =
    let
        pick en nb =
            Locale.pick lang { en = en, nb = nb }

        text sentence =
            Html.span [ Internal.cls [ "klar-upload-queue__status" ] ] [ Html.text sentence ]
    in
    case status of
        Pending ->
            text (pick "Waiting to start" "Venter på start")

        Completed ->
            Html.span [ Internal.cls [ "klar-upload-queue__status", "klar-upload-queue__status--complete" ] ] [ Icon.view Icon.check, Html.text (pick "Completed" "Fullført") ]

        Cancelled ->
            text (pick "Cancelled" "Avbrutt")

        Failed problem ->
            Html.div [ Attr.id problemId, Internal.cls [ "klar-upload-queue__status", "klar-upload-queue__status--failed" ] ]
                [ Html.strong [] [ Html.text (pick "Failed: " "Feilet: " ++ Remote.title lang problem) ]
                , Html.span [ Internal.cls [ "klar-upload-queue__detail" ] ] [ Html.text (Remote.detail lang problem |> Maybe.withDefault "") ]
                ]

        Transferring report ->
            let
                invalid =
                    isInvalidReport report

                exact =
                    Format.int lang report.sent ++ (report.total |> Maybe.map (\total -> pick " of " " av " ++ Format.int lang total) |> Maybe.withDefault "") ++ Format.plural lang (Maybe.withDefault report.sent report.total) { one = pick " byte sent" " byte sendt", other = pick " bytes sent" " byte sendt" }

                waiting =
                    report.total == Just report.sent

                -- what a screen reader says for the bar: "45%, 2.1 MB of 4.6 MB" (percent rounded down)
                valueText =
                    case report.total of
                        Just total ->
                            if total > 0 && not invalid then
                                Format.percent lang 0 (toFloat (report.sent * 100 // total) / 100)
                                    ++ ", "
                                    ++ Format.bytes lang report.sent
                                    ++ pick " of " " av "
                                    ++ Format.bytes lang total

                            else
                                exact

                        Nothing ->
                            Format.bytes lang report.sent ++ pick " sent" " sendt"

                label =
                    if waiting then
                        pick "Waiting for confirmation" "Venter på bekreftelse"

                    else
                        pick "Transferring" "Overfører"

                determinate =
                    report.total
                        |> Maybe.andThen
                            (\total ->
                                if total > 0 && not invalid then
                                    Just total

                                else
                                    Nothing
                            )
            in
            Html.div [ Internal.cls [ "klar-upload-queue__transfer" ] ]
                [ Html.strong []
                    [ Html.text
                        (if invalid then
                            pick "Invalid progress report" "Ugyldig fremdriftsrapport"

                         else
                            label
                        )
                    ]
                , if invalid then
                    Html.text ""

                  else
                    Html.progress
                        ([ Internal.cls [ "klar-upload-queue__progress" ]
                         , Attr.attribute "aria-label" (pick "Bytes sent: " "Byte sendt: " ++ fileName)
                         , Attr.attribute "aria-valuetext" valueText
                         ]
                            ++ (case determinate of
                                    Just total ->
                                        [ Attr.value (String.fromInt report.sent), Attr.max (String.fromInt total), Attr.attribute "aria-valuenow" (String.fromInt report.sent), Attr.attribute "aria-valuemin" "0", Attr.attribute "aria-valuemax" (String.fromInt total) ]

                                    Nothing ->
                                        []
                               )
                        )
                        []
                , Html.span [ Internal.cls [ "klar-upload-queue__meta" ] ]
                    [ Html.text
                        (case determinate of
                            Just total ->
                                -- rounded down: 1199 of 1200 is 99 %, never a false 100 %
                                if waiting then
                                    exact

                                else
                                    exact ++ " · " ++ Format.percent lang 0 (toFloat (report.sent * 100 // total) / 100)

                            Nothing ->
                                exact
                        )
                    ]
                ]
