module Api exposing (Actor, DemoUser, Failure, User, actorDecoder, change, command, demoUsersDecoder, endsSession, failureProblem, get, listUrl, message, post, request, scoped, scrollUrl, toSubmission, upload, userDecoder)

{-| Transport: the scoped paths, the Idempotency-Key of a change, `Failure` and its problem. The record,
action and detail types live in `Api.Records`.
-}

import Copy.Failure
import Dict exposing (Dict)
import File exposing (File)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Table as Table
import Url.Builder
import Zone


type alias Actor =
    { id : String, name : String, role : String, org : String, scope : String }


{-| The session answer: the actor, and what the client needs to draw itself (the permission
names, the saved preferences as they came, whether the person ever chose a language, the zone, whether this is a demo server).
-}
type alias User =
    { actor : Actor
    , email : String
    , title : String
    , permissions : List String
    , preferences : D.Value
    , languageChosen : Bool
    , zone : Zone.Data
    , demo : Bool
    }


userDecoder : Decoder User
userDecoder =
    D.map8 User
        actorDecoder
        (D.field "email" D.string)
        (D.field "title" D.string)
        (D.field "permissions" (D.list D.string))
        (D.field "preferences" D.value)
        (D.field "languageChosen" D.bool)
        (D.field "zone" Zone.decoder)
        (D.oneOf [ D.field "demo" D.bool, D.succeed False ])


{-| A refused write as the form's submission error: a 422 with fields lands on the fields,
everything else (a 409 included) is a problem of the whole form.
-}
toSubmission : Locale -> Failure -> Submission.Error
toSubmission locale failure =
    if Dict.isEmpty failure.fields then
        Submission.Failed (failureProblem { failure | message = message locale failure })

    else
        Submission.Rejected (Dict.toList failure.fields |> List.map (\( field, problem ) -> { field = field, message = problem }))


{-| The request address of a kind's list for the table's query: q, sort, dir, page
and page size. The server's `pageSize` is the table's `pageSize`; this is the one place of the
mapping.
-}
listUrl : String -> Table.Query -> String
listUrl kind query =
    let
        ( sort, direction ) =
            List.head query.sort |> Maybe.withDefault ( Table.columnId "title", Table.Ascending )
    in
    Url.Builder.relative [ kind ]
        [ Url.Builder.string "q" query.search
        , Url.Builder.string "sort" (Table.columnName sort)
        , Url.Builder.string "dir"
            (if direction == Table.Ascending then
                "asc"

             else
                "desc"
            )
        , Url.Builder.int "page" query.page
        , Url.Builder.int "pageSize" query.pageSize
        ]


{-| The address of a scrolling list (the stock ledger): a block as "offset" and "limit", the names
of scrollParams in server/list.go. This and that are the only two places they are written.
-}
scrollUrl : String -> { offset : Int, limit : Int, search : String } -> String
scrollUrl path block =
    Url.Builder.relative [ path ]
        [ Url.Builder.int "offset" block.offset
        , Url.Builder.int "limit" block.limit
        , Url.Builder.string "q" block.search
        ]


type alias DemoUser =
    { name : String, email : String, role : String, title : String, organisation : String }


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


{-| The path under `/api/v1/` for the signed-in person: `scope/{org}/{actor}/...`. The
session path and every path before sign-in stay unscoped.
-}
scoped : Maybe Actor -> String -> String
scoped actor path =
    if path == "session" then
        path

    else
        case actor of
            Just current ->
                "scope/" ++ current.org ++ "/" ++ current.id ++ "/" ++ path

            Nothing ->
                path


get : String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
get path decoder toMsg =
    request "GET" path Nothing decoder toMsg


{-| Sign-in and the switch of the demo user. The server does not know the person yet, so the
request says which language the app is in; every other answer follows the saved preference.
-}
post : Locale -> String -> E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
post locale path body decoder toMsg =
    sendWith [ Http.header "Accept-Language" (Locale.toCode locale) ] "POST" path (Http.jsonBody body) decoder toMsg


request : String -> String -> Maybe E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
request method path body decoder toMsg =
    send method path (Maybe.map Http.jsonBody body |> Maybe.withDefault Http.emptyBody) decoder toMsg


{-| A business command: its id is also the Idempotency-Key, so a retry after a lost reply gets
the first answer back and changes nothing.
-}
command : String -> String -> E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
command key path body decoder toMsg =
    sendWith [ Http.header "Idempotency-Key" key ] "POST" path (Http.jsonBody body) decoder toMsg


{-| Any other change (PUT, POST, DELETE): the server needs an Idempotency-Key, new for every
change the person makes.
-}
change : String -> String -> String -> Maybe E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
change key method path body decoder toMsg =
    sendWith [ Http.header "Idempotency-Key" key ] method path (Maybe.map Http.jsonBody body |> Maybe.withDefault Http.emptyBody) decoder toMsg


{-| A staged upload: its uploadID is also the Idempotency-Key.
-}
upload : String -> String -> Int -> File -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
upload path uploadID revision file decoder toMsg =
    sendWith [ Http.header "Idempotency-Key" uploadID ] "POST" path (Http.multipartBody [ Http.stringPart "uploadID" uploadID, Http.stringPart "revision" (String.fromInt revision), Http.filePart "file" file ]) decoder toMsg


send : String -> String -> Http.Body -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
send =
    sendWith []


sendWith : List Http.Header -> String -> String -> Http.Body -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
sendWith headers method path body decoder toMsg =
    Http.request
        { method = method
        , headers = headers
        , url = "/api/v1/" ++ path
        , body = body
        , expect =
            Http.expectStringResponse toMsg
                (\response ->
                    case response of
                        Http.GoodStatus_ _ raw ->
                            D.decodeString decoder raw |> Result.mapError (\_ -> Failure 0 "decode" "" Dict.empty)

                        Http.BadStatus_ metadata raw ->
                            D.decodeString (D.map3 (Failure metadata.statusCode) (D.field "code" D.string) (D.field "message" D.string) (D.field "fields" (D.dict D.string))) raw
                                |> Result.withDefault (Failure metadata.statusCode "server" "" Dict.empty)
                                |> Err

                        Http.Timeout_ ->
                            Err (Failure 0 "timeout" "" Dict.empty)

                        Http.NetworkError_ ->
                            Err (Failure 0 "network" "" Dict.empty)

                        Http.BadUrl_ _ ->
                            Err (Failure 0 "url" "" Dict.empty)
                )
        , timeout = Just 30000
        , tracker = Nothing
        }


{-| Whether the answer says that the session is over: nobody is signed in, or the person's access to the
workspace was taken away or changed. Any other 403 refuses one request, and the person stays.
-}
endsSession : Failure -> Bool
endsSession failure =
    failure.status == 401 || (failure.status == 403 && List.member failure.code [ "revoked", "sessionChanged" ])


{-| The failure for a page. The code is for programs, so it is not shown.
-}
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
        |> (if failure.message == "" then
                identity

            else
                Remote.withDetail failure.message
           )


{-| What a person reads about a failure: the server's own message in their language, or, when no
answer came (or none that could be read), what that means for a change they sent.
-}
message : Locale -> Failure -> String
message locale failure =
    if failure.message == "" then
        Copy.Failure.unanswered locale failure.code

    else
        failure.message
