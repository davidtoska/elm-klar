module Klar.Api exposing
    ( Client, defaultClient, withBasePath, withSettings, withTimeout, withHeader, withCredentials
    , Idempotency, Key, initIdempotency, nextKey, keyFromString, keyToString
    , get, query, post, postNoContent, put, putNoContent, patch, patchNoContent, delete, deleteNoContent, upload, uploadTracked
    , Session, sessionDecoder, can, canAny, canAll, loadSession, signIn, signOut
    , problemFromStatus, fieldErrors, toSubmissionError, conflictCurrent
    , isUnauthorized, isForbidden, isNotFound, isConflict, isValidation, hasCode, errorMessage
    , Page, pageDecoder, itemsDecoder, toServerListAnswer, tableQueryParams, withQuery, listUrl, serverListUrl, scrollUrl
    , Changes, changesDecoder, ChangeEvent, changeEventDecoder
    , Notifications, notificationsDecoder, Notification, notificationDecoder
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


# Client configuration

@docs Client, defaultClient, withBasePath, withSettings, withTimeout, withHeader, withCredentials


# Idempotency keys

@docs Idempotency, Key, initIdempotency, nextKey, keyFromString, keyToString


# Requests

@docs get, query, post, postNoContent, put, putNoContent, patch, patchNoContent, delete, deleteNoContent, upload, uploadTracked


# Sessions and permissions

@docs Session, sessionDecoder, can, canAny, canAll, loadSession, signIn, signOut


# Errors, forms and conflicts

@docs problemFromStatus, fieldErrors, toSubmissionError, conflictCurrent
@docs isUnauthorized, isForbidden, isNotFound, isConflict, isValidation, hasCode, errorMessage


# Lists and paging

@docs Page, pageDecoder, itemsDecoder, toServerListAnswer, tableQueryParams, withQuery, listUrl, serverListUrl, scrollUrl


# SaaS services (changes and notifications)

@docs Changes, changesDecoder, ChangeEvent, changeEventDecoder
@docs Notifications, notificationsDecoder, Notification, notificationDecoder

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


{-| Configuration shared across API calls: base path, `Accept-Language`, request timeout,
credential inclusion and any extra headers. Defaults come from `defaultClient`.
-}
type Client
    = Client
        { basePath : String
        , acceptLanguage : String
        , timeout : Maybe Float
        , withCredentials : Bool
        , headers : List ( String, String )
        }


{-| Default client pointing at `"/api"`, English (`Accept-Language: en`), a 30 second
timeout, same-origin credentials (`withCredentials = False`) and no extra headers.
-}
defaultClient : Client
defaultClient =
    Client
        { basePath = "/api"
        , acceptLanguage = "en"
        , timeout = Just 30000
        , withCredentials = False
        , headers = []
        }


{-| Changes the URL prefix prepended to relative paths (default `"/api"`). Leading and
trailing slashes are normalized so `"/orders"` and `"orders"` produce the same URL, and
`""` sends relative paths directly from root.
-}
withBasePath : String -> Client -> Client
withBasePath base (Client cfg) =
    let
        trimmed =
            trimTrailingSlash (String.trim base)

        normalized =
            if String.isEmpty trimmed || String.startsWith "/" trimmed || String.startsWith "http://" trimmed || String.startsWith "https://" trimmed then
                trimmed

            else
                "/" ++ trimmed
    in
    Client { cfg | basePath = normalized }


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
    Client { cfg | headers = upsertHeader name value cfg.headers }


{-| Controls whether requests include cross-origin credentials (`Http.riskyRequest`,
sending cookies across origins or subdomains). Defaults to `False`.
-}
withCredentials : Bool -> Client -> Client
withCredentials enabled (Client cfg) =
    Client { cfg | withCredentials = enabled }


upsertHeader : String -> String -> List ( String, String ) -> List ( String, String )
upsertHeader name value existing =
    let
        lower =
            String.toLower name

        kept =
            List.filter (\( k, _ ) -> String.toLower k /= lower) existing
    in
    kept ++ [ ( name, value ) ]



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
    sendJson Nothing client Nothing "GET" path Http.emptyBody decoder toMsg


{-| Sends a read-only `POST` query (matching `klar-go`'s `App.Query`): carries a JSON
body without an `Idempotency-Key`.
-}
query : Client -> String -> Encode.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
query client path body decoder toMsg =
    sendJson Nothing client Nothing "POST" path (Http.jsonBody body) decoder toMsg


{-| Sends a `POST` write with an `Idempotency-Key` and JSON body.
-}
post : Client -> Key -> String -> Encode.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
post client key path body decoder toMsg =
    sendJson Nothing client (Just key) "POST" path (Http.jsonBody body) decoder toMsg


{-| Sends a `POST` write with an `Idempotency-Key` and JSON body expecting `204 No Content`.
-}
postNoContent : Client -> Key -> String -> Encode.Value -> (Result Remote.Problem () -> msg) -> Cmd msg
postNoContent client key path body toMsg =
    sendNoContent client (Just key) "POST" path (Http.jsonBody body) toMsg


{-| Sends a `PUT` write with an `Idempotency-Key` and JSON body.
-}
put : Client -> Key -> String -> Encode.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
put client key path body decoder toMsg =
    sendJson Nothing client (Just key) "PUT" path (Http.jsonBody body) decoder toMsg


{-| Sends a `PUT` write with an `Idempotency-Key` and JSON body expecting `204 No Content`.
-}
putNoContent : Client -> Key -> String -> Encode.Value -> (Result Remote.Problem () -> msg) -> Cmd msg
putNoContent client key path body toMsg =
    sendNoContent client (Just key) "PUT" path (Http.jsonBody body) toMsg


{-| Sends a `PATCH` write with an `Idempotency-Key` and JSON body.
-}
patch : Client -> Key -> String -> Encode.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
patch client key path body decoder toMsg =
    sendJson Nothing client (Just key) "PATCH" path (Http.jsonBody body) decoder toMsg


{-| Sends a `PATCH` write with an `Idempotency-Key` and JSON body expecting `204 No Content`.
-}
patchNoContent : Client -> Key -> String -> Encode.Value -> (Result Remote.Problem () -> msg) -> Cmd msg
patchNoContent client key path body toMsg =
    sendNoContent client (Just key) "PATCH" path (Http.jsonBody body) toMsg


{-| Sends a `DELETE` write with an `Idempotency-Key` and decodes a JSON response body.
-}
delete : Client -> Key -> String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
delete client key path decoder toMsg =
    sendJson Nothing client (Just key) "DELETE" path Http.emptyBody decoder toMsg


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
    sendJson Nothing client (Just key) "POST" path (Http.multipartBody parts) decoder toMsg


{-| Sends a `POST` multipart upload with a named `Http.track` progress tracker and an
`Idempotency-Key`, so the UI can subscribe to `Http.track trackerName ...` for progress.
-}
uploadTracked : String -> Client -> Key -> String -> List Http.Part -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
uploadTracked trackerName client key path parts decoder toMsg =
    sendJson (Just trackerName) client (Just key) "POST" path (Http.multipartBody parts) decoder toMsg


sendJson : Maybe String -> Client -> Maybe Key -> String -> String -> Http.Body -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
sendJson tracker (Client cfg) maybeKey method path body decoder toMsg =
    let
        sender =
            if cfg.withCredentials then
                Http.riskyRequest

            else
                Http.request
    in
    sender
        { method = method
        , headers = requestHeaders cfg maybeKey
        , url = buildUrl cfg.basePath path
        , body = body
        , expect = Http.expectStringResponse toMsg (decodeResponse decoder)
        , timeout = cfg.timeout
        , tracker = tracker
        }


sendNoContent : Client -> Maybe Key -> String -> String -> Http.Body -> (Result Remote.Problem () -> msg) -> Cmd msg
sendNoContent (Client cfg) maybeKey method path body toMsg =
    let
        sender =
            if cfg.withCredentials then
                Http.riskyRequest

            else
                Http.request
    in
    sender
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
    , withCredentials : Bool
    , headers : List ( String, String )
    }
    -> Maybe Key
    -> List Http.Header
requestHeaders cfg maybeKey =
    let
        withExtras =
            List.foldl (\( k, v ) acc -> upsertHeader k v acc)
                [ ( "Accept-Language", cfg.acceptLanguage ) ]
                cfg.headers

        withKey =
            case maybeKey of
                Just (Key k) ->
                    let
                        cleaned =
                            String.trim k
                    in
                    if String.isEmpty cleaned then
                        withExtras

                    else
                        upsertHeader "Idempotency-Key" cleaned withExtras

                Nothing ->
                    withExtras
    in
    List.map (\( k, v ) -> Http.header k v) withKey


buildUrl : String -> String -> String
buildUrl base path =
    if String.startsWith "http://" path || String.startsWith "https://" path then
        path

    else if String.isEmpty path then
        if String.isEmpty base then
            "/"

        else
            base

    else if String.startsWith "?" path then
        base ++ path

    else if String.startsWith (base ++ "/") path || String.startsWith (base ++ "?") path || path == base then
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

        fallbackCode =
            Just ("http" ++ String.fromInt status)

        parsed =
            Decode.decodeString
                (Decode.map4 (\c m d t -> { code = c, message = m, detail = d, title = t })
                    (Decode.maybe (Decode.field "code" Decode.string))
                    (Decode.maybe (Decode.field "message" Decode.string))
                    (Decode.maybe (Decode.field "detail" Decode.string))
                    (Decode.maybe (Decode.field "title" Decode.string))
                )
                raw
    in
    case parsed of
        Ok p ->
            let
                chosenCode =
                    firstNonEmpty [ p.code, fallbackCode ]

                chosenDetail =
                    firstNonEmpty [ p.message, p.detail, p.title ]
            in
            base
                |> applyMaybe Remote.withCode chosenCode
                |> applyMaybe Remote.withDetail chosenDetail

        Err _ ->
            base
                |> applyMaybe Remote.withCode fallbackCode


firstNonEmpty : List (Maybe String) -> Maybe String
firstNonEmpty candidates =
    case candidates of
        [] ->
            Nothing

        head :: rest ->
            case nonEmptyMaybe head of
                Just s ->
                    Just s

                Nothing ->
                    firstNonEmpty rest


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

        408 ->
            Remote.timeout

        409 ->
            Remote.conflict

        413 ->
            Remote.validation

        415 ->
            Remote.validation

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


{-| `True` when the problem represents HTTP `401 Unauthorized`.
-}
isUnauthorized : Remote.Problem -> Bool
isUnauthorized problem =
    Remote.kind problem == Remote.unauthorized


{-| `True` when the problem represents HTTP `403 Forbidden`.
-}
isForbidden : Remote.Problem -> Bool
isForbidden problem =
    Remote.kind problem == Remote.forbidden


{-| `True` when the problem represents HTTP `404 Not Found`.
-}
isNotFound : Remote.Problem -> Bool
isNotFound problem =
    Remote.kind problem == Remote.notFound


{-| `True` when the problem represents HTTP `409 Conflict`.
-}
isConflict : Remote.Problem -> Bool
isConflict problem =
    Remote.kind problem == Remote.conflict


{-| `True` when the problem represents HTTP `400`, `413`, `415`, or `422` validation errors.
-}
isValidation : Remote.Problem -> Bool
isValidation problem =
    Remote.kind problem == Remote.validation


{-| `True` when the server error `"code"` (or `"http<status>"` fallback) matches `expected`.
-}
hasCode : String -> Remote.Problem -> Bool
hasCode expected problem =
    Remote.code problem == Just expected


{-| Extracts the localized error message for display (`Remote.detail` when non-empty,
falling back to a translated message for the problem's `Remote.kind`).
-}
errorMessage : Locale.Locale -> Remote.Problem -> String
errorMessage locale problem =
    case nonEmptyMaybe (Remote.detail locale problem) of
        Just msg ->
            msg

        Nothing ->
            let
                k =
                    Remote.kind problem
            in
            if k == Remote.unauthorized then
                Locale.pick locale { en = "You must sign in to continue.", nb = "Du må logge inn for å fortsette." }

            else if k == Remote.forbidden then
                Locale.pick locale { en = "You do not have permission for this action.", nb = "Du har ikke tilgang til denne handlingen." }

            else if k == Remote.notFound then
                Locale.pick locale { en = "The requested item was not found.", nb = "Finner ikke det forespurte elementet." }

            else if k == Remote.conflict then
                Locale.pick locale { en = "The record was modified by someone else.", nb = "Posten ble endret av noen andre." }

            else if k == Remote.validation then
                Locale.pick locale { en = "Check the highlighted fields.", nb = "Kontroller de markerte feltene." }

            else if k == Remote.timeout then
                Locale.pick locale { en = "The request timed out. Try again.", nb = "Forespørselen tok for lang tid. Prøv igjen." }

            else if k == Remote.network then
                Locale.pick locale { en = "Could not reach the server.", nb = "Får ikke kontakt med serveren." }

            else if k == Remote.tooManyRequests then
                Locale.pick locale { en = "Too many requests. Wait a moment and try again.", nb = "For mange forespørsler. Vent litt og prøv igjen." }

            else if k == Remote.server then
                Locale.pick locale { en = "A server error occurred. Try again shortly.", nb = "Det oppstod en serverfeil. Prøv igjen straks." }

            else
                Locale.pick locale { en = "Something went wrong.", nb = "Noe gikk galt." }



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
        (itemsDecoder itemDecoder)
        (Decode.field "total" Decode.int)
        (Decode.oneOf [ Decode.field "page" Decode.int, Decode.succeed 1 ])
        (Decode.oneOf [ Decode.field "pageSize" Decode.int, Decode.succeed 25 ])


{-| Decodes a `{ items : [...] }` list envelope returned by platform and SaaS list endpoints.
-}
itemsDecoder : Decoder a -> Decoder (List a)
itemsDecoder itemDecoder =
    Decode.field "items" (Decode.list itemDecoder)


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


{-| Safely appends query parameters to `path`, using `"&"` when `path` already contains `"?"`.
-}
withQuery : String -> List Url.Builder.QueryParameter -> String
withQuery path params =
    let
        qs =
            Url.Builder.toQuery params
    in
    if String.isEmpty qs then
        path

    else if String.contains "?" path then
        if String.endsWith "?" path || String.endsWith "&" path then
            path ++ String.dropLeft 1 qs

        else
            path ++ "&" ++ String.dropLeft 1 qs

    else
        path ++ qs


{-| Builds a `klar-go` list endpoint path with query parameters from a `Table.Query`
(for example `Api.listUrl "/orders" query`).
-}
listUrl : String -> Table.Query -> String
listUrl path q =
    withQuery path (tableQueryParams q)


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
    withQuery path (tableQueryParams req.query ++ extra)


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
    withQuery path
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
        (itemsDecoder itemDecoder)
        (Decode.field "cursor" Decode.int)
        (Decode.oneOf [ Decode.field "hasMore" Decode.bool, Decode.succeed False ])


{-| One event emitted by `klar-go`'s `EnableChanges` / `EmitChange` log (`GET /api/changes`).
-}
type alias ChangeEvent =
    { seq : Int
    , entity : String
    , entityId : String
    , action : String
    , summary : String
    , actor : String
    , at : String
    }


{-| Decodes one `ChangeEvent` from `klar-go`'s `GET /api/changes` feed.
-}
changeEventDecoder : Decoder ChangeEvent
changeEventDecoder =
    Decode.map7 ChangeEvent
        (Decode.field "seq" Decode.int)
        (Decode.field "entity" Decode.string)
        (Decode.field "entityId" Decode.string)
        (Decode.field "action" Decode.string)
        (Decode.oneOf [ Decode.field "summary" Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "actor" Decode.string, Decode.succeed "" ])
        (Decode.field "at" Decode.string)


{-| Notification inbox envelope returned by `klar-go`'s `GET /api/notifications`.
-}
type alias Notifications =
    { items : List Notification
    , unreadCount : Int
    }


{-| Decodes the full `GET /api/notifications` inbox response `{ items, unreadCount }`.
-}
notificationsDecoder : Decoder Notifications
notificationsDecoder =
    Decode.map2 Notifications
        (itemsDecoder notificationDecoder)
        (Decode.oneOf [ Decode.field "unreadCount" Decode.int, Decode.succeed 0 ])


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


{-| Decodes a notification item from `klar-go`'s notifications service, normalizing
empty or missing `readAt` timestamps to `Nothing`.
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
        (Decode.oneOf
            [ Decode.field "readAt"
                (Decode.nullable Decode.string
                    |> Decode.map (Maybe.andThen (\s -> nonEmptyMaybe (Just s)))
                )
            , Decode.succeed Nothing
            ]
        )
        (Decode.field "createdAt" Decode.string)
