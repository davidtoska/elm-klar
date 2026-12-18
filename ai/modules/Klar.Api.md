# Klar.Api

The shared HTTP contract between a Klar Elm client and a `klar-go` backend.

Import: `import Klar.Api as Api` | Group: Fullstack

Types: `Key`, `Client`, `Idempotency`, `Page`, `Changes`, `Session`, `ChangeEvent`, `Notification`, `Notifications`

## Signatures

```elm
-- Client configuration
type Client  -- opaque: no constructors are exposed
defaultClient : Client
withBasePath : String -> Client -> Client
withSettings : Settings.Settings -> Client -> Client
withTimeout : Maybe Float -> Client -> Client
withHeader : String -> String -> Client -> Client
withCredentials : Bool -> Client -> Client

-- Idempotency keys
type Idempotency  -- opaque: no constructors are exposed
type Key  -- opaque: no constructors are exposed
initIdempotency : String -> Idempotency
nextKey : Idempotency -> ( Key, Idempotency )
keyFromString : String -> Key
keyToString : Key -> String

-- Requests
get : Client -> String -> Json.Decode.Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
query :
    Client
    -> String
    -> Json.Encode.Value
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
post :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
postNoContent :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> (Result Remote.Problem () -> msg)
    -> Cmd msg
put :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
putNoContent :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> (Result Remote.Problem () -> msg)
    -> Cmd msg
patch :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
patchNoContent :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> (Result Remote.Problem () -> msg)
    -> Cmd msg
delete :
    Client
    -> Key
    -> String
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
deleteNoContent : Client -> Key -> String -> (Result Remote.Problem () -> msg) -> Cmd msg
upload :
    Client
    -> Key
    -> String
    -> List Http.Part
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
uploadTracked :
    String
    -> Client
    -> Key
    -> String
    -> List Http.Part
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg

-- Sessions and permissions
type alias Session user = { user : user, permissions : List String }
sessionDecoder : Json.Decode.Decoder user -> Json.Decode.Decoder (Session user)
can : String -> Session user -> Bool
canAny : List String -> Session user -> Bool
canAll : List String -> Session user -> Bool
loadSession : Client -> Json.Decode.Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
signIn :
    Client
    -> { email : String, password : String }
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
signOut : Client -> Key -> (Result Remote.Problem () -> msg) -> Cmd msg

-- Errors, forms and conflicts
problemFromStatus : Int -> String -> Remote.Problem
fieldErrors : Remote.Problem -> List Form.Submission.Problem
toSubmissionError : Remote.Problem -> Form.Submission.Error
conflictCurrent : Json.Decode.Decoder a -> Remote.Problem -> Maybe a
isUnauthorized : Remote.Problem -> Bool
isForbidden : Remote.Problem -> Bool
isNotFound : Remote.Problem -> Bool
isConflict : Remote.Problem -> Bool
isValidation : Remote.Problem -> Bool
hasCode : String -> Remote.Problem -> Bool
errorMessage : Locale.Locale -> Remote.Problem -> String

-- Lists and paging
type alias Page a = { items : List a, total : Int, page : Int, pageSize : Int }
pageDecoder : Json.Decode.Decoder a -> Json.Decode.Decoder (Page a)
itemsDecoder : Json.Decode.Decoder a -> Json.Decode.Decoder (List a)
toServerListAnswer : Page a -> ServerList.Answer a
tableQueryParams : Table.Query -> List Url.Builder.QueryParameter
withQuery : String -> List Url.Builder.QueryParameter -> String
listUrl : String -> Table.Query -> String
serverListUrl : String -> ServerList.Request -> String
scrollUrl : String -> { offset : Int, limit : Int, search : String } -> String

-- SaaS services (changes and notifications)
type alias Changes a = { items : List a, cursor : Int, hasMore : Bool }
type alias ChangeEvent =
    { seq : Int
    , entity : String
    , entityId : String
    , action : String
    , summary : String
    , actor : String
    , at : String
    }
type alias Notifications = { items : List Notification, unreadCount : Int }
type alias Notification =
    { id : Int
    , kind : String
    , title : String
    , body : String
    , entity : String
    , entityId : String
    , readAt : Maybe String
    , createdAt : String
    }
changesDecoder : Json.Decode.Decoder a -> Json.Decode.Decoder (Changes a)
changeEventDecoder : Json.Decode.Decoder ChangeEvent
notificationsDecoder : Json.Decode.Decoder Notifications
notificationDecoder : Json.Decode.Decoder Notification
```

## Documentation

The shared HTTP contract between a Klar Elm client and a `klar-go` backend:
requests, idempotency keys, typed `Problem` decoding into `Klar.Remote`, 422 field
errors into `Klar.Form.Submission`, 409 conflict records for `Klar.ConflictResolver`,
paged lists for `Klar.ServerList`, and session permissions.

Use when: your application talks to a `klar-go` server (or any JSON API that uses
the `{ code, message, fields, current }` error shape and `{ items, total, page, pageSize }`
list shape).
Do not use when: your backend has a completely different transport or non-HTTP protocol;
map its failures to `Klar.Remote.Problem` yourself.

    import Json.Decode as Decode
    import Klar.Api as Api
    import Klar.Remote as Remote

    apiClient : Api.Client
    apiClient =
        Api.defaultClient
            |> Api.withSettings model.settings

    loadOrders : Api.Client -> Cmd Msg
    loadOrders client =
        Api.get client "/orders" (Api.pageDecoder orderDecoder) GotOrders

    saveOrder : Api.Client -> Api.Key -> OrderInput -> Cmd Msg
    saveOrder client key input =
        Api.post client key "/orders" (encodeOrder input) orderDecoder SavedOrder

Every write (`post`, `postNoContent`, `put`, `putNoContent`, `patch`, `patchNoContent`,
`delete`, `deleteNoContent`, `upload`, `uploadTracked`) requires an `Api.Key` and sends
it in the `Idempotency-Key` header. Keep an `Api.Idempotency` counter in your model,
generate a fresh key with `nextKey` when a user starts a new write, and reuse that same
key when retrying the failed write so the server replays the first answer instead of
duplicating the change.

On any 4xx or 5xx response, the response body is decoded as `{ code, message, fields, current }`
and kept on the returned `Remote.Problem` (via `Remote.withBody`), so `fieldErrors`,
`toSubmissionError` and `conflictCurrent` work directly on the `Remote.Problem` without
a second error type in your model.

## Client configuration

### `Client`

```elm
type Client  -- opaque: no constructors are exposed
```

Configuration shared across API calls: base path, `Accept-Language`, request timeout,
credential inclusion and any extra headers. Defaults come from `defaultClient`.

### `defaultClient`

```elm
defaultClient : Client
```

Default client pointing at `"/api"`, English (`Accept-Language: en`), a 30 second
timeout, same-origin credentials (`withCredentials = False`) and no extra headers.

### `withBasePath`

```elm
withBasePath : String -> Client -> Client
```

Changes the URL prefix prepended to relative paths (default `"/api"`). Leading and
trailing slashes are normalized so `"/orders"` and `"orders"` produce the same URL, and
`""` sends relative paths directly from root.

### `withSettings`

```elm
withSettings : Settings.Settings -> Client -> Client
```

Sets the `Accept-Language` header from the application's `Klar.Settings` (`"nb"`
for Norwegian Bokmål, `"en"` for English) so server error messages match the UI language.

### `withTimeout`

```elm
withTimeout : Maybe Float -> Client -> Client
```

Sets the request timeout in milliseconds (`Nothing` disables the timeout; default
`Just 30000`).

### `withHeader`

```elm
withHeader : String -> String -> Client -> Client
```

Adds an extra HTTP header sent on every request made with this client (for example
an API version or correlation header). Calling `withHeader` with the same name replaces
the earlier value.

### `withCredentials`

```elm
withCredentials : Bool -> Client -> Client
```

Controls whether requests include cross-origin credentials (`Http.riskyRequest`,
sending cookies across origins or subdomains). Defaults to `False`.

## Idempotency keys

### `Idempotency`

```elm
type Idempotency  -- opaque: no constructors are exposed
```

Monotone counter for generating unique `Idempotency-Key` values inside an Elm model.
Holds no functions, so it can live directly in your model.

### `Key`

```elm
type Key  -- opaque: no constructors are exposed
```

One `Idempotency-Key` header value sent on a write request. Keep the same `Key`
when retrying a failed attempt, and take a new one with `nextKey` for a new user action.

### `initIdempotency`

```elm
initIdempotency : String -> Idempotency
```

Starts an idempotency key generator with a session-unique prefix (for example a
startup timestamp or random seed passed in flags). An empty prefix falls back to `"klar"`.

### `nextKey`

```elm
nextKey : Idempotency -> ( Key, Idempotency )
```

Produces the next unique `Key` and the updated `Idempotency` counter.

### `keyFromString`

```elm
keyFromString : String -> Key
```

Wraps an externally created idempotency key (trimmed and capped at 120 characters,
the limit enforced by `klar-go`).

### `keyToString`

```elm
keyToString : Key -> String
```

Reads the raw header string of a `Key`.

## Requests

### `get`

```elm
get : Client -> String -> Json.Decode.Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
```

Sends a `GET` request to `path` (relative to the client's base path, or an absolute
URL starting with `"http://"` or `"https://"`) and decodes the JSON response.

### `query`

```elm
query :
    Client
    -> String
    -> Json.Encode.Value
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
```

Sends a read-only `POST` query (matching `klar-go`'s `App.Query`): carries a JSON
body without an `Idempotency-Key`.

### `post`

```elm
post :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
```

Sends a `POST` write with an `Idempotency-Key` and JSON body.

### `postNoContent`

```elm
postNoContent :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> (Result Remote.Problem () -> msg)
    -> Cmd msg
```

Sends a `POST` write with an `Idempotency-Key` and JSON body expecting `204 No Content`.

### `put`

```elm
put :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
```

Sends a `PUT` write with an `Idempotency-Key` and JSON body.

### `putNoContent`

```elm
putNoContent :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> (Result Remote.Problem () -> msg)
    -> Cmd msg
```

Sends a `PUT` write with an `Idempotency-Key` and JSON body expecting `204 No Content`.

### `patch`

```elm
patch :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
```

Sends a `PATCH` write with an `Idempotency-Key` and JSON body.

### `patchNoContent`

```elm
patchNoContent :
    Client
    -> Key
    -> String
    -> Json.Encode.Value
    -> (Result Remote.Problem () -> msg)
    -> Cmd msg
```

Sends a `PATCH` write with an `Idempotency-Key` and JSON body expecting `204 No Content`.

### `delete`

```elm
delete :
    Client
    -> Key
    -> String
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
```

Sends a `DELETE` write with an `Idempotency-Key` and decodes a JSON response body.

### `deleteNoContent`

```elm
deleteNoContent : Client -> Key -> String -> (Result Remote.Problem () -> msg) -> Cmd msg
```

Sends a `DELETE` write with an `Idempotency-Key` that expects an empty (`204 No Content`)
or ignored success body.

### `upload`

```elm
upload :
    Client
    -> Key
    -> String
    -> List Http.Part
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
```

Sends a `POST` multipart upload with an `Idempotency-Key` (matching `klar-go`'s
`App.Upload`) and decodes the JSON response.

### `uploadTracked`

```elm
uploadTracked :
    String
    -> Client
    -> Key
    -> String
    -> List Http.Part
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
```

Sends a `POST` multipart upload with a named `Http.track` progress tracker and an
`Idempotency-Key`, so the UI can subscribe to `Http.track trackerName ...` for progress.

## Sessions and permissions

### `Session`

```elm
type alias Session user = { user : user, permissions : List String }
```

The signed-in session envelope carrying the application's user record alongside
the server-granted permission names.

### `sessionDecoder`

```elm
sessionDecoder : Json.Decode.Decoder user -> Json.Decode.Decoder (Session user)
```

Decodes a session payload that carries a `"permissions"` list (defaults to `[]` if
absent) together with the application's own user decoder.

### `can`

```elm
can : String -> Session user -> Bool
```

Checks whether the signed-in session holds a permission name (for hiding unavailable
actions; the server always enforces permissions independently).

### `canAny`

```elm
canAny : List String -> Session user -> Bool
```

Checks whether the session holds at least one of the named permissions.

### `canAll`

```elm
canAll : List String -> Session user -> Bool
```

Checks whether the session holds all of the named permissions.

### `loadSession`

```elm
loadSession : Client -> Json.Decode.Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
```

Loads the current session from `GET <base>/session`.

### `signIn`

```elm
signIn :
    Client
    -> { email : String, password : String }
    -> Json.Decode.Decoder a
    -> (Result Remote.Problem a -> msg)
    -> Cmd msg
```

Signs in via `POST <base>/session` with `{ email, password }`.

### `signOut`

```elm
signOut : Client -> Key -> (Result Remote.Problem () -> msg) -> Cmd msg
```

Signs out via `DELETE <base>/session` with an `Idempotency-Key`.

## Errors, forms and conflicts

### `problemFromStatus`

```elm
problemFromStatus : Int -> String -> Remote.Problem
```

Converts an HTTP status code and raw JSON response body from `klar-go`
(`{ code, message, fields, current }`) into a `Klar.Remote.Problem`. The raw body is
retained via `Remote.withBody` so `fieldErrors`, `toSubmissionError` and `conflictCurrent`
can inspect `"fields"` and `"current"` later.

### `fieldErrors`

```elm
fieldErrors : Remote.Problem -> List Form.Submission.Problem
```

Extracts server field validation errors (`"fields": { "email": "..." }`) from a
`Remote.Problem` as `Klar.Form.Submission.Problem` entries. Returns `[]` when the
problem carries no field map.

### `toSubmissionError`

```elm
toSubmissionError : Remote.Problem -> Form.Submission.Error
```

Converts a `Remote.Problem` into a `Klar.Form.Submission.Error`: a validation
failure carrying one or more field errors becomes `Submission.Rejected`, and any
other failure (including network errors, 403, 409 or 500) becomes `Submission.Failed`.

### `conflictCurrent`

```elm
conflictCurrent : Json.Decode.Decoder a -> Remote.Problem -> Maybe a
```

Extracts the server's latest record from the `"current"` member of a `409 Conflict`
`Remote.Problem`, ready to pass into `Klar.ConflictResolver`. Returns `Nothing` if the
problem is not a conflict or has no matching `"current"` payload.

### `isUnauthorized`

```elm
isUnauthorized : Remote.Problem -> Bool
```

`True` when the problem represents HTTP `401 Unauthorized`.

### `isForbidden`

```elm
isForbidden : Remote.Problem -> Bool
```

`True` when the problem represents HTTP `403 Forbidden`.

### `isNotFound`

```elm
isNotFound : Remote.Problem -> Bool
```

`True` when the problem represents HTTP `404 Not Found`.

### `isConflict`

```elm
isConflict : Remote.Problem -> Bool
```

`True` when the problem represents HTTP `409 Conflict`.

### `isValidation`

```elm
isValidation : Remote.Problem -> Bool
```

`True` when the problem represents HTTP `400`, `413`, `415`, or `422` validation errors.

### `hasCode`

```elm
hasCode : String -> Remote.Problem -> Bool
```

`True` when the server error `"code"` (or `"http<status>"` fallback) matches `expected`.

### `errorMessage`

```elm
errorMessage : Locale.Locale -> Remote.Problem -> String
```

Extracts the localized error message for display (`Remote.detail` when non-empty,
falling back to a translated message for the problem's `Remote.kind`).

## Lists and paging

### `Page`

```elm
type alias Page a = { items : List a, total : Int, page : Int, pageSize : Int }
```

A paged response returned by `klar-go`'s `Ctx.Page`: `{ items, total, page, pageSize }`.

### `pageDecoder`

```elm
pageDecoder : Json.Decode.Decoder a -> Json.Decode.Decoder (Page a)
```

Decodes a `klar-go` `Page` JSON response.

### `itemsDecoder`

```elm
itemsDecoder : Json.Decode.Decoder a -> Json.Decode.Decoder (List a)
```

Decodes a `{ items : [...] }` list envelope returned by platform and SaaS list endpoints.

### `toServerListAnswer`

```elm
toServerListAnswer : Page a -> ServerList.Answer a
```

Adapts a decoded `Page a` directly into a `Klar.ServerList.Answer a`.

### `tableQueryParams`

```elm
tableQueryParams : Table.Query -> List Url.Builder.QueryParameter
```

Turns a `Klar.Table.Query` into standard `klar-go` query parameters: `q`, `sort`,
`dir` (`asc` / `desc`), `page` and `pageSize`.

### `withQuery`

```elm
withQuery : String -> List Url.Builder.QueryParameter -> String
```

Safely appends query parameters to `path`, using `"&"` when `path` already contains `"?"`.

### `listUrl`

```elm
listUrl : String -> Table.Query -> String
```

Builds a `klar-go` list endpoint path with query parameters from a `Table.Query`
(for example `Api.listUrl "/orders" query`).

### `serverListUrl`

```elm
serverListUrl : String -> ServerList.Request -> String
```

Builds a `klar-go` list endpoint path with query parameters from a `ServerList.Request`,
including `q`, `sort`, `dir`, `page`, `pageSize` and any custom page parameters declared
with `ServerList.setParams`.

### `scrollUrl`

```elm
scrollUrl : String -> { offset : Int, limit : Int, search : String } -> String
```

Builds a scrolling block URL with `offset`, `limit` and optional `q`.

## SaaS services (changes and notifications)

### `Changes`

```elm
type alias Changes a = { items : List a, cursor : Int, hasMore : Bool }
```

A cursor-paged batch returned by `klar-go`'s `GET /api/changes?since=...`.

### `ChangeEvent`

```elm
type alias ChangeEvent =
    { seq : Int
    , entity : String
    , entityId : String
    , action : String
    , summary : String
    , actor : String
    , at : String
    }
```

One event emitted by `klar-go`'s `EnableChanges` / `EmitChange` log (`GET /api/changes`).

### `Notifications`

```elm
type alias Notifications = { items : List Notification, unreadCount : Int }
```

Notification inbox envelope returned by `klar-go`'s `GET /api/notifications`.

### `Notification`

```elm
type alias Notification =
    { id : Int
    , kind : String
    , title : String
    , body : String
    , entity : String
    , entityId : String
    , readAt : Maybe String
    , createdAt : String
    }
```

One notification item returned by `klar-go`'s `GET /api/notifications`.

### `changesDecoder`

```elm
changesDecoder : Json.Decode.Decoder a -> Json.Decode.Decoder (Changes a)
```

Decodes a `klar-go` changes feed response `{ items, cursor, hasMore }`.

### `changeEventDecoder`

```elm
changeEventDecoder : Json.Decode.Decoder ChangeEvent
```

Decodes one `ChangeEvent` from `klar-go`'s `GET /api/changes` feed.

### `notificationsDecoder`

```elm
notificationsDecoder : Json.Decode.Decoder Notifications
```

Decodes the full `GET /api/notifications` inbox response `{ items, unreadCount }`.

### `notificationDecoder`

```elm
notificationDecoder : Json.Decode.Decoder Notification
```

Decodes a notification item from `klar-go`'s notifications service, normalizing
empty or missing `readAt` timestamps to `Nothing`.
