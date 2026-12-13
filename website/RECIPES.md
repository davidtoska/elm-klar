# Recipes for the common screens

Copy-ready wiring for the screens of a data-dense business app. Each recipe names
the modules, shows only the Model/Msg/update/view that matters, lists the traps and
links to an application in [apps](../apps/README.md) that does it for real. Signatures
are in the [module reference](../ai/modules/README.md); read the "Signatures" block of
a module before you change a call. The Elm blocks in this file are checked by
`npm run check:doc-examples` (cut at blank lines and compiled with stand-ins for the
application's own names, so a wrong Klar name or signature fails); the apps are compiled in full.

Common to all recipes: keep one `settings : Settings.Settings` in the model and pass
`X.settings model.settings` to every component; give every overlay to one
`AppShell.overlays` (or `Overlay.host`), also while closed; keep a page's `h1` outside
remote content; correlate every reply with a ticket, an epoch or a record id.

## 1. List and detail (Table + Drawer)

Modules: `Table`, `Drawer`, `RemoteView`, `Remote`, `Ids`.

```elm
type alias Model =
    { table : Table.State OrderId, orders : Remote (List Order)
    , drawer : Drawer.State, order : Remote Order, orderTicket : Int }

type Msg
    = TableMsg Table.Msg | Opened Order | DrawerMsg Drawer.Msg
    | GotOrder Int (Result Remote.Problem Order) | ReloadOrder | ReloadOrders

init = { table = Table.init "orders", drawer = Drawer.init "order-drawer", ... }

update msg model =
    case msg of
        TableMsg inner ->
            Table.update inner model.table
                |> Tuple.mapBoth (\t -> { model | table = t }) (Cmd.map TableMsg)

        Opened order ->
            let
                ( drawer, cmd ) = Drawer.open "" model.drawer   -- "" for a row, see below
                ticket = model.orderTicket + 1
            in
            ( { model | drawer = drawer, orderTicket = ticket, order = Remote.refresh model.order }
            , Cmd.batch [ Cmd.map DrawerMsg cmd, fetchOrder ticket order.id ] )

        GotOrder ticket result ->
            if ticket /= model.orderTicket then ( model, Cmd.none )
            else ( { model | order = Remote.settle model.order result }, Cmd.none )

        DrawerMsg inner ->
            Drawer.update inner model.drawer
                |> Tuple.mapBoth (\d -> { model | drawer = d }) (Cmd.map DrawerMsg)

view model =                                    -- the page body
    Table.view TableMsg
        [ Table.columns columns, Table.rowId orderIds .id, Table.remote model.orders
        , Table.onRowClick Opened, Table.onRetry ReloadOrders, Table.ariaLabel "Orders"
        , Table.settings model.settings ] model.table

overlays model =                                -- handed to AppShell.overlays
    [ Drawer.view DrawerMsg [ Drawer.large, Drawer.settings model.settings ] model.drawer "Order"
        (RemoteView.view [ RemoteView.onRetry ReloadOrder, RemoteView.settings model.settings ]
            model.order viewOrder)
    ]
```

Traps:

- A table row has no id of yours, so `onRowClick` opens with `Drawer.open ""`: focus
  returns to the row. Passing the table's id would send focus to the table. With a
  button as opener, give it `Button.id` and pass that id.
- Do not clear `model.order` on close; the next `Remote.refresh` keeps the old
  data while the new row loads. Drop replies of an older click with the ticket.
- `Table.currentRow` marks the open row. Keep the drawer body in `RemoteView` so
  loading and failure need no `case` of yours.

Real: [kitchen-sink Main.elm](../apps/kitchen-sink/src/Main.elm) (`OpenDrawer`,
`DrawerMsg`, the `Table.view` with `Table.remote`/`Table.onRetry`); the detail pane
with `RemoteView` and a retry is `record-detail` in
[harbor Main.elm](../apps/harbor/src/Main.elm).

## 2. Edit form with server errors and a 409 conflict

Modules: `Form`, `Form.Spec`, `Form.Submission`, `Form.Layout`, `ConflictResolver`, `Ids`.

```elm
type alias Failure = { status : Int, fields : List Submission.Problem, problem : Remote.Problem }

type FieldId = NameField | NoteField

type Msg
    = FormMsg Form.Msg | Save | Saved Submission.Ticket (Result Failure Customer)
    | GotLatest (Result Remote.Problem Customer) | ConflictMsg ConflictResolver.Msg
    | Merged (List ( FieldId, Maybe String ))

-- model: form : Form.State (), base : Customer, latest : Remote Customer
--        conflict : ConflictResolver.State   (ConflictResolver.init "customer-conflict")

toError : Failure -> Submission.Error
toError failure =
    if failure.status == 422 then Submission.Rejected failure.fields
    else Submission.Failed failure.problem          -- a 409 is Remote.conflict here

update msg model =
    case msg of
        Save ->
            let
                attempt = Form.submit (Settings.locale model.settings) customerForm model.form
                send r = putCustomer model.base.version r.values (Saved r.ticket)
            in
            ( { model | form = attempt.state }
            , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ] )

        Saved ticket result ->
            let
                ( form, cmd ) =
                    Form.finish ticket (Result.map (\_ -> "Saved.") result |> Result.mapError toError) customerForm model.form
            in
            case result of
                Err failure ->
                    if failure.status == 409 then
                        ( { model | form = form, latest = Remote.refresh model.latest }
                        , Cmd.batch [ Cmd.map FormMsg cmd, getCustomer model.base.id GotLatest ] )
                    else ( { model | form = form }, Cmd.map FormMsg cmd )
                Ok saved -> ( { model | form = Form.markClean form, base = saved }, Cmd.map FormMsg cmd )

        GotLatest result -> ( { model | latest = Remote.settle model.latest result }, Cmd.none )

        Merged pairs ->     -- reapply: write the choices into the form, then the user saves again
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model | form = List.foldl (applyField customerFields) model.form pairs
                              , base = theirs, latest = Remote.NotAsked
                              , conflict = ConflictResolver.reset model.conflict }, Cmd.none )
                Nothing -> ( model, Cmd.none )

        ConflictMsg inner ->
            ConflictResolver.update inner model.conflict
                |> Tuple.mapBoth (\c -> { model | conflict = c }) (Cmd.map ConflictMsg)

conflictFields : Model -> Customer -> List (ConflictResolver.Field FieldId)
conflictFields model theirs =
    [ ConflictResolver.field NameField "Name"
        { base = Just model.base.name, yours = Just (Form.get customerFields.name model.form), theirs = Just theirs.name } ]

view model =
    ConflictResolver.view ConflictMsg [ ConflictResolver.onApply Merged, ConflictResolver.settings model.settings ]
        { label = "Resolve changes", ids = Ids.list fieldKey [ NameField, NoteField ]
        , fields = Remote.map (conflictFields model) model.latest }
        model.conflict
```

Declare the form with `Spec.define ... |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.serverKey "name")`
and draw it with `Form.bind` inside `FormLayout.view [ FormLayout.onSubmit Save ]`, with
`Form.summary`, the fields, and `Submission.view [ FormLayout.onRetry Save ] (Form.submission model.form)`
in `FormLayout.actions`.

Traps:

- Send the record's version (ETag, revision) with the save; the server answers 409
  when it moved. Map 422 to `Submission.Rejected` with the field names the server used;
  `Spec.serverKey` maps a backend name to the field, unmatched problems stay in the summary.
- Keep `base` (what the form was loaded from) apart from the form: it is the common
  ancestor of the three-way merge. Reapply only edits the form; saving again uses the new version.
- `ConflictResolver.reset` when you begin another record. Never overwrite the draft on a 409.
- Do not keep a second save status; draw `Form.submission`.

Real: [realworld Main.elm](../apps/realworld/src/Main.elm) (`SaveArticle`, `ArticleSaved`,
`finishForm`, `viewEditor`), its [Forms.elm](../apps/realworld/src/Forms.elm) and 422 mapping
`submissionError` in [Api.elm](../apps/realworld/src/Api.elm); 409 to `Remote.conflict` in
[calendar Api.elm](../apps/calendar/src/Api.elm); the resolver view is in
[kitchen-sink Main.elm](../apps/kitchen-sink/src/Main.elm) (`ConflictResolverMsg`, `ApplyMerge`).

## 3. Dashboard (Stat, Chart, Remote tiles with retry per tile)

Modules: `Stat`, `Chart`, `Card`, `Layout`, `Alert`, `Remote`.

```elm
-- model: orders : Remote Orders, sales : Remote Chart.Data  (both start as Remote.NotAsked)
type Msg = ReloadOrders | GotOrders (Result Remote.Problem Orders)
         | ReloadSales | GotSales (Result Remote.Problem Chart.Data)

update msg model =
    case msg of
        ReloadOrders -> ( { model | orders = Remote.refresh model.orders }, fetchOrders GotOrders )
        GotOrders result -> ( { model | orders = Remote.settle model.orders result }, Cmd.none )
        ReloadSales -> ( { model | sales = Remote.refresh model.sales }, fetchSales GotSales )
        GotSales result -> ( { model | sales = Remote.settle model.sales result }, Cmd.none )

view model =
    Layout.stack [ Layout.gap 4 ]
        [ Text.title "Overview"                      -- the h1 outside every tile
        , Alert.stale [] ReloadAll (Remote.staleIn "Orders" model.orders ++ Remote.staleIn "Sales" model.sales)
        , Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
            [ Stat.view
                [ Stat.label "Open orders", Stat.id "stat-orders", Stat.settings model.settings
                , Stat.remote model.orders (\o -> [ Stat.int o.open, Stat.change { current = toFloat o.open, previous = toFloat o.lastWeek } ])
                , Stat.onRetry ReloadOrders ] ]
        , Card.view [ Card.title "Sales" ]
            [ Chart.lineRemote
                [ Chart.title "Sales per week", Chart.id "chart-sales", Chart.settings model.settings, Chart.onRetry ReloadSales ]
                model.sales ] ]
```

(`ReloadAll` is `Cmd.batch` of the two reloads; build `Chart.Data` with
`Chart.byCategory [ "Mon", "Tue" ] [ Chart.series "Orders" [ 12, 18 ] ]`.)

Traps:

- One `Remote` and one retry message per tile: a failed tile must not blank the others.
  Call `Remote.refresh` first (it keeps old data), then `Remote.settle`; never
  `Remote.fromResult` over retained data.
- `Alert.stale` once per page, not per tile; a tile's own old-data marker is not announced.
- Give a tile that has a retry an `id` so focus can return to it.

Real: [kitchen-sink Main.elm](../apps/kitchen-sink/src/Main.elm) (`Stat.remote`,
`Stat.onRetry RetryStat`, the Chart cards); a tile grid over one `Remote` in
[harbor Main.elm](../apps/harbor/src/Main.elm) (`RemoteView.view [ RemoteView.id "workspace-data", ... ]`).

## 4. Settings page (language, zone, own text)

Modules: `Settings`, `Locale`, `SegmentedControl`, `Klar` (stylesheet), `Card`.

```elm
type Msg = SetLocale String | GotZone Time.Zone | GotNow Time.Posix

init flags =
    ( { settings = Settings.default |> Settings.withLocale (Locale.fromCode flags.locale |> Maybe.withDefault Locale.default) }
    , Task.perform GotZone Time.here )

update msg model =
    case msg of
        SetLocale code ->
            case Locale.fromCode code of
                Just locale ->
                    let settings = Settings.withLocale locale model.settings
                    in ( { model | settings = settings }, saveLocale (Locale.toCode locale) )   -- your port
                Nothing -> ( model, Cmd.none )
        GotZone zone -> ( { model | settings = Settings.withZone zone model.settings }, Cmd.none )
        GotNow now -> ( { model | settings = Settings.withNow now model.settings }, Cmd.none )

subscriptions _ = Time.every 60000 GotNow

view model =
    let locale = Settings.locale model.settings in
    Layout.stack [ Layout.gap 4 ]
        [ Klar.stylesheetFor model.settings
        , Text.title (Locale.pick locale { nb = "Innstillinger", en = "Settings" })
        , Card.view [ Card.title (Locale.pick locale { nb = "Språk", en = "Language" }) ]
            [ SegmentedControl.view
                [ SegmentedControl.label (Locale.pick locale { nb = "Språk", en = "Language" })
                , SegmentedControl.options (List.map (\l -> SegmentedControl.option (Locale.toCode l) (Locale.name l)) Locale.all)
                , SegmentedControl.selected (Locale.toCode locale), SegmentedControl.onChange SetLocale ] ] ]
```

Traps:

- `Klar.stylesheetFor model.settings` once in the view; theme, mode and density are also
  `Settings.withTheme`, `withMode`, `withDensity`.
- A component left without `X.settings model.settings` silently stays English; there is no
  per-component locale. Your own text goes through `Locale.pick`, never a second table.
- The language is persisted by your application (a port or an API call), not by Klar.

Real: `ToggleLocale`, `GotZone` and `persistPreferences` in
[harbor Main.elm](../apps/harbor/src/Main.elm); `SetNorwegian` in
[kitchen-sink Main.elm](../apps/kitchen-sink/src/Main.elm).

## 5. Wizard (Form steps + stepper)

Modules: `Form`, `Form.Spec`, `Form.Layout`, `Form.Submission`, `Stepper` (drawn by `Form.stepper`).

```elm
type Step = Company | Pricing | Review

supplierForm : Form.Form Step Fields Values
supplierForm =
    Spec.define "supplier" Fields Values
        |> Spec.step Company "Company"
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.step Pricing "Pricing"
        |> Spec.with (Spec.number "Discount %" |> Spec.range 0 50)
        |> Spec.step Review "Review"          -- no fields: the review step
        |> Spec.build

type Msg = FormMsg Form.Msg | Next | Previous | Created (Result Failure Supplier)

update msg model =
    case msg of
        Next ->                                -- also the last step's Save button
            let next = Form.advance supplierForm model.form
            in ( { model | form = next.state }
               , Cmd.batch [ Cmd.map FormMsg next.cmd, Maybe.map createSupplier next.submit |> Maybe.withDefault Cmd.none ] )
        Previous ->
            Form.back supplierForm model.form |> Tuple.mapBoth (\f -> { model | form = f }) (Cmd.map FormMsg)
        _ -> ...

view model =
    let v = Form.bind (Settings.locale model.settings) FormMsg supplierForm model.form
        f = Form.fields supplierForm
    in
    FormLayout.view [ FormLayout.onSubmit Next ]
        [ Form.stepper v [ Stepper.ariaLabel "Steps" ]
        , Form.summary v
        , Form.stepBody v
            (case Form.currentStep supplierForm model.form of
                Just Company -> [ Form.textInput v f.name [] ]
                Just Pricing -> [ Form.numberInput v f.discount [] ]
                _ -> [ Text.paragraph "Check the values, then save." ])
        , FormLayout.actions
            [ Button.view [ Button.onClick Previous ] "Back", Layout.spacer
            , Button.view [ Button.primary, Button.submit ] "Next" ] ]
```

Traps:

- Draw the fields of the current step inside `Form.stepBody`; otherwise Elm reuses the
  focused input of the previous step and `advance` shows "Required" on an untouched field.
- `advance` checks the step and moves focus; do not keep your own step index. A click
  forward in the stepper must pass every step on the way. `Form.goTo` serves an "Edit"
  button on the review page.
- On the last step `submit` is `Just values` and has no ticket, so `Form.finish` does not
  apply: keep a `FormLayout.Status` yourself (`Submitting` while the request runs, ignore
  Next meanwhile), and on a 422 turn the server problems into `Form.Problem`s with their
  `step` and call `Form.rejected`, which shows them and goes to that step (see the
  wizard in website/src/Page/Gallery/FormModel/Wizard.elm). Stepper alone (no form) is `Stepper.view [ Stepper.current 1 ] [ Stepper.step "Company" ]`.

Real: no consumer wizard yet; the Form docs ("Steps") and `Stepper` card in
[kitchen-sink Main.elm](../apps/kitchen-sink/src/Main.elm). KLAR GAP: add one to an app.

## 6. Remote picker (Select.serverSearch)

Modules: `Select`, `Remote`.

```elm
-- model: person : Select.State String, options : Remote (List (Select.Option String)),
--        personQuery : String, personTicket : Int

type Msg = PersonMsg (Select.Msg String) | RetryPeople | GotPeople Int (Result Remote.Problem (List (Select.Option String)))

init saved =   -- a saved value shows its label before the first search
    { person = Select.init "assignee" |> Select.setOption (Select.option saved.id saved.name)
    , options = Remote.NotAsked, personQuery = "", personTicket = 0 }

update msg model =
    case msg of
        PersonMsg inner ->
            let
                ( person, cmd ) = Select.update inner model.person
                query = Select.query person
                changed = query /= model.personQuery || model.options == Remote.NotAsked
                ticket = model.personTicket + 1
            in
            if changed then
                ( { model | person = person, personQuery = query, personTicket = ticket, options = Remote.refresh model.options }
                , Cmd.batch [ Cmd.map PersonMsg cmd, fetchPeople query (GotPeople ticket) ] )
            else ( { model | person = person }, Cmd.map PersonMsg cmd )

        RetryPeople ->
            let ticket = model.personTicket + 1 in
            ( { model | personTicket = ticket, options = Remote.refresh model.options }
            , fetchPeople model.personQuery (GotPeople ticket) )

        GotPeople ticket result ->
            if ticket /= model.personTicket then ( model, Cmd.none )
            else ( { model | options = Remote.settle model.options result }, Cmd.none )

view model =
    Select.view PersonMsg
        [ Select.label "Assignee", Select.serverSearch, Select.remote model.options
        , Select.onRetry RetryPeople, Select.valueText (\id -> lookupName id), Select.settings model.settings ]
        model.person
```

Traps:

- With `serverSearch` the select does not filter; you fetch when `Select.query` changes
  (it already waits 300 ms; add no debounce of your own).
- The options are only the latest hits, so the chosen value is not among them: keep its
  label with `Select.setOption` (on load and when saving a record), not by adding it to the list.
- Always `Remote.refresh` before the request and drop replies with a ticket; retry bumps the ticket too.
- Cap the server's result size (calendar returns at most 25).

Real: `AssigneeMsg`, `RetryPeople`, `PeopleLoaded` and `Select.serverSearch` in
[calendar Workplace.elm](../apps/calendar/src/Workplace.elm).

## 7. Background job status (polling with a timer)

Modules: `Remote`, `Alert`, `Button`. The timer is `Process.sleep`; stale ticks are dropped with a counter.

```elm
-- model: job : Remote Job, poll : Int   (poll counts "generations": start, stop and retry bump it)
type Msg = StartJob | JobStarted Int (Result Remote.Problem Job) | Tick Int | GotJob Int (Result Remote.Problem Job) | StopPolling

schedule : Int -> Cmd Msg
schedule generation =
    Process.sleep 2000 |> Task.perform (\_ -> Tick generation)

update msg model =
    case msg of
        StartJob ->
            let generation = model.poll + 1 in
            ( { model | poll = generation, job = Remote.refresh model.job }, startJob (JobStarted generation) )

        JobStarted generation result -> settled generation result model
        GotJob generation result -> settled generation result model

        Tick generation ->
            if generation /= model.poll then ( model, Cmd.none )     -- an old timer: drop it
            else ( model, fetchJob (GotJob generation) )

        StopPolling -> ( { model | poll = model.poll + 1 }, Cmd.none )

settled generation result model =
    if generation /= model.poll then ( model, Cmd.none )
    else
        let job = Remote.settle model.job result
        in ( { model | job = job }, if keepPolling job then schedule generation else Cmd.none )

keepPolling job =
    case Remote.toMaybe job of
        Just j -> j.state == Running
        Nothing -> False        -- a failed first poll stops; the retry button restarts
```

Traps:

- Schedule the next tick only after the previous reply arrived, so requests never pile up.
  Each `Process.sleep` cannot be cancelled: the counter is what makes an old tick harmless.
- `Remote.settle` keeps the last status when a poll fails; show `Remote.isStale` /
  `Alert.stale` and a retry that calls `StartJob`-style again (a new generation).
- Stop on `Done`/`Failed` job states, on leaving the page (bump `poll` in the route change)
  and when the tab is hidden if the job is slow (`Browser.Events.onVisibilityChange`).
- Announce completion once (a `Toast`), not on every tick.

Real: the application-timer variant, `Time.every 15000 Poll` plus
`Events.onVisibilityChange`, in [calendar Connections.elm](../apps/calendar/src/Connections.elm);
the server side schedule is in [GOOGLE-CALENDAR.md](../apps/calendar/GOOGLE-CALENDAR.md).

## 8. ConfirmDialog that deletes its own opener

Modules: `ConfirmDialog`, `Button`, `Remote`.

```elm
-- model: confirm : ConfirmDialog.State  (ConfirmDialog.init "delete-confirm"), deletion : Maybe CommentId
type Msg = Ask CommentId String | ConfirmMsg ConfirmDialog.Msg | ConfirmDelete | CancelDelete
         | Deleted CommentId (Result Remote.Problem ())

update msg model =
    case msg of
        Ask id opener ->
            let ( confirm, cmd ) = ConfirmDialog.open opener model.confirm
            in ( { model | deletion = Just id, confirm = confirm }, Cmd.map ConfirmMsg cmd )

        ConfirmDelete ->
            case model.deletion of
                Just id -> ( { model | confirm = ConfirmDialog.setBusy model.confirm }, deleteComment id (Deleted id) )
                Nothing -> ( model, Cmd.none )

        Deleted id (Err problem) -> ( { model | confirm = ConfirmDialog.setFailed problem model.confirm }, Cmd.none )

        Deleted id (Ok ()) ->
            let ( confirm, cmd ) = ConfirmDialog.close model.confirm      -- the opener is gone after this
            in ( { model | confirm = confirm, deletion = Nothing, comments = Remote.map (List.filter (\c -> c.id /= id)) model.comments }
               , Cmd.map ConfirmMsg cmd )

        CancelDelete -> ConfirmDialog.close model.confirm |> Tuple.mapBoth (\c -> { model | confirm = c, deletion = Nothing }) (Cmd.map ConfirmMsg)
        ConfirmMsg inner -> ConfirmDialog.update inner model.confirm |> Tuple.mapBoth (\c -> { model | confirm = c }) (Cmd.map ConfirmMsg)

-- row: the opener id must be stable and unique per row
Button.view [ Button.id ("delete-" ++ key), Button.danger, Button.onClick (Ask id ("delete-" ++ key)) ] "Delete"

-- in AppShell.overlays (also while closed):
ConfirmDialog.view ConfirmMsg
    [ ConfirmDialog.tone Theme.Danger, ConfirmDialog.confirmLabel "Delete"
    , ConfirmDialog.message "This cannot be undone."
    , ConfirmDialog.onConfirm ConfirmDelete, ConfirmDialog.onCancel CancelDelete
    , ConfirmDialog.settings model.settings ]
    model.confirm "Delete comment?"
```

Traps:

- The overlay returns focus to the opener; when the opener no longer exists (the row is
  gone) it goes to the most recent element that had focus and still exists, else the start
  of the page content (documented in [Klar.Overlay](../ai/modules/Klar.Overlay.md)). Nothing
  is lost, but where it lands is not chosen by you. To choose, open the dialog with the
  id of a stable focusable element (the list's "Add" button) instead of the row's button.
- `setBusy` blocks closing; on failure `setFailed` shows the problem and "Try again" calls
  `onConfirm` again. Ignore a second `ConfirmDelete` while `ConfirmDialog.isBusy`.
- Close only after the success reply, and use `typeToConfirm` for the dangerous deletes.

Real: `AskDelete`, `ConfirmDelete`, `Deleted` and `viewComment` (opener
`delete-comment-<id>`) in [realworld Main.elm](../apps/realworld/src/Main.elm); typed
confirmation in [calendar Main.elm](../apps/calendar/src/Main.elm) (`ConfirmDialog.typeToConfirm`).

## 9. HTTP upload (UploadQueue cancel, retry, focus)

Modules: `UploadQueue`, `Remote`, `Ids`, `Klar` (focus); `elm/http`, `elm/file`.

```elm
type alias Entry = { id : Int, file : File, status : UploadQueue.Status, ticket : Int }

type Msg
    = UploadQueueMsg UploadQueue.Msg | Add (List File) | Start Int | Progress Int Int Http.Progress
    | Uploaded Int Int (Result Http.Error ()) | Cancel Int | Remove Int | NoOp

update msg model =
    case msg of
        Add files ->                                   -- staged, nothing is sent yet
            let entries = List.indexedMap (\i f -> { id = model.nextId + i, file = f, status = UploadQueue.pending, ticket = 0 }) files
            in ( { model | uploads = model.uploads ++ entries, nextId = model.nextId + List.length files
                         , uploadQueue = UploadQueue.clear model.uploadQueue }, Cmd.none )

        Start id ->                                    -- also onRetry: a new ticket each time
            case List.filter (\u -> u.id == id) model.uploads |> List.head of
                Just entry ->
                    let ticket = entry.ticket + 1 in
                    ( { model | uploads = mapEntry id (\u -> { u | ticket = ticket, status = UploadQueue.transferring { sent = 0, total = Just (File.size u.file) } }) model.uploads }
                    , Cmd.batch
                        [ Http.request { method = "POST", headers = [], url = "/api/uploads"
                                       , body = Http.multipartBody [ Http.filePart "file" entry.file ]
                                       , expect = Http.expectWhatever (Uploaded id ticket), timeout = Just 30000
                                       , tracker = Just ("upload-" ++ String.fromInt id) }
                        , Klar.focus "uploads" NoOp ] )
                Nothing -> ( model, Cmd.none )

        Progress id ticket (Http.Sending s) ->
            ( { model | uploads = mapCurrent id ticket (\u -> { u | status = UploadQueue.transferring { sent = s.sent, total = Just s.size } }) model.uploads }, Cmd.none )

        Uploaded id ticket result ->                   -- drops a reply of a cancelled or restarted transfer
            ( { model | uploads = mapCurrent id ticket (\u -> { u | status = finished result }) model.uploads }, Cmd.none )

        Cancel id ->                                   -- the row stays, but its Cancel button goes
            ( { model | uploads = mapEntry id (\u -> { u | status = UploadQueue.cancelled, ticket = u.ticket + 1 }) model.uploads }
            , Cmd.batch [ Http.cancel ("upload-" ++ String.fromInt id), Klar.focus "uploads" NoOp ] )

        Remove id ->                                   -- the focused button disappears with its row
            ( { model | uploads = List.filter (\u -> u.id /= id) model.uploads }
            , Cmd.batch
                [ Http.cancel ("upload-" ++ String.fromInt id)
                , UploadQueue.focusNext model.uploadQueue Ids.int (List.map toUpload model.uploads) id NoOp ] )   -- the list BEFORE the removal
        _ -> ( model, Cmd.none )

subscriptions model =
    Sub.batch (List.map (\u -> Http.track ("upload-" ++ String.fromInt u.id) (Progress u.id u.ticket)) model.uploads)

toUpload u =
    UploadQueue.upload { id = u.id, file = { name = File.name u.file, size = File.size u.file, mime = File.mime u.file } }
        |> UploadQueue.withStatus u.status

view model =
    UploadQueue.view UploadQueueMsg
        [ UploadQueue.maxSize 5242880, UploadQueue.onStart Start, UploadQueue.onRetry Start
        , UploadQueue.onCancel Cancel, UploadQueue.onRemove Remove, UploadQueue.settings model.settings ]
        { label = "Files", ids = Ids.int, uploads = List.map toUpload model.uploads, onAdd = Add }
        model.uploadQueue
```

(`finished` maps `Ok` to `UploadQueue.completed` and `Err` to `UploadQueue.failed (Remote.problem Remote.network)`;
`mapEntry` maps one entry by id; `mapCurrent` does the same only while the ticket still matches.
The queue is initialised with `UploadQueue.init "uploads"`.)

Traps:

- `File` handles live in your model; `UploadQueue` only draws and stages. Persisted metadata
  cannot recreate a `File` after reload; ask the user to pick it again.
- Progress and completion count only for the id and ticket captured when the transfer
  started. Cancel and retry both bump the ticket; a late reply cannot revive the old transfer.
- Cancelling stops waiting, it does not undo a write that committed: give the server an
  idempotency key if a retry must not duplicate.
- Focus: a start/retry/cancel button that disappears needs `Klar.focus "uploads" NoOp` (the
  `init` id of the queue); a removed row needs `UploadQueue.focusNext` with the list before removal.

Real: `StartUpload`, `UploadProgress`, `Uploaded`, `CancelUpload`, `RemoveUpload` and the
`Http.track` subscription in [kitchen-sink Main.elm](../apps/kitchen-sink/src/Main.elm) (it
refocuses with `Klar.focus` instead of `focusNext`); the Go side and limits are in the
[HTTP boundary guide](HTTP.md).

## 10. Path routes with Browser.application (no `#`)

Modules: `AppShell`, `SideNav`, `elm/url` (`Url.Parser`), `elm/browser` (`Browser.Navigation`).
The shell's docs show `#/orders` routes; real paths (`/orders`, `/orders/10482`) work the
same way, because `AppShell.onUrlRequest` and `AppShell.update` follow every internal link
with `pushUrl` whatever the address looks like. Only three things change: the parser, the
`href`s and the server.

```elm
type Page = Orders | OrderDetail Int | Customers | NotFound

pageFromUrl : Url -> Page
pageFromUrl url =
    Parser.parse
        (Parser.oneOf
            [ Parser.map Orders Parser.top
            , Parser.map Orders (Parser.s "orders")
            , Parser.map OrderDetail (Parser.s "orders" </> Parser.int)
            , Parser.map Customers (Parser.s "customers")
            ])
        url
        |> Maybe.withDefault NotFound

pageToString : Page -> String
pageToString page =
    case page of
        Orders -> "orders"
        OrderDetail id -> "order-" ++ String.fromInt id
        Customers -> "customers"
        NotFound -> "not-found"

pageKeys : Ids Page
pageKeys =
    Ids.list pageToString [ Orders, Customers ]

navigation : List (SideNav.Entry Page msg)
navigation =
    [ SideNav.item pageKeys { key = Orders, label = "Orders", href = "/orders" }
    , SideNav.item pageKeys { key = Customers, label = "Customers", href = "/customers" }
    ]
```

The rest is the wiring in the [AppShell](../ai/modules/README.md) module docs, unchanged:
`init` calls `pageFromUrl url` and `AppShell.setPage navigation page`; the `Just url` that
`AppShell.update` returns goes through `pageFromUrl` again; `Browser.application` gets
`onUrlRequest = AppShell.onUrlRequest ShellMsg` and `onUrlChange = AppShell.onUrlChange ShellMsg`.
A side-menu link is an ordinary `<a href="/orders">`: the shell follows it with `pushUrl`,
marks the entry as current, closes the drawer and moves focus to the content.

Your own navigation uses `Nav.pushUrl` with the same paths. Keep the key from `init`:

```elm
openOrder : Nav.Key -> Int -> Cmd msg
openOrder key id =
    Nav.pushUrl key ("/orders/" ++ String.fromInt id)
```

When the control that pushed goes away with the page (a Save button that opens the new order),
add `AppShell.goToContent` in the same update.

Traps:

- **The server must answer every page path with the same `index.html`.** A reload or a
  pasted link to `/orders/10482` asks the server for that path, not for the file. A Go
  server serves the real files (script, stylesheet) and the API first, and falls back to
  the page for everything else:

  ```go
  func (s *server) static(w http.ResponseWriter, r *http.Request) {
      name := filepath.Join(s.public, filepath.Clean("/"+r.URL.Path))
      if info, err := os.Stat(name); err == nil && !info.IsDir() {
          http.ServeFile(w, r, name)
          return
      }
      http.ServeFile(w, r, filepath.Join(s.public, "index.html")) // deep link: Elm routes it
  }
  ```

  Register `/api/` before this handler so a wrong API path stays a 404 and never an HTML
  page. A static file server (nginx, a bucket) needs the equivalent rewrite rule.
- Load the script and stylesheet with absolute paths (`/main.js`), or a deep link such as
  `/orders/10482` looks for `/orders/main.js`. The same goes for `<base>`: leave it out.
- A link with a `target` (`_blank`) and a link to another origin are not followed by the
  shell; anything that is not navigation is a button.
- Do not mix styles for the same page: `#/orders` and `/orders` are different addresses.
  A fragment that does not start with `/` stays an element of the page (a scroll target).
- The page that the parser does not know is a value (`NotFound`), not a crash: draw a
  not-found page inside the shell.

Real: [fleet Route.elm](../apps/fleet/src/Route.elm) (paths) and the fallback in
[fleet http.go](../apps/fleet/server/http.go).
