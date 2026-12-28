# Recipes for the common screens

Copy-ready wiring for the screens of a data-dense business app. Each recipe names
the modules, shows only the Model/Msg/update/view that matters, lists the traps and
links to an application in [apps](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/README.md) that does it for real. Signatures
are in the [module reference](../ai/modules/README.md); read the "Signatures" block of
a module before you change a call. The Elm blocks in this file are checked by
`npm run check:doc-examples` (cut at blank lines and compiled with stand-ins for the
application's own names, so a wrong Klar name or signature fails); the apps are compiled in full.

Common to all recipes: keep one `settings : Settings.Settings` in the model and pass
`X.settings model.settings` to every component; give every overlay to one
`AppShell.overlays` (or `Overlay.host`), also while closed; keep a page's `h1` outside
remote content; correlate every reply with a ticket, an epoch or a record id.

Where a recipe talks to a server it uses [Klar.Api](https://github.com/davidtoska/elm-klar-api/blob/main/README.md), imported as `Api`, which makes the requests
and reads the answers of a klar-go server, and `Transport`, the one module of the application that sends them. Copy it from
[HTTP.md, "The adapter"](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md#the-adapter); [another server](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md#a-server-that-is-not-klar-go) works the same way.

## 1. List and detail (Table + Drawer)

Modules: `Table`, `Drawer`, `RemoteView`, `Remote`, `Ids`, `Overlay` (`import Klar.Overlay as Overlay`, for the type of `overlays`).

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

overlays : Model -> List (Overlay.Overlay Msg)  -- handed to AppShell.overlays
overlays model =
    [ Drawer.view DrawerMsg [ Drawer.large, Drawer.settings model.settings ] model.drawer "Order"
        (RemoteView.view [ RemoteView.onRetry ReloadOrder, RemoteView.settings model.settings ]
            model.order viewOrder)
    ]
```

Traps:

- A table row has no id of yours, so `onRowClick` opens with `Drawer.open ""`: focus
  returns to the row. Passing the table's id would send focus to the table. With a
  button as opener, give it `Button.id` and pass that id.
- A form in the drawer: the form goes in the body, Save in `Drawer.footer` (outside the
  `<form>`, so `Button.onClick Save`, not `Button.submit`) and `FormLayout.onSubmit Save`
  for Enter in a field.
- Do not clear `model.order` on close; the next `Remote.refresh` keeps the old
  data while the new row loads. Drop replies of an older click with the ticket.
- A status column with a select filter: `Table.status (Table.columnId "status") "Status" (\o -> ( statusTone o.status, statusLabel o.status )) [ Table.filterSelect, Table.filterValue (.status >> statusCode) ]`
  (`filterValue` is optional: it makes the filter hold codes instead of labels).
- `Table.currentRow` marks the open row. Keep the drawer body in `RemoteView` so
  loading and failure need no `case` of yours.
- A server table (`Table.server { total = ... }`): `Nothing` means "the server does not count", and
  while the first page loads it is fine (the range then reads "of more than" the page size). Keep the last
  `Just` count you learned in your model (update it on every answer that has a count) and pass it again while the next page loads or after a failed page, or the pagination falls back to
  "more than N".
- A select filter in server mode needs `filterOptions` (the table only sees one page). The query holds
  the option `value` (or the column's `filterValue` code), never the label:

  ```elm
  Table.badge (Table.columnId "status") "Status" statusBadge
      [ Table.filterOptions [ { value = "shipped", label = "Shipped" }, { value = "open", label = "Open" } ] ]
  -- the user ticks "Shipped" and "Open"; Table.query model.table then has
  -- filters = [ ( Table.columnId "status", Table.OneOf [ "shipped", "open" ] ) ]
  ```

Real: [kitchen-sink Main.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/kitchen-sink/src/Main.elm) (`OpenDrawer`,
`DrawerMsg`, the `Table.view` with `Table.remote`/`Table.onRetry`); the detail pane
with `RemoteView` and a retry is `record-detail` in
[harbor Record.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/harbor/src/Page/Record.elm).

### A form in the drawer: ask before it is lost

Escape, the backdrop and the close button close a drawer at once, and what was typed goes with it.
`LeaveGuard` does not help: it asks when the *route* changes, and closing a drawer changes none.
With `Drawer.onRequestClose` the drawer sends a message instead of closing. Modules: `Drawer`, `Form`,
`ConfirmDialog` (a `Modal` takes the same wiring).

```elm
-- model: drawer : Drawer.State, form : Form.State (),
--        discard : ConfirmDialog.State   (ConfirmDialog.init "discard-dialog")

-- update. Escape, the backdrop, the X, and your own Cancel:
CloseRequested ->
    if Form.isDirty model.form then
        let ( discard, cmd ) = ConfirmDialog.open (Drawer.closeButtonId model.drawer) model.discard
        in ( { model | discard = discard }, Cmd.map DiscardMsg cmd )
    else update Discarded model

-- only the drawer's command is run: it gives focus back to its opener
Discarded ->
    let
        ( discard, _ ) = ConfirmDialog.close model.discard
        ( drawer, cmd ) = Drawer.close model.drawer
    in
    ( { model | discard = discard, drawer = drawer, form = Form.revert orderForm model.form }, Cmd.map DrawerMsg cmd )

DiscardMsg inner ->
    ConfirmDialog.update inner model.discard
        |> Tuple.mapBoth (\d -> { model | discard = d }) (Cmd.map DiscardMsg)
```

```elm
overlays model =
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseRequested, Drawer.settings model.settings
        , Drawer.footer
            [ Button.view [ Button.onClick CloseRequested ] "Cancel"
            , Button.view [ Button.primary, Button.onClick Save ] "Save" ] ]
        model.drawer "Edit order" [ orderFields model ]
    , ConfirmDialog.view DiscardMsg          -- after the drawer, so it lies on top
        [ ConfirmDialog.message "What you have typed is not saved."
        , ConfirmDialog.confirmLabel "Discard", ConfirmDialog.cancelLabel "Keep editing"
        , ConfirmDialog.onConfirm Discarded, ConfirmDialog.settings model.settings ]
        model.discard "Discard the changes?"
    ]
```

- After a save that succeeded call `Drawer.close` yourself, not `CloseRequested`: `Form.finish` with
  `Ok` made the form clean, but only for the values that were sent.
- A page with a form and a route of its own needs `LeaveGuard` as well; a link inside the drawer changes
  the route too. The drawer stays open over the next page unless the same update closes it (`Drawer.close`).

## 2. Edit form with server errors and a 409 conflict

Modules: `Form`, `Form.Spec`, `Form.Submission`, `Form.Layout`, `ConflictResolver`, `Api`, `Ids`, `Text`; `Transport`.

For a plain 409 only (keep the edits, show the server's version), [recipe 14](#14-a-save-answered-with-409-keep-the-edits-show-the-servers-version) is enough.
A text field is a `ConflictResolver.field` with `Maybe String` versions. Any other kind of field (a number,
`Money`, a `Select` choice, a time, a switch's `Bool`, a `Date`) is a `ConflictResolver.fieldWith`: it takes a
function that shows a value as text, and the versions are compared as values with `==`. Build each field's
`{ base, yours, theirs }` in one function of the model and use it both for the field list and when the merge
is applied. On apply, read every typed field with `ConflictResolver.resolvedValue fieldIds toText id versions
model.conflict`, which gives the winning version itself (`Just Nothing` when the winner is absent). For a
`fieldWith` field, the text that `onApply` and `resolved` give is only the shown text: never parse it back.

```elm
type alias Customer = { id : String, version : Int, name : String, note : String }

type FieldId = NameField | NoteField

type Msg
    = FormMsg Form.Msg | Save | Saved Submission.Ticket (Api.Reply Customer)
    | ConflictMsg ConflictResolver.Msg | Merged (List ( FieldId, Maybe String )) | NoOp

type alias Model =
    { form : Form.State (), base : Customer, latest : Remote Customer
    , conflict : ConflictResolver.State   -- ConflictResolver.init "customer-conflict"
    , keys : Api.Keys                     -- one for the whole application: Api.keys flags.visit
    , settings : Settings.Settings }

putCustomer : Customer -> CustomerValues -> Api.Keys -> ( Api.Keys, Api.Request (Api.Reply Customer) )
putCustomer base values =
    Api.write { method = "PUT", url = "/api/customers/" ++ base.id, body = Just (encodeCustomer base.version values) } customerDecoder

update msg model =
    case msg of
        FormMsg inner ->
            Form.update customerForm inner model.form
                |> Tuple.mapBoth (\form -> { model | form = form }) (Cmd.map FormMsg)

        Save ->
            let
                attempt = Form.submit (Settings.locale model.settings) customerForm model.form
                next = { model | form = attempt.state }
            in
            case attempt.request of
                Just { ticket, values } ->
                    let ( keys, request ) = putCustomer model.base values model.keys in
                    ( { next | keys = keys }
                    , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Transport.send (Settings.locale model.settings) request (Saved ticket) ] )

                Nothing -> ( next, Cmd.map FormMsg attempt.cmd )

        Saved ticket reply ->
            let
                ( keys, result ) = Api.settle reply model.keys
                ( form, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Locale.pick (Settings.locale model.settings) { nb = "Lagret.", en = "Saved." }) result |> Result.mapError Api.submissionError) customerForm model.form
                next = { model | keys = keys, form = form }
            in
            case result of
                Ok saved -> ( { next | base = saved }, Cmd.map FormMsg cmd )
                Err problem ->
                    case Remote.extension "current" customerDecoder problem of
                        Just theirs ->      -- a 409, with the record as it is now
                            ( { next | latest = Remote.Loaded theirs }
                            , Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "customer-conflict" NoOp ] )   -- Save may be far from the resolver
                        Nothing -> ( next, Cmd.map FormMsg cmd )

        Merged pairs ->     -- reapply: write the choices into the form, then the user saves again
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model | form = List.foldl applyField (loadInto model.form theirs) pairs    -- theirs is the new baseline
                              , base = theirs, latest = Remote.NotAsked
                              , conflict = ConflictResolver.reset model.conflict }
                    , Cmd.map FormMsg (Form.focus customerFields.name) )   -- the button that was pressed is gone
                Nothing -> ( model, Cmd.none )

        ConflictMsg inner ->
            ConflictResolver.update inner model.conflict
                |> Tuple.mapBoth (\c -> { model | conflict = c }) (Cmd.map ConflictMsg)

        NoOp -> ( model, Cmd.none )

-- the one way a record gets into the form. The first load is `loadInto (Form.init customerForm) customer`
loadInto : Form.State () -> Customer -> Form.State ()
loadInto form customer =
    form
        |> Form.set customerFields.name customer.name
        |> Form.set customerFields.note customer.note
        |> Form.markClean

applyField : ( FieldId, Maybe String ) -> Form.State () -> Form.State ()
applyField ( fieldId, chosen ) form =
    case fieldId of
        NameField -> Form.set customerFields.name (Maybe.withDefault "" chosen) form
        NoteField -> Form.set customerFields.note (Maybe.withDefault "" chosen) form

-- every field the user can edit: one that is not here is overwritten by loadInto
conflictFields : Model -> Customer -> List (ConflictResolver.Field FieldId)
conflictFields model theirs =
    [ ConflictResolver.field NameField "Name"
        { base = Just model.base.name, yours = Just (Form.get customerFields.name model.form), theirs = Just theirs.name }
    , ConflictResolver.field NoteField "Note"
        { base = Just model.base.note, yours = Just (Form.get customerFields.note model.form), theirs = Just theirs.note } ]

view model =
    if Remote.isNotAsked model.latest then Html.text "" else   -- shown from the 409 until the merge
    Layout.stack []
        [ Text.heading "Changed by someone else"                -- the label below is only for screen readers
        , ConflictResolver.view ConflictMsg [ ConflictResolver.onApply Merged, ConflictResolver.settings model.settings ]
            { label = "Resolve changes", ids = Ids.list fieldKey [ NameField, NoteField ]
            , fields = Remote.map (conflictFields model) model.latest }
            model.conflict ]
```

Declare the form with `Spec.define ... |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.serverKey "name")`
and draw it with `Form.bind` inside `FormLayout.view [ FormLayout.onSubmit Save ]`, with
`Form.summary`, the fields, and
`Submission.view [ FormLayout.onRetry Save, FormLayout.settings model.settings ] (Form.submission model.form)`
in `FormLayout.actions`.

Traps:

- Send the record's version (ETag, revision) with the save; the server answers 409
  when it moved, with the record in the member `current` ([HTTP.md](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md#a-409-with-the-record-in-it)). A server
  that leaves the record out: ask for it, as recipe 14 does.
- `Api.submissionError` turns the `fields` of a 422 into `Submission.Rejected`; `Spec.serverKey` maps the server's
  name to the field, unmatched problems stay in the summary.
- A server that asks for an `Idempotency-Key`: the ticket of `Form.submit` is not one (it counts from 1 in
  every new form). `Api.write` makes the key in `Save`, and gives the same one for the retry:
  [HTTP.md, "The Idempotency-Key of a write"](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md#the-idempotency-key-of-a-write).
- A field in a row is named by a path, `contacts.0.phone`, with the rows counted from 0.
  A server that counts from 1 (`contacts.1.phone` for the first row) needs no rekeying:
  declare the group with `Spec.rows ... |> Spec.serverRowsFromOne`.
- An old record whose identifier fails its mask (`Spec.masked`) blocks the save until the
  user corrects or empties it; the field shows the server's identifier in its groups, never
  emptied, and `Form.revert` puts it back. A wrong
  check digit shows at once; a value that is only too short waits for Save. To show every
  problem as soon as the record opens, `Form.reveal` after loading (see `Spec.masked`).
- Keep `base` (what the form was loaded from) apart from the form: it is the common
  ancestor of the three-way merge. Reapply only edits the form; saving again uses the new version.
- Focus, the baseline after the merge (`loadInto` in `Merged`) and what "Use all theirs" does: see the traps of
  [recipe 14](#14-a-save-answered-with-409-keep-the-edits-show-the-servers-version).
- `Form.finish` with `Ok` makes the values that were sent clean. No `Form.markClean` after it: that would call
  clean what the user typed while the save ran, and it would be lost without a question.
- `ConflictResolver.reset` when you begin another record. Never overwrite the draft on a 409.
- Do not keep a second save status; draw `Form.submission`.
- A `Tree`, `DataGrid` or `PermissionMatrix` has no form kind. Put it next to the form,
  keep its state in your model, check it before submit and hand its problems to `Form.outside`.
- `ConflictResolver` lists only the fields that differ; add `ConflictResolver.showUnchangedFields`
  to list every field. Its values are text.

Real: [realworld Main.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/realworld/src/Main.elm) (`SaveArticle`, `ArticleSaved`,
`finishForm`, `viewEditor`), its [Forms.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/realworld/src/Forms.elm) and 422 mapping
`submissionError` in [Api.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/realworld/src/Api.elm) (an API with an error body of its own); with `Klar.Api`:
[ledger CustomerForm.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/ledger/src/Page/CustomerForm.elm); the resolver view is in
[kitchen-sink Main.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/kitchen-sink/src/Main.elm) (`ConflictResolverMsg`, `ApplyMerge`).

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

A list you request in `init` starts as `Remote.Loading` (not `NotAsked`, which is for
data nobody has asked for yet). A fake `Api.elm` to start from, which also shows how to
build a `Remote.Problem`:

```elm
module Api exposing (fetchOrders)

import Klar.Remote as Remote
import Process
import Task


fetchOrders : (Result Remote.Problem (List String) -> msg) -> Cmd msg
fetchOrders toMsg =
    Process.sleep 400
        |> Task.map (\_ -> Ok [ "ORD-1001", "ORD-1002" ])   -- or Err (Remote.problem Remote.network)
        |> Task.perform toMsg
```

Traps:

- One `Remote` and one retry message per tile: a failed tile must not blank the others.
  Call `Remote.refresh` first (it keeps old data), then `Remote.settle`; never
  `Remote.fromResult` over retained data.
- `Alert.stale` once per page, not per tile; a tile's own old-data marker is not announced.
- Give a tile that has a retry an `id` so focus can return to it.

Real: [kitchen-sink Main.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/kitchen-sink/src/Main.elm) (`Stat.remote`,
`Stat.onRetry RetryStat`, the Chart cards); a board that is loaded, with tiles and charts that each load on their own, in
[harbor Home.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/harbor/src/Page/Home.elm) (`RemoteView.view [ RemoteView.id "home-board", ... ]`).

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
- The language is persisted by your application, not by Klar: a port, or with a klar-go server
  `Api.savePreferences settings model.keys` in place of `saveLocale` ([HTTP.md](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md#preferences)). The server then answers
  in that language too.

Real: `ToggleLocale` and `persistPreferences` in
[harbor App.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/harbor/src/App.elm), and the zone from the session (`Settings.withZone`) in
[harbor Preferences.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/harbor/src/Preferences.elm); `SetNorwegian` in
[kitchen-sink Main.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/kitchen-sink/src/Main.elm).

## 5. Wizard (Form steps + stepper)

Modules: `Form`, `Form.Spec`, `Form.Layout`, `Form.Submission`, `Stepper` (drawn by `Form.stepper`).
How the reply of a request becomes a `Submission.Error`: `toError` in recipe 2.

```elm
type Step = Company | Pricing | Lines | Review

supplierForm : Form.Form Step Fields Values
supplierForm =
    Spec.define "supplier" Fields Values
        |> Spec.step Company (\_ -> "Company")
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.step Pricing (\_ -> "Pricing")
        |> Spec.with (Spec.number "Discount %" |> Spec.range 0 50)
        |> Spec.step Lines (\_ -> "Price lines")   -- no fields, not last: the page draws it
        |> Spec.step Review (\_ -> "Review")       -- no fields, last: the review step
        |> Spec.build

type Msg
    = FormMsg Form.Msg | Next | Previous | AddLine
    | Saved Submission.Ticket (Result Submission.Error String)

-- what the form cannot see goes in after every message, so Next stops on the step
update msg model =
    let ( next, cmd ) = step msg model
    in ( { next | form = Form.outside supplierForm (linesProblems next) next.form }, cmd )

linesProblems : { model | lines : List line } -> List (Form.Problem Step)
linesProblems model =
    if List.isEmpty model.lines then
        [ { step = Just Lines, field = "price-lines", label = "Price lines", message = "Add at least one line." } ]
    else []

step msg model =
    case msg of
        FormMsg inner ->
            Form.update supplierForm inner model.form
                |> Tuple.mapBoth (\f -> { model | form = f }) (Cmd.map FormMsg)

        Next ->                                -- also the last step's Save button
            let next = Form.advance supplierForm model.form in
            case next.submit of
                Nothing -> ( { model | form = next.state }, Cmd.map FormMsg next.cmd )
                Just _ ->                      -- everything is valid: save as any form does
                    let
                        attempt = Form.submit (Settings.locale model.settings) supplierForm next.state
                        send r = createSupplier r.values model.lines (Saved r.ticket)
                    in
                    ( { model | form = attempt.state }
                    , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ] )

        Saved ticket result ->                 -- a 422 goes to the step of its first field
            Form.finish ticket result supplierForm model.form
                |> Tuple.mapBoth (\f -> { model | form = f }) (Cmd.map FormMsg)

        Previous ->
            Form.back supplierForm model.form |> Tuple.mapBoth (\f -> { model | form = f }) (Cmd.map FormMsg)

        AddLine -> ( { model | lines = model.lines ++ [ "New line" ] }, Cmd.none )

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
                Just Lines ->                  -- your DataGrid or UploadQueue; the id in the problem is one in here
                    [ Text.paragraph (String.fromInt (List.length model.lines) ++ " lines")
                    , Layout.row [] [ Button.view [ Button.id "price-lines", Button.onClick AddLine ] "Add line" ] ]
                _ -> [ Text.paragraph "Check the values, then save." ])
        , Submission.view [ FormLayout.onRetry Next, FormLayout.settings model.settings ] (Form.submission model.form)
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
- On the last step `advance` gives `submit = Just values`: hand its `state` to `Form.submit` in the same
  update, send the request with its ticket and settle it with `Form.finish`, as above. The form then holds the
  busy state (a second press sends nothing) and the server's messages; keep neither in the model.
- A 422 on something the form has no field for (the price lines here) is listed in the summary with the server's
  text and does not hold Next or Save back: the user corrects it and saves again.
- A step whose content is not the form's (a `DataGrid`, an `UploadQueue`, a `Tree`) blocks Next only through
  `Form.outside`. Its `field` is the DOM id the summary's link moves the focus to. More:
  ["A step you draw yourself"](../ai/modules/Klar.Form.Spec.md#a-step-you-draw-yourself).
- Stepper alone (no form) is `Stepper.view [ Stepper.current 1 ] [ Stepper.step "Company" ]`.

Real: the booking wizard in [calendar Wizard.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/calendar/src/Page/Booking/Wizard.elm).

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
                changed = query /= model.personQuery || Remote.isNotAsked model.options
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

Real: `AssigneeMsg`, `RetryPeople` and `PeopleLoaded` in
[calendar Workplace.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/calendar/src/Workplace.elm), with `Select.serverSearch` in its
[View.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/calendar/src/Workplace/View.elm).

### A search box that adds rows

For an "add a product" box above a list of lines, the select holds no value: every pick
becomes a row and the box is emptied. Read `Select.chosenOption` after each
`Select.update`; when it is `Just`, add the row and `Select.clear` the state. Otherwise
fetch when the query changed, as above.

```elm
ProductMsg inner ->
    let
        ( product, cmd ) =
            Select.update inner model.product
    in
    case Select.chosenOption product of
        Just chosen ->
            ( { model
                | rows = model.rows ++ [ { id = Select.optionValue chosen, title = Select.optionLabel chosen } ]
                , product = Select.clear product
              }
            , Cmd.map ProductMsg cmd
            )

        Nothing ->
            ( { model | product = product }, Cmd.map ProductMsg cmd )
```

`chosenOption` carries the label, so no list lookup is needed. Real, with the new row's
quantity cell focused: `ProductMsg` in [harbor Lines.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/harbor/src/Page/Lines.elm).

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
`Events.onVisibilityChange`, in [calendar Connections.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/calendar/src/Connections.elm);
the server side schedule is in [GOOGLE-CALENDAR.md](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/calendar/GOOGLE-CALENDAR.md).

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
`delete-comment-<id>`) in [realworld Main.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/realworld/src/Main.elm); typed
confirmation in [calendar DeleteConfirm.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/calendar/src/DeleteConfirm.elm) (`ConfirmDialog.typeToConfirm`).

## 9. HTTP upload (UploadQueue cancel, retry, focus)

Modules: `UploadQueue`, `Api`, `Remote`, `Ids`, `Klar` (focus); `Transport`, `elm/http`, `elm/file`.

```elm
type alias Entry = { id : Int, file : File, key : String, status : UploadQueue.Status, ticket : Int }

type Msg
    = UploadQueueMsg UploadQueue.Msg | Add (List File) | Start Int | Progress Int Int Http.Progress
    | Uploaded Int Int (Result Remote.Problem ()) | Cancel Int | Remove Int | NoOp

update msg model =
    case msg of
        Add files ->                                   -- staged, nothing is sent yet
            ( List.foldl stage { model | uploadQueue = UploadQueue.clear model.uploadQueue } files, Cmd.none )

        Start id ->                                    -- also onRetry: a new ticket each time
            case List.filter (\u -> u.id == id) model.uploads |> List.head of
                Just entry ->
                    let ticket = entry.ticket + 1 in
                    ( { model | uploads = mapEntry id (\u -> { u | ticket = ticket, status = UploadQueue.transferring { sent = 0, total = Just (File.size u.file) } }) model.uploads }
                    , Cmd.batch
                        [ Http.request { method = "POST", headers = [ Http.header "Idempotency-Key" entry.key ], url = "/api/uploads"
                                       , body = Http.multipartBody [ Http.filePart "file" entry.file ]
                                       , expect = Http.expectStringResponse (Uploaded id ticket) (Transport.answerOf >> Api.read (Decode.succeed ()))
                                       , timeout = Just 30000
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

-- the key belongs to the file: every try sends the same one
stage : File -> Model -> Model
stage file model =
    let ( keys, key ) = Api.newKey model.keys in
    { model | keys = keys, nextId = model.nextId + 1
            , uploads = model.uploads ++ [ { id = model.nextId, file = file, key = key, status = UploadQueue.pending, ticket = 0 } ] }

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

(`finished` maps `Ok` to `UploadQueue.completed` and `Err problem` to `UploadQueue.failed problem`;
`mapEntry` maps one entry by id; `mapCurrent` does the same only while the ticket still matches.
The queue is initialised with `UploadQueue.init "uploads"`.)

Traps:

- `File` handles live in your model; `UploadQueue` only draws and stages. Persisted metadata
  cannot recreate a `File` after reload; ask the user to pick it again.
- Progress and completion count only for the id and ticket captured when the transfer
  started. Cancel and retry both bump the ticket; a late reply cannot revive the old transfer.
- Cancelling stops waiting, it does not undo a write that committed. So the `Idempotency-Key` belongs to the file
  (`stage`), and every `Start` repeats it. The ticket is no key: it is new for each try:
  [HTTP.md, "The Idempotency-Key of a write"](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md#the-idempotency-key-of-a-write).
- Focus: a start/retry/cancel button that disappears needs `Klar.focus "uploads" NoOp` (the
  `init` id of the queue); a removed row needs `UploadQueue.focusNext` with the list before removal.

Real: `StartUpload`, `UploadProgress`, `Uploaded`, `CancelUpload`, `RemoveUpload` and the
`Http.track` subscription in [kitchen-sink Main.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/kitchen-sink/src/Main.elm) (it
refocuses with `Klar.focus`); the Go side and limits are in the
[HTTP boundary guide](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md).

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

-- the menu entry a page belongs to: a page without one of its own marks none
section : Page -> Page
section page =
    case page of
        OrderDetail _ -> Orders
        _ -> page
```

The rest is the wiring in the [AppShell](../ai/modules/README.md) module docs, unchanged:
`init` calls `pageFromUrl url` and `AppShell.setPage navigation (section page)`; the `Just url` that
`AppShell.update` returns goes through `pageFromUrl` and `setPage` again; `Browser.application` gets
`onUrlRequest = AppShell.onUrlRequest ShellMsg` and `onUrlChange = AppShell.onUrlChange ShellMsg`.
A side-menu link is an ordinary `<a href="/orders">`: the shell follows it with `pushUrl`,
marks the entry as current, closes the side menu on a phone and moves focus to the content.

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
  page. A static file server (nginx, a bucket) needs the equivalent rewrite rule. klar-go does all of this
  by itself for the files in `Config.Files` ([HTTP.md](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md#a-klar-go-server)).
- Load the script and stylesheet with absolute paths (`/main.js`), or a deep link such as
  `/orders/10482` looks for `/orders/main.js`. The same goes for `<base>`: leave it out. The whole
  `index.html`, with its `start.js` and its viewport line, is in [STARTER.md](STARTER.md).
- A link with a `target` (`_blank`) and a link to another origin are not followed by the
  shell; anything that is not navigation is a button.
- Do not mix styles for the same page: `#/orders` and `/orders` are different addresses.
  A fragment that does not start with `/` stays an element of the page (a scroll target).
- The page that the parser does not know is a value (`NotFound`), not a crash: draw a
  not-found page inside the shell.
- A `Klar.Drawer` or a `Modal` stays open across a route change: close it in the update that navigates.

Real: [fleet Route.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/fleet/src/Route.elm) (paths) and the fallback in
[fleet http.go](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/fleet/server/http.go).

## 11. Server list with a filter outside the table (ServerList)

Modules: `ServerList`, `Table`, `FilterBar`, `Rule`, `SavedViews`, `Select`, `Checkbox`, `Api`, `Remote`;
`Transport`, `elm/url`, `elm/browser`.

First what happened, and what to call. **Opening the page is not an address change**: a page that treats
them as one keeps its old rows, or asks twice, or asks for ever. (The same list is at the top of
`Klar.ServerList`.)

| What happened | Call |
| --- | --- |
| The page was opened, or opened again (the route came from another page) | `fromQueryString` with the address, and `refresh` when that step has no request: `fromQueryString` alone asks nothing for an address the list already shows |
| The address changed while the page stays open (Back, a link, your own `replaceUrl`) | `fromQueryString`, and never `refresh`, which would ask for ever |
| A timer ticked, a live event came, or a row was added or changed on the server | `refresh` (new rows at the top of a log: `rowsAdded`, recipe 19) |
| The user saved one row, and the server answered with it | `mapRows`: on the screen with no request (it gives the new `State`, not a `Step`); `refresh` when the change may move the row or take it away |
| A control outside the table changed | `setRule` with `Rule.setConditionOn` when the filter is shown as a chip (this recipe); `setParams`, with names declared by `setParamNames`, for a tab or a period (recipe 17) |
| The search text comes from elsewhere (a link, a command) | `mapTable (Table.setSearch text)` |
| A bulk action is done | `refresh` on `(mapTable Table.clearSelection model.orders).state` |

Sums over all the matching rows, not only the page, are `setTotals`: [recipe 20](#20-totals-over-all-matching-rows-serverlistsettotals).

The first two rows are two functions, and the page before says which one runs:

```elm
-- the route came to the orders page from another page, or the program started there
enterOrders queryText model =
    let
        step =
            ServerList.fromQueryString queryText model.orders
    in
    if List.isEmpty step.requests then
        follow model (ServerList.refresh step.state)

    else
        follow model step

-- the address changed while the orders page stays open: Back, a link, your own replaceUrl
ordersAddressChanged queryText model =
    follow model (ServerList.fromQueryString queryText model.orders)
```

```elm
-- in update: the only UrlChanged branch of the application
UrlChanged url ->
    let
        queryText =
            Maybe.withDefault "" url.query

        next =
            { model | route = routeFromUrl url }
    in
    case ( model.route, next.route ) of
        ( Orders, Orders ) ->
            ordersAddressChanged queryText next
                |> Tuple.mapFirst controlsShowing

        ( _, Orders ) ->
            enterOrders queryText next
                |> Tuple.mapFirst controlsShowing

        _ ->
            -- another page: its query is not for the orders list
            ( next, Cmd.none )

-- the path says which page is open (recipe 10)
routeFromUrl : Url.Url -> Route
routeFromUrl url =
    if url.path == "/orders" then
        Orders

    else
        Other
```

`controlsShowing` puts the controls outside the table in step with the list
([below](#the-list-in-the-address)); a page without such controls leaves it out.

`follow` writes the address after a step that asked, and `Browser.application` reports that address back
as `UrlChanged`. That is the second function, and it asks for nothing.

A plain `Table.server` wired by hand needs a ticket counter, a
comparison of `Table.query` before and after `update`, `Table.setPage 1` whenever a filter outside the table
changes, the query written into the address, and a guard against `Nav.replaceUrl` calling
`UrlChanged` again. `ServerList` does every one of those steps, the guard too. Pick by what
the screen has:

| The screen has | Use |
| --- | --- |
| All the rows in the browser | `Table` in client mode, no server |
| Rows on a server, a table only (search, sort, pages, bulk actions), no filters of its own, no link to the list | `Table.server` ([Table docs](../ai/modules/README.md)) |
| Rows on a server and a filter bar, saved views, or the list in the address | `ServerList` |
| The same, and a Select, Checkbox or tabs outside the table that filter it | `ServerList` with `setRule` and `Rule.setConditionOn` (this recipe) |
| More rows than anyone pages through | `ServerList.initScrolling`, wired the same way |

If you are about to write a ticket counter or `Table.setPage 1`, you want `ServerList`.
For a prototype backend in memory, filter with `Rule.matches today fields request.rule`
(`today = Date.fromPosix Time.utc now`; `Date.fromParts` gives a `Maybe`), then
`List.drop request.offset >> List.take request.limit` with `total = Just (List.length matching)`;
the full snippet is in the [ServerList docs](../ai/modules/Klar.ServerList.md).

The model holds the list and the controls that live outside it. The controls own no
filter of their own: their value is a `Rule`, and the list owns the rule.

```elm
type alias Order =
    { id : String, status : String, owner : String }

type Route
    = Orders
    | Other

type alias Model =
    { key : Nav.Key
    , route : Route
    , orders : ServerList.State String Order
    , status : Select.State String
    , mineOnly : Bool
    , me : String
    , signedIn : Bool
    , settings : Settings.Settings
    , keys : Api.Keys
    , storedViews : Remote (List SavedView)
    , viewsSave : Remote () -- the latest save; Remote.Loaded () from the start
    , viewsTurn : Int -- the number of the latest read or save
    , readViewsLater : Bool
    }

type Msg
    = OrdersMsg (ServerList.Msg Order)
    | GotOrders ServerList.Request (Result Remote.Problem (ServerList.Answer Order))
    | StatusMsg (Select.Msg String)
    | MineOnlyChanged Bool
    | UrlChanged Url
    | SignedIn
    | SignedOut
    | LoadViews
    | GotViews Int (Result Remote.Problem (List SavedView))
    | SaveViewsAgain
    | ViewsSaved Int (Api.Reply ())

fields : List (Rule.Field Order)
fields =
    [ Rule.choiceField "status" "Status" statuses .status
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.textField "owner" "Owner" .owner
    ]

-- the one place that turns a step into commands, the address and stored views (`saveViews` is below)
follow : Model -> ServerList.Step String Order -> ( Model, Cmd Msg )
follow model step =
    let
        ( next, saving ) =
            case step.save of
                Just all ->
                    saveViews all model

                Nothing ->
                    ( model, Cmd.none )
    in
    ( { next | orders = step.state }
    , Cmd.batch
        [ Cmd.map OrdersMsg step.cmd
        , Cmd.batch (List.map (fetchOrders model) step.requests)
        , if List.isEmpty step.requests || model.route /= Orders then
            -- another page is open: its address is not the list's to write
            Cmd.none

          else
            Nav.replaceUrl model.key ("/orders?" ++ ServerList.toQueryString step.state)
        , saving
        ]
    )
```

### The filter outside the table

The list owns one rule, and the filter bar, a saved view and every control outside the
table edit that same rule. So a control changes only its own condition and keeps the
others (the user's filter chips, the other control): `Rule.setConditionOn field condition`
on `ServerList.rule`, given to `ServerList.setRule`. (`setRule` with a rule of the control's
own would replace the whole rule: the chips and the "Only mine" condition would go.)
`setRule` puts the new rule into the filter bar's state and goes back to page 1 itself, asks
once, and the list drops the answer of any earlier request (its ticket is inside the state),
so there is no `Table.setPage 1` and no ticket counter in your code. A rule that is the one
already shown asks for nothing, so setting the same value twice sends no request.

`Rule.setConditionOn` replaces the conditions on that field at the top of the rule (or takes
them away, given `Nothing`) and keeps the rest, the user's nested groups too. The control
always narrows: when the rule is not a plain "all of" (a saved view with "any of", a negated
group), it is kept whole as one part of a new "all of" beside the control's condition. Give it
a condition on that field (`Rule.is`, `Rule.isAnyOf`, or a group of them), or the next call
will not find it again.

```elm
-- the list with one field's condition set (Nothing: taken away), the rest kept
withCondition : String -> Maybe Rule.Rule -> ServerList.State String Order -> ServerList.Step String Order
withCondition field condition orders =
    ServerList.setRule (Rule.setConditionOn field condition (ServerList.rule orders)) orders

ownerOf : Bool -> String -> Maybe Rule.Rule
ownerOf mineOnly me =
    if mineOnly then
        Just (Rule.is "owner" me)

    else
        Nothing

-- the branches of update
StatusMsg inner ->
    let
        ( status, cmd ) =
            Select.update inner model.status

        next =
            { model | status = status }
    in
    if Select.value status /= Select.value model.status then
        follow next (withCondition "status" (Maybe.map (Rule.is "status") (Select.value status)) model.orders)
            |> Tuple.mapSecond (\more -> Cmd.batch [ Cmd.map StatusMsg cmd, more ])

    else
        ( next, Cmd.map StatusMsg cmd )

MineOnlyChanged on ->
    follow { model | mineOnly = on } (withCondition "owner" (ownerOf on model.me) model.orders)

OrdersMsg inner ->
    -- the user may have removed the status or owner chip in the filter bar: the controls follow
    follow model (ServerList.update inner model.orders)
        |> Tuple.mapFirst controlsShowing

view shown =
    Html.div []
        [ ServerList.viewFilterBar OrdersMsg
            [ FilterBar.fields fields
            , FilterBar.settings shown.settings
            ]
            shown.orders
        , Select.view StatusMsg
            [ Select.label "Status"
            , Select.options (List.map (\c -> Select.option c.value c.label) statuses)
            , Select.clearable
            , Select.settings shown.settings
            ]
            shown.status
        , Checkbox.view
            [ Checkbox.label "Only mine"
            , Checkbox.checked shown.mineOnly
            , Checkbox.onCheck MineOnlyChanged
            ]
        , ServerList.viewTable OrdersMsg
            [ Table.columns columns
            , Table.rowId Ids.string .id
            , Table.ariaLabel "Orders"
            , Table.searchable
            , Table.settings shown.settings
            ]
            shown.orders
        ]
```

Answers go through your own message so a 401 can leave the page, and everything else goes to
the list (`got` is a message of the list, not a function of yours that needs a ticket):

```elm
import Url.Builder

-- GET /api/orders?page=2&pageSize=25&q=fjord&sort=status&dir=asc&status=open,packed, answering { items, total }
fetchOrders model request =
    if Rule.valuesOf fields "status" request.rule == Just [] then
        -- "Open" and "Packed" at once: no row matches, and no parameter would mean every row
        Task.perform (GotOrders request) (Task.succeed (Ok { rows = [], total = Just 0 }))

    else
        Transport.send (Settings.locale model.settings)
            (Api.get (Url.Builder.absolute [ "api", "orders" ] (Api.listParams ruleParams request))
                (Api.pageDecoder orderDecoder)
            )
            (GotOrders request)

-- one parameter per field that the server filters on
ruleParams : Rule.Rule -> List Url.Builder.QueryParameter
ruleParams rule =
    List.filterMap
        (\field ->
            case Rule.valuesOf fields field rule of
                Just ((_ :: _) as values) ->
                    Just (Url.Builder.string field (String.join "," values))

                _ ->
                    Nothing
        )
        [ "status", "owner" ]
```

A server with other names for the page, the search or the rows (`offset` and `limit`, `rows`) gets its parameters from the
request by hand: `request.offset`, `request.limit`, `request.query.search`; and a decoder that ends in `ServerList.Answer`.

The branches of `update`:

```elm
GotOrders request result ->
    case result of
        Err problem ->
            if Api.sessionEnded problem then
                signOut model

            else
                follow model (ServerList.update (ServerList.got request result) model.orders)

        Ok _ ->
            follow model (ServerList.update (ServerList.got request result) model.orders)
```

A fake server that honours the request, for an app with no backend yet: it filters by the
rule (with the same `fields` as the filter bar) and the search, sorts by the first sort
column, cuts out `offset` and `limit`, and counts every match as `total`. Swap
`fakeOrders today db` for `fetchOrders model` when the real one is there; nothing else changes.

```elm
import Klar.Date exposing (Date)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Process
import Task

answer : Date -> List Order -> ServerList.Request -> ServerList.Answer Order
answer today db request =
    let
        search = String.toLower (String.trim request.query.search)
        found =
            db
                |> List.filter (Rule.matches today fields request.rule)
                |> List.filter (\order -> String.contains search (String.toLower (order.id ++ " " ++ order.owner)))
                |> sortOrders request.query.sort
    in
    { rows = found |> List.drop request.offset |> List.take request.limit
    , total = Just (List.length found)
    }

sortOrders : List ( Table.ColumnId, Table.Direction ) -> List Order -> List Order
sortOrders sort orders =
    case sort of
        ( column, direction ) :: _ ->
            let
                key order =
                    case Table.columnName column of   -- the names your columns' ids were made from
                        "status" -> order.status
                        "owner" -> order.owner
                        _ -> order.id
                sorted = List.sortBy key orders
            in
            if direction == Table.Descending then List.reverse sorted else sorted
        [] ->
            orders

fakeOrders : Date -> List Order -> ServerList.Request -> Cmd Msg
fakeOrders today db request =   -- today: a fixed date, or the one in Settings.today model.settings (a Maybe Date)
    Process.sleep 300 |> Task.perform (\_ -> GotOrders request (Ok (answer today db request)))
```

`Rule.valuesOf : List (Field row) -> String -> Rule -> Maybe (List String)` is for a backend with
one parameter per field. Give it the same `fields` as the filter bar and a choice field made with
`Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]`; `Nothing` means "send no parameter for this
field". For the other operators (`IsNot`, `IsNoneOf`, `IsEmpty`, `Between` ...), `Rule.conditionsOn fields "owner" rule`
gives every condition on the field that a matching row satisfies, with its operator and values.
A backend that reads the whole rule instead takes `Rule.encode request.rule` as JSON. A list the
server sorts by default (newest first) says so with `ServerList.setDefaultSort` in `init`: the
table shows the arrow and the plain address keeps meaning that sort.

### The list in the address

`toQueryString` writes the search, sort, page, page size, the active saved view, and the
rule (as JSON), so a pasted link restores the controls too. Two things make it work:

- `Nav.replaceUrl` in `follow` (above) runs only when the step asked for rows and the orders page is open.
- Give every address of this page to `fromQueryString`, with no comparison of your own (and no `refresh` after it: that
  belongs to opening the page, `enterOrders` at the start of this recipe).
  `Browser.application` (and `AppShell`) report your own `replaceUrl` too, and the list
  asks for nothing for the address it wrote, also before its first answer, so the
  address does not loop.

After an address change (Back, a link), and when the page opens, the controls must show what the
list now has: read it from `ServerList.rule`, not from your old model. The `UrlChanged` branch at the
start of this recipe does it, with this function:

```elm
-- the Select and the checkbox show what the list's rule says
controlsShowing : Model -> Model
controlsShowing model =
    let
        current =
            ServerList.rule model.orders
    in
    { model
        | status =
            Select.setValue
                (case Rule.valuesOf fields "status" current of
                    Just [ one ] ->
                        Just one

                    _ ->
                        Nothing
                )
                model.status
        , mineOnly = ownedBy model.me current
    }

-- "owner is me" among the conditions every matching row satisfies
ownedBy : String -> Rule.Rule -> Bool
ownedBy me current =
    Rule.conditionsOn fields "owner" current
        |> List.any (\c -> c.operator == Rule.Is && c.values == [ me ])
```

In `init`, make the list, give its state to `fromQueryString` with the query of the first URL and
follow that step: it carries the first request, so there is exactly one. Set `route` with `routeFromUrl`
there, and end with `controlsShowing` too. The sort ids
in `sort=` are your `Table.columnId` strings, so `Table.columnId "createdAt"` must be what
the backend sorts on; `request.limit` is the page size (the table's `pageSize`), and
`request.offset` is `(page - 1) * pageSize`.

### Sign-in and 401

`ServerList.init` asks at once. When the list may not ask yet (the user is not signed in),
keep the state of `init` and drop its requests: it stays loading and sends nothing. When the user
is signed in, follow `ServerList.refresh` (the first time it is the first request), and read the saved views
([below](#saved-views)). On sign-out put `(ServerList.init "orders" []).state` back so old rows are not shown to the next user.

```elm
SignedIn ->
    let
        ( next, views ) =
            loadViews { model | signedIn = True }
    in
    follow next (ServerList.refresh next.orders)
        |> Tuple.mapSecond (\rows -> Cmd.batch [ rows, views ])

SignedOut ->
    -- a new turn: a late answer about the views is not for the next user
    ( { model
        | signedIn = False
        , orders = (ServerList.init "orders" []).state
        , storedViews = Remote.NotAsked
        , viewsSave = Remote.Loaded ()
        , viewsTurn = model.viewsTurn + 1
      }
    , Cmd.none
    )
```

The 401 check sits in `GotOrders` before `got` (above): to the list a problem is a failure with
Try again; only your code can send the user to sign in.

### Saved views

The step's `save` is the whole list of views after the user saved, renamed, deleted or changed the
default. With a klar-go server that calls `app.ServeViews("orders")`, `Api.views` reads them and `Api.saveViews` stores them.
A save replaces the list on the server, so it must never be made from a list that is not the server's: the button
offers no change before the views have come (`SavedViews.remote` in the view below), they are not read while a save is on
its way or has failed, and only the answer to the latest question counts.

```elm
-- the views everybody has; the server keeps only the person's own
builtIn : Locale.Locale -> List SavedViews.SavedView
builtIn locale =
    [ SavedViews.savedView (Locale.pick locale { en = "Open", nb = "Åpne" }) (Rule.is "status" "open")
        |> SavedViews.withKey "open"
        |> SavedViews.asLocked
    ]

-- when the user is signed in, for LoadViews, and when the language has changed
loadViews model =
    let
        turn =
            model.viewsTurn + 1

        locale =
            Settings.locale model.settings
    in
    case model.viewsSave of
        Remote.Loaded () ->
            ( { model | storedViews = Remote.Loading, viewsTurn = turn, readViewsLater = False }
            , Transport.send locale (Api.views "orders" (builtIn locale)) (GotViews turn)
            )

        _ ->
            ( { model | readViewsLater = True }, Cmd.none )

saveViews all model =
    let
        turn =
            model.viewsTurn + 1

        ( keys, request ) =
            Api.saveViews "orders" all model.keys
    in
    ( { model | keys = keys, viewsSave = Remote.Loading, viewsTurn = turn }
    , Transport.send (Settings.locale model.settings) request (ViewsSaved turn)
    )
```

What `update` does with `GotViews turn result` and `ViewsSaved turn reply`; `LoadViews` is `loadViews model`, and
`SaveViewsAgain` is `saveViews (ServerList.savedViews model.orders) model`. `setViews` applies a view that the address
named (`view=Open`), then the default:

```elm
gotViews turn result model =
    let
        next =
            { model | storedViews = Remote.settle model.storedViews result }
    in
    if turn /= model.viewsTurn then
        ( model, Cmd.none )

    else
        case result of
            Ok views ->
                -- the default view may set a status: the controls follow
                follow next (ServerList.setViews views next.orders)
                    |> Tuple.mapFirst controlsShowing

            Err _ ->
                ( next, Cmd.none )

viewsSaved turn reply model =
    let
        ( keys, result ) =
            Api.settle reply model.keys

        next =
            { model | keys = keys }
    in
    if turn /= model.viewsTurn then
        ( next, Cmd.none )

    else
        case result of
            Ok () ->
                if model.readViewsLater then
                    loadViews { next | viewsSave = Remote.Loaded () }

                else
                    ( { next | viewsSave = Remote.Loaded () }, Cmd.none )

            Err problem ->
                ( { next | viewsSave = Remote.Failed problem }, Cmd.none )
```

With more than one list, put this in one module and give each page a model of it, as
[ledger ListViews.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/ledger/src/Page/ListViews.elm) does.

A backend that keeps one record per view takes `SavedViews.changes before after`, which turns two lists into `Created`,
`Updated` and `Deleted key` (`before` is `ServerList.savedViews model.orders` in `follow`). Store a view as JSON
(`SavedViews.encode`, read back with `SavedViews.decoder`), with the rule and the query inside it: a view is a rule and a
query, not an address. Give a new view's key back with `SavedViews.withKey` and `ServerList.setViews` when the backend answered.

```elm
storeChange : SavedViews.Change -> Cmd Msg
storeChange change =
    case change of
        SavedViews.Created saved ->
            postView (SavedViews.encode saved)

        SavedViews.Updated saved ->
            -- a Maybe String: a view that has no key yet is followed by its name
            putView saved.key (SavedViews.encode saved)

        SavedViews.Deleted key ->
            deleteView key
```

In the view, the saved views and the filter bar sit above the table, each with its `settings` (a component
without them stays English, and so does the bar's count line):

```elm
view model =
    Html.div []
        [ ServerList.viewSavedViews OrdersMsg
            [ SavedViews.remote model.storedViews, SavedViews.onRetry LoadViews, SavedViews.settings model.settings ]
            model.orders
        , case model.viewsSave of
            Remote.Failed problem ->
                ErrorState.view [ ErrorState.compact, ErrorState.onRetry SaveViewsAgain, ErrorState.settings model.settings ] problem

            _ ->
                Html.text ""
        , ServerList.viewFilterBar OrdersMsg [ FilterBar.fields fields, FilterBar.settings model.settings ] model.orders
        , ServerList.viewTable OrdersMsg
            [ Table.columns columns, Table.rowId Ids.string .id, Table.ariaLabel "Orders", Table.settings model.settings ]
            model.orders
        ]
```

Traps:

- **`setRule` replaces the whole rule**, the chips the user added in the filter bar too. A control
  outside the table changes only its own field's condition in `ServerList.rule` with
  `Rule.setConditionOn` and sets the result (`withCondition`).
- Replace the field's condition, do not add to it: adding "status is packed" beside
  "status is open" in "all of" matches no row.
- The control owns its field: choosing or clearing a status also takes away the chips the user
  added on "status" in the filter bar, whatever their operator ("status is not cancelled" too).
  Leave a field that the control owns out of the filter bar's `fields` if that would surprise.
- A chip the user removes in the filter bar, a saved view and Back are changes of the rule: read
  every control back from `ServerList.rule` after them (`controlsShowing`: the Select and the
  "Only mine" checkbox), or a checkbox stays checked while the list no longer filters by it.
- No `Table.setPage 1`, no ticket, no `Table.query` comparison, no `Process.sleep`: they are in the list.
- Give the columns no filter of their own (`Table.filterText`...): the backend reads `request.rule`
  for filters and `request.query` for search, sort and page only.
- Write the address only from steps that asked for rows (`List.isEmpty step.requests`), and only while
  the list's page is open (`model.route /= Orders`): the list is asked for from elsewhere too (a poll, the
  sign-in), and the person on the settings page would be moved to the orders, away from what they typed.
- Give every address of this page to `fromQueryString` (no guard: the list ignores its own address). The
  address of another page never goes to the list: compare the path first (`routeFromUrl`).
- A refresh after you changed a row on the server is `ServerList.refresh`; a change on the screen is `ServerList.mapRows`.

Real: [kitchen-sink Main.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/kitchen-sink/src/Main.elm) wires `ServerList` with a filter bar and
saved views; [ledger Customers.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/ledger/src/Page/Customers.elm) with `Klar.Api`, against klar-go. The user and
log pages of People and Tracker ([apps](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/README.md)) wire a plain `Table.server` by hand.

## 12. A detail page whose title is remote data

Modules: `PageHeader`, `RemoteView`, `Remote`, `AppShell`, `Select`.

The `h1` is always there; only the body is remote. While the record loads, or when it failed,
the title is what the page already knows from its address (the key, "ORD-10482"); once the
data is there, the title is the record's own name and the key moves to the subtitle. No new
API: `PageHeader.title` takes a `String`, and the `String` comes from the `Remote`.

```elm
-- model: key : String (from the route), order : Remote Order,
--        status : Select.State Status, statuses : Remote (List (Select.Option Status))
type alias Order = { title : String, status : Status }
type Msg = GotOrder (Result Remote.Problem Order) | Reload | StatusMsg (Select.Msg Status)

pageTitle model =
    Remote.toMaybe model.order |> Maybe.map .title |> Maybe.withDefault model.key

orderPage model =
    PageHeader.view
        ([ PageHeader.title (pageTitle model), PageHeader.backLink { href = "#/orders", label = "Orders" } ]
            ++ (if Remote.isLoaded model.order then [ PageHeader.subtitle model.key ] else [])
        )
        :: RemoteView.view
            [ RemoteView.id "order-detail", RemoteView.onRetry Reload, RemoteView.settings model.settings ]
            model.order
            (\_ -> [ Select.view StatusMsg [ Select.label "Status", Select.remote model.statuses, Select.settings model.settings ] model.status ])

update msg model =
    case msg of
        GotOrder (Ok order) ->
            ( { model | order = Remote.settle model.order (Ok order)
                      , status = Select.setValue (Just order.status) model.status }, Cmd.none )

        GotOrder (Err problem) ->
            ( { model | order = Remote.settle model.order (Err problem) }, Cmd.none )

        Reload ->
            ( { model | order = Remote.refresh model.order }, fetchOrder model.key GotOrder )

        StatusMsg inner ->
            Select.update inner model.status
                |> Tuple.mapBoth (\s -> { model | status = s }) (Cmd.map StatusMsg)

-- in the shell: AppShell.pageTitle (pageTitle model), the same text as the h1
```

Traps:

- Never put the `PageHeader` inside `RemoteView`: loading and failure would leave the page with
  no `h1`, and Try again would land on a page without a heading.
- No skeleton in the `h1`: a heading must have text. The key is the honest title while loading
  and after a failure; `RemoteView` draws the skeleton of the body below it.
- `Remote.toMaybe` keeps the title through a refresh (`Kept`), so the `h1` does not flicker
  back to the key on every reload. Pass `AppShell.pageTitle` the same string: the shell
  announces the new title when the data replaces the key.
- Set the select only on `Ok`: a failed refresh keeps the old record (`Kept`) and must not
  undo a status the user has just picked.
- `Select.setValue` may run before the statuses have loaded (two requests): the field shows
  "Loading ..." and then the chosen label, never the raw value, with no message in between.

Real: the issue page of [tracker View.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/tracker/src/Page/Issue/View.elm) (`PageHeader.title model.issueKey`)
keeps the key as its `h1` and has the issue's title under it, the variant for a key people quote.

## 13. A form select searched on the server (Form.select + serverSearch)

Modules: `Form`, `Form.Spec`, `Select`, `Remote`.

Recipe 6 with a hand-wired `Select`; this is the same inside a `Klar.Form`. The form keeps the
select's state, so `Form.query` and `Form.setOption` stand in for `Select.query` and `Select.setOption`.

```elm
-- spec: Spec.with (Spec.choice customerIds "Customer"); f = Form.fields orderForm
-- model: form : Form.State (), customers : Remote (List (Select.Option CustomerId))
type Msg = FormMsg Form.Msg | RetryCustomers | GotCustomers String (Result Remote.Problem (List (Select.Option CustomerId)))

load order =   -- the saved customer shows its name before any search
    Form.init orderForm
        |> Form.setOption f.customer (Select.option order.customerId order.customerName)
        |> Form.markClean

update msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) = Form.update orderForm inner model.form
                text = Form.query f.customer state
            in
            if text == Form.query f.customer model.form then ( { model | form = state }, Cmd.map FormMsg cmd )
            else search text { model | form = state } |> Tuple.mapSecond (\c -> Cmd.batch [ Cmd.map FormMsg cmd, c ])

        RetryCustomers -> search (Form.query f.customer model.form) model

        GotCustomers text result ->
            if text /= Form.query f.customer model.form then ( model, Cmd.none )   -- late answer to an old text
            else ( { model | customers = Remote.settle model.customers result }, Cmd.none )

search text model =
    if String.length text < 2 then ( { model | customers = Remote.NotAsked }, Cmd.none )   -- "Type to search"
    else ( { model | customers = Remote.refresh model.customers }, searchCustomers text (GotCustomers text) )

customerField model =   -- in the form's view
    Form.select (Form.bind (Settings.locale model.settings) FormMsg orderForm model.form)
        f.customer model.customers [ Select.serverSearch, Select.onRetry RetryCustomers ]
```

Traps:

- The query comparison and the guard are yours, two `if`s: the form never fetches. The query is
  the request's own tag, so no ticket is needed; an answer whose text is no longer
  `Form.query` (the user typed on, or closed the list, which makes the query `""`) is dropped.
- `Form.query` already waits 300 ms after the last key; add no debounce.
- Load a saved value with `Form.setOption`, never `Form.set`: the hits are only the latest
  search, so `set` would show "Unknown value". A picked hit keeps its label by itself.
- `Remote.refresh` keeps the old hits dimmed while the next search runs; `NotAsked` says
  "Type to search". Cap the number of hits on the server.

### In the rows of a group (Spec.rows)

Every row has its own search text, so one `Remote` and one "last text" no longer fit, and a
before-and-after comparison per row is easy to get wrong (pairing rows by position breaks
when a row is removed). Keep the hits by the search text instead: they are the same in every
row. Then there is nothing to compare and no late answer to drop: after each `update` search
the texts that have no entry yet, and draw each row with the entry for its own `Form.query`.

```elm
import Dict exposing (Dict)
import Set

-- spec: a row form with Spec.with (Spec.choice productIds "Product" |> Spec.required)
--       and Spec.with (Spec.number "Quantity" |> Spec.required |> Spec.initial (Just 1));
--       type alias LineFields = { product : Form.Field (Maybe ProductId), quantity : Form.Field (Maybe Float) }
--       f = Form.fields orderForm, f.lines : Form.Field (Form.Rows LineFields)
-- model: form : Form.State (), products : Dict String (Remote (List (Select.Option ProductId)))
type Msg = FormMsg Form.Msg | RetryProducts String | GotProducts String (Result Remote.Problem (List (Select.Option ProductId)))

update msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) = Form.update orderForm inner model.form
                wanted =
                    Form.rowFields f.lines state
                        |> List.map (\line -> Form.query line.product state)
                        |> List.filter (\text -> not (Dict.member text model.products))   -- a failed text waits for its Try again
                        |> Set.fromList |> Set.toList
            in
            ( { model | form = state, products = List.foldl (\text -> Dict.insert text Remote.Loading) model.products wanted }
            , Cmd.batch (Cmd.map FormMsg cmd :: List.map (\text -> searchProducts text (GotProducts text)) wanted)
            )

        RetryProducts text ->   -- the Try again of a row whose search failed
            ( { model | products = Dict.insert text Remote.Loading model.products }, searchProducts text (GotProducts text) )

        GotProducts text result ->
            ( { model | products = Dict.insert text (Remote.fromResult result) model.products }, Cmd.none )

lineView model v line =   -- one row; v = Form.bind locale FormMsg orderForm model.form
    let text = Form.query line.product model.form in
    Form.select v line.product
        (Dict.get text model.products |> Maybe.withDefault Remote.Loading)
        [ Select.serverSearch, Select.onRetry (RetryProducts text) ]
```

Traps:

- A closed list has the query `""`, so the first `update` fetches `""` once for all rows: the
  list a row shows when it opens. No search at `init` is needed.
- A text is searched when it has no entry. A failed search stays failed until its row's
  Try again (`Select.onRetry (RetryProducts text)`, also Enter in the open list), so typing
  in another field or leaving one sends nothing while the server is down. A new text is
  searched at once. A problem that is not worth retrying (no access) has no Try again: that
  text stays failed until you empty `products`.
- The hits are a cache by text: empty `products` when the data behind it changes (after a save
  that adds a product) or when you `init` the form for another record. It grows by one entry
  per text typed, which is small for a form's lifetime; empty it with the form.
- There is no minimum length: every text (also one letter) is searched. For a guard, filter
  `wanted` by `String.length text >= 2` and give the select `Remote.NotAsked` for shorter texts.
- Each new text starts at `Remote.Loading`, so the open list shows loading rows instead of the
  previous hits dimmed (the single-field recipe above keeps them with `Remote.refresh`).
- When the hits depend on another field of the row (the row's warehouse), key the `Dict` by
  both. A `Dict` key must be comparable, so write your id as text:
  `( Form.get line.warehouse state |> Maybe.map (Ids.toKey warehouseIds) |> Maybe.withDefault "", text )`,
  with `Dict ( String, String ) (Remote ...)` in the model.
- Load the saved rows with `Form.fillRows` and give each its option with `Form.setOption`
  inside the same `fill`, so no `List.map2` over the rows is needed.
- A value every new row starts with (a quantity of 1) is `Spec.initial` on the row's field, so
  a row added with `Form.addRow` is not "Required" on the first save.

Real: the hand-wired variant is recipe 6 (calendar `Workplace.elm`).

## 14. A save answered with 409: keep the edits, show the server's version

Modules: `Form`, `Form.Submission`, `ConflictResolver`, `Remote`, `Ids`.

Recipe 2 is the whole edit form; this is its 409 path alone. The form already keeps the edits:
`Form.finish` with an error never touches the values. Fetch the server's version and show
base, yours and theirs side by side in a `ConflictResolver`; the choices go back into the form.
Fields that are not text: `ConflictResolver.fieldWith` and `ConflictResolver.resolvedValue`, as in recipe 2.

```elm
-- model: form : Form.State (), base : Customer (what the form was loaded from),
--        latest : Remote Customer (the server's version), conflict : ConflictResolver.State
type alias Customer = { id : String, version : Int, name : String, note : String }
type FieldId = NameField | NoteField

type Msg
    = FormMsg Form.Msg | Saved Submission.Ticket (Result Remote.Problem Customer)
    | GotLatest (Result Remote.Problem Customer) | ConflictMsg ConflictResolver.Msg
    | Merged (List ( FieldId, Maybe String )) | NoOp

update msg model =
    case msg of
        Saved ticket (Err problem) ->
            let
                ( form, cmd ) = Form.finish ticket (Err (Submission.Failed problem)) customerForm model.form
            in
            if Remote.kind problem == Remote.conflict then
                ( { model | form = form, latest = Remote.refresh model.latest }
                , Cmd.batch [ Cmd.map FormMsg cmd, getCustomer model.base.id GotLatest
                            , Klar.focus "customer-conflict" NoOp ] )   -- the id of ConflictResolver.init
            else ( { model | form = form }, Cmd.map FormMsg cmd )

        Saved ticket (Ok saved) ->
            Form.finish ticket (Ok (Locale.pick (Settings.locale model.settings) { nb = "Lagret.", en = "Saved." })) customerForm model.form
                |> Tuple.mapBoth (\form -> { model | form = form, base = saved }) (Cmd.map FormMsg)

        FormMsg inner ->
            Form.update customerForm inner model.form
                |> Tuple.mapBoth (\form -> { model | form = form }) (Cmd.map FormMsg)

        GotLatest result -> ( { model | latest = Remote.settle model.latest result }, Cmd.none )

        ConflictMsg inner ->
            ConflictResolver.update inner model.conflict
                |> Tuple.mapBoth (\c -> { model | conflict = c }) (Cmd.map ConflictMsg)

        Merged choices ->   -- the choices become the draft over theirs; the next save sends theirs.version
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model | form = List.foldl applyChoice (loadInto model.form theirs) choices, base = theirs
                              , latest = Remote.NotAsked, conflict = ConflictResolver.reset model.conflict }
                    , Cmd.map FormMsg (Form.focus f.name) )
                Nothing -> ( model, Cmd.none )

        NoOp -> ( model, Cmd.none )

-- the one way a record gets into the form. The first load is `loadInto (Form.init customerForm) customer`
loadInto : Form.State () -> Customer -> Form.State ()
loadInto form customer =
    form
        |> Form.set f.name customer.name
        |> Form.set f.note customer.note
        |> Form.markClean

applyChoice : ( FieldId, Maybe String ) -> Form.State () -> Form.State ()
applyChoice ( fieldId, chosen ) state =
    case fieldId of
        NameField -> Form.set f.name (Maybe.withDefault "" chosen) state
        NoteField -> Form.set f.note (Maybe.withDefault "" chosen) state

conflictView model =
    if Remote.isNotAsked model.latest then Html.text "" else   -- shown from the 409 until the merge
    ConflictResolver.view ConflictMsg [ ConflictResolver.onApply Merged, ConflictResolver.settings model.settings ]
        { label = "Changed by someone else", ids = Ids.list fieldKey [ NameField, NoteField ]   -- with a Text.heading above it
        , fields = Remote.map (\theirs ->
            [ ConflictResolver.field NameField "Name" { base = Just model.base.name, yours = Just (Form.get f.name model.form), theirs = Just theirs.name }
            , ConflictResolver.field NoteField "Note" { base = Just model.base.note, yours = Just (Form.get f.note model.form), theirs = Just theirs.note } ]) model.latest }
        model.conflict
```

Traps:

- Never `Form.revert` or reload the form on a 409: the edits are the user's work.
- `base` stays what the form was loaded from until the merge: it is the common ancestor, so
  a field only one side changed resolves by itself. After `Merged` it is the server's version.
- The merge only edits the draft; the user saves again, with the new version.
- **The merge starts from the server's version** (`loadInto model.form theirs`, which ends in `Form.markClean`), and
  the choices go on top. Folded over `model.form` alone, the form would keep the old baseline and say "Unsaved
  changes" with nothing that differs from the server.
- **"Use all yours" and "Use all theirs" answer only the conflicts**, the fields both sides changed. A field only you
  changed keeps your value, so after "Use all theirs" the form is still dirty when there is one. Your own "Discard
  my changes" button is `loadInto model.form theirs`, with `base`, `latest` and `conflict` set as in `Merged`.
- **Move the focus twice**, as above: to the resolver when it appears (Save can be far below it), and to a field
  when it goes away, since the pressed button goes with it and the focus would fall to the body.
- `label` is the resolver's name for screen readers and is not drawn: draw a `Text.heading` above it.
- **List every field the user can edit** in the resolver. `loadInto` writes the server's value in all of them, so
  an edit in a field that is not listed is lost. For one that you leave out on purpose, copy the user's value
  over after `loadInto`: `Form.set f.note (Form.get f.note model.form)`.
- "Yours" is read from `model.form`, before the merge: do not put anything of the server's into the form earlier.
- A klar-go server puts the record as it is now in the 409 itself, so the extra request goes:
  `latest = Remote.Loaded theirs` when `Remote.extension "current" customerDecoder problem` is `Just theirs`
  ([HTTP.md](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md#a-409-with-the-record-in-it)). With `Api.write` the message carries an `Api.Reply`, and `Api.settle`
  gives the result: recipe 2 is written so.
- `ConflictResolver.reset` when another record is opened.

Real: the resolver is wired in [kitchen-sink Main.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/kitchen-sink/src/Main.elm)
(`ConflictResolverMsg`, `ApplyMerge`); with the record from the 409 in
[ledger CustomerForm.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/ledger/src/Page/CustomerForm.elm).

## 15. Print a page or report

Modules: `Klar` (stylesheet), `AppShell`, `PageHeader`, `Button`, `Link`, `Kbd`, `Shortcut`, `Table`, `Card`, `Layout`.

Klar has no print button and will not get one. Pure Elm cannot start the browser's print:
`window.print()` is JavaScript, and Elm's virtual DOM removes every way to reach it from a view
(an `onclick` attribute becomes `data-onclick`, a `javascript:` link or form action is replaced,
a `script` element is drawn as a `p`). The tricks that still get through (a `srcdoc` frame with a
script in it, `Browser.Navigation.load "javascript:..."`) are script injection: a content security
policy blocks them and Elm may close them in any release, so neither Klar nor your app uses them.
What starts a print is the person: the browser's own print command (Ctrl P, Cmd P on a Mac, or
the browser menu), or a port that calls `window.print()` in an app that is allowed ports.

So the Klar way is a page that is ready for paper, with the shortcut shown on it.

What `Klar.stylesheetFor model.settings` already does on paper (`@media print`):

- The `AppShell` top bar, sidebar, banner and skip link are not printed, and the shell is no
  longer a box of window height: the page inside it prints whole, over as many sheets as it needs.
- The actions, back link and tabs of a `PageHeader` are not printed; its title, subtitle, badges
  and meta are.
- Open dialogs, drawers and the command palette are not printed (the page under them is, and the
  dialog's scroll lock is lifted); click-away layers, popups, toasts and tooltips are not printed.
- A `Table` prints all the rows it has drawn: `Table.maxHeight` and `Table.fillHeight` do not cut
  it off on paper. A `Table.virtual` table draws only the rows near its scroll position, and those
  are all that print: leave `virtual` off a table that is meant for paper.
- A scroll area (`.klar-scroll`) prints all of its content; a code block wraps long lines; a card
  is not split between two pages when it fits on one, and a raised card loses its shadow; a
  clipped "show more" block prints in full without its button.
- Icons, color dots, check marks, progress bars and chart lines keep their color
  (`print-color-adjust: exact`).

What it does not do: page size, margins, page breaks between sections and repeating table
headers are yours (your own `@media print` rules), and the browser adds its own header and footer
text unless the person turns them off in the print dialog.

Steps:

1. Decide whether the screen page is the paper. A list or a report people print as they see it
   (a pick list) is printed from its own page in the shell: nothing more to do. A document for a
   customer (a delivery note, a quotation, an invoice) has a print route of its own (recipe 10),
   `/print/delivery-notes/7`, whose view is only the document, in a light theme
   (`Settings.withMode Theme.Light`), and the screen page links to it in a new tab:

```elm
PageHeader.view
    [ PageHeader.title ("Delivery note " ++ note.number)
    , PageHeader.actions
        [ Button.view
            [ Button.secondary
            , Button.icon Icon.print
            , Button.href (Link.internal ("/print/delivery-notes/" ++ String.fromInt note.id))
            , Button.newTab
            ]
            "Print view"
        ]
    ]
```

2. Load all of the data first (`RemoteView`/`Remote`) and show the document only when it is
   loaded; a table with server paging prints the page on screen, so for paper fetch the whole list.
3. Show the shortcut where people look for a Print button: in the `PageHeader.actions` of the
   page that is printed, which are left off the paper. The keys are the same `Shortcut.Keys` value
   Klar shows everywhere, so a Mac shows Cmd P (`Kbd.settings` from your `Settings`):

```elm
PageHeader.actions
    [ Html.span []
        [ Html.text "To print, press "
        , Kbd.view [ Kbd.settings model.settings ] (Shortcut.mod (Shortcut.char 'p'))
        ]
    ]
```

   Do not draw a "Print" button that does nothing but explain the shortcut, and do not listen to
   Ctrl P with `Klar.Shortcut`: the browser's print dialog already answers it.
4. An app that may use ports can make the hint a real button: a port that calls `window.print()`
   (`app.ports.printPage.subscribe(function () { window.print(); });`), as
   [ledger InvoicePrint.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/ledger/src/Page/InvoicePrint.elm) does. Keep the hint for apps
   that may not.

Traps:

- Verify in the browser's print preview (Ctrl P): the rules above are the only ones Klar ships.
- Klar does not switch a dark theme to light for print; the print route sets it.
- Text you put elsewhere on the page (a note in an `Alert`, a toolbar of your own) prints; put
  screen-only controls in the `PageHeader.actions`.

### A table on paper

There are two ways, and the choice is how much the paper has to look like the screen.

- **A report of rows, same columns as on screen**: a `Table` with every row on one page and
  nothing interactive: `Table.unpaged`, `Table.columns`, `Table.remote` (all rows, loaded first),
  a `Table.rowId`, and none of the toolbar attributes (no search, column chooser, selection or row
  actions: they print as dead controls), and not `Table.virtual`. A table wider than the paper
  loses its right-hand columns on paper: keep to the columns that fit (fewer, or
  `Table.hiddenByDefault` on the rest), or set the page to landscape in your own
  `@media print { @page { size: landscape } }`.
- **A document with a fixed layout** (an invoice, a delivery note): a plain `Html.table` with
  your own print classes, as [ledger InvoicePrint.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/ledger/src/Page/InvoicePrint.elm)
  does. Klar has no stateless printable table view; the interactive `Table` is for the screen.

```elm
Table.view TableMsg
    [ Table.columns columns
    , Table.remote model.allRows
    , Table.rowId Ids.int .id
    , Table.unpaged
    ]
    model.table
```

Repeating the header on every page and keeping a row whole across a page break are the
browser's: Klar ships no rule for them, so add your own `@media print` rule for the table's
`thead` and rows, and check the result in the print preview before you promise either.

## 16. Dialogs owned by a page module (Overlay.map)

Modules: `Overlay`, `AppShell`, `ConfirmDialog` (or `Modal`, `Drawer`), `Toast`.

An app with one module per page (`Page.Orders`, `Page.Customers`) keeps each page's dialogs in
that page's model. The page cannot draw them in its own `view`: a dialog drawn inside the page is
made `inert` with the page. It hands them to `Main` instead, which puts them in the one
`AppShell.overlays` list (or `Overlay.host`) with `Overlay.map`, as it puts the page's view there
with `Html.map`. There is no helper beyond `Overlay.map`: the `case` on the page is the same one
`viewPage` already has.

The page module exposes `overlays` beside `view`, and returns every dialog it has, closed ones too:

```elm
module Page.Orders exposing (Model, Msg, init, overlays, update, view)

type alias Model =
    { cancelDialog : ConfirmDialog.State
    , cancelled : Bool
    }

type Msg
    = CancelDialogMsg ConfirmDialog.Msg
    | AskCancel
    | CancelConfirmed

view : Settings.Settings -> Model -> Html Msg
view settings _ =
    Button.view
        [ Button.id "cancel-order-button"
        , Button.onClick AskCancel
        , Button.settings settings
        ]
        "Cancel order"

-- the page's dialogs, closed ones too; Main draws them with AppShell.overlays
overlays : Settings.Settings -> Model -> List (Overlay.Overlay Msg)
overlays settings model =
    [ ConfirmDialog.view CancelDialogMsg
        [ ConfirmDialog.message "The customer is told by email."
        , ConfirmDialog.confirmLabel "Cancel order"
        , ConfirmDialog.onConfirm CancelConfirmed
        , ConfirmDialog.settings settings
        ]
        model.cancelDialog
        "Cancel order 1042?"
    ]
```

The page's `update` opens and closes the dialog as any module does
(`ConfirmDialog.open "cancel-order-button" model.cancelDialog`, mapped with
`Cmd.map CancelDialogMsg`). `Main` maps the list of the page that is shown and puts its own
overlays (the command palette, the toasts) after it (these two blocks name another module, so
they are fenced as text; they compile as written in an app with `Page.Orders`):

```text
type Page
    = OrdersPage Page.Orders.Model
    | NotFound

type Msg
    = OrdersMsg Page.Orders.Msg
    | ToastMsg Toast.Msg

view : Model -> Html Msg
view model =
    AppShell.view
        [ AppShell.pageTitle "Orders"
        , AppShell.overlays (overlays model)
        , AppShell.settings model.settings
        ]
        [ viewPage model ]

-- the dialogs of the page that is shown, then the application's own (toasts last)
overlays : Model -> List (Overlay Msg)
overlays model =
    pageOverlays model ++ [ Toast.view ToastMsg [ Toast.settings model.settings ] model.toasts ]

pageOverlays : Model -> List (Overlay Msg)
pageOverlays model =
    case model.page of
        OrdersPage page ->
            List.map (Overlay.map OrdersMsg) (Page.Orders.overlays model.settings page)

        NotFound ->
            []
```

`update` sends a page's message to the page only while that page is shown:

```text
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case ( msg, model.page ) of
        ( OrdersMsg inner, OrdersPage page ) ->
            let
                ( next, cmd ) =
                    Page.Orders.update inner page
            in
            ( { model | page = OrdersPage next }, Cmd.map OrdersMsg cmd )

        ( OrdersMsg _, _ ) ->
            -- a message of a page that is no longer shown
            ( model, Cmd.none )

        ( ToastMsg inner, _ ) ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )
```

A page that wants a toast, another route or a change to data `Main` keeps says so in its
return value: a third item, a list of effects of the app's own type. The page stays free of
`Main`'s toasts, key and caches:

```elm
-- in Page.Orders, exposed with update
type Effect
    = ShowToast String
    | GoTo String
    | OrderCancelled String   -- the order id; Main drops it from its shared counts

update : Msg -> Model -> ( Model, Cmd Msg, List Effect )
update msg model =
    case msg of
        AskCancel ->
            let
                ( dialog, cmd ) = ConfirmDialog.open "cancel-order-button" model.cancelDialog
            in
            ( { model | cancelDialog = dialog }, Cmd.map CancelDialogMsg cmd, [] )
        CancelDialogMsg inner ->
            let
                ( dialog, cmd ) = ConfirmDialog.update inner model.cancelDialog
            in
            ( { model | cancelDialog = dialog }, Cmd.map CancelDialogMsg cmd, [] )
        CancelConfirmed ->
            ( { model | cancelled = True }
            , Cmd.none
            , [ ShowToast "Order 1042 cancelled.", OrderCancelled "1042", GoTo "/orders" ]
            )
```

`Main` runs them in one place, after the page's own branch of `update`:

```text
( OrdersMsg inner, OrdersPage page ) ->
    let
        ( next, cmd, effects ) =
            Page.Orders.update inner page
    in
    List.foldl runEffect ( { model | page = OrdersPage next }, Cmd.map OrdersMsg cmd ) effects

runEffect : Page.Orders.Effect -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
runEffect effect ( model, cmd ) =
    case effect of
        Page.Orders.ShowToast text ->
            let
                ( toasts, toastCmd ) =
                    Toast.push [ Toast.message text ] model.toasts
            in
            ( { model | toasts = toasts }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd ] )

        Page.Orders.GoTo path ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.key path ] )

        Page.Orders.OrderCancelled id ->
            ( { model | openOrders = List.filter ((/=) id) model.openOrders }, cmd )
```

With several pages, give the effect type its own module (`Effect.elm`) that every page
imports, so `runEffect` is written once.

Traps:

- One list for the whole app: a page never calls `Overlay.host` or `AppShell.overlays` itself, and
  never draws a dialog in its `view` (wrapped in `Html.map` it would sit in the `inert` page).
- Return the closed dialogs too: a closed dialog in the list is the one that remembers where focus
  was. When the page changes, the old page's dialogs leave the list; that does no harm.
- Never list the dialogs of every page at once. Only the first 32 closed ones remember where focus was; any after
  them return focus to the opener given to `open`, or to the start of the page. Keep the page's own
  before the application's, as here.
- The toasts and the palette belong to `Main` (one stack for the app) and come after the page's
  dialogs. A page that wants a toast or a route change tells `Main` through its own return value
  (an effect type of the app), not through a second stack.
- The order of the list is the stacking order: a dialog that another one opens comes after it,
  inside the page's list as across lists.
- The dialog ids are DOM ids: unique across the page's dialogs and `Main`'s own.

Real: [people Main.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/people/src/Main.elm) (`overlays`, the approvals page) and
[ledger Pages.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/ledger/src/Pages.elm) (`overlays`, the periods page).

## 17. The page's scope in the address (ServerList.setParams)

Modules: `ServerList`, `Table`, `SegmentedControl`, `Checkbox`, `elm/url`, `elm/browser`.

A list page with a few fixed controls that set its scope (invoices or credit notes, "Overdue only",
a period) whose backend takes plain parameters (`/api/invoices?kind=credit&overdue=true`) and whose
address should read the same. The scope is a record of the page; `ServerList.setParams` carries it
as pairs. The list then does what each page wrote by hand: the parameters go into every `Request`
(`request.params`), into `toQueryString` and back out of `fromQueryString`, a change goes back to
page 1 and asks once, and an answer to an older request is dropped. No ticket, no generation
counter, no address parser.

Pick by the saved views: a filter that a saved view should keep, or that the user sees and removes
as a chip (a status), is a condition of the rule (recipe 11, `setRule` with `Rule.setConditionOn`).
A saved view does not keep the parameters, and applying one leaves them as they are, so they are
for the scope that stays the same across the page's views.

```elm
type alias Scope =
    { kind : String, overdue : Bool }

-- an empty value is "no filter": the list leaves the pair out
toParams : Scope -> List ( String, String )
toParams filters =
    [ ( "kind", filters.kind )
    , ( "overdue"
      , if filters.overdue then
            "true"

        else
            ""
      )
    ]

-- the controls read what the list has, so Back and a pasted link need no sync code
filtersOf : ServerList.State Int Invoice -> Scope
filtersOf invoices =
    let
        given name =
            ServerList.params invoices
                |> List.filter (\( n, _ ) -> n == name)
                |> List.map Tuple.second
                |> List.head
                |> Maybe.withDefault ""
    in
    { kind = given "kind", overdue = given "overdue" == "true" }
```

The list reads only the names the page declares, so other parameters in the address (a drawer's
`invoice=42`, `utm_source`) never filter or reset it. Declare them once, on the state of `init`,
before the first address is read, and follow that step: it carries the first request, with the
parameters of the address.

```elm
-- init : () -> Url -> Nav.Key -> ( Model, Cmd Msg )
init _ url key =
    let
        start =
            { key = key
            , invoices =
                (ServerList.init "invoices" []).state
                    |> ServerList.setParamNames [ "kind", "overdue" ]
            , settings = Settings.default
            }
    in
    follow start (ServerList.fromQueryString (Maybe.withDefault "" url.query) start.invoices)
```

The model holds no copy of the scope. `follow` is the one of recipe 11 (with
`ServerList.Step Int Invoice` and `fetchInvoices`); the branches of `update`:

```elm
FiltersChanged filters ->
    follow model (ServerList.setParams (toParams filters) model.invoices)

-- while the invoices page stays open; opening it, and the address of another page, are in recipe 11
UrlChanged url ->
    follow model (ServerList.fromQueryString (Maybe.withDefault "" url.query) model.invoices)
```

The view:

```elm
view model =
    let
        filters =
            filtersOf model.invoices
    in
    Html.div []
        [ SegmentedControl.view
            [ SegmentedControl.label "Kind"
            , SegmentedControl.options
                [ SegmentedControl.option "" "All"
                , SegmentedControl.option "invoice" "Invoices"
                , SegmentedControl.option "credit" "Credit notes"
                ]
            , SegmentedControl.selected filters.kind
            , SegmentedControl.onChange (\kind -> FiltersChanged { filters | kind = kind })
            ]
        , Checkbox.view
            [ Checkbox.label "Overdue only"
            , Checkbox.checked filters.overdue
            , Checkbox.onCheck (\on -> FiltersChanged { filters | overdue = on })
            ]
        , ServerList.viewTable InvoicesMsg
            [ Table.columns columns
            , Table.rowId Ids.int .id
            , Table.ariaLabel "Invoices"
            , Table.sortableColumns [ Table.columnId "number" ]
            , Table.settings model.settings
            ]
            model.invoices
        ]
```

The request goes out with the list's own query and the page's pairs, sorted by name. `Api.listParams` adds both, so do not
add `request.params` again:

```elm
import Url.Builder

-- GET /api/invoices?page=2&pageSize=25&kind=credit&overdue=true
fetchInvoices model request =
    Transport.send (Settings.locale model.settings)
        (Api.get (Url.Builder.absolute [ "api", "invoices" ] (Api.listParams (\_ -> []) request))
            (Api.pageDecoder invoiceDecoder)
        )
        (GotInvoices request)
```

Traps:

- Declare every name with `setParamNames` before the first `fromQueryString`; `setParams` keeps no
  pair whose name was not declared. The list's own names (`view`, `search`, `sort`, `rule`,
  `filters`, `page`, `size`) cannot be declared.
- `setParams` replaces every pair: `setParams [ ( "kind", "credit" ) ]` alone drops `overdue`. Change one by
  building all of them from `filtersOf`, as the controls here do (`{ filters | kind = kind }`).
- Do not append your own pairs to `toQueryString` by hand: the list writes the declared ones already.
- Keep no `scope` field in the model beside the list: read it with `ServerList.params` (as
  `filtersOf`), or Back and a saved link show one thing and fetch another.
- Page parameters are the page's scope, not filters: the table does not count them as active
  filters, and `clearFilters` and the table's own "Reset filters" leave them (an empty tab says "No
  rows.", not "No matches"). Take them away with `setParams []`. Saved views do not store them; a
  filter a view should keep is a rule condition.
- The pairs come back sorted by name and then by value, without empty values; a name may come
  several times (`kind=credit&kind=invoice`, a set of values). Compare records (`filtersOf`), not
  lists you built in another order.
- A server table whose backend sorts by a few keys names them with `Table.sortableColumns`, not
  `Table.unsortable` on every other column.

## 18. A board move the server confirms (Kanban)

Modules: `Kanban`, `Remote`, `Ids`, `Locale`.

The card moves at once and stands in its new place marked "saving" (`aria-busy`, a clock,
a dashed border) until the server answers. On success the server's copy of the card replaces
yours in that place (`replaceCard`: a new version, a new status field). On a refusal the card
goes back where it was, marked "not saved" with the server's message and "Try again". Moves
the server always refuses (a status flow, an order it keeps itself) are refused before they
are sent, with a reason, by `validateMove`.

```elm
-- model: settings : Settings, board : Kanban.State, columns : List (Kanban.Column StageId Order)
--        before : List (Kanban.Column StageId Order), pending : Maybe (Kanban.Move OrderId StageId)
--        moved : Maybe OrderId (the card whose save is shown), moveSave : Remote ()
--        saveRound : Int, moveProblem : Maybe Kanban.Problem
type Msg
    = BoardMsg Kanban.Msg | SavedMove Int (Result Remote.Problem Order) | RetryMove OrderId

update msg model =
    case msg of
        BoardMsg inner ->
            let
                ( board, cmd ) = Kanban.update inner model.board
                next = { model | board = board }
                round = model.saveRound + 1
            in
            case Kanban.move orderIds stageIds model.board board of
                Just change ->
                    case Kanban.applyMove orderIds stageIds .id change model.columns of
                        Ok columns ->
                            ( { next | columns = columns, before = model.columns, pending = Just change
                                     , moved = Just (Kanban.cardId change), moveSave = Remote.Loading
                                     , saveRound = round, moveProblem = Nothing }
                            , Cmd.batch [ Cmd.map BoardMsg cmd, saveMove change (SavedMove round) ] )

                        Err problem ->
                            ( { next | moveProblem = Just problem }, Cmd.map BoardMsg cmd )

                Nothing -> ( next, Cmd.map BoardMsg cmd )

        SavedMove round result ->
            if round /= model.saveRound then
                ( model, Cmd.none )      -- an answer to an older request: newer work stays
            else
                case result of
                    Ok order ->          -- the server's copy, in the place the card already has
                        ( { model | columns = Kanban.replaceCard orderIds .id order model.columns
                                  , pending = Nothing, moveSave = Remote.settle model.moveSave (Ok ()) }
                        , Cmd.none )

                    Err problem ->       -- the card goes back, marked "not saved" with the problem
                        ( { model | columns = model.before, moveSave = Remote.settle model.moveSave (Err problem) }
                        , case model.pending of
                            Just change -> Cmd.map BoardMsg (Kanban.focusCard orderIds (Kanban.cardId change) model.board)
                            Nothing -> Cmd.none )

        RetryMove _ ->                   -- the columns are back to what the move was made against
            case model.pending of
                Just change ->
                    case Kanban.applyMove orderIds stageIds .id change model.columns of
                        Ok columns ->
                            ( { model | columns = columns, before = model.columns, saveRound = model.saveRound + 1
                                      , moveSave = Remote.refresh model.moveSave }
                            , saveMove change (SavedMove (model.saveRound + 1)) )

                        Err problem ->   -- the board changed meanwhile: do not retry
                            ( { model | pending = Nothing, moved = Nothing, moveSave = Remote.NotAsked
                                      , moveProblem = Just problem }, Cmd.none )

                Nothing -> ( model, Cmd.none )

view model =
    Kanban.view BoardMsg
        [ Kanban.saves (\id -> if model.moved == Just id then model.moveSave else Remote.NotAsked)
        , Kanban.onRetrySave RetryMove
        , Kanban.validateMove stageIds (moveRule (Settings.locale model.settings))
        , Kanban.settings model.settings ]
        { label = "Order fulfilment", columns = Remote.Loaded model.columns
        , columnIds = stageIds, cardIds = orderIds, cardId = .id
        , title = .number, content = viewOrderSummary }
        model.board

moveRule : Locale -> Kanban.Move OrderId StageId -> Maybe String
moveRule locale change =
    if Kanban.source change == Kanban.target change then     -- the server sorts each stage itself
        Just (Locale.pick locale { en = "Orders keep their priority order.", nb = "Ordrene beholder prioritetsrekkefølgen." })
    else if Kanban.source change == Received && Kanban.target change == Shipped then
        Just (Locale.pick locale { en = "Pick an order before it is shipped.", nb = "Plukk ordren før den sendes." })
    else
        Nothing
```

Traps:

- Keep `before` and the `Move` until the answer: putting `before` back is the whole revert,
  and applying the kept `Move` again is the whole retry (only ids, order and limits guard it,
  so `replaceCard` in between does not invalidate it).
- Number the requests (`saveRound`): an answer to an older one is dropped, so a late refusal
  never puts back a `before` that newer moves have replaced. A refresh of the board that
  arrives meanwhile: take its columns and set `pending` and `moved` to `Nothing`,
  `moveSave` to `NotAsked` and bump `saveRound`.
- `pending` is the retry; `moved` is the mark. On `Ok` drop `pending` (nothing to retry) and
  keep `moved` so the card shows "saved"; drop `moved` (and set `moveSave` to `NotAsked`)
  when the mark no longer matters.
- `replaceCard` never moves a card: the server's copy takes the card's present place. If
  the server put it in another stage than the one asked for, reload the board.
- `applyMove` moves your record as it was. A card with a stage field of its own needs
  `replaceCard` (the server's copy, or `{ order | stage = Kanban.target change }` at once).
- `focusCard` after a refusal: pass the board as it is now (`model.board`). It brings back
  focus that fell to the page because the card's button was drawn anew in its old stage,
  and does nothing if the person has put the focus elsewhere since.
- A refusal the server always gives belongs in `validateMove`: the person sees the reason on
  the proposed place ("Not allowed: ..."), "Move here" is disabled and Enter says the reason,
  instead of a move that is sent, shown and taken back. The rule runs on each view while a
  card is moving: look the card up by id, do not scan the board. Its text is yours: give it
  in the person's language (`Locale.pick`).
- Show an `Err` from `applyMove` with `Kanban.problemText`; never drop it silently.

Real: the first board of the Kanban gallery section
(`website/src/Page/Gallery/NextComponents/Kanban.elm`: `saveRound`, `SaveAnswered` with
`replaceCard`, and `dispatchRule` in both languages).

## 19. A live tail of a log (ServerList.rowsAdded)

A list made with `ServerList.initScrolling` (or `init`). When your poll or socket learns that
N new rows came that match the list's current query and sort first in its order (newest
first), call `follow model (ServerList.rowsAdded n model.logs)` and follow the step's cmd. Put
`ServerList.viewNewRows LogsMsg [ ServerList.settings model.settings ] model.logs` above the
table or in `Table.toolbarActions`.

- At the top (first row, page 1) the new rows appear in place. A fast tail asks once per
  answer, not once per arrival.
- Scrolled down or on a later page, nothing moves. Requests skip the waiting rows, so the
  next page or block is the one the user expects. A polite live region says "N new rows" at
  most every 3 s, and the button "Show N new rows" (or `ServerList.showNewRows` from a
  shortcut) goes to the top.
- A new time range is `setParams` (declared with `setParamNames`); it starts over at the top
  and forgets the count.

Traps:

- When the user sorted oldest first, or you cannot tell whether the new rows match the
  filters, call `refresh`, not `rowsAdded`. Drop a count your poll learned for an earlier
  query.
- A backend that tails reads `request.offset` (moved past the waiting rows), not
  `query.page`. With klar-go, send `offset` and `limit` and answer with `Ctx.All`, not `Ctx.Page`:
  `Api.listParams` sends `page`, which is wrong here ([HTTP.md, "A list"](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md#a-list) has the request).

## 20. Totals over all matching rows (ServerList.setTotals)

Have the server return `{ rows, total, totals }`. Decode
`{ answer : ServerList.Answer row, totals : Dict String String }`, reading the totals with
`Decode.oneOf [ Decode.field "totals" (Decode.dict Decode.string), Decode.succeed Dict.empty ]`.
In the answer branch:

    follow model
        (ServerList.update (ServerList.got request (Ok body.answer))
            (ServerList.setTotals request body.totals model.invoices)
        )

Call `setTotals` for every answer: the empty Dict clears the totals of an earlier filter. Show
them in a footer:

    Table.footer (\_ -> Dict.get "amount" (ServerList.totals model.invoices) |> Maybe.withDefault "")

They stay while the list asks again, like the rows on screen.

## 21. Keeping the page language in step with Settings.locale

Modules: `Settings`, `Locale`. WCAG 3.1.1 (language of page): `<html lang>` must name the
language of the text. Klar has no ports, so it cannot set the attribute; your application
does, in one place, and `Locale.toCode` gives the code (`"en"` or `"nb"`). `AppShell` already
sets `lang` on its own root element, so with Norwegian chosen the shell says `nb` while
`<html lang>` stays `en` until you set it; the port covers `<html>` itself (the document,
overlays and anything outside the shell).

```elm
port module Main exposing (main)

port setLang : String -> Cmd msg

changeLocale locale model =
    ( { model | settings = Settings.withLocale locale model.settings }
    , setLang (Locale.toCode locale)
    )

init flags =
    let
        locale =
            Locale.fromCode flags.locale |> Maybe.withDefault Locale.default
    in
    ( { settings = Settings.default |> Settings.withLocale locale }
    , setLang (Locale.toCode locale)
    )
```

On the JavaScript side, in `start.js` (a file, never inline: [STARTER.md](STARTER.md)), after `var app = Elm.Main.init(...)`:

```js
app.ports.setLang.subscribe(function (lang) {
  document.documentElement.lang = lang;
});
```

Traps:

- Call `setLang` on init too: the static `<html lang="en">` of `index.html` is wrong for a
  user who stored Norwegian, until the first change.
- Every place that changes the locale (a language switch, loading the user's saved
  preference after sign-in) goes through `changeLocale`, which sets the locale and the
  command together; never `Settings.withLocale` on its own in a second place.
- A section of text in another language than the page (a quotation, a product name in
  English on a Norwegian page) gets its own `Attr.lang`; the page's language is the one of
  the interface.

## 22. Switching pages safely (pageKey)

Modules: `AppShell` (`AppShell.pageKey`), or `Html.Keyed` from elm/html without it. Elm
patches a page switch in place: the order form becomes the order page by changing the
elements that are there, and the one `Html.map` above them is pointed at the new page's
message. An input that has focus and is removed during that patch fires `blur`, and the
old page's message goes through the new page's mapping. A component's `update` then gets
a message of another type; with `--optimize` that throws
`Cannot read properties of undefined (reading '$')` (the message is lost) or stores a
value of the wrong type in the model, which can fail later. A key per kind of page makes Elm
take the old page out whole and put the new one in, so the blur arrives as the old
page's own message, which `update` ignores when that page is gone.

With `AppShell`, one attribute; the `Html.map` stays in the content:

```elm
pageKind : Page -> String
pageKind page =
    case page of
        Orders _ ->
            "orders"

        Order _ ->
            "order"

        OrderForm form ->
            "order-form/" ++ form.id

view : Model -> Browser.Document Msg
view model =
    { title = "Acme Operations"
    , body =
        [ AppShell.view
            [ AppShell.state ShellMsg model.shell
            , AppShell.pageKey (pageKind model.page)
            ]
            [ viewPage model ]
        ]
    }

viewPage : Model -> Html Msg
viewPage model =
    case model.page of
        Orders page ->
            Html.map OrdersMsg (Page.Orders.view page)

        Order page ->
            Html.map OrderMsg (Page.Order.view page)

        OrderForm page ->
            Html.map OrderFormMsg (Page.OrderForm.view page)
```

Without `AppShell`, the page's root is a keyed node with one child:

```elm
viewMain : Model -> Html Msg
viewMain model =
    Html.Keyed.node "div"
        [ Attr.class "page" ]
        [ ( pageKind model.page, viewPage model ) ]
```

And the message of a page that is gone is dropped, never forwarded:

```elm
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case ( msg, model.page ) of
        ( OrderFormMsg sub, OrderForm page ) ->
            let
                ( next, cmd ) =
                    Page.OrderForm.update sub page
            in
            ( { model | page = OrderForm next }, Cmd.map OrderFormMsg cmd )

        _ ->
            ( model, Cmd.none )
```

Traps:

- The `Html.map` goes inside the keyed child (`viewPage` above). A map around the keyed
  node, or around the whole `AppShell.view`, whose function depends on the page is shared
  by both pages and the bug is back; one with the same function on every page is harmless.
- One key per kind of page: the same key on both renders reuses the elements and patches
  them again.
- Key the node on every render, on every page. A page with no key after one with a key,
  or the other way round, is not protected; with `AppShell`, pass `pageKey` on every page.
- Two pages of one kind (order 10481, then order 10482) share their elements and their
  mapping under a key that is only the kind, so the first form's blur reaches the second
  form's state. Add the entity id to the key when that matters (`"order-form/" ++ id`);
  leave it out when the page should keep its elements (focus, an open popup) while only
  its data changes.
- The element that holds the key stays, so its id and the shell's focus after navigation
  (to the content area, the `main` element) work as before; everything inside the page is
  new, so focus that was inside the old page is gone, as it is after any new page.

## 23. One identifier in one of two shapes (account number or IBAN)

Modules: `Form`, `Form.Spec`, `MaskedInput`, `Ids`, `Select`.

A `Spec.masked` field has one mask, fixed in the declaration. When the shape depends on
another answer ("a Norwegian account number, or an IBAN for an account abroad"), declare
one `masked` field per shape and show the one that applies with `Spec.shownWhen` (and
`Spec.requiredWhen`). The values have both; the application sends the one of the kind.

```elm
import Html exposing (Html)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.MaskedInput as MaskedInput
import Klar.Select as Select


type AccountKind
    = Domestic
    | Abroad


accountKindIds : Ids AccountKind
accountKindIds =
    Ids.list
        (\kind ->
            case kind of
                Domestic ->
                    "domestic"

                Abroad ->
                    "abroad"
        )
        [ Domestic, Abroad ]


type alias Fields =
    { accountKind : Form.Field (Maybe AccountKind)
    , bankAccount : Form.Field (Maybe String)
    , iban : Form.Field (Maybe String)
    }


type alias Values =
    { accountKind : AccountKind
    , bankAccount : Maybe String
    , iban : Maybe String
    }


{-| What the server stores: the kind and one account.
-}
type alias Payout =
    { accountKind : AccountKind
    , account : String
    }


payoutForm : Form.Form () Fields Values
payoutForm =
    Spec.define "payout" Fields Values
        |> Spec.with (Spec.choice accountKindIds "Account in" |> Spec.required)
        |> Spec.with (Spec.masked MaskedInput.norwegianBankAccount "Account number")
        |> Spec.with (Spec.masked MaskedInput.iban "IBAN")
        |> Spec.shownWhen (isKind Domestic) .bankAccount
        |> Spec.requiredWhen (isKind Domestic) .bankAccount
        |> Spec.shownWhen (isKind Abroad) .iban
        |> Spec.requiredWhen (isKind Abroad) .iban
        |> Spec.build


isKind : AccountKind -> Fields -> Form.State () -> Bool
isKind kind handles state =
    Form.get handles.accountKind state == Just kind


{-| Loading: the stored account goes into the field of its kind.
-}
load : Payout -> Form.State ()
load payout =
    let
        f =
            Form.fields payoutForm

        account =
            case payout.accountKind of
                Domestic ->
                    f.bankAccount

                Abroad ->
                    f.iban
    in
    Form.init payoutForm
        |> Form.set f.accountKind (Just payout.accountKind)
        |> Form.set account (Just payout.account)
        |> Form.markClean


{-| Saving: the account of the field that is shown (the hidden one is `Nothing`).
-}
toPayout : Values -> Maybe Payout
toPayout values =
    case values.accountKind of
        Domestic ->
            Maybe.map (Payout Domestic) values.bankAccount

        Abroad ->
            Maybe.map (Payout Abroad) values.iban


viewAccount : Form.View Form.Msg -> Html Form.Msg
viewAccount v =
    let
        f =
            Form.fields payoutForm
    in
    Html.div []
        [ Form.segmented v f.accountKind [ Select.option Domestic "Norway", Select.option Abroad "Abroad" ] []
        , Form.maskedInput v f.bankAccount []
        , Form.maskedInput v f.iban []
        ]
```

Both controls are drawn every time; the hidden one draws nothing, so the view needs no
`if`. In `update`, map the page's message with `Form.update payoutForm` as for any form.

Why not one field whose mask follows the kind: the two fields each keep what was written
in them, so switching to Abroad and back finds the account number as it was, while one
field would have to regroup or drop the text for its new mask, which changes what the user
typed. Each shape also keeps its own check, message and server key, and the declaration
stays a constant. The cost is one extra field in `Fields` and `Values` and the `case` in
`toPayout`.

Traps:

- Declare both without `required`: a hidden field's value is `Nothing`, and `requiredWhen`
  requires the shown one.
- Do not give both fields the same `Spec.serverKey`: a key two fields have names neither,
  and the problem stays in the summary for the whole form. Give them the server's names
  (`Spec.serverKey "bank_account"`, `Spec.serverKey "iban"`), or, when the server says
  `account` for both, map the problem to the shown field yourself with `Form.problem` and
  `Form.get f.accountKind`.
- An old record whose account fails its mask is loaded as it is and blocks the save until
  it is corrected (see `Spec.masked`).

Real: [people EmployeeEdit.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/people/src/Page/EmployeeEdit.elm) (bank account in
Norway or abroad); tested in `tests/FormServerDataTest.elm`.

## 24. Splitting a page module that has grown past 800 lines

Modules: none of Klar's; this is how Elm modules may import each other. A page module
(`Page/Orders.elm`) holds `Model`, `Msg`, `init`, `update` and `view`. When it passes
about 800 lines, moving a view into `Page/Orders/Filters.elm` fails: that module needs
`Msg` to build its buttons, and it cannot import `Page.Orders`, which imports it (Elm
refuses import cycles). Do not work around it by giving every moved view a record of
message constructors as arguments; move the types instead:

```text
src/Page/Orders.elm            init, update, view (the page's public face: Model, Msg, init, update, view)
src/Page/Orders/Types.elm      type alias Model, type Msg, small shared helpers on Model
src/Page/Orders/Filters.elm    imports Page.Orders.Types; viewFilters : Context -> Model -> Html Msg
src/Page/Orders/Table.elm      imports Page.Orders.Types; columns, rowActions, viewTable
src/Page/Orders/Save.elm       imports Page.Orders.Types; the requests and their decoders
```

`Page.Orders` re-exposes the types the application needs (`type alias Model =
Types.Model`, `type alias Msg = Types.Msg`), so `Main.elm` and the other pages do not
change. `update` stays whole in `Page.Orders` (a `case` split over modules hides which
message does what); a long branch becomes a function in the module it belongs to, which
returns the new model and its commands (`Save.submit : Model -> ( Model, Cmd Msg )`).

Traps:

- Keep `Msg` constructors in `Types.elm` only; a second `Msg` in a view module needs its
  own `Html.map` and update, which is a sub-page, not a split.
- A view module takes what it draws (`Model`, `Settings.Settings`, the page's `Context`),
  never `Main`'s model.
- Component states (`Table.State`, `Form.State`, `ServerList.State`) stay in the one
  `Model`; their `update` calls stay in `update`, so each component message is handled once.
- Copy (both languages) can move to `Page/Orders/Copy.elm` the same way.

Seen in: [people EmployeeActions.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/people/src/Page/EmployeeActions.elm) takes a
record of message constructors (`{ toMsg, go, terminate }`), the workaround this recipe
replaces; it works for one small view, but each new button widens the record.

## 25. An audit log paged by cursor (AuditLog.onLoadMore)

Modules: `AuditLog`, `Remote`, `Ids`, `Klar` (focus). `AuditLog.view` takes the entries you have
(`Remote (List (Entry id))`), keeps no page of its own and sends one message, the one you give
`AuditLog.onLoadMore`, when its "Load more" button is pressed. The paging is yours: keep the
rows and the server's cursor in the model, and on that message ask for the page after the
cursor and append it. Do not ask again for the first N + 25 rows; the log keeps an open diff
by entry id, so rows that are added at the end change nothing above them.

```elm
-- model: events : Remote (List Event), cursor : Maybe String   (the server's token for the next page; Nothing on the last page)
--        onButton : Bool (a button of the log has the focus), retrying : Bool (the request came from Try again); both start as False
type Msg = LoadMore | TryAgain | GotPage (Maybe String) (Result Remote.Problem Page) | FocusOnButton Bool | NoOp
type alias Page = { events : List Event, next : Maybe String }

update msg model =
    case msg of
        LoadMore ->
            ask { model | retrying = False }

        TryAgain ->
            ask { model | retrying = True }

        GotPage asked result ->
            if asked /= model.cursor then ( model, Cmd.none )                    -- an answer to an old question: drop it
            else
                case result of
                    Ok page ->
                        ( { model | events = Remote.settle model.events (Ok (Remote.withDefault [] model.events ++ page.events)), cursor = page.next }
                        , if model.onButton && (page.next == Nothing || model.retrying) then Klar.focus "audit" NoOp     -- the button is gone: see the traps
                          else Cmd.none )

                    Err problem ->
                        ( { model | events = Remote.settle model.events (Err problem) }, Cmd.none )

        FocusOnButton onButton -> ( { model | onButton = onButton }, Cmd.none )

        NoOp -> ( model, Cmd.none )

ask model =
    if Remote.isRefreshing model.events then ( model, Cmd.none )                -- one request at a time
    else ( { model | events = Remote.refresh model.events }, fetchEvents model.cursor (GotPage model.cursor) )
```

```elm
view model =
    Html.div
        [ Html.Events.on "focusin" (Decode.at [ "target", "tagName" ] Decode.string |> Decode.map (\tag -> FocusOnButton (tag == "BUTTON")))
        , Html.Events.on "focusout" (Decode.at [ "relatedTarget", "tagName" ] Decode.string |> Decode.map (\_ -> FocusOnButton False))     -- only when something else took the focus
        ]
        [ AuditLog.view
            (AuditLog.id "audit" :: AuditLog.settings model.settings :: AuditLog.onRetry TryAgain :: Maybe.withDefault [] (Maybe.map (\_ -> [ AuditLog.onLoadMore LoadMore ]) model.cursor))
            { label = "Order history", ids = Ids.int, entries = Remote.map (List.map toEntry) model.events }
        ]
```

`toEntry : Event -> AuditLog.Entry Int` is yours (`AuditLog.entry { id, actor, action, at }`
with `withDiff` and so on). Start with `fetchEvents Nothing`; the first page is `Loading`
(`Remote.refresh NotAsked` is `Loading`).

Traps:

- Give `onLoadMore` only while there is a next cursor (as above): with it, the button also
  shows under "no matches" for a search, which is what you want while rows remain, and
  nowhere once the history is complete. The search filters the rows you have loaded and says
  how many remain; it does not ask the server.
- Two answers take a button away, and a keyboard user's focus would fall to the `body`: the last page ("Load more")
  and any page that comes after a failure ("Try again", also on the first page). The log has an `AuditLog.id`, and
  those answers move focus to it with `Klar.focus`.
- Move it only when it was on the button. Someone who has gone on to type in a field while the page loads must keep
  their place: `Klar.focus` does not ask where the focus is, so the two events around the log keep `onButton`.
- `Remote.settle` with an `Err` keeps the loaded rows and marks them old; `TryAgain`
  asks for the same page again, because the cursor did not move.
- A new filter or period is a new question: set `events = Remote.Loading` and `cursor = Nothing`
  (then the answers to the old cursor are dropped by the `asked /= model.cursor` check).
- New rows at the top (a poll) go in front of the list, `fresh ++ old`, without touching the
  cursor, which belongs to the end of the list. Drop a fresh row whose id is already there.

Real: [console TenantAudit.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/console/src/Page/TenantAudit.elm) (it re-requests a growing first page; the
cursor above replaces that).

## 26. Live polling: pause when hidden, Live / Paused, announce new rows

Modules: `Remote`, `Button`, `Toast`, `Alert`. Klar has no visibility helper and no live mark;
they are the browser's `Browser.Events.onVisibilityChange`, a toggle `Button.pressed`, and
a `Toast` for the announcement. For a list made with `ServerList` use recipe 19
(`rowsAdded`, `viewNewRows`: its "N new rows" live region is built in) instead of this one.

```elm
-- model: live : Bool (the user's choice), visible : Bool (the page is shown), loading : Bool, newest : Int
type Msg = LiveToggled | VisibilityChanged Browser.Events.Visibility | PollTick Time.Posix | GotNewer (Result Remote.Problem (List Event)) | ToastMsg Toast.Msg

running model = model.live && model.visible

subscriptions model =
    Sub.batch
        [ Browser.Events.onVisibilityChange VisibilityChanged
        , if running model then Time.every 5000 PollTick else Sub.none          -- no subscription, no timer: this is the pause
        ]

update msg model =
    case msg of
        LiveToggled ->
            ( { model | live = not model.live }, Cmd.none )

        VisibilityChanged visibility ->
            let visible = visibility == Browser.Events.Visible in
            if visible && model.live then poll { model | visible = True }       -- catch up at once on return
            else ( { model | visible = visible }, Cmd.none )

        PollTick _ ->
            poll model

        GotNewer (Ok fresh) ->
            announce fresh { model | loading = False, events = Remote.settle model.events (Ok (fresh ++ Remote.withDefault [] model.events)) }

        GotNewer (Err problem) ->
            ( { model | loading = False, events = Remote.settle model.events (Err problem) }, Cmd.none )

        ToastMsg m ->
            let ( toasts, cmd ) = Toast.update m model.toasts in ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )

poll model =
    if model.loading then ( model, Cmd.none )                                   -- never two requests at once
    else ( { model | loading = True }, fetchNewerThan model.newest GotNewer )

announce fresh model =
    if List.isEmpty fresh then ( model, Cmd.none )
    else
        let ( toasts, cmd ) =
                Toast.push [ Toast.key "new-events", Toast.message (String.fromInt (List.length fresh) ++ " new events") ] model.toasts
        in ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )
```

```elm
liveButton model =
    Button.view [ Button.pressed model.live, Button.onClick LiveToggled ]
        (if running model then "Live" else "Paused")
```

The button reads "Live" while polling and "Paused" when the user paused or the page is hidden
(it is `aria-pressed`, so the pressed state is also spoken; do not rely on the word alone).

Traps:

- The `Toast` stack (`Toast.view ToastMsg [ Toast.settings model.settings ] model.toasts` in the list of `AppShell.overlays`) is a
  polite live region that stays on the page, so a screen reader says "3 new events" without
  moving focus. A `Toast.key` replaces the toast still on screen, so a busy log does not queue
  one toast per poll. An `Alert` that appears already holding its text is missed by some screen
  readers (see `Alert.polite`), so it is not the announcement.
- Do not call `Remote.refresh` on a background poll: it dims the list on every tick. Use
  `settle` on the answer (as above); a failed poll turns the rows "old" with the problem, which
  the log and `Alert.stale [] LoadMore (Remote.staleIn "events" model.events)` already draw.
  Use `Remote.refresh` for the user's own reload, where the dimming is the feedback.
- A poll that returns while the page is hidden is fine; just do not start the next one
  (`running`). Do not scroll or move focus when rows arrive.
- Fetch "newer than" the newest id you hold, never page 1 again, and drop rows whose id you
  already have.

Real: [console Live.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/console/src/Live.elm) (the Live / Paused button and the visibility).

## 27. A shortcut that belongs to one page

Modules: `Shortcut`, `AppShell`. `Shortcut.listen` is a `keydown` listener on one element,
and a key press reaches an element only when focus is on it or inside it. After a navigation the
`AppShell` moves focus to its content area, which is an **ancestor** of your page: a
`Shortcut.listen` on the page's own `div` hears nothing until something inside it has focus
(that is why such shortcuts seem dead). Do not fix it with `tabindex` and a focus call on
the page. The shortcuts of a page go in the application's one root list, the one given to
`AppShell.shortcuts`, `Shortcut.subscription` and `Shortcut.update`, and the list depends on the route.
The page keeps its shortcuts in its own messages, and Main lifts them with `Shortcut.map`, as it
lifts the view with `Html.map`:

```elm
-- Page.Issue
shortcuts : List (Shortcut.Shortcut Msg)
shortcuts =
    [ Shortcut.shortcut (Shortcut.char 'e') "Issue" "Edit the issue" StartEdit
    , Shortcut.shortcut (Shortcut.char 'a') "Issue" "Assign the issue" OpenAssign
    ]
```

```elm
-- Main
shortcutsFor : Model -> List (Shortcut.Shortcut Msg)
shortcutsFor model =
    globalShortcuts
        ++ (case model.page of
                IssuePage _ -> List.map (Shortcut.map IssueMsg) Issue.shortcuts
                _ -> []
           )

view model =
    AppShell.view [ AppShell.shortcuts (Shortcut.listen ShortcutMsg (shortcutsFor model) model.shortcuts) ] content

subscriptions model =
    Shortcut.subscription ShortcutMsg (shortcutsFor model) model.shortcuts
```

`ShortcutMsg` goes through `Shortcut.update (shortcutsFor model) m model.shortcuts` as in the
`Klar.Shortcut` module documentation; use the same function in all three places. The shell
root listens for everything in it (the content area, the page, its dialogs), and the
subscription catches presses while nothing has focus.

Traps:

- A key that is only right in some states of the page (a closed issue has no Edit): make it
  `shortcuts : Model -> List (Shortcut Msg)` and leave the shortcut out of the list. Then it is
  gone from `ShortcutHelp` too.
- The list changes with the route, so a page's keys are gone when you leave it, and
  `Shortcut.conflicts (shortcutsFor model)` should be empty for every route (a page key that
  equals a global one never fires).
- Plain keys (`e`, `a`) do not fire while the user types in a field or inside a dialog (see
  "When shortcuts fire" in `Klar.Shortcut`); that is the point of putting them in the list.
- `ShortcutHelp` lists what you give it: give it `shortcutsFor model` and the page's
  keys appear while that page is open.

## 28. Narrow screens: what Klar does by itself and when you track the width

Modules: `Layout`, `AppShell`, `Table`, `TimeGrid`. Most of a phone layout needs no Elm.
Klar's CSS answers the width with container and media queries, so the application never
learns the window width:

- `AppShell`: below 900px the sidebar is an off-canvas drawer, the search shrinks
  to an icon and `actions` that do not fit go on a line of their own; at 640px the user's name goes, below
  430px the brand name too.
- `Layout.grid [ Layout.minColumn 240 ]` gives as many columns as fit and one column on a
  narrow screen; use it for card and tile grids (`Layout.columns n` is fixed, use it only
  where a fixed count is the point). `Layout.row [ Layout.wrap ]` wraps; `Layout.width`
  shrinks to the screen.
- `Table` in a narrow place scrolls sideways and its pinned columns scroll with the rest
  (under 480px of the table's own width); a dialog fills the screen at 640px;
  `DataGrid`, `Transfer` and `RuleBuilder` have their own container breakpoints.
- `WorkQueue` of at most 640px shows the list or the detail, with a "Back to the list" button; the texts of a
  `SegmentedControl` go onto a next line and are never cut; a horizontal `Stepper` shows the label of
  the current step only; the `actions` of a `PageHeader` wrap.

What CSS cannot do is change *what the page contains*: fewer columns, a list of cards where
there was a table, one day of a `TimeGrid` instead of a week, no side panel, a shorter label.
That choice is Elm, so the application tracks one `narrow : Bool`, not the width:

```elm
-- model: narrow : Bool, in the Context every page gets
type Msg = Resized Int

init =
    ( start, Task.perform (\viewport -> Resized (round viewport.viewport.width)) Browser.Dom.getViewport )

subscriptions _ =
    Browser.Events.onResize (\width _ -> Resized width)

update msg model =
    case msg of
        Resized width ->
            ( { model | narrow = width < 700 }, Cmd.none )
```

```elm
-- in a page: another set of columns, another span
columns narrow =
    if narrow then [ nameColumn, statusColumn ] else [ nameColumn, statusColumn, ownerColumn, dueColumn ]

gridSpan narrow =
    if narrow then TimeGrid.day else TimeGrid.workWeek
```

Traps:

- Ask `Browser.Dom.getViewport` once at start: `onResize` fires only when the window changes,
  so without it the first frame is drawn "wide" on a phone.
- The window is wider than the content area (a sidebar takes about 240px at 900px and up),
  so choose the threshold for the content; one number (700 in Campus) is enough. Keep `narrow`
  a `Bool` in the model, not the width, so that a window drag changes the model only when it
  crosses the number.
- Do not use it for what CSS already does (the grid, the shell, the table's scroll): a
  second mechanism for the same width disagrees with the first at the breakpoint.
- Test at 390px and at 700px, the two sides of the number.

Checklist, for every page. These are the things that Klar cannot choose for you:

- [ ] A side-by-side `Splitter` has `Splitter.stackBelow 700`; without it the second pane is off the screen.
      Panes of plain content take `Splitter.stackedAsContent` too, so the page scrolls and not each pane.
- [ ] `AppShell.actions` are two or three `Button.iconOnly`, and the rest is in `AppShell.userMenu` or one
      `Menu.kebab`. Labelled buttons cover nothing, but they take a line from every page.
- [ ] A `SegmentedControl` has at most about five short options. More, or long texts, become a block of
      lines: use a `Select`.
- [ ] `Tabs` whose tab comes from the route: `Tabs.reveal` when the page opens and after every `Tabs.setActive`, or
      the sixth tab is open and out of sight. `Tabs.links` has no `reveal`: the strip starts at the current
      tab in Chrome and Edge 133 and later, and at the first tab in other browsers, Safari on an iPhone too.
      Give it few tabs with short names, or use `Tabs.view` with `Tabs.reveal` when the strip is long.
- [ ] A `WorkQueue` needs no `narrow` of yours and no `Splitter` around it. After a decision `WorkQueue.focusSelected`
      shows the list, `WorkQueue.focusDetail` the next record.
- [ ] The browser test opens the page at 390px and calls `checkPage` ([scripts/lib/browser.mjs](../scripts/lib/browser.mjs)),
      which finds a page that scrolls sideways, cut segments and cut amounts:

      ```js
      await page.setViewport(390, 844, { mobile: true });
      await page.navigate(base + '/orders');
      await checkPage(page, 'orders on a phone');
      ```
- [ ] You looked at a screenshot of it. A test does not see a button far from what it belongs to, a
      heading of five lines, or a page that is mostly empty.

Real: [campus Main.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/campus/src/Main.elm) (`Resized`, `narrow`) and
[campus TimetableDay.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/campus/src/Page/TimetableDay.elm) (rooms as columns only when wide);
[pulse Logs.elm](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/pulse/src/Page/Logs.elm) switches the columns of its table.

## 29. A form in a dialog

Modules: `Modal`, `ConfirmDialog`, `Form`, `Form.Submission`, `Form.Layout`, `Api`; `Transport`.

A dialog that sends one action (change the contact, put an order on hold, give a refund) has the same
steps every time: open with a start state, send once, keep the dialog when the answer is lost, close on success,
ask before typed text is thrown away. Write them once, in one module of the application, and give each
dialog a `Config`. Each opening is a wish of its own, so the dialog has its own `Api.Keys`.

```elm
module FormDialog exposing (Config, Model, Msg, close, init, open, update, view)

import Html exposing (Html)
import Klar.Api as Api
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Transport


type alias Model =
    { modal : Modal.State
    , discard : ConfirmDialog.State
    , form : Form.State ()
    , keys : Api.Keys
    , visit : Int
    }


type Msg answer
    = FormMsg Form.Msg
    | ModalMsg Modal.Msg
    | DiscardMsg ConfirmDialog.Msg
    | Send
    | Answered Sent (Api.Reply answer)
    | CloseRequested
    | Discarded


type alias Sent =
    { visit : Int, ticket : Submission.Ticket }


{-| `write` is `Api.write` with everything but the keys.
-}
type alias Config fields values answer =
    { form : Form.Form () fields values
    , write : values -> Api.Keys -> ( Api.Keys, Api.Request (Api.Reply answer) )
    }


{-| The id is a DOM id, unique on the page.
-}
init : String -> Form.Form () fields values -> Model
init id form =
    { modal = Modal.init id
    , discard = ConfirmDialog.init (id ++ "-discard")
    , form = Form.init form
    , keys = Api.keys id
    , visit = 0
    }


{-| `opener` is the id of the button, `focus` the id of the first field (`Form.domId`), and `start`
puts the values in that the form opens with (`identity` for an empty form). `keys` are new ones
of `Api.newKeys` for each opening.
-}
open : { opener : String, focus : String, keys : Api.Keys, start : Form.State () -> Form.State () } -> Form.Form () fields values -> Model -> ( Model, Cmd (Msg answer) )
open { opener, focus, keys, start } form model =
    let
        ( modal, cmd ) =
            Modal.open opener (Modal.setInitialFocus [ focus ] model.modal)
    in
    ( { model | modal = modal, form = Form.markClean (start (Form.init form)), keys = keys, visit = model.visit + 1 }
    , Cmd.map ModalMsg cmd
    )


{-| Closes it at once, also while a request runs: when the page is left. The answer then belongs to no dialog.
-}
close : Model -> ( Model, Cmd (Msg answer) )
close model =
    let
        ( modal, cmd ) =
            Modal.close model.modal

        ( discard, _ ) =
            ConfirmDialog.close model.discard
    in
    -- only the command of the modal is run: it gives focus back to the opener
    ( { model | modal = modal, discard = discard, visit = model.visit + 1 }, Cmd.map ModalMsg cmd )


{-| `answered` is what the server said, once, for the page: the new record, or a 401.
-}
update :
    Settings
    -> Config fields values answer
    -> Msg answer
    -> Model
    -> { dialog : Model, cmd : Cmd (Msg answer), answered : Maybe (Result Remote.Problem answer) }
update settings config msg model =
    let
        only ( dialog, cmd ) =
            { dialog = dialog, cmd = cmd, answered = Nothing }
    in
    case msg of
        FormMsg inner ->
            Form.update config.form inner model.form
                |> Tuple.mapBoth (\form -> { model | form = form }) (Cmd.map FormMsg)
                |> only

        ModalMsg inner ->
            Modal.update inner model.modal
                |> Tuple.mapBoth (\modal -> { model | modal = modal }) (Cmd.map ModalMsg)
                |> only

        DiscardMsg inner ->
            ConfirmDialog.update inner model.discard
                |> Tuple.mapBoth (\discard -> { model | discard = discard }) (Cmd.map DiscardMsg)
                |> only

        Send ->
            let
                attempt =
                    Form.submit (Settings.locale settings) config.form model.form

                next =
                    { model | form = attempt.state }
            in
            case attempt.request of
                Just { ticket, values } ->
                    let
                        ( keys, request ) =
                            config.write values model.keys
                    in
                    only
                        ( { next | keys = keys }
                        , Cmd.batch
                            [ Cmd.map FormMsg attempt.cmd
                            , Transport.send (Settings.locale settings) request (Answered { visit = model.visit, ticket = ticket })
                            ]
                        )

                Nothing ->
                    only ( next, Cmd.map FormMsg attempt.cmd )

        Answered sent reply ->
            let
                ( keys, result ) =
                    Api.settle reply model.keys

                ( form, formCmd ) =
                    Form.finish sent.ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) config.form model.form

                ( dialog, cmd ) =
                    if sent.visit /= model.visit then
                        -- it was closed, or closed and opened again: this answer is not for what is on the screen
                        ( model, Cmd.none )

                    else
                        case result of
                            Ok _ ->
                                close { model | form = form, keys = keys }

                            Err _ ->
                                -- the dialog stays, and "Try again" sends the same key
                                ( { model | form = form, keys = keys }, Cmd.map FormMsg formCmd )
            in
            { dialog = dialog, cmd = cmd, answered = Just result }

        CloseRequested ->
            if isSending model then
                only ( model, Cmd.none )

            else if Form.isDirty model.form then
                ConfirmDialog.open (Modal.closeButtonId model.modal) model.discard
                    |> Tuple.mapBoth (\discard -> { model | discard = discard }) (Cmd.map DiscardMsg)
                    |> only

            else
                only (close model)

        Discarded ->
            only (close model)


isSending : Model -> Bool
isSending model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


{-| The dialog and the question over it, for `AppShell.overlays` (with `Overlay.map`), also while closed.
-}
view :
    Settings
    -> Form.Form () fields values
    -> { title : String, submit : String, fields : Form.View (Msg answer) -> List (Html (Msg answer)) }
    -> Model
    -> List (Overlay (Msg answer))
view settings form texts model =
    let
        pick =
            Locale.pick (Settings.locale settings)

        bound =
            Form.bind (Settings.locale settings) FormMsg form model.form

        sending =
            isSending model
    in
    [ Modal.view ModalMsg
        [ Modal.settings settings
        , Modal.busy sending
        , Modal.onRequestClose CloseRequested
        , Modal.footer
            [ Button.view [ Button.disabled sending, Button.onClick CloseRequested ] (pick { nb = "Avbryt", en = "Cancel" })
            , Button.view [ Button.primary, Button.loading sending, Button.settings settings, Button.onClick Send ] texts.submit
            ]
        ]
        model.modal
        texts.title
        [ FormLayout.view [ FormLayout.onSubmit Send, FormLayout.saving sending, FormLayout.settings settings ]
            (Form.summary bound
                :: texts.fields bound
                ++ [ Submission.view [ FormLayout.onRetry Send, FormLayout.settings settings ] (Form.submission model.form) ]
            )
        ]
    , ConfirmDialog.view DiscardMsg
        [ ConfirmDialog.message (pick { nb = "Det du har skrevet, er ikke lagret.", en = "What you have typed is not saved." })
        , ConfirmDialog.confirmLabel (pick { nb = "Forkast", en = "Discard" })
        , ConfirmDialog.cancelLabel (pick { nb = "Fortsett", en = "Keep editing" })
        , ConfirmDialog.onConfirm Discarded
        , ConfirmDialog.settings settings
        ]
        model.discard
        (pick { nb = "Forkaste endringene?", en = "Discard the changes?" })
    ]
```

A page with one such dialog. The form is an ordinary `Form.Spec`; the `Config` reads the record as it is now
(these two blocks name `FormDialog`, so they are fenced as text; they compile as written in an app that has it):

```text
type alias Customer = { id : String, revision : Int, contact : String }
type alias ContactFields = { contact : Form.Field String }
type alias ContactValues = { contact : String }

type Msg = OpenContact | ContactMsg (FormDialog.Msg Customer)

contactForm : Form.Form () ContactFields ContactValues
contactForm =
    Spec.define "contact" ContactFields ContactValues
        |> Spec.with (Spec.text "Contact" |> Spec.required |> Spec.serverKey "contact")
        |> Spec.build

contactFields : ContactFields
contactFields =
    Form.fields contactForm

contactConfig : Customer -> FormDialog.Config ContactFields ContactValues Customer
contactConfig customer =
    { form = contactForm
    , write =
        \values ->
            Api.write
                { method = "PUT"
                , url = "/api/customers/" ++ customer.id ++ "/contact"
                , body = Just (Encode.object [ ( "revision", Encode.int customer.revision ), ( "contact", Encode.string values.contact ) ])
                }
                customerDecoder
    }
```

```text
-- model: settings, keys : Api.Keys, customer : Customer,
--        contact : FormDialog.Model   (FormDialog.init "contact-dialog" contactForm)
update msg model =
    case msg of
        OpenContact ->
            let
                ( keys, forDialog ) = Api.newKeys model.keys
            in
            FormDialog.open
                { opener = "change-contact"
                , focus = Form.domId contactFields.contact
                , keys = forDialog
                , start = Form.set contactFields.contact model.customer.contact
                }
                contactForm
                model.contact
                |> Tuple.mapBoth (\dialog -> { model | contact = dialog, keys = keys }) (Cmd.map ContactMsg)

        ContactMsg inner ->
            let
                step = FormDialog.update model.settings (contactConfig model.customer) inner model.contact
                next = { model | contact = step.dialog }
            in
            ( case step.answered of
                Just (Ok customer) -> { next | customer = customer }
                _ -> next                 -- Just (Err problem) with Api.sessionEnded problem goes to sign-in here
            , Cmd.map ContactMsg step.cmd )

view model =
    Button.view [ Button.id "change-contact", Button.onClick OpenContact ] "Change contact"

overlays model =                          -- handed to AppShell.overlays
    FormDialog.view model.settings contactForm
        { title = "Change contact", submit = "Save contact", fields = \v -> [ Form.textInput v contactFields.contact [] ] }
        model.contact
        |> List.map (Overlay.map ContactMsg)
```

Traps:

- **A lost answer is not a refusal.** The write may have happened. The dialog stays open with "Try again", which
  sends the same content under the same key, so a klar-go server gives the first answer back.
- **Every opening has new keys.** Who opens "Register a payment" again and types the same amount means a second payment;
  with the keys of the page it would get the answer of the first, and nothing would be written. So the `keys` come from
  `Api.newKeys` at each opening, not from the ticket or a counter of the dialog.
- **Every opening is a new `visit`.** `Form.init` counts its tickets from 1 again, so the late answer to a dialog that was
  closed would match the first ticket of the next one, and close it. The answer still reaches the page (`answered`).
- `Form.markClean` after the start values, or an untouched form asks "Discard the changes?".
- The buttons in the footer stand outside the `<form>`: `Button.onClick Send`, never `Button.submit`. `FormLayout.onSubmit Send`
  is for Enter in a field.
- `Modal.busy` keeps Escape, the backdrop and the X from closing while the request runs; Cancel is disabled by you.
  Only `FormDialog.close` closes then: call it when the page is left.
- An action that takes its own button away ("Approve" is gone when the order is approved): give `opener` the id of
  something that stays, or focus goes to the last element that had it.
- Nobody sees the success text of the form, since the dialog is gone: say it with a `Toast` in the `Just (Ok _)` branch.
- A 409 shows its text and has no "Try again". When the dialog edits a record that others edit too, keep what they wrote:
  [recipe 14](#14-a-save-answered-with-409-keep-the-edits-show-the-servers-version).

Real: `Dialog.elm` in [Harbor](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/harbor/README.md), one such module for six dialogs.
