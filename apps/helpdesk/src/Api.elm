module Api exposing
    ( Brief
    , Customer
    , Dashboard
    , DayCount
    , DemoUser
    , Detail
    , Failure
    , History
    , Macro
    , Message
    , Organisation
    , Page
    , QueueInfo
    , QueueLoad
    , Tag
    , Ticket
    , User
    , customer
    , dashboard
    , demoUsers
    , detail
    , empty
    , error
    , get
    , listUrl
    , macro
    , maybeMoment
    , moment
    , organisation
    , page
    , queue
    , session
    , tags
    , ticket
    , toProblem
    , toSubmission
    , user
    , users
    , write
    )

{-| The HTTP boundary: JSON decoders and the requests to the Go server.
Every failure becomes one `Failure`; a write always carries an `Idempotency-Key`.
-}

import Dict exposing (Dict)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Time
import Url.Builder as Builder


type alias User =
    { id : Int
    , email : String
    , name : String
    , role : String
    , language : String
    , theme : String
    , demo : Bool
    , permissions : List String
    }


{-| A user of the demo (`GET /api/demo-users`), for the sign-in buttons and the switch.
-}
type alias DemoUser =
    { name : String, email : String, role : String }


type alias Tag =
    { id : Int, name : String, color : String }


type alias Ticket =
    { id : Int
    , subject : String
    , status : String
    , priority : String
    , queueId : Int
    , queue : String
    , assigneeId : Maybe Int
    , assignee : Maybe String
    , customerId : Int
    , customer : String
    , orgId : Int
    , org : String
    , channel : String
    , tags : List Tag
    , createdAt : Time.Posix
    , updatedAt : Time.Posix
    , firstResponseDueAt : Time.Posix
    , resolutionDueAt : Time.Posix
    , firstRespondedAt : Maybe Time.Posix
    , resolvedAt : Maybe Time.Posix
    , version : Int
    , csat : Maybe Int
    , sla : String
    }


type alias Message =
    { id : Int, authorKind : String, authorName : String, internal : Bool, body : String, createdAt : Time.Posix }


type alias Customer =
    { id : Int, orgId : Int, org : String, name : String, email : String, phone : String, language : String, tickets : Int, open : Int }


type alias Brief =
    { id : Int, subject : String, status : String, createdAt : Time.Posix }


type alias History =
    { at : Time.Posix, actor : String, action : String, detail : String }


type alias Detail =
    { ticket : Ticket
    , messages : List Message
    , customer : Customer
    , related : List Brief
    , history : List History
    }


type alias Organisation =
    { id : Int, name : String, plan : String, domain : String, customers : Int, tickets : Int, open : Int }


type alias Page a =
    { items : List a, total : Int, page : Int, pageSize : Int }


type alias Macro =
    { id : Int, name : String, body : String, setStatus : String, setPriority : String }


type alias QueueInfo =
    { id : Int, name : String, open : Int }


type alias QueueLoad =
    { id : Int, name : String, open : Int, breached : Int }


type alias DayCount =
    { day : String, created : Int, solved : Int }


type alias Dashboard =
    { open : Int
    , unassigned : Int
    , breached : Int
    , atRisk : Int
    , queues : List QueueLoad
    , daily : List DayCount
    , csatAverage : Float
    , csatCount : Int
    , firstResponseCompliance : Float
    , resolutionCompliance : Float
    }


{-| What a failed request tells: the status, the stable code, a message and the
messages of fields, keyed by the JSON field name.
-}
type alias Failure =
    { status : Int
    , code : String
    , message : String
    , fields : Dict String String
    , problem : Remote.Problem
    }



-- DECODERS


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


{-| A moment: Unix milliseconds in a field named `at` or ending in `At` (COMMON 1.11).
-}
moment : Decoder Time.Posix
moment =
    D.map Time.millisToPosix D.int


maybeMoment : Decoder (Maybe Time.Posix)
maybeMoment =
    D.nullable moment


{-| A user as the staff list shows one: no session facts.
-}
user : Decoder User
user =
    D.map4 (\id email name role -> { id = id, email = email, name = name, role = role, language = "en", theme = "system", demo = False, permissions = [] })
        (D.field "id" D.int)
        (D.field "email" D.string)
        (D.field "name" D.string)
        (D.field "role" D.string)


demoUsers : Decoder (List DemoUser)
demoUsers =
    D.field "items" (D.list (D.map3 DemoUser (D.field "name" D.string) (D.field "email" D.string) (D.field "role" D.string)))


users : Decoder (List User)
users =
    D.field "items" (D.list user)


{-| The answer of `GET /api/session` (and sign-in): the user, the permissions, the
preferences (`locale`, `mode`; null before the first save) and `demo`.
-}
session : Decoder User
session =
    D.map4
        (\u permissions preferences demo ->
            { u
                | permissions = permissions
                , demo = demo
                , language = Maybe.withDefault u.language (Maybe.map .locale preferences)
                , theme = Maybe.withDefault u.theme (Maybe.map .mode preferences)
            }
        )
        (D.field "user" user)
        (D.field "permissions" (D.list D.string))
        (D.field "preferences" (D.nullable (D.map2 (\a b -> { locale = a, mode = b }) (D.field "locale" D.string) (D.field "mode" D.string))))
        (D.field "demo" D.bool)


tag : Decoder Tag
tag =
    D.map3 Tag (D.field "id" D.int) (D.field "name" D.string) (D.field "color" D.string)


ticket : Decoder Ticket
ticket =
    D.succeed Ticket
        |> field "id" D.int
        |> field "subject" D.string
        |> field "status" D.string
        |> field "priority" D.string
        |> field "queueId" D.int
        |> field "queue" D.string
        |> field "assigneeId" (D.nullable D.int)
        |> field "assignee" (D.nullable D.string)
        |> field "customerId" D.int
        |> field "customer" D.string
        |> field "orgId" D.int
        |> field "org" D.string
        |> field "channel" D.string
        |> field "tags" (D.list tag)
        |> field "createdAt" moment
        |> field "updatedAt" moment
        |> field "firstResponseDueAt" moment
        |> field "resolutionDueAt" moment
        |> field "firstRespondedAt" maybeMoment
        |> field "resolvedAt" maybeMoment
        |> field "version" D.int
        |> field "csat" (D.nullable D.int)
        |> field "sla" D.string


message : Decoder Message
message =
    D.succeed Message
        |> field "id" D.int
        |> field "authorKind" D.string
        |> field "authorName" D.string
        |> field "internal" D.bool
        |> field "body" D.string
        |> field "createdAt" moment


customer : Decoder Customer
customer =
    D.succeed Customer
        |> field "id" D.int
        |> field "orgId" D.int
        |> field "org" D.string
        |> field "name" D.string
        |> field "email" D.string
        |> field "phone" D.string
        |> field "language" D.string
        |> field "tickets" D.int
        |> field "open" D.int


organisation : Decoder Organisation
organisation =
    D.succeed Organisation
        |> field "id" D.int
        |> field "name" D.string
        |> field "plan" D.string
        |> field "domain" D.string
        |> field "customers" D.int
        |> field "tickets" D.int
        |> field "open" D.int


tags : Decoder (List Tag)
tags =
    D.field "items" (D.list tag)


detail : Decoder Detail
detail =
    D.map5 Detail
        (D.field "ticket" ticket)
        (D.field "messages" (D.list message))
        (D.field "customer" customer)
        (D.field "related" (D.list (D.map4 Brief (D.field "id" D.int) (D.field "subject" D.string) (D.field "status" D.string) (D.field "createdAt" moment))))
        (D.field "history" (D.list (D.map4 History (D.field "at" moment) (D.field "user" D.string) (D.field "action" D.string) (D.field "summary" D.string))))


page : Decoder a -> Decoder (Page a)
page item =
    D.map4 Page (D.field "items" (D.list item)) (D.field "total" D.int) (D.field "page" D.int) (D.field "pageSize" D.int)


macro : Decoder (List Macro)
macro =
    D.field "items"
        (D.list
            (D.map5 Macro (D.field "id" D.int) (D.field "name" D.string) (D.field "body" D.string) (D.field "setStatus" D.string) (D.field "setPriority" D.string))
        )


queue : Decoder (List QueueInfo)
queue =
    D.field "items" (D.list (D.map3 QueueInfo (D.field "id" D.int) (D.field "name" D.string) (D.field "open" D.int)))


dashboard : Decoder Dashboard
dashboard =
    D.succeed Dashboard
        |> field "open" D.int
        |> field "unassigned" D.int
        |> field "breached" D.int
        |> field "atRisk" D.int
        |> field "queues" (D.list (D.map4 QueueLoad (D.field "id" D.int) (D.field "name" D.string) (D.field "open" D.int) (D.field "breached" D.int)))
        |> field "daily" (D.list (D.map3 DayCount (D.field "day" D.string) (D.field "created" D.int) (D.field "solved" D.int)))
        |> field "csatAverage" D.float
        |> field "csatCount" D.int
        |> field "firstResponseCompliance" D.float
        |> field "resolutionCompliance" D.float


empty : Decoder ()
empty =
    D.succeed ()



-- REQUESTS


get : String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
get path decoder receive =
    send "GET" [] path Http.emptyBody decoder receive


{-| A write (POST, PUT, DELETE). The key lets the server answer a repeat with the first
reply. Sign-in passes an empty key: it is the one write the server takes without one.
-}
write : String -> String -> String -> E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
write method key path body decoder receive =
    send method
        (if key == "" then
            []

         else
            [ Http.header "Idempotency-Key" key ]
        )
        path
        (Http.jsonBody body)
        decoder
        receive


send : String -> List Http.Header -> String -> Http.Body -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
send method headers path body decoder receive =
    Http.request
        { method = method
        , headers = headers
        , url = path
        , body = body
        , expect = Http.expectStringResponse receive (resolve decoder)
        , timeout = Just 15000
        , tracker = Nothing
        }


failure : Remote.Kind -> Int -> String -> String -> Dict String String -> Failure
failure kind status code text fields =
    { status = status
    , code = code
    , message = text
    , fields = fields
    , problem = Remote.problem kind |> Remote.withDetail text |> Remote.withCode code
    }


{-| A 422 is the server's message per field; anything else is a failure of the whole request.
-}
toSubmission : Failure -> Submission.Error
toSubmission cause =
    if cause.status == 422 then
        Submission.Rejected (Dict.toList cause.fields |> List.map (\( name, text ) -> { field = name, message = text }))

    else
        Submission.Failed cause.problem


{-| The problem the library's views show for this failure.
-}
toProblem : Failure -> Remote.Problem
toProblem failed =
    failed.problem


error : Remote.Kind -> String -> Failure
error kind text =
    failure kind 0 "client" text Dict.empty


{-| The address of a server list: the server's own parameters for a `ServerList.Request`.
Search, sort, page and size are the same for every list; `fields` are the filter bar's
fields and `filterIds` the ones sent as a parameter of the same name.
-}
listUrl : String -> List (Rule.Field row) -> List String -> List Builder.QueryParameter -> ServerList.Request -> String
listUrl path fields filterIds extra request =
    let
        query =
            request.query

        search =
            if String.isEmpty (String.trim query.search) then
                []

            else
                [ Builder.string "q" (String.trim query.search) ]

        sort =
            case query.sort of
                ( column, direction ) :: _ ->
                    [ Builder.string "sort" (Table.columnName column)
                    , Builder.string "dir"
                        (if direction == Table.Ascending then
                            "asc"

                         else
                            "desc"
                        )
                    ]

                [] ->
                    []

        filter name =
            case Rule.valuesOf fields name request.rule of
                Just ((_ :: _) as values) ->
                    [ Builder.string name (String.join "," values) ]

                _ ->
                    []
    in
    Builder.absolute [ "api", path ]
        (Builder.int "page" query.page
            :: Builder.int "pageSize" query.pageSize
            :: search
            ++ sort
            ++ List.concatMap filter filterIds
            ++ extra
        )


resolve : Decoder a -> Http.Response String -> Result Failure a
resolve decoder response =
    case response of
        Http.BadUrl_ _ ->
            Err (failure Remote.unknown 0 "badUrl" "The request address is invalid." Dict.empty)

        Http.Timeout_ ->
            Err (failure Remote.timeout 0 "timeout" "The server took too long to answer." Dict.empty)

        Http.NetworkError_ ->
            Err (failure Remote.network 0 "network" "Could not reach the Helpdesk server." Dict.empty)

        Http.BadStatus_ metadata body ->
            let
                parsed =
                    D.decodeString
                        (D.map3 (\a b c -> ( a, b, c ))
                            (D.field "code" D.string)
                            (D.field "message" D.string)
                            (D.oneOf [ D.field "fields" (D.dict D.string), D.succeed Dict.empty ])
                        )
                        body
                        |> Result.withDefault ( "unknown", "The server could not do that.", Dict.empty )

                ( code, text, fields ) =
                    parsed

                kind =
                    case metadata.statusCode of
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
                            Remote.server
            in
            Err (failure kind metadata.statusCode code text fields)

        Http.GoodStatus_ metadata body ->
            D.decodeString decoder
                (if metadata.statusCode == 204 then
                    "null"

                 else
                    body
                )
                |> Result.mapError (\_ -> failure Remote.unknown 0 "badReply" "The server sent an unexpected reply." Dict.empty)
