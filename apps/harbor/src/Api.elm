module Api exposing (Action, Actor, DemoUser, Detail, Failure, Field, Outcome, Page, Record, Section, Workspace, actionDecoder, actorDecoder, demoUsersDecoder, detailDecoder, failureProblem, get, outcomeDecoder, pageDecoder, post, request, stringData, upload, workspaceDecoder)

import Dict exposing (Dict)
import File exposing (File)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Remote as Remote


type alias Actor =
    { id : String, name : String, role : String, org : String, scope : String }


type alias DemoUser =
    { name : String, email : String, role : String, title : String, organisation : String }


type alias Record =
    { id : String, kind : String, title : String, status : String, revision : Int, parent : String, customer : String, updated : String, data : Dict String D.Value }


type alias Field =
    { key : String, label : String, hint : String, value : String, required : Bool, multiline : Bool, options : List { value : String, label : String } }


type alias Action =
    { id : String, label : String, description : String, fields : List Field }


type alias Page =
    { rows : List Record, total : Int, snapshot : String, create : Maybe Action }


type alias Workspace =
    { actor : Actor, counts : Dict String Int, snapshot : String }


type alias Section =
    { title : String, columns : List String, rows : List (List String) }


type alias Detail =
    { record : Record
    , actions : List Action
    , related : List Record
    , history : List { actor : String, action : String, at : String, summary : String, revision : Int, command : String }
    , facts : List { label : String, value : String }
    , sections : List Section
    }


type alias Outcome =
    { record : String, kind : String, revision : Int, message : String, command : String }


type alias Failure =
    { status : Int, code : String, message : String, fields : Dict String String }


actorDecoder : Decoder Actor
actorDecoder =
    D.map5 Actor (D.field "id" D.string) (D.field "name" D.string) (D.field "role" D.string) (D.field "org" D.string) (D.field "scope" D.string)


demoUsersDecoder : Decoder (List DemoUser)
demoUsersDecoder =
    D.field "users"
        (D.list
            (D.map5 DemoUser
                (D.field "name" D.string)
                (D.field "email" D.string)
                (D.field "role" D.string)
                (D.field "title" D.string)
                (D.field "organisation" D.string)
            )
        )


recordDecoder : Decoder Record
recordDecoder =
    D.map8 (\id kind title status revision parent customer updated -> Record id kind title status revision parent customer updated Dict.empty)
        (D.field "id" D.string)
        (D.field "kind" D.string)
        (D.field "title" D.string)
        (D.field "status" D.string)
        (D.field "revision" D.int)
        (D.field "parent" D.string)
        (D.field "customer" D.string)
        (D.field "updated" D.string)
        |> D.andThen (\r -> D.map (\data -> { r | data = data }) (D.field "data" (D.dict D.value)))


fieldDecoder : Decoder Field
fieldDecoder =
    D.map7 Field
        (D.field "key" D.string)
        (D.field "label" D.string)
        (D.field "hint" D.string)
        (D.field "value" D.string)
        (D.field "required" D.bool)
        (D.field "multiline" D.bool)
        (D.field "options" (D.list (D.map2 (\value label -> { value = value, label = label }) (D.field "value" D.string) (D.field "label" D.string))))


actionDecoder : Decoder Action
actionDecoder =
    D.map4 Action (D.field "id" D.string) (D.field "label" D.string) (D.field "description" D.string) (D.field "fields" (D.list fieldDecoder))


pageDecoder : Decoder Page
pageDecoder =
    D.map4 Page (D.field "rows" (D.list recordDecoder)) (D.field "total" D.int) (D.field "snapshot" D.string) (D.field "create" (D.nullable actionDecoder))


workspaceDecoder : Decoder Workspace
workspaceDecoder =
    D.map3 Workspace (D.field "actor" actorDecoder) (D.field "counts" (D.dict D.int)) (D.field "snapshot" D.string)


detailDecoder : Decoder Detail
detailDecoder =
    D.map6 Detail
        (D.field "record" recordDecoder)
        (D.field "actions" (D.list actionDecoder))
        (D.field "related" (D.list recordDecoder))
        (D.field "history"
            (D.list
                (D.map6 (\actor action at summary revision command -> { actor = actor, action = action, at = at, summary = summary, revision = revision, command = command })
                    (D.field "actor" D.string)
                    (D.field "action" D.string)
                    (D.field "at" D.string)
                    (D.field "summary" D.string)
                    (D.field "revision" D.int)
                    (D.field "command" D.string)
                )
            )
        )
        (D.field "facts" (D.list (D.map2 (\label value -> { label = label, value = value }) (D.field "label" D.string) (D.field "value" D.string))))
        (D.field "sections" (D.list (D.map3 Section (D.field "title" D.string) (D.field "columns" (D.list D.string)) (D.field "rows" (D.list (D.list D.string))))))


outcomeDecoder : Decoder Outcome
outcomeDecoder =
    D.map5 Outcome (D.field "record" D.string) (D.field "kind" D.string) (D.field "revision" D.int) (D.field "message" D.string) (D.field "command" D.string)


stringData : String -> Record -> String
stringData key record =
    Dict.get key record.data |> Maybe.andThen (D.decodeValue D.string >> Result.toMaybe) |> Maybe.withDefault ""


get : String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
get path decoder toMsg =
    request "GET" path Nothing decoder toMsg


post : String -> E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
post path body decoder toMsg =
    request "POST" path (Just body) decoder toMsg


request : String -> String -> Maybe E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
request method path body decoder toMsg =
    send method path (Maybe.map Http.jsonBody body |> Maybe.withDefault Http.emptyBody) decoder toMsg


upload : String -> String -> Int -> File -> (Result Failure Outcome -> msg) -> Cmd msg
upload path uploadID revision file toMsg =
    send "POST" path (Http.multipartBody [ Http.stringPart "uploadID" uploadID, Http.stringPart "revision" (String.fromInt revision), Http.filePart "file" file ]) outcomeDecoder toMsg


send : String -> String -> Http.Body -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
send method path body decoder toMsg =
    Http.request
        { method = method
        , headers = [ Http.header "X-Harbor-Request" "1" ]
        , url = "/api/v1/" ++ path
        , body = body
        , expect =
            Http.expectStringResponse toMsg
                (\response ->
                    case response of
                        Http.GoodStatus_ _ raw ->
                            D.decodeString decoder raw |> Result.mapError (\_ -> Failure 0 "decode" "The server reply could not be read. Reconcile a submitted command before repeating it." Dict.empty)

                        Http.BadStatus_ metadata raw ->
                            D.decodeString (D.map3 (Failure metadata.statusCode) (D.field "code" D.string) (D.field "message" D.string) (D.field "fields" (D.dict D.string))) raw
                                |> Result.withDefault (Failure metadata.statusCode "server" "The server could not complete this request." Dict.empty)
                                |> Err

                        Http.Timeout_ ->
                            Err (Failure 0 "timeout" "The reply timed out. A submitted command may already have committed. Check its outcome." Dict.empty)

                        Http.NetworkError_ ->
                            Err (Failure 0 "network" "The connection was interrupted. A submitted command may already have committed. Check its outcome." Dict.empty)

                        Http.BadUrl_ _ ->
                            Err (Failure 0 "url" "The request address was invalid." Dict.empty)
                )
        , timeout = Just 30000
        , tracker = Nothing
        }


failureProblem : Failure -> Remote.Problem
failureProblem failure =
    Remote.problem
        (case failure.status of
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

            0 ->
                Remote.network

            _ ->
                Remote.server
        )
        |> Remote.withCode failure.code
        |> Remote.withDetail failure.message
