# Elm, Go and SQLite: the application boundary

Use the [kitchen-sink consumer](../apps/kitchen-sink/README.md) as the running
example. This guide explains its cross-language contract; public component
contracts remain in the [generated module reference](../ai/modules/README.md).
With a server built on klar-go, start at [A klar-go server](#a-klar-go-server): it has the
requests, the errors and the list as one Elm module.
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

(`Failure` and `expectOrder` are your own error type and decoding; with a klar-go server `Api.write` of
[the next section](#a-klar-go-server) replaces `putOrder`.)

A page module that sends its own writes gets `keys` from the root and gives them back (in
the session or context record that every page receives). A new record has no id or revision
yet: name the target after what is made (`order-new`). An upload has a `File` and not a JSON
body: `WriteKey.for ("upload-" ++ String.fromInt id) (Encode.list Encode.string [ File.name file, String.fromInt (File.size file) ]) keys`,
and `done` when it is completed or removed.

## A klar-go server

`klar-go` in this checkout is a Go package for the server of a Klar application: one SQLite file,
sign-in, a permission per route, writes with an `Idempotency-Key`, lists, an audit log and the
built client. Its guide is [klar-go/doc.go](../klar-go/doc.go) (`go doc` prints it); this section is
the Elm side of its protocol. In `go.mod`, with the path of your checkout, seen from the file:

```text
module orders

go 1.26.0

require github.com/davidtoska/elm-klar/klar-go v0.0.0

replace github.com/davidtoska/elm-klar/klar-go => ../elm-klar/klar-go
```

Then `go mod tidy` adds the rest. What goes over the wire:

| | klar-go |
| --- | --- |
| A list (`Ctx.Page`) | `GET /api/orders?page=2&pageSize=25&sort=number&dir=desc`, and the parameters your handler reads, such as `q` and `status=open,packed`. `page` counts from 1; `sort` is a key of `List.Sorts`; `pageSize` is at most 200 unless `List.MaxPageSize` says more. The answer is `{ "items", "total", "page", "pageSize" }` |
| A write | `Content-Type: application/json` and an `Idempotency-Key`. `Ctx.Decode` answers 400 to a member the handler does not know |
| Every error | `{ "code", "message", "fields", "current" }` with the HTTP status: `message` is in the language of the request, `fields` (a 422) has a text per field, `current` (a 409) is the record as it is now, and `Problem.Extra` puts further members beside them. Every 409 is shown under the title of `Remote.conflict`, "This conflicts with the current data"; for a code of yours where nothing conflicts (and for `alreadyDone`, the repeat of a write whose answer is shown once) give the problem a title with `Remote.withTitle` where you know what was tried |
| Sign-in | `POST /api/session` with `{ "email", "password" }`, `GET /api/session` when the program starts (a 401 when nobody is signed in), `DELETE /api/session`. The session is a cookie: no header of yours, and signing in needs no `Idempotency-Key` (`Api.write` sends one all the same; `key = "sign-in"` will do). A wrong password is a 401 too, with the code `badCredentials`: `Api.submissionError` gives it to the form as a rejection, since no session has ended. If your application goes to the sign-in page on every 401, make an exception for that code |

One module holds all of it. Every failure becomes one `Remote.Problem`, which keeps the body, so
nothing else in the application looks at a status code. The module needs `elm/http` as a direct dependency
(`elm install elm/http`), which the starter's `elm.json` does not have:

```elm
module Api exposing (answerDecoder, get, listParams, submissionError, write)

import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import Url.Builder


get : String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get url decoder toMsg =
    request { method = "GET", url = url, headers = [], body = Http.emptyBody } decoder toMsg


{-| A POST, PUT, PATCH or DELETE. The key is the one of `WriteKey.for`. An answer without a
body (204) is read with `Decode.succeed ()`.
-}
write : { method : String, url : String, key : String, body : Encode.Value } -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
write { method, url, key, body } decoder toMsg =
    request { method = method, url = url, headers = [ Http.header "Idempotency-Key" key ], body = Http.jsonBody body } decoder toMsg


request : { method : String, url : String, headers : List Http.Header, body : Http.Body } -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
request { method, url, headers, body } decoder toMsg =
    Http.request
        { method = method
        , headers = headers
        , url = url
        , body = body
        , expect = Http.expectStringResponse toMsg (toResult decoder)
        , timeout = Just 20000
        , tracker = Nothing
        }


toResult : Decoder a -> Http.Response String -> Result Remote.Problem a
toResult decoder response =
    case response of
        Http.GoodStatus_ _ text ->
            Decode.decodeString decoder
                (if String.isEmpty text then
                    "null"

                 else
                    text
                )
                |> Result.mapError (\_ -> Remote.problem Remote.unknown |> Remote.withCode "decode")

        Http.BadStatus_ metadata text ->
            Err (toProblem metadata.statusCode text)

        Http.Timeout_ ->
            Err (Remote.problem Remote.timeout)

        Http.NetworkError_ ->
            Err (Remote.problem Remote.network)

        Http.BadUrl_ _ ->
            Err (Remote.problem Remote.unknown |> Remote.withCode "url")


{-| `code` and `message` become the code and the detail; the whole body stays for `Remote.extension`.
-}
toProblem : Int -> String -> Remote.Problem
toProblem status text =
    let
        body =
            Decode.decodeString Decode.value text |> Result.withDefault Encode.null

        with set name problem =
            case Decode.decodeValue (Decode.field name Decode.string) body of
                Ok value ->
                    set value problem

                Err _ ->
                    problem
    in
    Remote.problem (kindOf status)
        |> with Remote.withCode "code"
        |> with Remote.withDetail "message"
        |> Remote.withBody body


kindOf : Int -> Remote.Kind
kindOf status =
    case status of
        401 ->
            Remote.unauthorized

        403 ->
            Remote.forbidden

        404 ->
            Remote.notFound

        409 ->
            Remote.conflict

        422 ->
            Remote.validation

        429 ->
            Remote.tooManyRequests

        _ ->
            if status >= 500 then
                Remote.server

            else
                Remote.unknown


{-| For `Form.finish`: the texts of `fields` go to the fields of the form (`Spec.serverKey` names
them), a wrong password goes to the summary of the sign-in form with the server's text, and anything
else is a failed save.
-}
submissionError : Remote.Problem -> Submission.Error
submissionError problem =
    case Remote.extension "fields" (Decode.keyValuePairs Decode.string) problem of
        Just (first :: rest) ->
            Submission.Rejected (List.map (\( field, message ) -> { field = field, message = message }) (first :: rest))

        _ ->
            if Remote.code problem == Just "badCredentials" then
                -- a 401, but no session has ended: Remote.unauthorized would say "Please sign in again"
                Submission.Rejected
                    [ { field = "", message = Remote.extension "message" Decode.string problem |> Maybe.withDefault "" } ]

            else
                Submission.Failed problem


{-| The query of a list: page, pageSize, sort and dir as `Ctx.Page` reads them, the search as `q`,
and the page's own filters of `ServerList.setParams`. The names in `sort` are your `Table.columnId`s.
Not for a list that calls `ServerList.rowsAdded`: see below the example.
-}
listParams : ServerList.Request -> List Url.Builder.QueryParameter
listParams { query, params } =
    List.concat
        [ [ Url.Builder.int "page" query.page, Url.Builder.int "pageSize" query.pageSize ]
        , if String.isEmpty query.search then
            []

          else
            [ Url.Builder.string "q" query.search ]
        , case query.sort of
            ( column, direction ) :: _ ->
                [ Url.Builder.string "sort" (Table.columnName column)
                , Url.Builder.string "dir"
                    (if direction == Table.Descending then
                        "desc"

                     else
                        "asc"
                    )
                ]

            [] ->
                []
        , List.map (\( name, value ) -> Url.Builder.string name value) params
        ]


{-| One page of `{ items, total, page, pageSize }`. The last two only repeat the question.
-}
answerDecoder : Decoder row -> Decoder (ServerList.Answer row)
answerDecoder row =
    Decode.map2 (\rows total -> { rows = rows, total = Just total })
        (Decode.field "items" (Decode.list row))
        (Decode.field "total" Decode.int)
```

A list with it (recipe 11 of [RECIPES.md](RECIPES.md) has the rest):

```elm
fetchOrders : ServerList.Request -> Cmd Msg
fetchOrders request =
    Api.get (Url.Builder.absolute [ "api", "orders" ] (Api.listParams request))
        (Api.answerDecoder orderDecoder)
        (GotOrders request)
```

A filter of a filter bar is in `request.rule`: add its parameter with `Rule.valuesOf`, as recipe 11 does
(`status=open,packed` is what `Ctx.Values` reads). klar-go sorts by one key, so only the first
sort column goes out.

A live tail (a list that calls `ServerList.rowsAdded`, [recipe 19](RECIPES.md#19-a-live-tail-of-a-log-serverlistrowsadded))
cannot use `page`: while new rows wait at the top, `request.offset` is moved past them and `query.page` is not, so
`Ctx.Page` would answer rows the user already has. Send `request.offset` and `request.limit` as `offset` and `limit`
instead of `page` and `pageSize`, and read them in the handler with `Ctx.All`, as [klar-go/doc.go](../klar-go/doc.go)
shows under "A list that scrolls".

A save is `Form.submit`, `WriteKey.for` and `Api.write`, as in the section above, and its answer is

```elm
Form.finish ticket (result |> Result.map (\_ -> "Saved.") |> Result.mapError Api.submissionError) orderForm model.form
```

A proxy in front, a server mounted under a path prefix and an API whose paths are given (not under `/api/`):
"A proxy, a prefix, another path" in [klar-go/doc.go](../klar-go/doc.go).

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
