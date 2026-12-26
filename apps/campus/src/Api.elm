module Api exposing
    ( Failure
    , Keys
    , current
    , exportUrl
    , fieldMessage
    , get
    , initKeys
    , listUrlWith
    , putPreferences
    , reason
    , request
    , settleKey
    , signOut
    , submissionError
    , takeKey
    , toProblem
    )

{-| The HTTP boundary: one place that sends requests, with an Idempotency-Key on every
change, and maps every transport failure to a `Failure` once. The types and decoders of each
area live in `Api.<Area>`.
-}

import Dict exposing (Dict)
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Form.Submission as Submission
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import Url.Builder


{-| What went wrong: the server's own error body when there is one. Status 0 is a lost
connection and -1 a timeout.
-}
type alias Failure =
    { status : Int
    , code : String
    , message : String
    , fields : Dict String String
    , body : Encode.Value
    }


fieldMessage : String -> Failure -> Maybe String
fieldMessage name failure =
    Dict.get name failure.fields


{-| The record as it is now, which the server sends with the refusal of a late save (409 `conflict`).
-}
current : Decoder a -> Failure -> Maybe a
current decoder failure =
    if failure.status == 409 && failure.code == "conflict" then
        Decode.decodeValue (Decode.field "current" decoder) failure.body |> Result.toMaybe

    else
        Nothing


{-| A 422 is the server's field messages (`guardians.1.email`); everything else a failed save.
-}
submissionError : Failure -> Submission.Error
submissionError failure =
    if failure.status == 422 then
        Submission.Rejected (failure.fields |> Dict.toList |> List.map (\( field, message ) -> { field = field, message = message }))

    else
        Submission.Failed (toProblem failure)



-- IDEMPOTENCY KEYS


{-| The keys of one page: a seed unique to the page, a counter, and the key of a write that has
not been answered yet, which a retry sends again.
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
                    "campus-" ++ keys.seed ++ "-" ++ String.fromInt keys.counter
            in
            ( key, { keys | counter = keys.counter + 1, pending = Just key } )


{-| Any answer settles the key; a lost answer keeps it, so the retry is the same write.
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


{-| The address of one page of a server list: the list's own request with its page parameters, and what
the page says beside them (name and value; an empty value is left out). Column ids are the server's sort keys.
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
            ++ (filters ++ r.params |> List.filter (\( _, value ) -> value /= "") |> List.map (\( name, value ) -> Url.Builder.string name value))
        )


{-| The CSV of everything the list matches: the list's own address without the paging.
-}
exportUrl : String -> List ( String, String ) -> Table.Query -> String
exportUrl path filters query =
    let
        sort =
            case query.sort of
                ( column, direction ) :: _ ->
                    [ ( "sort", Table.columnName column )
                    , ( "dir"
                      , if direction == Table.Descending then
                            "desc"

                        else
                            "asc"
                      )
                    ]

                [] ->
                    []

        search =
            if String.isEmpty (String.trim query.search) then
                []

            else
                [ ( "q", String.trim query.search ) ]
    in
    Url.Builder.absolute [ "api", path ]
        ((sort ++ search ++ filters)
            |> List.filter (\( _, value ) -> value /= "")
            |> List.map (\( name, value ) -> Url.Builder.string name value)
        )



-- TRANSPORT


get : String -> String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
get language path decoder toMsg =
    request { language = language, method = "GET", path = path, key = "", body = Nothing, decoder = decoder, toMsg = toMsg }


{-| One request. A change (anything but GET) carries the Idempotency-Key the caller made.
The locale code in `language` is sent as `Accept-Language`, so the server answers in it.
-}
request :
    { language : String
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
            Http.header "Accept-Language" config.language
                :: (if config.method == "GET" then
                        []

                    else
                        [ Http.header "Idempotency-Key" config.key ]
                   )
        , url = config.path
        , body = config.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectStringResponse config.toMsg (resolve config.decoder)
        , timeout = Just 20000
        , tracker = Nothing
        }


{-| Ends the session; the answer carries nothing.
-}
signOut : String -> String -> (Result Failure () -> msg) -> Cmd msg
signOut language key toMsg =
    request { language = language, method = "DELETE", path = "/api/session", key = key, body = Just (Encode.object []), decoder = Decode.succeed (), toMsg = toMsg }


{-| Keeps the person's preferences (the encoded settings) on the server.
-}
putPreferences : String -> String -> Encode.Value -> (Result Failure () -> msg) -> Cmd msg
putPreferences language key body toMsg =
    request { language = language, method = "PUT", path = "/api/preferences", key = key, body = Just body, decoder = Decode.succeed (), toMsg = toMsg }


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


failureFrom : Int -> String -> Failure
failureFrom status body =
    Decode.decodeString
        (Decode.map4 (\code message fields raw -> { status = status, code = code, message = message, fields = fields, body = raw })
            (Decode.field "code" Decode.string)
            (Decode.field "message" Decode.string)
            (Decode.oneOf [ Decode.field "fields" (Decode.dict Decode.string), Decode.succeed Dict.empty ])
            Decode.value
        )
        body
        |> Result.withDefault { status = status, code = "http", message = "", fields = Dict.empty, body = Encode.null }


{-| What the server says is wrong. The message of a 422 only says that some fields need attention, so where the
fields are not on the screen (a dialog, a toast, an alert) their messages are the reason.
-}
words : Failure -> String
words failure =
    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
        Dict.values failure.fields
            |> List.foldl
                (\message seen ->
                    if List.member message seen then
                        seen

                    else
                        seen ++ [ message ]
                )
                []
            |> List.take 3
            |> String.join " "

    else
        failure.message


{-| The reason of a refusal as one text, for an alert or a toast. It is never empty: a lost connection says so.
-}
reason : Locale -> Failure -> String
reason locale failure =
    let
        problem =
            toProblem failure
    in
    Remote.detail locale problem |> Maybe.withDefault (Remote.title locale problem)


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
            Remote.problem kind |> Remote.withBody failure.body
    in
    if String.isEmpty (words failure) then
        Remote.withCode failure.code problem

    else
        -- the server says it in words, so the page does not show the code as well
        Remote.withDetail (words failure) problem
