# Elm, Go and SQLite: the application boundary

Use the [kitchen-sink consumer](../apps/kitchen-sink/README.md) as the running
example. This guide explains its cross-language contract; public component
contracts remain in the [generated module reference](../ai/modules/README.md).
With a server built on klar-go, start at [A klar-go server](#a-klar-go-server): `Klar.Api` makes the
requests and reads the answers.
The consumer's client code is generated: edit its application generator when changing it.

## A server-backed list

`ServerList.update` returns state, a command and an optional request. The client
keeps that `ServerList.Request` under an application operation key and sends its
public query/rule data to Go. When the reply arrives, look up the original request
and pass `ServerList.got pending result` back through `ServerList.update`.
The component uses that request to reject obsolete results. Query changes,
paging and saved-view changes stay in the component's normal lifecycle.

See `followServer`, `encodeServerQuery` and `encodeServerRule` in
[Main.elm](../apps/kitchen-sink/src/Main.elm), and `listQuery` / `queryOrders` in
[query.go](../apps/kitchen-sink/server/query.go).

The demo sends `POST /api/orders/query` with an explicit application protocol:

```json
{
  "search": "Fjord",
  "page": 1,
  "pageSize": 25,
  "sort": [{ "field": "total", "descending": true }],
  "filters": [{ "field": "customer", "contains": "Fjord" }],
  "rule": {
    "combinator": "all",
    "negated": false,
    "children": [{ "field": "total", "operator": "atLeast", "values": ["10000"] }]
  }
}
```

The response has `rows` and `total`; total counts matching records before paging.
This demo's totals are integer minor units. Go validates its supported sort fields,
column filters and rule operators. The UI offers the same supported subset.
The encoder maps `Table.ColumnId` through `Table.columnName` and maps each supported
`Rule.Operator` explicitly. This protocol is owned by the application, rather
than a serialization of opaque component state. Extend both ends together.

The Go handler loads persisted rows, filters, sorts and pages them. A larger
service can execute those operations in SQL while preserving the same response
contract. The component owns presentation and request freshness; the server owns
query validation, permissions and persisted data.

## The Idempotency-Key of a write

A server that never writes twice asks every write for an `Idempotency-Key` header, as klar-go does. It
remembers the key with the request and the answer, for a day; the same request with the same key gets the
first answer back and nothing is written again. So a key names **one write the person means to make**, and
"Try again" after a lost answer must send the same key.

[Klar.Api](../ai/modules/Klar.Api.md) makes the keys. Keep one `Api.Keys` in the root model, made in `init` with
`Api.keys flags.visit`: a text no other visit has. The whole `start.js`, the file that starts the program:

```js
const visit = window.crypto && crypto.randomUUID
  ? crypto.randomUUID()
  : Date.now().toString(36) + Math.random().toString(36).slice(2);

Elm.Main.init({ flags: { visit, language: navigator.language } });
```

The second way is needed: browsers have `crypto.randomUUID` only on https and on localhost. On `http://orders.internal`
the call alone throws, and the page is blank for everybody but the developer.

A write gives new `Keys` and a request, and its answer is an `Api.Reply`, which `Api.settle` opens.
(`Transport` is the adapter of [the next section](#a-klar-go-server).)

```elm
-- model: settings, keys : Api.Keys, base : Order (what the form was loaded from), form : Form.State ()
-- the messages: Save, and Saved Submission.Ticket (Api.Reply Order)
save : Model -> ( Model, Cmd Msg )
save model =
    let
        attempt =
            Form.submit (Settings.locale model.settings) orderForm model.form

        next =
            { model | form = attempt.state }
    in
    case attempt.request of
        Just { ticket, values } ->
            let
                ( keys, request ) =
                    Api.write
                        { method = "PUT"
                        , url = "/api/orders/" ++ String.fromInt model.base.id
                        , body = Just (encodeOrder model.base.revision values)
                        }
                        orderDecoder
                        model.keys
            in
            ( { next | keys = keys }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Transport.send (Settings.locale model.settings) request (Saved ticket)
                ]
            )

        Nothing ->
            ( next, Cmd.map FormMsg attempt.cmd )


saved : Submission.Ticket -> Api.Reply Order -> Model -> ( Model, Cmd Msg )
saved ticket reply model =
    let
        ( keys, result ) =
            Api.settle reply model.keys

        ( form, cmd ) =
            Form.finish ticket
                (result |> Result.map (\_ -> "Saved.") |> Result.mapError Api.submissionError)
                orderForm
                model.form
    in
    ( { model | keys = keys, form = form, base = Result.withDefault model.base result }
    , Cmd.map FormMsg cmd
    )
```

`Submission.view [ FormLayout.onRetry Save ]` sends `Save` again. The body and the address are the same, so
`write` gives the key it gave before. An edited form is another write and gets a new key. The ticket of
`Form.submit` is not a key: it counts from 1 in every new form.

**`write` or `writeAnew`?** Ask it of every write:

| The write | Use |
| --- | --- |
| Adds something (an order, a comment, a payment), or sends a record with its revision | `Api.write`: sent again after a lost answer, it is done once |
| Says how things shall be, and may be done twice (close, publish, deactivate, mark as read, "confirm all") | `Api.writeAnew`: every press has a new key |
| Sets a state and tells somebody each time (page the person on call) | `Api.write`, with a value in the body that every such change raises, read when the wish began (the first press, or when the dialog opened) and kept until the server has answered |

With `write`, a "Close" whose answer was lost, pressed again after a colleague had opened the order again,
would get the first answer from the store: the page says "closed", and the order is open.

```elm
close : Order -> Model -> ( Model, Cmd Msg )
close order model =
    let
        ( keys, request ) =
            Api.writeAnew
                { method = "POST", url = "/api/orders/" ++ String.fromInt order.id ++ "/close", body = Nothing }
                orderDecoder
                model.keys
    in
    ( { model | keys = keys }, Transport.send (Settings.locale model.settings) request Closed )
```

`writeAnew` runs the handler again, so the handler takes a repeat well: it looks first whether things are so
already, and then answers as usual, with no second row in the log and no second message to anybody.

```go
// app.Route("POST /api/orders/{id}/close", "order.write", closeOrder)
func closeOrder(c *klar.Ctx[*User]) (any, error) {
	o, err := orderByID(c)
	if err != nil {
		return nil, err
	}
	if o.Status == "closed" {
		c.NoAudit()
		return o, nil
	}
	if _, err = c.DB.Exec(`UPDATE orders SET status='closed', revision=revision+1 WHERE id=?`, o.ID); err != nil {
		return nil, err
	}
	o.Status, o.Revision = "closed", o.Revision+1
	return o, c.Audit("order.close", "order", o.ID, "Order closed", nil)
}

// orderByID reads the order of the path's {id}; no such order is a 404.
func orderByID(c *klar.Ctx[*User]) (*Order, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	o := &Order{}
	err = c.DB.QueryRow(`SELECT id, customer, status, revision FROM orders WHERE id=?`, id).Scan(&o.ID, &o.Customer, &o.Status, &o.Revision)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound() // returned as it is, sql.ErrNoRows would be a 500
	}
	return o, err
}
```

A dialog that is opened again is a new wish, so it has `Keys` of its own, made at each opening:
[recipe 29](RECIPES.md#29-a-form-in-a-dialog).

## A klar-go server

[klar-go](../klar-go/README.md) in this checkout is a Go package for the server of a Klar application: one SQLite
file, sign-in, a permission per route, writes with an `Idempotency-Key`, lists, an audit log and the built client.
Its README has a complete small server, and its guide is [klar-go/doc.go](../klar-go/doc.go) (`go doc` prints it).
[Ledger](../apps/ledger/README.md) is the application to copy from: `src/Transport.elm`, `src/Page/ListViews.elm` and
`src/Main.elm`. This section is the Elm side. In `go.mod`, with the path of your checkout, seen from the file:

```text
module orders

go 1.26.0

require github.com/davidtoska/elm-klar/klar-go v0.0.0

replace github.com/davidtoska/elm-klar/klar-go => ../elm-klar/klar-go
```

Then `go mod tidy` adds the rest. What goes over the wire, for reading the network panel, since `Klar.Api` writes and
reads all of it:

| | klar-go |
| --- | --- |
| A list (`Ctx.Page`) | `GET /api/orders?page=2&pageSize=25&sort=number&dir=desc`, and the parameters your handler reads, such as `q` and `status=open,packed`. `page` counts from 1; `sort` is a key of `List.Sorts`; `pageSize` is at most 200 unless `List.MaxPageSize` says more. The answer is `{ "items", "total", "page", "pageSize" }` |
| A write | An `Idempotency-Key`, and `Content-Type: application/json` when it has a body. `Ctx.Decode` answers 400 to a member the handler does not know |
| Every error | `{ "code", "message", "fields", "current" }` with the HTTP status: `message` is in the language of the request, `fields` (a 422) has a text per field, `current` (a 409) is the record as it is now, and `Problem.Extra` puts further members beside them. Every 409 is shown under the title of `Remote.conflict`, "This conflicts with the current data"; for a code of yours where nothing conflicts (and for `alreadyDone`, the repeat of a write whose answer is shown once) give the problem a title with `Remote.withTitle` where you know what was tried |
| Sign-in | `POST /api/session` with `{ "email", "password" }`, `GET /api/session` when the program starts (a 401 when nobody is signed in), `DELETE /api/session`. The session is a cookie: no header of yours. Signing in is `Api.query`, with no key; signing out is `Api.write` |

### The adapter

`Klar.Api` sends nothing: it makes a request and reads the answer. One module of your application sends it, the
only one that needs `elm/http` (`elm install elm/http`; the starter's `elm.json` does not have it). Copy it as it is:

```elm
module Transport exposing (answerOf, send)

import Http
import Klar.Api as Api
import Klar.Locale as Locale exposing (Locale)


send : Locale -> Api.Request answer -> (answer -> msg) -> Cmd msg
send locale request toMsg =
    Http.request
        { method = request.method
        , headers =
            Http.header "Accept-Language" (Locale.toCode locale)
                :: List.map (\( name, value ) -> Http.header name value) request.headers
        , url = request.url
        , body = request.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectStringResponse (either >> toMsg) (answerOf >> request.read >> Ok)
        , timeout = Just 20000
        , tracker = Nothing
        }


either : Result a a -> a
either result =
    case result of
        Ok a ->
            a

        Err a ->
            a


answerOf : Http.Response String -> Api.Answer
answerOf response =
    case response of
        Http.GoodStatus_ meta text ->
            Api.Answered meta.statusCode text

        Http.BadStatus_ meta text ->
            Api.Answered meta.statusCode text

        Http.Timeout_ ->
            Api.TimedOut

        Http.NetworkError_ ->
            Api.NoAnswer

        Http.BadUrl_ _ ->
            Api.Answered 0 ""
```

Every failure is now one `Remote.Problem` with the server's text in it, ready for a `Remote`, a toast or a form, and
nothing else in the application looks at a status code. `Remote.kind problem == Remote.conflict` is the 409,
`Api.code problem` the server's code. A request holds a function: send it at once, never keep it in the model.

### Signing in and out

```elm
type alias Session =
    { name : String, preferences : Decode.Value }


sessionDecoder : Decoder Session
sessionDecoder =
    Decode.map2 Session
        (Decode.field "name" Decode.string)
        (Decode.field "preferences" Decode.value)


-- when the program starts
loadSession : Model -> Cmd Msg
loadSession model =
    Transport.send (Settings.locale model.settings) (Api.get "/api/session" sessionDecoder) GotSession


signIn : { email : String, password : String } -> Submission.Ticket -> Model -> Cmd Msg
signIn values ticket model =
    Transport.send (Settings.locale model.settings)
        (Api.query "/api/session"
            (Encode.object [ ( "email", Encode.string values.email ), ( "password", Encode.string values.password ) ])
            sessionDecoder
        )
        (SignedIn ticket)
```

A wrong password is a 401 too, but no session has ended: `Api.submissionError` gives the form the server's text, and
`Api.sessionEnded` is `False` for it. For every other 401 `Api.sessionEnded problem` is `True`. Ask it where the
answers come in, and go to the sign-in page. Signing out is
`Api.write { method = "DELETE", url = "/api/session", body = Nothing } (Decode.succeed ()) model.keys`. Leave the page
only after an `Ok` or when `Api.sessionEnded` is `True`: after any other failure the session may still live, so stay, say
so, and let the person try again.

When another person signs in without a reload, start from an empty model (keep the `Keys`), and drop the answers that
were asked for before. Ledger marks every command with the sign-in it belongs to (`From` in
[Main.elm](../apps/ledger/src/Main.elm)).

### A list

`Api.listParams` writes the query that `Ctx.Page` reads, and `Api.pageDecoder` reads the page (recipe 11 of
[RECIPES.md](RECIPES.md#11-server-list-with-a-filter-outside-the-table-serverlist) has the rest):

```elm
fetchOrders : Model -> ServerList.Request -> Cmd Msg
fetchOrders model request =
    if Rule.valuesOf orderFields "status" request.rule == Just [] then
        -- "Open" and "Packed" at once: no row matches, and no parameter would mean every row
        Task.perform (GotOrders request) (Task.succeed (Ok { rows = [], total = Just 0 }))

    else
        Transport.send (Settings.locale model.settings)
            (Api.get (Url.Builder.absolute [ "api", "orders" ] (Api.listParams statusParam request))
                (Api.pageDecoder orderDecoder)
            )
            (GotOrders request)


-- the filter bar's rule as the parameter that `Ctx.Values` reads: status=open,packed
statusParam : Rule -> List Url.Builder.QueryParameter
statusParam rule =
    case Rule.valuesOf orderFields "status" rule of
        Just ((_ :: _) as values) ->
            [ Url.Builder.string "status" (String.join "," values) ]

        _ ->
            []
```

A list with no filter bar has `\_ -> []` in place of `statusParam`. The names in `sort` are your `Table.columnId`s;
klar-go sorts by one key, so only the first sort column goes out. The pairs of `ServerList.setParams` are in
`listParams` already. The link to an export takes `Api.queryParams`: the search and the sort, without the page.

A live tail (a list that calls `ServerList.rowsAdded`, [recipe 19](RECIPES.md#19-a-live-tail-of-a-log-serverlistrowsadded))
cannot use `page`: while new rows wait at the top, `request.offset` is moved past them and `query.page` is not, so
`Ctx.Page` would answer rows the person already has. Send `offset` and `limit` instead, and read them in the handler
with `Ctx.All`, as [klar-go/doc.go](../klar-go/doc.go) shows under "A list that scrolls":

```elm
fetchLog : Model -> ServerList.Request -> Cmd Msg
fetchLog model request =
    Transport.send (Settings.locale model.settings)
        (Api.get
            (Url.Builder.absolute [ "api", "log" ]
                (Url.Builder.int "offset" request.offset
                    :: Url.Builder.int "limit" request.limit
                    :: Api.queryParams request.query
                )
            )
            (Api.pageDecoder orderDecoder)
        )
        (GotLog request)
```

### Preferences

The server calls `app.ServePreferences(nil)` and answers `c.Preferences()` in its session. They are `null` for a
person who never chose, and then the browser's language and look count, also when somebody else used the page before:

```elm
-- browser : Settings, as the program made them from its flags, before anybody signed in
withSession : Session -> Model -> Model
withSession session model =
    let
        base =
            model.settings
                |> Settings.withLocale (Settings.locale model.browser)
                |> Settings.withMode (Settings.mode model.browser)
                |> Settings.withDensity (Settings.density model.browser)
    in
    { model
        | settings =
            Decode.decodeValue (Settings.preferencesDecoder base) session.preferences
                |> Result.withDefault base
    }


-- after each choice: choose (Settings.withLocale Locale.nb model.settings) model
choose : Settings -> Model -> ( Model, Cmd Msg )
choose settings model =
    let
        ( keys, request ) =
            Api.savePreferences settings model.keys
    in
    ( { model | settings = settings, keys = keys }
    , Transport.send (Settings.locale settings) request PreferencesSaved
    )
```

The stored language then counts for everything the server writes: refusals, files and exports. A page that shows text
the server wrote loads it again when `PreferencesSaved` comes, not beside the save. Choices of your own (a theme, a time
zone) are declared in `ServePreferences`, and sent with `Api.writeAnew` as a `PUT` to `/api/preferences`.

### Saved views

The server calls `app.ServeViews("orders")`. `Api.views "orders" builtIn` reads what `ServerList.setViews` takes, and
`Api.saveViews "orders" all model.keys` takes the `save` of a `ServerList.Step` as it is. A save replaces the whole
list, so nothing may be saved before the views have come, nor from an old list. The code that keeps those rules is under
"Saved views" in [Klar.Api](../ai/modules/Klar.Api.md); Ledger has it as one module for all its lists,
[ListViews.elm](../apps/ledger/src/Page/ListViews.elm).

### The bell, and what changed

The server calls `app.ServeNotifications()`, and a change sends a notice with `klar.Notify`. A small route of your own
tells what is new, for a page that asks at intervals:

```go
func changes(c *klar.Ctx[*User]) (any, error) {
	var latest int64
	if err := c.DB.QueryRow(`SELECT COALESCE(MAX(id),0) FROM klar_audit`).Scan(&latest); err != nil {
		return nil, err
	}
	unread, newest, err := c.Unread()
	return map[string]any{"latest": latest, "unread": unread, "newestNotification": newest}, err
}
```

```elm
type alias News =
    { latest : Int, unread : Int, newest : Int }


askForNews : Model -> Cmd Msg
askForNews model =
    Transport.send (Settings.locale model.settings)
        (Api.get "/api/changes"
            (Decode.map3 News
                (Decode.field "latest" Decode.int)
                (Decode.field "unread" Decode.int)
                (Decode.field "newestNotification" Decode.int)
            )
        )
        GotNews


gotNews : News -> Model -> ( Model, Cmd Msg )
gotNews news model =
    let
        ( next, cmd ) =
            syncInbox { unread = news.unread, newest = news.newest } { model | latest = news.latest }
    in
    if news.latest == model.latest || model.route /= Orders then
        -- a list that is not on the screen is not asked for: `enterOrders` of recipe 11 does it
        -- when its page is opened
        ( next, cmd )

    else
        follow next (ServerList.refresh next.orders)
            |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])
```

`follow` and `route` are those of recipe 11. `syncInbox` asks for the inbox (`Api.inbox`) when it does not show what the server
says; it, `Api.markRead`, `Api.dismiss` and what to do when a mark fails are under "Notifications" in
[Klar.Api](../ai/modules/Klar.Api.md). When to ask, and when to pause: [recipe 26](RECIPES.md#26-live-polling-pause-when-hidden-live--paused-announce-new-rows).

### An upload

The route is `app.Upload`, and the request is your own, since it has a `File`. Its key comes from `Api.newKey` when the
file is added, and stays with it, so that a retry of the same file sends the same one:

```elm
type alias Upload =
    { id : Int, file : File, key : String, status : UploadQueue.Status, ticket : Int }


addFile : File -> Model -> Model
addFile file model =
    let
        ( keys, key ) =
            Api.newKey model.keys

        upload =
            { id = model.nextUpload, file = file, key = key, status = UploadQueue.pending, ticket = 0 }
    in
    { model | keys = keys, nextUpload = model.nextUpload + 1, uploads = model.uploads ++ [ upload ] }


sendFile : Model -> Upload -> Cmd Msg
sendFile model upload =
    Http.request
        { method = "POST"
        , headers =
            [ Http.header "Idempotency-Key" upload.key
            , Http.header "Accept-Language" (Locale.toCode (Settings.locale model.settings))
            ]
        , url = "/api/files"
        , body = Http.multipartBody [ Http.filePart "file" upload.file ]
        , expect =
            Http.expectStringResponse (Uploaded upload.id upload.ticket)
                (Transport.answerOf >> Api.read (Decode.field "id" Decode.int))
        , timeout = Just 120000
        , tracker = Just ("upload-" ++ String.fromInt upload.id)
        }
```

Progress, cancelling and the queue are [recipe 9](RECIPES.md#9-http-upload-uploadqueue-cancel-retry-focus).

A proxy in front, a server mounted under a path prefix and an API whose paths are given (not under `/api/`):
"A proxy, a prefix, another path" in [klar-go/doc.go](../klar-go/doc.go). The adapter puts the prefix on:
`url = "/orders-app" ++ request.url`.

### A 409 with the record in it

A handler that finds another revision than the one that was sent answers with the record as it is now:

```go
if in.Revision != order.Revision {
	p := c.Fail(409, "changed", "Someone else changed this order.", "Noen andre endret denne ordren.")
	p.Current = order
	return nil, p
}
```

So the client needs no second request before it shows both versions
([recipe 14](RECIPES.md#14-a-save-answered-with-409-keep-the-edits-show-the-servers-version)):

```elm
latestOf : Remote.Problem -> Remote.Remote Order
latestOf problem =
    case Remote.extension "current" orderDecoder problem of
        Just theirs ->
            Remote.Loaded theirs

        Nothing ->
            -- a 409 for another reason, with no record in it: nothing to merge
            Remote.NotAsked
```

## A server that is not klar-go

The names of `Klar.Api` that take an address (`get`, `query`, `write`, `writeAnew`, `read`, `newKey`, `newKeys`) work with any
JSON server; `savePreferences`, `views` and `inbox` have the paths of klar-go, and `listParams` its parameters. Two
things decide how much you write yourself.

**The errors.** The status gives the kind of the problem whatever the body is. The words come from the members
`message`, `code` and `fields` (a text per field). When the server calls them something else, translate the answer before
it is read, in the adapter or in one function of your own:

```elm
-- this server refuses with {"error":{"type":"sold_out","text":"No more in stock.","params":{"quantity":"At most 4"}}}
translated : Api.Answer -> Api.Answer
translated answer =
    case answer of
        Api.Answered status text ->
            case Decode.decodeString (Decode.field "error" theirProblem) text of
                Ok problem ->
                    Api.Answered status (Encode.encode 0 problem)

                Err _ ->
                    answer

        _ ->
            answer


theirProblem : Decoder Encode.Value
theirProblem =
    let
        member name theirs =
            Decode.maybe (Decode.field theirs Decode.value)
                |> Decode.map (Maybe.map (Tuple.pair name))
    in
    Decode.map3 (\code message fields -> Encode.object (List.filterMap identity [ code, message, fields ]))
        (member "code" "type")
        (member "message" "text")
        (member "fields" "params")


sendTranslated : Locale -> Api.Request answer -> (answer -> msg) -> Cmd msg
sendTranslated locale request =
    Transport.send locale { request | read = translated >> request.read }
```

The calendar application does this for the routes it has from the Google Calendar API (`fromGoogle` in
[Api.elm](../apps/calendar/src/Api.elm)). A protocol that is not JSON over HTTP needs no `Klar.Api`: map its failures to
a `Remote.Problem` once, with `Remote.problem Remote.network` and the like
([recipe 3](RECIPES.md#3-dashboard-stat-chart-remote-tiles-with-retry-per-tile)).

**The keys.** `Api.settle` keeps a key after a refusal, since klar-go stores only the answers of writes that went well.
A server that stores refusals too would repeat the old refusal to the same body: for such a server take the key from
`Api.newKey`, keep it with what is written, and take a new one after a refusal. A server that knows no `Idempotency-Key` ignores the header, and then a retry after a
lost answer can write twice. Give it something else to recognise the write by: a revision in the body, or an id that the
client makes.

## File upload, progress and cancellation

`UploadQueue` stages files and renders transfer statuses; the application keeps
the actual `File` handles and a ticket per transfer. The consumer's
`StartUpload`, `UploadProgress`, `Uploaded` and `CancelUpload` branches in
[Main.elm](../apps/kitchen-sink/src/Main.elm) show the complete wiring:

1. Increment the transfer ticket and set `UploadQueue.transferring`.
2. Send `Http.multipartBody [ Http.filePart "file" entry.file ]` with `elm/http`.
   Give the request a tracker derived from the stable upload id.
3. Subscribe with `Http.track`; accept progress and completion only when the
   upload id and captured ticket still match the current entry.
4. On cancel, invalidate the ticket and use `Http.cancel` for the tracker. On retry,
   start a new ticket. Late replies cannot change the newer transfer state.
5. Move focus to the stable queue region when a focused action disappears.
   The consumer uses `Klar.focus "upload-queue" NoOp` on start/cancel/remove.

The Go [upload handler](../apps/kitchen-sink/server/routes.go) (`App.Upload` of klar-go) accepts multipart field
`file` at `POST /api/uploads`, limits a file to 5 MiB, stores its bytes in SQLite
and returns HTTP 201 with `id`, `name` and `size`. `GET /api/uploads/{id}` returns
the stored bytes. Client cancellation stops waiting for a response; it does not
undo a server write that already committed. So a retry sends the
[Idempotency-Key](#the-idempotency-key-of-a-write) the file had, as in [An upload](#an-upload).

Persisted upload metadata cannot recreate a browser `File` after reload. Keep
unsaved handles in memory and ask the user to select the file again when needed.

## Verification

Run the consumer's own `npm run verify` when changing this integration. Its Go
tests cover queries, persistence and byte-exact uploads; browser checks cover
actual transfer, cancellation and the UI. Its [findings](../apps/kitchen-sink/FINDINGS.md)
and [coverage](../apps/kitchen-sink/coverage.json) distinguish rendered scenarios
from explicit interaction checks. The website's isolated component demonstrations
show individual visual states; complete consumers live under `apps/`.
