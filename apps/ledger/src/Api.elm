module Api exposing
    ( Account
    , EntryRow
    , Failure
    , Session
    , User
    , accountDecoder
    , answer
    , entryRowDecoder
    , fieldMessage
    , listUrl
    , request
    , sessionDecoder
    , toProblem
    )

{-| The HTTP boundary: one place that sends requests, with an Idempotency-Key on every
change, and maps every transport failure to a `Failure` once.
-}

import Dict exposing (Dict)
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import Url.Builder


type alias User =
    { id : Int, email : String, name : String, role : String }


type alias Session =
    { user : User, permissions : List String }


type alias Account =
    { id : Int
    , code : String
    , name : String
    , kind : String
    , parentName : String
    , postable : Bool
    , active : Bool
    , balance : Int
    }


type alias EntryRow =
    { id : Int
    , number : String
    , date : String
    , memo : String
    , currency : String
    , total : Int
    , baseTotal : Int
    , lines : Int
    , status : String
    , source : String
    , createdBy : String
    }


{-| What went wrong: the server's own error body when there is one.
-}
type alias Failure =
    { status : Int
    , code : String
    , message : String
    , fields : Dict String String
    }


fieldMessage : String -> Failure -> Maybe String
fieldMessage name failure =
    Dict.get name failure.fields


userDecoder : Decoder User
userDecoder =
    Decode.map4 User
        (Decode.field "id" Decode.int)
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "role" Decode.string)


sessionDecoder : Decoder Session
sessionDecoder =
    Decode.map2 Session
        (Decode.field "user" userDecoder)
        (Decode.field "permissions" (Decode.list Decode.string))


accountDecoder : Decoder Account
accountDecoder =
    Decode.map8 Account
        (Decode.field "id" Decode.int)
        (Decode.field "code" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "kind" Decode.string)
        (Decode.field "parentName" Decode.string)
        (Decode.field "postable" Decode.bool)
        (Decode.field "active" Decode.bool)
        (Decode.field "balance" Decode.int)


entryRowDecoder : Decoder EntryRow
entryRowDecoder =
    Decode.map8 EntryRow
        (Decode.field "id" Decode.int)
        (Decode.field "number" Decode.string)
        (Decode.field "date" Decode.string)
        (Decode.field "memo" Decode.string)
        (Decode.field "currency" Decode.string)
        (Decode.field "total" Decode.int)
        (Decode.field "baseTotal" Decode.int)
        (Decode.field "lines" Decode.int)
        |> Decode.andThen
            (\partial ->
                Decode.map3 (\status source createdBy -> partial status source createdBy)
                    (Decode.field "status" Decode.string)
                    (Decode.field "source" Decode.string)
                    (Decode.field "createdBy" Decode.string)
            )


{-| A server list answers `{ items, total, page, pageSize }`.
-}
answer : Decoder row -> Decoder (ServerList.Answer row)
answer rowDecoder =
    Decode.map2 (\rows total -> { rows = rows, total = Just total })
        (Decode.field "items" (Decode.list rowDecoder))
        (Decode.field "total" Decode.int)


{-| The address of one page of a server list, from the list's own request.
-}
listUrl : String -> ServerList.Request -> String
listUrl path r =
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
        ([ Url.Builder.int "page" r.query.page, Url.Builder.int "pageSize" r.query.pageSize ] ++ sort ++ search)


{-| One request. A change (anything but GET) carries the Idempotency-Key the caller made.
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
request config =
    Http.request
        { method = config.method
        , headers =
            if config.method == "GET" then
                []

            else
                [ Http.header "Idempotency-Key" config.key ]
        , url = config.path
        , body = config.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectStringResponse config.toMsg (resolve config.decoder)
        , timeout = Just 20000
        , tracker = Nothing
        }


resolve : Decoder a -> Http.Response String -> Result Failure a
resolve decoder response =
    case response of
        Http.BadUrl_ url ->
            Err { status = 0, code = "badUrl", message = url, fields = Dict.empty }

        Http.Timeout_ ->
            Err { status = -1, code = "timeout", message = "", fields = Dict.empty }

        Http.NetworkError_ ->
            Err { status = 0, code = "network", message = "", fields = Dict.empty }

        Http.BadStatus_ metadata body ->
            Err (failureFrom metadata.statusCode body)

        Http.GoodStatus_ _ body ->
            Decode.decodeString decoder body
                |> Result.mapError (\e -> { status = 200, code = "decode", message = Decode.errorToString e, fields = Dict.empty })


failureFrom : Int -> String -> Failure
failureFrom status body =
    Decode.decodeString
        (Decode.map3 (\code message fields -> { status = status, code = code, message = message, fields = fields })
            (Decode.field "code" Decode.string)
            (Decode.field "message" Decode.string)
            (Decode.oneOf [ Decode.field "fields" (Decode.dict Decode.string), Decode.succeed Dict.empty ])
        )
        body
        |> Result.withDefault { status = status, code = "http", message = "", fields = Dict.empty }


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
            Remote.problem kind |> Remote.withCode failure.code
    in
    if String.isEmpty failure.message then
        problem

    else
        Remote.withDetail failure.message problem
