module Api exposing
    ( Failure
    , Keys
    , changedMeanwhile
    , fieldMessage
    , fieldUnder
    , fingerprint
    , initKeys
    , listUrl
    , request
    , secretLost
    , settleKey
    , takeKey
    , toProblem
    , toSubmission
    )

{-| The HTTP boundary: the one place that sends requests, with an Idempotency-Key on every
change and the Accept-Language of the person, and that maps every transport failure to a
`Failure` once. The types and decoders of each area live in `Api.<Area>`; no domain types here.
-}

import Dict exposing (Dict)
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Form.Submission as Submission
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import Url.Builder



-- FAILURE


{-| What went wrong: the server's own error body when there is one. Status 0 is no network,
-1 a timeout, 200 with code `decode` an answer the decoder refused. `current` is what the server
sends with a 409: the record as it is now, or what to do instead.
-}
type alias Failure =
    { status : Int
    , code : String
    , message : String
    , fields : Dict String String
    , current : Maybe Encode.Value
    }


{-| The record as it is now, when the server refused a save because someone else saved the record first.
-}
changedMeanwhile : Decoder a -> Failure -> Maybe a
changedMeanwhile decoder failure =
    if failure.status == 409 && failure.code == "conflict" then
        failure.current |> Maybe.andThen (Decode.decodeValue decoder >> Result.toMaybe)

    else
        Nothing


fieldMessage : String -> Failure -> Maybe String
fieldMessage name failure =
    Dict.get name failure.fields


{-| What the server says about a field, or about the first of its parts that is wrong: a field with several values
is refused as `variations.2.key`, and stands in the form as one box.
-}
fieldUnder : String -> Dict String String -> Maybe String
fieldUnder name fields =
    case Dict.get name fields of
        Just message ->
            Just message

        Nothing ->
            Dict.filter (\key _ -> String.startsWith (name ++ ".") key) fields |> Dict.values |> List.head


{-| A list of plain values is one field in a form (the addresses of a key), and the server names the value that is wrong:
`ipAllowlist.0` is the field `ipAllowlist`. The fields of a row (`invitations.0.email`) keep their names.
-}
fieldOfValue : String -> String
fieldOfValue field =
    case String.split "." field of
        [ name, index ] ->
            if String.toInt index == Nothing then
                field

            else
                name

        _ ->
            field


{-| The 422 of a form becomes the Klar submission error with the server's field names (a 422
without fields is one message on the form); every other failure is a transport problem.
-}
toSubmission : Failure -> Submission.Error
toSubmission failure =
    if failure.status == 422 && Dict.isEmpty failure.fields then
        Submission.Rejected [ { field = "", message = failure.message } ]

    else if failure.status == 422 then
        Submission.Rejected
            (failure.fields
                |> Dict.foldr (\field -> Dict.insert (fieldOfValue field)) Dict.empty
                |> Dict.toList
                |> List.map (\( field, message ) -> { field = field, message = message })
            )

    else
        Submission.Failed (toProblem failure)


{-| The Klar problem for a failure, once, at the boundary.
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
            Remote.problem kind
                |> (if failure.status >= 400 && failure.status < 500 then
                        -- the message says it; the server's code is a word for programs
                        identity

                    else
                        Remote.withCode failure.code
                   )
    in
    if String.isEmpty failure.message then
        problem

    else
        Remote.withDetail failure.message problem


{-| The answer of a write whose answer holds a secret, with these words for the 409 `alreadyDone`: an
earlier press did the work, but its answer (the only one with the secret) never arrived.
-}
secretLost : String -> Result Failure a -> Result Failure a
secretLost words =
    Result.mapError
        (\failure ->
            if failure.code == "alreadyDone" then
                { failure | message = words }

            else
                failure
        )



-- IDEMPOTENCY KEYS


{-| The key of a page's write that has not been answered yet (a lost answer), which a retry sends
again. A page keeps no seed and no counter of its own: a page that is opened again starts from
`initKeys`, and a counter that starts over would send the key of an earlier write.
-}
type alias Keys =
    { pending : Maybe String }


initKeys : Keys
initKeys =
    { pending = Nothing }


{-| The key of the next write: the one whose answer was lost, or a new one from `Context.keySeed`,
which is another text for every message. `request` adds what the write says to the key, so
a different write after a lost answer is not taken for the first one.
-}
takeKey : String -> Keys -> ( String, Keys )
takeKey seed keys =
    let
        key =
            Maybe.withDefault ("console-" ++ seed) keys.pending
    in
    ( key, { keys | pending = Just key } )


{-| What a write says, as a short text for its key: the same method, address and body give the
same text.
-}
fingerprint : String -> String -> Maybe Encode.Value -> String
fingerprint method path body =
    (method ++ " " ++ path ++ " " ++ Maybe.withDefault "" (Maybe.map (Encode.encode 0) body))
        |> String.foldl (\char hash -> modBy 2147483647 (hash * 31 + Char.toCode char)) 7
        |> String.fromInt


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


{-| The address of one page of a server list, from the list's own request and the page's
own filters (name and value; an empty value is left out). Column ids are the server's sort keys.
-}
listUrl : String -> List ( String, String ) -> ServerList.Request -> String
listUrl path filters r =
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


{-| One request. A change (anything but GET) carries the Idempotency-Key the caller made, with the
fingerprint of the write. The server
takes a POST or PUT only as `application/json`, so one without a body sends an empty object.
-}
request :
    { locale : Locale
    , method : String
    , path : String
    , key : String
    , body : Maybe Encode.Value
    , decoder : Decoder a
    , toMsg : Result Failure a -> msg
    }
    -> Cmd msg
request config =
    Http.request
        { method = config.method
        , headers =
            Http.header "Accept-Language" (Locale.toCode config.locale)
                :: (if config.method == "GET" then
                        []

                    else
                        [ Http.header "Idempotency-Key" (config.key ++ "-" ++ fingerprint config.method config.path config.body) ]
                   )
        , url = config.path
        , body =
            case config.body of
                Just value ->
                    Http.jsonBody value

                Nothing ->
                    if config.method == "GET" || config.method == "DELETE" then
                        Http.emptyBody

                    else
                        Http.jsonBody (Encode.object [])
        , expect = Http.expectStringResponse config.toMsg (resolve config.locale config.decoder)
        , timeout = Just 20000
        , tracker = Nothing
        }


resolve : Locale -> Decoder a -> Http.Response String -> Result Failure a
resolve locale decoder response =
    case response of
        Http.BadUrl_ url ->
            Err { status = 0, code = "badUrl", message = url, fields = Dict.empty, current = Nothing }

        Http.Timeout_ ->
            Err { status = -1, code = "timeout", message = "", fields = Dict.empty, current = Nothing }

        Http.NetworkError_ ->
            Err { status = 0, code = "network", message = "", fields = Dict.empty, current = Nothing }

        Http.BadStatus_ metadata body ->
            Err (plainRefusal locale (failureFrom metadata.statusCode body))

        Http.GoodStatus_ _ body ->
            Decode.decodeString decoder body
                |> Result.mapError (\e -> { status = 200, code = "decode", message = Decode.errorToString e, fields = Dict.empty, current = Nothing })


{-| The server's refusal names the permission by its code (`flag.write`), which says nothing to the
reader.
-}
plainRefusal : Locale -> Failure -> Failure
plainRefusal locale failure =
    if failure.code == "forbidden" then
        { failure | message = Locale.pick locale { nb = "Rollen din har ikke tilgang til dette.", en = "Your role may not do this." } }

    else
        failure


failureFrom : Int -> String -> Failure
failureFrom status body =
    Decode.decodeString
        (Decode.map4 (\code message fields current -> { status = status, code = code, message = message, fields = fields, current = current })
            (Decode.field "code" Decode.string)
            (Decode.field "message" Decode.string)
            (Decode.oneOf [ Decode.field "fields" (Decode.dict Decode.string), Decode.succeed Dict.empty ])
            (Decode.maybe (Decode.field "current" Decode.value))
        )
        body
        |> Result.withDefault { status = status, code = "http", message = "", fields = Dict.empty, current = Nothing }
