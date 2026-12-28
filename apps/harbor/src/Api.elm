module Api exposing (Actor, DemoUser, User, actorDecoder, change, command, commandId, demoUsersDecoder, endsSession, get, listUrl, message, post, problem, repeatable, scoped, scrollUrl, tableUrl, toSubmission, upload, userDecoder)

{-| The scoped paths, the id of a command, and what a refusal means here. `Transport` sends, and `Klar.Api` reads
the answers. The record, action and detail types live in `Api.Records`.

A command of Harbor carries its id in the body too (the record keeps it, and `P/commands/{id}` finds its outcome), so
the ids are made here and not by `Klar.Api.Keys`. `Wish` says when a press is the same wish as the one before.

-}

import Copy.Failure
import Dict exposing (Dict)
import File exposing (File)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Form.Submission as Submission
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import Transport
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


{-| The address of one page of a kind's list: the page, the search, the sort and the set parameters.
-}
listUrl : String -> ServerList.Request -> String
listUrl kind request =
    Url.Builder.relative [ kind ] (KlarApi.listParams (\_ -> []) request)


{-| The same for the generic list, which is a plain table: by name
until the person sorts it.
-}
tableUrl : String -> Table.Query -> String
tableUrl kind query =
    Url.Builder.relative [ kind ]
        (Url.Builder.int "page" query.page
            :: Url.Builder.int "pageSize" query.pageSize
            :: KlarApi.queryParams
                (if List.isEmpty query.sort then
                    { query | sort = [ ( Table.columnId "title", Table.Ascending ) ] }

                 else
                    query
                )
        )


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


get : String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get path decoder toMsg =
    Transport.send (KlarApi.get path decoder) toMsg


{-| Sign-in and the switch of the demo user. The server does not know the person yet, so the
request says which language the app is in; every other answer follows the saved preference.
-}
post : Locale -> String -> E.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
post locale path body decoder toMsg =
    Transport.sendIn locale (KlarApi.query path body decoder) toMsg


{-| A business command: its id is also the Idempotency-Key, so the same command sent again after a lost
reply gets the first answer back and changes nothing. `parts` is the body without the id.
-}
command : String -> String -> List ( String, E.Value ) -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
command id path parts decoder toMsg =
    change id "POST" path (Just (E.object (( "id", E.string id ) :: parts))) decoder toMsg


{-| A command the person may press again. `key` names the wish (`Wish`), and what is sent is part of the id:
the server refuses an id it knows with another body, so what was corrected after a lost reply is a new command.
-}
repeatable : String -> String -> List ( String, E.Value ) -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
repeatable key path parts decoder toMsg =
    command (commandId key path parts) path parts decoder toMsg


commandId : String -> String -> List ( String, E.Value ) -> String
commandId key path parts =
    let
        step char sum =
            modBy 4294967291 (sum * 1000003 + Char.toCode char)
    in
    key ++ "-" ++ String.fromInt (String.foldl step 7 (path ++ "\n" ++ E.encode 0 (E.object parts)))


{-| Any other change (PUT, POST, DELETE): the server needs an Idempotency-Key, new for every
change the person makes.
-}
change : String -> String -> String -> Maybe E.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
change key method path body decoder toMsg =
    Transport.send { method = method, url = path, headers = [ ( "Idempotency-Key", key ) ], body = body, read = KlarApi.read decoder } toMsg


{-| A staged upload: its uploadID is also the Idempotency-Key.
-}
upload : String -> String -> Int -> File -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
upload path uploadID revision file decoder toMsg =
    Transport.upload { path = path, id = uploadID, revision = revision, file = file } (KlarApi.read decoder >> toMsg)


{-| Whether the answer says that the session is over: nobody is signed in, or the person's access to the
workspace was taken away or changed. Any other 403 refuses one request, and the person stays.
-}
endsSession : Remote.Problem -> Bool
endsSession failure =
    KlarApi.sessionEnded failure || (Remote.kind failure == Remote.forbidden && List.member (KlarApi.code failure) [ "revoked", "sessionChanged" ])


{-| A refusal the client words itself, as if the server had sent it.
-}
problem : Remote.Kind -> { code : String, message : String, fields : Dict String String } -> Remote.Problem
problem kind body =
    Remote.problem kind
        |> Remote.withBody (E.object [ ( "code", E.string body.code ), ( "message", E.string body.message ), ( "fields", E.dict identity E.string body.fields ) ])
        |> (if body.message == "" then
                identity

            else
                Remote.withDetail body.message
           )


{-| What a refused or unanswered command says in the form it was sent from. One that names no field stands by the
button, which keeps the focus, in Harbor's words: a lost answer may have been saved all the same.
-}
toSubmission : Locale -> Remote.Problem -> Submission.Error
toSubmission locale failure =
    if Dict.isEmpty (KlarApi.fields failure) then
        Submission.Failed (Remote.withDetail (message locale failure) failure)

    else
        KlarApi.submissionError failure


{-| What a person reads about a failure: the server's own message in their language, or, when no
answer came (or none that could be read), what that means for a change they sent.
-}
message : Locale -> Remote.Problem -> String
message locale failure =
    case Remote.extension "message" D.string failure |> Maybe.map String.trim of
        Just text ->
            if text == "" || Remote.kind failure == Remote.unknown then
                Copy.Failure.unanswered locale failure

            else
                text

        Nothing ->
            Copy.Failure.unanswered locale failure
