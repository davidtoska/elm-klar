# Elm, Go and SQLite: the application boundary

Use the [kitchen-sink consumer](../apps/kitchen-sink/README.md) as the running
example. This guide explains its cross-language contract; public component
contracts remain in the [generated module reference](../ai/modules/README.md).
The client code is generated: edit its application generator when changing it.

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

A server that never writes twice asks every write for an `Idempotency-Key` header (a
klar-go server answers 400 "Writes need an Idempotency-Key header of 1 to 120 characters"
without one). It remembers the key with the request and the answer, for a day; the same
request with the same key gets the first answer back and nothing is written again. So the
key names **one write the user means to make**:

- It is made when the user starts the write (presses Save), and it is kept through the
  retries of that request: "Try again" after a lost answer sends the same key.
- It holds what is written: the document and its revision (`order-42-r7`).
- It holds a part that no other visit makes: the clock when the program started, and a
  counter that lives as long as the program, in the root model and not in the model of the page.

A counter alone (`save-0`, `save-1`) starts again when a page is opened, so the next save
meets an old key. The server then does one of two things:

| What was sent under the old key | What happens |
| --- | --- |
| Another body | 422 `idempotencyKeyReused`: "This Idempotency-Key was used for a different request.", and on the field `Idempotency-Key` "Use a new key." |
| The same body | Worse, because nothing fails: the old answer comes back (`Idempotent-Replay: true`) and nothing is written |

The ticket of `Form.submit` is not a key. It tells the replies of one form on the screen
apart, counts from 1 in every new form, and a retry gets a new one.

One module in the application makes the keys. The same content sent again before the server
said yes is a retry and gets the key it had; anything else gets a new key:

```elm
module WriteKey exposing (State, done, for, init)

import Dict exposing (Dict)
import Json.Encode as Encode


type State
    = State { visit : Int, count : Int, open : Dict String { body : String, key : String } }


{-| The clock when the program started, in milliseconds. -}
init : Int -> State
init startedAt =
    State { visit = startedAt, count = 0, open = Dict.empty }


{-| The key for writing `body` to `target`, a short name with the revision: "order-42-r7". -}
for : String -> Encode.Value -> State -> ( State, String )
for target value (State state) =
    let
        body =
            Encode.encode 0 value

        fresh =
            target ++ "-" ++ String.fromInt state.visit ++ "-" ++ String.fromInt (state.count + 1)

        new =
            ( State { state | count = state.count + 1, open = Dict.insert target { body = body, key = fresh } state.open }
            , fresh
            )
    in
    case Dict.get target state.open of
        Just sent ->
            if sent.body == body then
                ( State state, sent.key )

            else
                new

        Nothing ->
            new


{-| The server said yes: the same content sent later is a new write. -}
done : String -> State -> State
done target (State state) =
    State { state | open = Dict.remove target state.open }
```

With a form, the key is made where `Form.submit` gives a request. `Submission.view
[ FormLayout.onRetry Save ]` sends the same `Save`, so a retry needs nothing of its own:

```elm
-- root model: keys : WriteKey.State. In init: Task.perform Started Time.now
Started now ->
    ( { model | keys = WriteKey.init (Time.posixToMillis now) }, Cmd.none )

Save ->
    let
        attempt =
            Form.submit (Settings.locale model.settings) orderForm model.form

        next =
            { model | form = attempt.state }
    in
    case attempt.request of
        Just request ->
            let
                body =
                    encodeOrder request.values

                ( keys, key ) =
                    WriteKey.for (target model) body model.keys
            in
            ( { next | keys = keys }
            , Cmd.batch [ Cmd.map FormMsg attempt.cmd, putOrder key model.base body (Saved request.ticket) ]
            )

        Nothing ->
            ( next, Cmd.map FormMsg attempt.cmd )

-- the branch of `Saved ticket (Ok order)`, beside Form.finish; `target` before `base` changes
{ model | keys = WriteKey.done (target model) model.keys, base = order }

target : Model -> String
target model =
    "order-" ++ model.base.id ++ "-r" ++ String.fromInt model.base.revision

putOrder : String -> Order -> Encode.Value -> (Result Failure Order -> Msg) -> Cmd Msg
putOrder key order body toMsg =
    Http.request
        { method = "PUT"
        , headers = [ Http.header "Idempotency-Key" key ]
        , url = "/api/orders/" ++ order.id
        , body = Http.jsonBody body
        , expect = expectOrder toMsg
        , timeout = Just 20000
        , tracker = Nothing
        }
```

A page module that sends its own writes gets `keys` from the root and gives them back (in
the session or context record that every page receives). A new record has no id or revision
yet: name the target after what is made (`order-new`). An upload has a `File` and not a JSON
body: `WriteKey.for ("upload-" ++ String.fromInt id) (Encode.list Encode.string [ File.name file, String.fromInt (File.size file) ]) keys`,
and `done` when it is completed or removed.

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

The Go [upload handler](../apps/kitchen-sink/server/main.go) accepts multipart field
`file` at `POST /api/uploads`, limits a file to 5 MiB, stores its bytes in SQLite
and returns HTTP 201 with `id`, `name` and `size`. `GET /api/uploads/{id}` returns
the stored bytes. Client cancellation stops waiting for a response; it does not
undo a server write that already committed. The demo's upload endpoint does not
deduplicate retries. An application that needs that guarantee sends an
[Idempotency-Key](#the-idempotency-key-of-a-write), the same one for every retry of a file.

Persisted upload metadata cannot recreate a browser `File` after reload. Keep
unsaved handles in memory and ask the user to select the file again when needed.

## Verification

Run the consumer's own `npm run verify` when changing this integration. Its Go
tests cover queries, persistence and byte-exact uploads; browser checks cover
actual transfer, cancellation and the UI. Its [findings](../apps/kitchen-sink/FINDINGS.md)
and [coverage](../apps/kitchen-sink/coverage.json) distinguish rendered scenarios
from explicit interaction checks. The website's isolated component demonstrations
show individual visual states; complete consumers live under `apps/`.
