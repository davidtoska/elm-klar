module Api exposing
    ( Activity
    , Comment
    , DemoUser
    , Failure
    , Hits
    , Issue
    , IssueDetail
    , KeyBook
    , Label
    , Link
    , Page
    , Person
    , Project
    , ProjectDetail
    , Session
    , Sprint
    , Status
    , Transition
    , User
    , activityPageDecoder
    , andMap
    , basePath
    , can
    , commentDecoder
    , commentPageDecoder
    , demoUsersDecoder
    , failureProblem
    , get
    , getIn
    , issueDecoder
    , issueDetailDecoder
    , issuePageDecoder
    , keyDone
    , keyFor
    , linkDecoder
    , listUrl
    , momentDecoder
    , newKeyBook
    , pageDecoder
    , projectDetailDecoder
    , projectsDecoder
    , searchDecoder
    , send
    , sendIn
    , sessionDecoder
    , sprintDecoder
    , sprintPageDecoder
    , toProblem
    , toSubmission
    , upload
    , usersDecoder
    )

{-| The HTTP boundary: JSON decoders for the Go API and the one place where transport
failures become `Remote.Problem`s. Writes carry an `Idempotency-Key`.
-}

import Dict exposing (Dict)
import File exposing (File)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Time
import Url.Builder


type alias User =
    { id : Int, name : String, email : String, role : String, active : Bool }


{-| The preferences stay JSON: Klar.Settings.preferencesDecoder reads them onto the settings.
-}
type alias Session =
    { user : User
    , permissions : List String
    , leadOf : List Int
    , demo : Bool
    , preferences : D.Value
    , today : String
    , zone : Time.Zone
    , currentProject : Maybe String
    }


{-| A person the sign-in page offers when the server runs with --demo.
-}
type alias DemoUser =
    { name : String, email : String, role : String }


type alias Status =
    { key : String, name : String, category : String }


type alias Issue =
    { id : Int
    , key : String
    , projectId : Int
    , projectKey : String
    , issueType : String
    , title : String
    , status : String
    , statusName : String
    , statusCategory : String
    , priority : String
    , estimate : Int
    , assigneeName : String
    , sprintName : String
    , parentKey : String
    , labels : List String
    , dueDate : String
    , version : Int
    , updatedAt : Time.Posix
    , assigneeId : Maybe Int
    , sprintId : Maybe Int
    , parentId : Maybe Int
    }


type alias IssueDetail =
    { issue : Issue
    , description : String
    , reporterName : String
    , createdAt : Time.Posix
    , startDate : String
    , children : List Issue
    , commentCount : Int
    , workflow : List Status
    , workflowMode : String
    , transitions : List Transition
    , watchers : List Person
    , blocked : Bool
    , archived : Bool
    , resolution : String
    , descriptionLinked : String
    , reporterId : Int
    , links : List Link
    , untriaged : Bool
    , deleted : Bool
    , releaseId : Maybe Int
    , releaseName : String
    }


{-| One allowed move of a strict workflow: from a status key to another, with the name of the action.
-}
type alias Transition =
    { from : String, to : String, name : String }


type alias Person =
    { id : Int, name : String }


{-| One link of an issue, seen from this issue: `kind` is blocks, duplicates or relates and
`outgoing` says whether this issue is the source. An end the person may not see is `hidden` and
only counted.
-}
type alias Link =
    { id : Int
    , kind : String
    , outgoing : Bool
    , hidden : Bool
    , otherId : Int
    , otherKey : String
    , otherTitle : String
    , otherStatus : String
    , otherDone : Bool
    }


type alias Comment =
    { id : Int
    , authorId : Int
    , authorName : String
    , body : String
    , bodyLinked : String
    , parentId : Maybe Int
    , createdAt : Time.Posix
    , editedAt : Maybe Time.Posix
    , removed : Bool
    , version : Int
    }


type alias Activity =
    { id : Int, actorName : String, kind : String, field : String, oldValue : String, newValue : String, at : Time.Posix }


type alias Project =
    { id : Int
    , key : String
    , name : String
    , description : String
    , leadName : String
    , archived : Bool
    , issueCount : Int
    , openCount : Int
    , visibility : String
    , health : String
    , people : List String
    }


type alias Label =
    { id : Int, name : String, color : String, issueCount : Int }


type alias ProjectDetail =
    { project : Project
    , leadId : Maybe Int
    , workflow : List Status
    , members : List User
    , labels : List Label
    }


type alias Sprint =
    { id : Int
    , projectId : Int
    , projectKey : String
    , name : String
    , goal : String
    , state : String
    , startDate : String
    , endDate : String
    , capacity : Int
    , issueCount : Int
    , points : Int
    , donePoints : Int
    , doneCount : Int
    , committedPoints : Int
    , committedIssues : Int
    , completedPoints : Int
    , spark : List Int
    , version : Int
    }


type alias Page a =
    { items : List a, total : Int, page : Int, pageSize : Int }


type alias Failure =
    { status : Int, code : String, message : String, fields : Dict String String, details : List String, body : D.Value }


userDecoder : Decoder User
userDecoder =
    D.map5 User (D.field "id" D.int) (D.field "name" D.string) (D.field "email" D.string) (D.field "role" D.string) (D.oneOf [ D.field "active" D.bool, D.succeed True ])


sessionDecoder : Decoder Session
sessionDecoder =
    D.map8 Session
        (D.field "user" userDecoder)
        (D.field "permissions" (D.list D.string))
        (D.field "leadOf" (D.list D.int))
        (D.field "demo" D.bool)
        (D.field "preferences" D.value)
        (D.field "today" D.string)
        (D.oneOf [ D.field "zone" zoneDecoder, D.succeed Time.utc ])
        (D.oneOf [ D.field "currentProject" (D.nullable D.string), D.succeed Nothing ])


{-| The server's zone with its offset changes: `Time.customZone` needs eras newest first,
each starting in minutes since the epoch.
-}
zoneDecoder : Decoder Time.Zone
zoneDecoder =
    D.map2
        (\base changes ->
            Time.customZone base
                (changes
                    |> List.map (\( at, offset ) -> { start = at // 60000, offset = offset })
                    |> List.reverse
                )
        )
        (D.field "offsetMinutes" D.int)
        (D.oneOf
            [ D.field "changes" (D.list (D.map2 Tuple.pair (D.field "at" D.int) (D.field "offsetMinutes" D.int)))
            , D.succeed []
            ]
        )


demoUsersDecoder : Decoder (List DemoUser)
demoUsersDecoder =
    D.field "items" (D.list (D.map3 DemoUser (D.field "name" D.string) (D.field "email" D.string) (D.field "role" D.string)))


{-| The server decides; this only hides or disables what the session says is not allowed.
-}
can : String -> Session -> Bool
can permission session =
    List.member permission session.permissions


statusDecoder : Decoder Status
statusDecoder =
    D.map3 Status (D.field "key" D.string) (D.field "name" D.string) (D.field "category" D.string)


issueDecoder : Decoder Issue
issueDecoder =
    D.succeed Issue
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "key" D.string)
        |> andMap (D.field "projectId" D.int)
        |> andMap (D.field "projectKey" D.string)
        |> andMap (D.field "type" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "statusName" D.string)
        |> andMap (D.field "statusCategory" D.string)
        |> andMap (D.field "priority" D.string)
        |> andMap (D.field "estimate" D.int)
        |> andMap (D.field "assigneeName" D.string)
        |> andMap (D.field "sprintName" D.string)
        |> andMap (D.field "parentKey" D.string)
        |> andMap (D.field "labels" (D.list D.string))
        |> andMap (D.field "dueDate" D.string)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "updatedAt" momentDecoder)
        |> andMap (D.field "assigneeId" (D.nullable D.int))
        |> andMap (D.field "sprintId" (D.nullable D.int))
        |> andMap (D.field "parentId" (D.nullable D.int))


{-| Every moment in the API is Unix milliseconds.
-}
momentDecoder : Decoder Time.Posix
momentDecoder =
    D.map Time.millisToPosix D.int


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


pageDecoder : Decoder a -> Decoder (Page a)
pageDecoder item =
    D.map4 Page
        (D.field "items" (D.list item))
        (D.field "total" D.int)
        (D.field "page" D.int)
        (D.field "pageSize" D.int)


issuePageDecoder : Decoder (Page Issue)
issuePageDecoder =
    pageDecoder issueDecoder


issueDetailDecoder : Decoder IssueDetail
issueDetailDecoder =
    D.succeed IssueDetail
        |> andMap issueDecoder
        |> andMap (D.field "description" D.string)
        |> andMap (D.field "reporterName" D.string)
        |> andMap (D.field "createdAt" momentDecoder)
        |> andMap (D.field "startDate" D.string)
        |> andMap (D.field "children" (D.list issueDecoder))
        |> andMap (D.field "commentCount" D.int)
        |> andMap (D.field "workflow" (D.list statusDecoder))
        |> andMap (D.field "workflowMode" D.string)
        |> andMap (D.field "transitions" (D.list transitionDecoder))
        |> andMap (D.field "watchers" (D.list (D.map2 Person (D.field "id" D.int) (D.field "name" D.string))))
        |> andMap (D.field "blocked" D.bool)
        |> andMap (D.field "archived" D.bool)
        |> andMap (D.field "resolution" D.string)
        |> andMap (D.field "descriptionLinked" D.string)
        |> andMap (D.field "reporterId" D.int)
        |> andMap (D.field "links" (D.list linkDecoder))
        |> andMap (D.field "untriaged" D.bool)
        |> andMap (D.oneOf [ D.field "deleted" D.bool, D.succeed False ])
        |> andMap (D.oneOf [ D.field "releaseId" (D.nullable D.int), D.succeed Nothing ])
        |> andMap (D.oneOf [ D.field "releaseName" D.string, D.succeed "" ])


transitionDecoder : Decoder Transition
transitionDecoder =
    D.map3 Transition (D.field "from" D.string) (D.field "to" D.string) (D.field "name" D.string)


commentDecoder : Decoder Comment
commentDecoder =
    D.succeed Comment
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "authorId" D.int)
        |> andMap (D.field "authorName" D.string)
        |> andMap (D.field "body" D.string)
        |> andMap (D.field "bodyLinked" D.string)
        |> andMap (D.field "parentId" (D.nullable D.int))
        |> andMap (D.field "createdAt" momentDecoder)
        |> andMap (D.field "editedAt" (D.nullable momentDecoder))
        |> andMap (D.field "removed" D.bool)
        |> andMap (D.field "version" D.int)


linkDecoder : Decoder Link
linkDecoder =
    D.succeed Link
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "outgoing" D.bool)
        |> andMap (D.field "hidden" D.bool)
        |> andMap (D.field "otherId" D.int)
        |> andMap (D.field "otherKey" D.string)
        |> andMap (D.field "otherTitle" D.string)
        |> andMap (D.field "otherStatus" D.string)
        |> andMap (D.field "otherDone" D.bool)


commentPageDecoder : Decoder (Page Comment)
commentPageDecoder =
    pageDecoder commentDecoder


activityPageDecoder : Decoder (Page Activity)
activityPageDecoder =
    pageDecoder
        (D.map7 Activity
            (D.field "id" D.int)
            (D.field "actorName" D.string)
            (D.field "kind" D.string)
            (D.field "field" D.string)
            (D.field "oldValue" D.string)
            (D.field "newValue" D.string)
            (D.field "at" momentDecoder)
        )


projectDecoder : Decoder Project
projectDecoder =
    D.succeed Project
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "key" D.string)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "description" D.string)
        |> andMap (D.field "leadName" D.string)
        |> andMap (D.field "archived" D.bool)
        |> andMap (D.field "issueCount" D.int)
        |> andMap (D.field "openCount" D.int)
        |> andMap (D.oneOf [ D.field "visibility" D.string, D.succeed "workspace" ])
        |> andMap (D.oneOf [ D.field "health" D.string, D.succeed "onTrack" ])
        |> andMap (D.oneOf [ D.field "people" (D.list D.string), D.succeed [] ])


{-| What `GET /api/search` answers: a few rows of each kind and how many of each match.
-}
type alias Hits =
    { issues : List Issue, projects : List Project, people : List User, comments : List CommentHit, snippets : Dict String String, counts : { issues : Int, projects : Int, people : Int, comments : Int } }


{-| A comment that has the words of a search, with the place they stand in.
-}
type alias CommentHit =
    { id : Int, issueKey : String, issueTitle : String, author : String, at : Time.Posix, snippet : String }


searchDecoder : Decoder Hits
searchDecoder =
    D.map6 Hits
        (D.field "issues" (D.list issueDecoder))
        (D.field "projects" (D.list projectDecoder))
        (D.field "people" (D.list userDecoder))
        (D.field "comments"
            (D.list
                (D.map6 CommentHit
                    (D.field "id" D.int)
                    (D.field "issueKey" D.string)
                    (D.field "issueTitle" D.string)
                    (D.field "authorName" D.string)
                    (D.field "createdAt" momentDecoder)
                    (D.field "snippet" D.string)
                )
            )
        )
        (D.field "snippets" (D.dict D.string))
        (D.field "counts"
            (D.map4 (\i p u c -> { issues = i, projects = p, people = u, comments = c })
                (D.field "issues" D.int)
                (D.field "projects" D.int)
                (D.field "people" D.int)
                (D.field "comments" D.int)
            )
        )


projectsDecoder : Decoder (List Project)
projectsDecoder =
    D.field "items" (D.list projectDecoder)


projectDetailDecoder : Decoder ProjectDetail
projectDetailDecoder =
    D.map5 ProjectDetail
        projectDecoder
        (D.field "leadId" (D.nullable D.int))
        (D.field "workflow" (D.list statusDecoder))
        (D.field "members" (D.list userDecoder))
        (D.field "labels" (D.list (D.map4 Label (D.field "id" D.int) (D.field "name" D.string) (D.field "color" D.string) (D.field "issueCount" D.int))))


sprintDecoder : Decoder Sprint
sprintDecoder =
    D.succeed Sprint
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "projectId" D.int)
        |> andMap (D.field "projectKey" D.string)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "goal" D.string)
        |> andMap (D.field "state" D.string)
        |> andMap (D.field "startDate" D.string)
        |> andMap (D.field "endDate" D.string)
        |> andMap (D.field "capacity" D.int)
        |> andMap (D.field "issueCount" D.int)
        |> andMap (D.field "points" D.int)
        |> andMap (D.field "donePoints" D.int)
        |> andMap (D.field "doneCount" D.int)
        |> andMap (D.field "committedPoints" D.int)
        |> andMap (D.field "committedIssues" D.int)
        |> andMap (D.field "completedPoints" D.int)
        |> andMap (D.maybe (D.field "spark" (D.list D.int)) |> D.map (Maybe.withDefault []))
        |> andMap (D.field "version" D.int)


sprintPageDecoder : Decoder (Page Sprint)
sprintPageDecoder =
    pageDecoder sprintDecoder


usersDecoder : Decoder (List User)
usersDecoder =
    D.field "items" (D.list userDecoder)


{-| The one place that knows where the API lives.
-}
basePath : String
basePath =
    "/api/"


get : String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
get path decoder toMsg =
    send { method = "GET", path = path, body = Nothing, key = Nothing } decoder toMsg


getIn : String -> String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
getIn language path decoder toMsg =
    sendIn language { method = "GET", path = path, body = Nothing, key = Nothing } decoder toMsg


{-| One request. `key` is the Idempotency-Key of a write; the same key repeats the same write.
-}
send : { method : String, path : String, body : Maybe E.Value, key : Maybe String } -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
send =
    sendIn ""


{-| Like `send`, with the `Accept-Language` of the settings' locale code ("en" or "nb"): the
server writes its messages in that language. An empty code sends no header; the server then
uses the signed-in person's stored preference.
-}
sendIn : String -> { method : String, path : String, body : Maybe E.Value, key : Maybe String } -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
sendIn language request decoder toMsg =
    Http.request
        { method = request.method
        , headers =
            List.filterMap identity
                [ Maybe.map (Http.header "Idempotency-Key") request.key
                , if String.isEmpty language then
                    Nothing

                  else
                    Just (Http.header "Accept-Language" language)
                ]
        , url = basePath ++ request.path
        , body =
            case ( request.body, request.method ) of
                ( Just value, _ ) ->
                    Http.jsonBody value

                ( Nothing, "POST" ) ->
                    -- The server answers 415 to a POST without a JSON content type: send an empty object.
                    Http.jsonBody (E.object [])

                ( Nothing, "PUT" ) ->
                    Http.jsonBody (E.object [])

                ( Nothing, "PATCH" ) ->
                    Http.jsonBody (E.object [])

                ( Nothing, _ ) ->
                    Http.emptyBody
        , expect =
            expectAnswer decoder toMsg
        , timeout = Just 30000
        , tracker = Nothing
        }


{-| One file as the part `file` of a multipart body, tracked for progress and cancel. A retry gives the
same key, so the server stores the file once.
-}
upload : { path : String, file : File, key : String, tracker : String } -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
upload config decoder toMsg =
    Http.request
        { method = "POST"
        , headers = [ Http.header "Idempotency-Key" config.key ]
        , url = basePath ++ config.path
        , body = Http.multipartBody [ Http.filePart "file" config.file ]
        , expect = expectAnswer decoder toMsg
        , timeout = Just 120000
        , tracker = Just config.tracker
        }


expectAnswer : Decoder a -> (Result Failure a -> msg) -> Http.Expect msg
expectAnswer decoder toMsg =
    Http.expectStringResponse toMsg
        (\response ->
            case response of
                Http.GoodStatus_ _ raw ->
                    -- A 204 has no body: read it as null.
                    D.decodeString decoder
                        (if String.trim raw == "" then
                            "null"

                         else
                            raw
                        )
                        |> Result.mapError (\_ -> Failure 0 "decode" "The reply could not be read." Dict.empty [] E.null)

                Http.BadStatus_ metadata raw ->
                    D.decodeString failureDecoder raw
                        |> Result.withDefault (Failure metadata.statusCode "server" "The server could not complete this request." Dict.empty [] E.null)
                        |> (\failure -> Err { failure | status = metadata.statusCode })

                Http.Timeout_ ->
                    Err (Failure 0 "timeout" "The reply timed out." Dict.empty [] E.null)

                Http.NetworkError_ ->
                    Err (Failure 0 "network" "The connection was interrupted." Dict.empty [] E.null)

                Http.BadUrl_ _ ->
                    Err (Failure 0 "url" "The request address was invalid." Dict.empty [] E.null)
        )


failureDecoder : Decoder Failure
failureDecoder =
    D.map5 (Failure 0)
        (D.field "code" D.string)
        (D.field "message" D.string)
        (D.oneOf [ D.field "fields" (D.dict D.string), D.succeed Dict.empty ])
        (D.oneOf [ D.field "failures" (D.list failureLine), D.succeed [] ])
        D.value


{-| One refused issue of a bulk edit: "WEB-12: status: not in the workflow".
-}
failureLine : Decoder String
failureLine =
    D.map2 (\key fields -> key ++ ": " ++ String.join " " (Dict.values fields))
        (D.field "key" D.string)
        (D.field "fields" (D.dict D.string))


{-| Idempotency-Keys of one page. The same body keeps its key, so a retry after a failure
repeats the same write; another body gets a fresh key; keyDone forgets the key after a success
so that a later identical write is a new write. The prefix is unique per page instance.
-}
type alias KeyBook =
    { prefix : String, count : Int, last : Maybe ( String, String ) }


newKeyBook : String -> KeyBook
newKeyBook prefix =
    { prefix = prefix, count = 0, last = Nothing }


keyFor : E.Value -> KeyBook -> ( String, KeyBook )
keyFor value book =
    let
        body =
            E.encode 0 value
    in
    case book.last of
        Just ( previous, key ) ->
            if previous == body then
                ( key, book )

            else
                fresh body book

        Nothing ->
            fresh body book


fresh : String -> KeyBook -> ( String, KeyBook )
fresh body book =
    let
        key =
            book.prefix ++ String.fromInt book.count
    in
    ( key, { book | count = book.count + 1, last = Just ( body, key ) } )


keyDone : KeyBook -> KeyBook
keyDone book =
    { book | last = Nothing }


{-| A 422 puts its messages on the fields; everything else is a problem of the save.
-}
toSubmission : Failure -> Submission.Error
toSubmission failure =
    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
        Submission.Rejected (List.map (\( field, message ) -> { field = field, message = message }) (Dict.toList failure.fields))

    else
        Submission.Failed (toProblem failure)


{-| The path and query of a list request. The server says `pageSize`, the table says page
size too; this is the one place that writes the parameters of the paging, sorting and search.
`extra` carries the filters.
-}
listUrl :
    String
    -> { sort : Maybe ( String, Bool ), page : Int, pageSize : Int, search : String }
    -> List Url.Builder.QueryParameter
    -> String
listUrl path request extra =
    Url.Builder.relative [ path ]
        (List.filterMap identity
            [ Maybe.map (\( column, _ ) -> Url.Builder.string "sort" column) request.sort
            , Maybe.map
                (\( _, ascending ) ->
                    Url.Builder.string "dir"
                        (if ascending then
                            "asc"

                         else
                            "desc"
                        )
                )
                request.sort
            , Just (Url.Builder.int "page" request.page)
            , Just (Url.Builder.int "pageSize" request.pageSize)
            , if request.search == "" then
                Nothing

              else
                Just (Url.Builder.string "q" request.search)
            ]
            ++ extra
        )


failureProblem : Failure -> Remote.Problem
failureProblem =
    toProblem


toProblem : Failure -> Remote.Problem
toProblem failure =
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
                if failure.code == "timeout" then
                    Remote.timeout

                else
                    Remote.network

            _ ->
                Remote.server
        )
        |> Remote.withCode failure.code
        |> Remote.withDetail failure.message
        |> Remote.withBody failure.body
