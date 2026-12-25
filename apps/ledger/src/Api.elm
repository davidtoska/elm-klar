module Api exposing
    ( Failure
    , Keys
    , currencies
    , current
    , explain
    , failureFrom
    , fieldMessage
    , initKeys
    , listUrl
    , listUrlWith
    , request
    , requestIn
    , settleKey
    , submissionError
    , takeKey
    , toProblem
    , upload
    , vatRates
    )

{-| The HTTP boundary: one place that sends requests, with an Idempotency-Key on every
change, and maps every transport failure to a `Failure` once. The types and decoders of each area live in `Api.Accounts`, `Api.Journal`, `Api.Customers`,
`Api.Invoices`, `Api.Session`, `Api.Reports` and `Api.Json`.
-}

import Copy
import Dict exposing (Dict)
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Form.Submission as Submission
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import Set
import Url.Builder



-- FAILURE


{-| What went wrong: the server's own error body when there is one.
-}
type alias Failure =
    { status : Int
    , code : String
    , message : String
    , fields : Dict String String
    , body : Decode.Value
    }


currencies : List String
currencies =
    [ "NOK", "EUR", "USD", "SEK", "GBP", "DKK" ]


vatRates : List Int
vatRates =
    [ 0, 1200, 1500, 2500 ]


fieldMessage : String -> Failure -> Maybe String
fieldMessage name failure =
    Dict.get name failure.fields


{-| The sentence for a failure that is shown on its own, outside a form: the server's message, or
what happened when there was none. The code never reaches the screen.
-}
explain : Locale -> Failure -> String
explain locale failure =
    if failure.code == "network" || failure.code == "timeout" then
        Copy.noAnswer locale

    else if String.isEmpty failure.message || failure.code == "decode" || failure.code == "badUrl" then
        Copy.wentWrong locale

    else
        failure.message


{-| The 422 of a form becomes the Klar submission error with the server's field names; every
other failure is a transport problem.
-}
submissionError : Failure -> Submission.Error
submissionError failure =
    if failure.status == 422 then
        Submission.Rejected
            (failure.fields
                |> Dict.toList
                |> List.map (\( field, message ) -> { field = field, message = message })
            )

    else
        Submission.Failed (toProblem failure)



-- IDEMPOTENCY KEYS


{-| The keys of one page: a seed that is unique to the page, a counter, and the key of a write
that has not been answered yet (a network failure or a timeout), which a retry sends again.
-}
type alias Keys =
    { seed : String, counter : Int, pending : Maybe String }


initKeys : String -> Keys
initKeys seed =
    { seed = seed, counter = 0, pending = Nothing }


takeKey : Keys -> ( String, Keys )
takeKey keys =
    case keys.pending of
        Just key ->
            ( key, keys )

        Nothing ->
            let
                key =
                    "ledger-" ++ keys.seed ++ "-" ++ String.fromInt keys.counter
            in
            ( key, { keys | counter = keys.counter + 1, pending = Just key } )


{-| Any answer from the server settles the key; a lost answer keeps it, so that the retry is the same write.
-}
settleKey : Result Failure a -> Keys -> Keys
settleKey result keys =
    case result of
        Err failure ->
            if failure.status <= 0 then
                keys

            else
                { keys | pending = Nothing }

        Ok _ ->
            { keys | pending = Nothing }



-- LISTS


{-| The address of one page of a server list, from the list's own request.
-}
listUrl : String -> ServerList.Request -> String
listUrl path r =
    listUrlWith path [] r


{-| The same with the page's own filters (name and value; an empty value is left out).
-}
listUrlWith : String -> List ( String, String ) -> ServerList.Request -> String
listUrlWith path filters r =
    let
        sort =
            case r.query.sort of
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

        search =
            if String.isEmpty (String.trim r.query.search) then
                []

            else
                [ Url.Builder.string "q" (String.trim r.query.search) ]
    in
    Url.Builder.absolute [ "api", path ]
        ([ Url.Builder.int "page" r.query.page, Url.Builder.int "pageSize" r.query.pageSize ]
            ++ sort
            ++ search
            ++ (filters |> List.filter (\( _, value ) -> value /= "") |> List.map (\( name, value ) -> Url.Builder.string name value))
        )



-- TRANSPORT


{-| One request. A change (anything but GET) carries the Idempotency-Key the caller made.
It goes without `Accept-Language`, so the server answers in the browser's language; a
change the person makes goes through `requestIn`.
-}
request :
    { method : String
    , path : String
    , key : String
    , body : Maybe Encode.Value
    , decoder : Decoder a
    , toMsg : Result Failure a -> msg
    }
    -> Cmd msg
request =
    transport []


{-| One file upload: `multipart/form-data`, the Idempotency-Key of the file (a retry sends the same
one, so the same file is stored once), the language of the settings and a tracker for progress
and for cancelling (`Http.track`, `Http.cancel`).
-}
upload :
    Locale
    ->
        { path : String
        , key : String
        , parts : List Http.Part
        , tracker : String
        , decoder : Decoder a
        , toMsg : Result Failure a -> msg
        }
    -> Cmd msg
upload locale config =
    Http.request
        { method = "POST"
        , headers = [ Http.header "Accept-Language" (Locale.toCode locale), Http.header "Idempotency-Key" config.key ]
        , url = config.path
        , body = Http.multipartBody config.parts
        , expect = Http.expectStringResponse config.toMsg (resolve config.decoder)
        , timeout = Just 60000
        , tracker = Just config.tracker
        }


{-| The same in the language of the settings: `Accept-Language` is the locale's code, so a
422 or 409 the server writes (COMMON 1.13) comes back in the language the screen shows.
-}
requestIn :
    Locale
    ->
        { method : String
        , path : String
        , key : String
        , body : Maybe Encode.Value
        , decoder : Decoder a
        , toMsg : Result Failure a -> msg
        }
    -> Cmd msg
requestIn locale =
    transport [ Http.header "Accept-Language" (Locale.toCode locale) ]


transport :
    List Http.Header
    ->
        { method : String
        , path : String
        , key : String
        , body : Maybe Encode.Value
        , decoder : Decoder a
        , toMsg : Result Failure a -> msg
        }
    -> Cmd msg
transport language config =
    Http.request
        { method = config.method
        , headers =
            language
                ++ (if config.method == "GET" then
                        []

                    else
                        [ Http.header "Idempotency-Key" config.key ]
                   )
        , url = config.path
        , body =
            case config.body of
                Just value ->
                    Http.jsonBody value

                Nothing ->
                    -- A write without a body still says it is JSON: the server answers 415 to
                    -- a change with no Content-Type (a DELETE, a sign-out).
                    if config.method == "GET" then
                        Http.emptyBody

                    else
                        Http.stringBody "application/json" ""
        , expect = Http.expectStringResponse config.toMsg (resolve config.decoder)
        , timeout = Just 20000
        , tracker = Nothing
        }


resolve : Decoder a -> Http.Response String -> Result Failure a
resolve decoder response =
    case response of
        Http.BadUrl_ url ->
            Err { status = 0, code = "badUrl", message = url, fields = Dict.empty, body = Encode.null }

        Http.Timeout_ ->
            Err { status = -1, code = "timeout", message = "", fields = Dict.empty, body = Encode.null }

        Http.NetworkError_ ->
            Err { status = 0, code = "network", message = "", fields = Dict.empty, body = Encode.null }

        Http.BadStatus_ metadata body ->
            Err (failureFrom metadata.statusCode body)

        Http.GoodStatus_ _ body ->
            Decode.decodeString decoder body
                |> Result.mapError (\e -> { status = 200, code = "decode", message = Decode.errorToString e, fields = Dict.empty, body = Encode.null })


{-| A refused field check has one general message ("Some fields need attention.") and the reasons
per field. A form shows the reasons at its fields; a button, a key or a dialog has none, so the
message is the reasons themselves.
-}
failureFrom : Int -> String -> Failure
failureFrom status body =
    let
        reasons code message fields =
            if code == "validation" && not (Dict.isEmpty fields) then
                Dict.values fields |> distinct |> String.join " "

            else
                message
    in
    Decode.decodeString
        (Decode.map4 (\code message fields value -> { status = status, code = code, message = reasons code message fields, fields = fields, body = value })
            (Decode.field "code" Decode.string)
            (Decode.field "message" Decode.string)
            (Decode.oneOf [ Decode.field "fields" (Decode.dict Decode.string), Decode.succeed Dict.empty ])
            Decode.value
        )
        body
        |> Result.withDefault { status = status, code = "http", message = "", fields = Dict.empty, body = Encode.null }


distinct : List String -> List String
distinct texts =
    List.foldl
        (\text ( seen, kept ) ->
            if Set.member text seen then
                ( seen, kept )

            else
                ( Set.insert text seen, text :: kept )
        )
        ( Set.empty, [] )
        texts
        |> Tuple.second
        |> List.reverse


{-| The record a 409 carries as `current`: what the server has now, so the screen needs no second request.
-}
current : Decoder a -> Failure -> Maybe a
current decoder failure =
    Remote.extension "current" decoder (toProblem failure)


{-| The Klar problem for a failure, once, at the boundary. It has no code: Klar shows a problem's
code to the reader, and the server's codes ("notYours") are for the program.
-}
toProblem : Failure -> Remote.Problem
toProblem failure =
    let
        kind =
            if failure.status == 0 then
                Remote.network

            else if failure.status == -1 then
                Remote.timeout

            else if failure.status == 401 then
                Remote.unauthorized

            else if failure.status == 403 then
                Remote.forbidden

            else if failure.status == 404 then
                Remote.notFound

            else if failure.status == 409 then
                Remote.conflict

            else if failure.status == 422 then
                Remote.validation

            else if failure.status == 429 then
                Remote.tooManyRequests

            else if failure.status >= 500 then
                Remote.server

            else
                Remote.unknown

        problem =
            Remote.problem kind |> Remote.withBody failure.body
    in
    if String.isEmpty failure.message then
        problem

    else
        Remote.withDetail failure.message problem
