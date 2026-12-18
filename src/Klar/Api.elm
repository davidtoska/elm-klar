module Klar.Api exposing
    ( Client, defaultClient, withBasePath, withSettings, withTimeout, withHeader
    , Idempotency, Key, initIdempotency, nextKey, keyFromString, keyToString
    , get, query, post, put, patch, delete, deleteNoContent, upload
    , Session, sessionDecoder, can, canAny, canAll, loadSession, signIn, signOut
    , problemFromStatus, fieldErrors, toSubmissionError, conflictCurrent
    , Page, pageDecoder, toServerListAnswer, tableQueryParams, listUrl, serverListUrl, scrollUrl
    , Changes, changesDecoder, Notification, notificationDecoder
    )

{-| The shared HTTP contract between a Klar Elm client and a `klar-go` backend:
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

Every write (`post`, `put`, `patch`, `delete`, `deleteNoContent`, `upload`) requires
an `Api.Key` and sends it in the `Idempotency-Key` header. Keep an `Api.Idempotency`
counter in your model, generate a fresh key with `nextKey` when a user starts a new
write, and reuse that same key when retrying the failed write so the server replays
the first answer instead of duplicating the change.

On any 4xx or 5xx response, the response body is decoded as `{ code, message, fields, current }`
and kept on the returned `Remote.Problem` (via `Remote.withBody`), so `fieldErrors`,
`toSubmissionError` and `conflictCurrent` work directly on the `Remote.Problem` without
a second error type in your model.


# Client configuration

@docs Client, defaultClient, withBasePath, withSettings, withTimeout, withHeader


# Idempotency keys

@docs Idempotency, Key, initIdempotency, nextKey, keyFromString, keyToString


# Requests

@docs get, query, post, put, patch, delete, deleteNoContent, upload


# Sessions and permissions

@docs Session, sessionDecoder, can, canAny, canAll, loadSession, signIn, signOut


# Errors, forms and conflicts

@docs problemFromStatus, fieldErrors, toSubmissionError, conflictCurrent


# Lists and paging

@docs Page, pageDecoder, toServerListAnswer, tableQueryParams, listUrl, serverListUrl, scrollUrl


# SaaS services (changes and notifications)

@docs Changes, changesDecoder, Notification, notificationDecoder

-}

import Dict
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Url.Builder



-- CLIENT CONFIGURATION


{-| Configuration shared across API calls: base path, `Accept-Language`, request timeout
and any extra headers. Defaults come from `defaultClient`.
-}
type Client
    = Client
        { basePath : String
        , acceptLanguage : String
        , timeout : Maybe Float
        , headers : List ( String, String )
        }


{-| Default client pointing at `"/api"`, English (`Accept-Language: en`), a 30 second
timeout and no extra headers.
-}
defaultClient : Client
defaultClient =
    Client
        { basePath = "/api"
        , acceptLanguage = "en"
        , timeout = Just 30000
        , headers = []
        }


{-| Changes the URL prefix prepended to relative paths (default `"/api"`). Leading or
trailing slashes are normalized so `"/orders"` and `"orders"` produce the same URL.
-}
withBasePath : String -> Client -> Client
withBasePath base (Client cfg) =
    Client { cfg | basePath = trimTrailingSlash (String.trim base) }


{-| Sets the `Accept-Language` header from the application's `Klar.Settings` (`"nb"`
for Norwegian Bokmål, `"en"` for English) so server error messages match the UI language.
-}
withSettings : Settings -> Client -> Client
withSettings settings (Client cfg) =
    let
        lang =
            Locale.pick (Settings.locale settings) { nb = "nb", en = "en" }
    in
    Client { cfg | acceptLanguage = lang }


{-| Sets the request timeout in milliseconds (`Nothing` disables the timeout; default
`Just 30000`).
-}
withTimeout : Maybe Float -> Client -> Client
withTimeout ms (Client cfg) =
    Client { cfg | timeout = ms }


{-| Adds an extra HTTP header sent on every request made with this client (for example
an API version or correlation header). Calling `withHeader` with the same name replaces
the earlier value.
-}
withHeader : String -> String -> Client -> Client
withHeader name value (Client cfg) =
    let
        lower =
            String.toLower name

        kept =
            List.filter (\( k, _ ) -> String.toLower k /= lower) cfg.headers
    in
    Client { cfg | headers = kept ++ [ ( name, value ) ] }



-- IDEMPOTENCY KEYS


{-| Monotone counter for generating unique `Idempotency-Key` values inside an Elm model.
Holds no functions, so it can live directly in your model.
-}
type Idempotency
    = Idempotency { prefix : String, next : Int }


{-| One `Idempotency-Key` header value sent on a write request. Keep the same `Key`
when retrying a failed attempt, and take a new one with `nextKey` for a new user action.
-}
type Key
    = Key String


{-| Starts an idempotency key generator with a session-unique prefix (for example a
startup timestamp or random seed passed in flags). An empty prefix falls back to `"klar"`.
-}
initIdempotency : String -> Idempotency
initIdempotency prefix =
    let
        clean =
            String.trim prefix
    in
    Idempotency
        { prefix =
            if String.isEmpty clean then
                "klar"

            else
                String.left 80 clean
        , next = 1
        }


{-| Produces the next unique `Key` and the updated `Idempotency` counter.
-}
nextKey : Idempotency -> ( Key, Idempotency )
nextKey (Idempotency state) =
    ( Key (state.prefix ++ "-" ++ String.fromInt state.next)
    , Idempotency { state | next = state.next + 1 }
    )


{-| Wraps an externally created idempotency key (trimmed and capped at 120 characters,
the limit enforced by `klar-go`).
-}
keyFromString : String -> Key
keyFromString raw =
    Key (String.left 120 (String.trim raw))


{-| Reads the raw header string of a `Key`.
-}
keyToString : Key -> String
keyToString (Key raw) =
    raw



-- REQUESTS


{-| Sends a `GET` request to `path` (relative to the client's base path, or an absolute
URL starting with `"http://"` or `"https://"`) and decodes the JSON response.
-}
get : Client -> String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get client path decoder toMsg =
    sendJson client Nothing "GET" path Http.emptyBody decoder toMsg


{-| Sends a read-only `POST` query (matching `klar-go`'s `App.Query`): carries a JSON
body without an `Idempotency-Key`.
-}
query : Client -> String -> Encode.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
query client path body decoder toMsg =
    sendJson client Nothing "POST" path (Http.jsonBody body) decoder toMsg


{-| Sends a `POST` write with an `Idempotency-Key` and JSON body.
-}
post : Client -> Key -> String -> Encode.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
post client key path body decoder toMsg =
    sendJson client (Just key) "POST" path (Http.jsonBody body) decoder toMsg


{-| Sends a `PUT` write with an `Idempotency-Key` and JSON body.
-}
put : Client -> Key -> String -> Encode.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
put client key path body decoder toMsg =
    sendJson client (Just key) "PUT" path (Http.jsonBody body) decoder toMsg


{-| Sends a `PATCH` write with an `Idempotency-Key` and JSON body.
-}
patch : Client -> Key -> String -> Encode.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
patch client key path body decoder toMsg =
    sendJson client (Just key) "PATCH" path (Http.jsonBody body) decoder toMsg


{-| Sends a `DELETE` write with an `Idempotency-Key` and decodes a JSON response body.
-}
delete : Client -> Key -> String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
delete client key path decoder toMsg =
    sendJson client (Just key) "DELETE" path Http.emptyBody decoder toMsg


{-| Sends a `DELETE` write with an `Idempotency-Key` that expects an empty (`204 No Content`)
or ignored success body.
-}
deleteNoContent : Client -> Key -> String -> (Result Remote.Problem () -> msg) -> Cmd msg
deleteNoContent client key path toMsg =
    sendNoContent client (Just key) "DELETE" path Http.emptyBody toMsg


{-| Sends a `POST` multipart upload with an `Idempotency-Key` (matching `klar-go`'s
`App.Upload`) and decodes the JSON response.
-}
upload : Client -> Key -> String -> List Http.Part -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
upload client key path parts decoder toMsg =
    sendJson client (Just key) "POST" path (Http.multipartBody parts) decoder toMsg


sendJson : Client -> Maybe Key -> String -> String -> Http.Body -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
sendJson (Client cfg) maybeKey method path body decoder toMsg =
    Http.request
        { method = method
        , headers = requestHeaders cfg maybeKey
        , url = buildUrl cfg.basePath path
        , body = body
        , expect = Http.expectStringResponse toMsg (decodeResponse decoder)
        , timeout = cfg.timeout
        , tracker = Nothing
        }


sendNoContent : Client -> Maybe Key -> String -> String -> Http.Body -> (Result Remote.Problem () -> msg) -> Cmd msg
sendNoContent (Client cfg) maybeKey method path body toMsg =
    Http.request
        { method = method
        , headers = requestHeaders cfg maybeKey
        , url = buildUrl cfg.basePath path
        , body = body
        , expect = Http.expectStringResponse toMsg decodeNoContent
        , timeout = cfg.timeout
        , tracker = Nothing
        }


requestHeaders :
    { basePath : String
    , acceptLanguage : String
    , timeout : Maybe Float
    , headers : List ( String, String )
    }
    -> Maybe Key
    -> List Http.Header
requestHeaders cfg maybeKey =
    let
        langHeader =
            Http.header "Accept-Language" cfg.acceptLanguage

        extraHeaders =
            List.map (\( k, v ) -> Http.header k v) cfg.headers

        keyHeader =
            case maybeKey of
                Just (Key k) ->
                    [ Http.header "Idempotency-Key" k ]

                Nothing ->
                    []
    in
    langHeader :: (extraHeaders ++ keyHeader)


buildUrl : String -> String -> String
buildUrl base path =
    if String.startsWith "http://" path || String.startsWith "https://" path then
        path

    else if String.startsWith (base ++ "/") path || path == base then
        path

    else if String.startsWith "/" path then
        base ++ path

    else if String.isEmpty base then
        "/" ++ path

    else
        base ++ "/" ++ path


trimTrailingSlash : String -> String
trimTrailingSlash text =
    if String.endsWith "/" text then
        trimTrailingSlash (String.dropRight 1 text)

    else
        text


decodeResponse : Decoder a -> Http.Response String -> Result Remote.Problem a
decodeResponse decoder response =
    case response of
        Http.GoodStatus_ _ raw ->
            case Decode.decodeString decoder raw of
                Ok value ->
                    Ok value

                Err _ ->
                    Err
                        (Remote.problem Remote.unknown
                            |> Remote.withCode "decode"
                            |> attachRawBody raw
                        )

        Http.BadStatus_ meta raw ->
            Err (problemFromStatus meta.statusCode raw)

        Http.Timeout_ ->
            Err (Remote.problem Remote.timeout |> Remote.withCode "timeout")

        Http.NetworkError_ ->
            Err (Remote.problem Remote.network |> Remote.withCode "network")

        Http.BadUrl_ _ ->
            Err (Remote.problem Remote.unknown |> Remote.withCode "badUrl")


decodeNoContent : Http.Response String -> Result Remote.Problem ()
decodeNoContent response =
    case response of
        Http.GoodStatus_ _ _ ->
            Ok ()

        Http.BadStatus_ meta raw ->
            Err (problemFromStatus meta.statusCode raw)

        Http.Timeout_ ->
            Err (Remote.problem Remote.timeout |> Remote.withCode "timeout")

        Http.NetworkError_ ->
            Err (Remote.problem Remote.network |> Remote.withCode "network")

        Http.BadUrl_ _ ->
            Err (Remote.problem Remote.unknown |> Remote.withCode "badUrl")



-- SESSIONS AND PERMISSIONS


{-| The signed-in session envelope carrying the application's user record alongside
the server-granted permission names.
-}
type alias Session user =
    { user : user
    , permissions : List String
    }


{-| Decodes a session payload that carries a `"permissions"` list (defaults to `[]` if
absent) together with the application's own user decoder.
-}
sessionDecoder : Decoder user -> Decoder (Session user)
sessionDecoder userDecoder =
    Decode.map2 Session
        userDecoder
        (Decode.oneOf
            [ Decode.field "permissions" (Decode.list Decode.string)
            , Decode.succeed []
            ]
        )


{-| Checks whether the signed-in session holds a permission name (for hiding unavailable
actions; the server always enforces permissions independently).
-}
can : String -> Session user -> Bool
can permission session =
    List.member permission session.permissions


{-| Checks whether the session holds at least one of the named permissions.
-}
canAny : List String -> Session user -> Bool
canAny permissions session =
    List.any (\p -> can p session) permissions


{-| Checks whether the session holds all of the named permissions.
-}
canAll : List String -> Session user -> Bool
canAll permissions session =
    List.all (\p -> can p session) permissions


{-| Loads the current session from `GET <base>/session`.
-}
loadSession : Client -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
loadSession client decoder toMsg =
    get client "/session" decoder toMsg


{-| Signs in via `POST <base>/session` with `{ email, password }`.
-}
signIn : Client -> { email : String, password : String } -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
signIn client creds decoder toMsg =
    query client
        "/session"
        (Encode.object
            [ ( "email", Encode.string creds.email )
            , ( "password", Encode.string creds.password )
            ]
        )
        decoder
        toMsg


{-| Signs out via `DELETE <base>/session` with an `Idempotency-Key`.
-}
signOut : Client -> Key -> (Result Remote.Problem () -> msg) -> Cmd msg
signOut client key toMsg =
    deleteNoContent client key "/session" toMsg



-- ERRORS, FORMS AND CONFLICTS


{-| Converts an HTTP status code and raw JSON response body from `klar-go`
(`{ code, message, fields, current }`) into a `Klar.Remote.Problem`. The raw body is
retained via `Remote.withBody` so `fieldErrors`, `toSubmissionError` and `conflictCurrent`
can inspect `"fields"` and `"current"` later.
-}
problemFromStatus : Int -> String -> Remote.Problem
problemFromStatus status raw =
    let
        base =
            Remote.problem (statusToKind status)
                |> attachRawBody raw

        parsed =
            Decode.decodeString
                (Decode.map2 Tuple.pair
                    (Decode.maybe (Decode.field "code" Decode.string))
                    (Decode.maybe (Decode.field "message" Decode.string))
                )
                raw
    in
    case parsed of
        Ok ( maybeCode, maybeMessage ) ->
            base
                |> applyMaybe Remote.withCode (nonEmptyMaybe maybeCode)
                |> applyMaybe Remote.withDetail (nonEmptyMaybe maybeMessage)

        Err _ ->
            base


attachRawBody : String -> Remote.Problem -> Remote.Problem
attachRawBody raw problem =
    case Decode.decodeString Decode.value raw of
        Ok value ->
            Remote.withBody value problem

        Err _ ->
            problem


statusToKind : Int -> Remote.Kind
statusToKind status =
    case status of
        400 ->
            Remote.validation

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
            if status >= 500 && status < 600 then
                Remote.server

            else
                Remote.unknown


applyMaybe : (a -> b -> b) -> Maybe a -> b -> b
applyMaybe fn maybeVal target =
    case maybeVal of
        Just val ->
            fn val target

        Nothing ->
            target


nonEmptyMaybe : Maybe String -> Maybe String
nonEmptyMaybe maybeStr =
    case maybeStr of
        Just s ->
            if String.isEmpty (String.trim s) then
                Nothing

            else
                Just s

        Nothing ->
            Nothing


{-| Extracts server field validation errors (`"fields": { "email": "..." }`) from a
`Remote.Problem` as `Klar.Form.Submission.Problem` entries. Returns `[]` when the
problem carries no field map.
-}
fieldErrors : Remote.Problem -> List Submission.Problem
fieldErrors problem =
    case Remote.extension "fields" (Decode.dict Decode.string) problem of
        Just dict ->
            Dict.toList dict
                |> List.map (\( field, message ) -> { field = field, message = message })

        Nothing ->
            []


{-| Converts a `Remote.Problem` into a `Klar.Form.Submission.Error`: a validation
failure carrying one or more field errors becomes `Submission.Rejected`, and any
other failure (including network errors, 403, 409 or 500) becomes `Submission.Failed`.
-}
toSubmissionError : Remote.Problem -> Submission.Error
toSubmissionError problem =
    let
        fields =
            fieldErrors problem
    in
    if List.isEmpty fields then
        Submission.Failed problem

    else
        Submission.Rejected fields


{-| Extracts the server's latest record from the `"current"` member of a `409 Conflict`
`Remote.Problem`, ready to pass into `Klar.ConflictResolver`. Returns `Nothing` if the
problem is not a conflict or has no matching `"current"` payload.
-}
conflictCurrent : Decoder a -> Remote.Problem -> Maybe a
conflictCurrent decoder problem =
    if Remote.kind problem == Remote.conflict then
        Remote.extension "current" decoder problem

    else
        Nothing



-- LISTS AND PAGING


{-| A paged response returned by `klar-go`'s `Ctx.Page`: `{ items, total, page, pageSize }`.
-}
type alias Page a =
    { items : List a
    , total : Int
    , page : Int
    , pageSize : Int
    }


{-| Decodes a `klar-go` `Page` JSON response.
-}
pageDecoder : Decoder a -> Decoder (Page a)
pageDecoder itemDecoder =
    Decode.map4 Page
        (Decode.field "items" (Decode.list itemDecoder))
        (Decode.field "total" Decode.int)
        (Decode.oneOf [ Decode.field "page" Decode.int, Decode.succeed 1 ])
        (Decode.oneOf [ Decode.field "pageSize" Decode.int, Decode.succeed 25 ])


{-| Adapts a decoded `Page a` directly into a `Klar.ServerList.Answer a`.
-}
toServerListAnswer : Page a -> ServerList.Answer a
toServerListAnswer page =
    { rows = page.items
    , total = Just page.total
    }


{-| Turns a `Klar.Table.Query` into standard `klar-go` query parameters: `q`, `sort`,
`dir` (`asc` / `desc`), `page` and `pageSize`.
-}
tableQueryParams : Table.Query -> List Url.Builder.QueryParameter
tableQueryParams q =
    let
        searchParam =
            if String.isEmpty (String.trim q.search) then
                []

            else
                [ Url.Builder.string "q" q.search ]

        sortParams =
            case List.head q.sort of
                Just ( col, dir ) ->
                    [ Url.Builder.string "sort" (Table.columnName col)
                    , Url.Builder.string "dir"
                        (if dir == Table.Ascending then
                            "asc"

                         else
                            "desc"
                        )
                    ]

                Nothing ->
                    []
    in
    searchParam
        ++ sortParams
        ++ [ Url.Builder.int "page" q.page
           , Url.Builder.int "pageSize" q.pageSize
           ]


{-| Builds a `klar-go` list endpoint path with query parameters from a `Table.Query`
(for example `Api.listUrl "/orders" query`).
-}
listUrl : String -> Table.Query -> String
listUrl path q =
    path ++ Url.Builder.toQuery (tableQueryParams q)


{-| Builds a `klar-go` list endpoint path with query parameters from a `ServerList.Request`,
including `q`, `sort`, `dir`, `page`, `pageSize` and any custom page parameters declared
with `ServerList.setParams`.
-}
serverListUrl : String -> ServerList.Request -> String
serverListUrl path req =
    let
        extra =
            List.map (\( k, v ) -> Url.Builder.string k v) req.params
    in
    path ++ Url.Builder.toQuery (tableQueryParams req.query ++ extra)


{-| Builds a scrolling block URL with `offset`, `limit` and optional `q`.
-}
scrollUrl : String -> { offset : Int, limit : Int, search : String } -> String
scrollUrl path block =
    let
        searchParam =
            if String.isEmpty (String.trim block.search) then
                []

            else
                [ Url.Builder.string "q" block.search ]
    in
    path
        ++ Url.Builder.toQuery
            ([ Url.Builder.int "offset" block.offset
             , Url.Builder.int "limit" block.limit
             ]
                ++ searchParam
            )



-- SAAS SERVICES (CHANGES AND NOTIFICATIONS)


{-| A cursor-paged batch returned by `klar-go`'s `GET /api/changes?since=...`.
-}
type alias Changes a =
    { items : List a
    , cursor : Int
    , hasMore : Bool
    }


{-| Decodes a `klar-go` changes feed response `{ items, cursor, hasMore }`.
-}
changesDecoder : Decoder a -> Decoder (Changes a)
changesDecoder itemDecoder =
    Decode.map3 Changes
        (Decode.field "items" (Decode.list itemDecoder))
        (Decode.field "cursor" Decode.int)
        (Decode.oneOf [ Decode.field "hasMore" Decode.bool, Decode.succeed False ])


{-| One notification item returned by `klar-go`'s `GET /api/notifications`.
-}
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


{-| Decodes a notification item from `klar-go`'s notifications service.
-}
notificationDecoder : Decoder Notification
notificationDecoder =
    Decode.map8 Notification
        (Decode.field "id" Decode.int)
        (Decode.oneOf [ Decode.field "kind" Decode.string, Decode.succeed "info" ])
        (Decode.field "title" Decode.string)
        (Decode.oneOf [ Decode.field "body" Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "entity" Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "entityId" Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "readAt" (Decode.nullable Decode.string), Decode.succeed Nothing ])
        (Decode.field "createdAt" Decode.string)
