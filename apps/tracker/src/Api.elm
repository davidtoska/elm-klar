module Api exposing
    ( Activity
    , Comment
    , DemoUser
    , Issue
    , IssueDetail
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
    , Write
    , activityPageDecoder
    , andMap
    , basePath
    , behind
    , can
    , commentDecoder
    , commentPageDecoder
    , demoUsersDecoder
    , get
    , isMissing
    , issueDecoder
    , issueDetailDecoder
    , issuePageDecoder
    , linkDecoder
    , momentDecoder
    , newKeys
    , pageDecoder
    , pointsOf
    , projectDecoder
    , projectDetailDecoder
    , projectsDecoder
    , query
    , sessionDecoder
    , settle
    , sprintDecoder
    , sprintPageDecoder
    , upload
    , userDecoder
    , usersDecoder
    , write
    , writeAnew
    )

{-| The JSON decoders for the Go API, and short names for its requests: `Klar.Api` makes them and reads the
answers, `Transport` sends them. A failure is a `Remote.Problem`; a write carries an `Idempotency-Key`.
-}

import File exposing (File)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Remote as Remote exposing (Remote)
import Time
import Transport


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
    , estimated : Bool
    , archived : Bool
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
    , archived : Bool
    }


type alias Page a =
    { items : List a, total : Int, page : Int, pageSize : Int }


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
        |> andMap (D.field "estimated" D.bool)
        |> andMap (D.field "archived" D.bool)


{-| The server has no such record for this person: the address is wrong, or names what they may not see.
-}
isMissing : Remote a -> Bool
isMissing remote =
    case remote of
        Remote.Failed problem ->
            Remote.kind problem == Remote.notFound

        _ ->
            False


{-| The estimate in points: nothing for an issue without one, which is not the same as 0.
-}
pointsOf : Issue -> Maybe Int
pointsOf issue =
    if issue.estimated then
        Just issue.estimate

    else
        Nothing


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
        |> andMap (D.field "archived" D.bool)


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


get : String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get path decoder =
    Transport.sendPlain (KlarApi.get (basePath ++ path) decoder)


{-| A question that needs a body: `POST` without a key.
-}
query : String -> E.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
query path body decoder toMsg =
    Transport.sendPlain (KlarApi.query (basePath ++ path) body decoder) toMsg


{-| A write of a page: it takes its `Idempotency-Key` from the keys of the page's model.
-}
type alias Write model msg =
    { model | keys : KlarApi.Keys } -> ( { model | keys : KlarApi.Keys }, Cmd msg )


{-| A write that adds something, or that carries the version its own change raises: the same write sent
again after a lost answer keeps its key.
-}
write : { method : String, path : String, body : Maybe E.Value } -> Decoder a -> (KlarApi.Reply a -> msg) -> Write model msg
write what decoder toMsg model =
    KlarApi.write { method = what.method, url = basePath ++ what.path, body = what.body } decoder model.keys
        |> Tuple.mapBoth (\keys -> { model | keys = keys }) (\request -> Transport.sendPlain request toMsg)


{-| A write that says how something shall be and may be done twice: a new key at every press.
-}
writeAnew : { method : String, path : String, body : Maybe E.Value } -> Decoder a -> (KlarApi.Reply a -> msg) -> Write model msg
writeAnew what decoder toMsg model =
    KlarApi.writeAnew { method = what.method, url = basePath ++ what.path, body = what.body } decoder model.keys
        |> Tuple.mapBoth (\keys -> { model | keys = keys }) (\request -> Transport.sendPlain request toMsg)


{-| The answer to a write, and the model with the keys that go on.
-}
settle : KlarApi.Reply a -> { model | keys : KlarApi.Keys } -> ( { model | keys : KlarApi.Keys }, Result Remote.Problem a )
settle reply model =
    KlarApi.settle reply model.keys |> Tuple.mapFirst (\keys -> { model | keys = keys })


{-| A write of the page behind a dialog, or the answer to it, with the keys of `forms`: `newKeys` leaves
them alone, so a write whose answer was lost is still the same write after a dialog was opened.

    Api.behind (Api.write what decoder toMsg) model

    Api.behind (Api.settle reply) model

-}
behind : ({ keys : KlarApi.Keys } -> ( { keys : KlarApi.Keys }, a )) -> { model | forms : KlarApi.Keys } -> ( { model | forms : KlarApi.Keys }, a )
behind act model =
    act { keys = model.forms } |> Tuple.mapFirst (\behindIt -> { model | forms = behindIt.keys })


{-| Keys that no write has had, for a form that is opened again: what is saved there is a new wish, also
when it reads as the one before. `forms` gives them their names, and keeps the keys of the page behind.
-}
newKeys : { model | keys : KlarApi.Keys, forms : KlarApi.Keys } -> { model | keys : KlarApi.Keys, forms : KlarApi.Keys }
newKeys model =
    let
        ( forms, opened ) =
            KlarApi.newKeys model.forms
    in
    { model | keys = opened, forms = forms }


{-| One file as the part `file` of a multipart body, tracked for progress and cancel.
-}
upload : { path : String, file : File, key : String, tracker : String } -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
upload config =
    Transport.upload { url = basePath ++ config.path, file = config.file, key = config.key, tracker = config.tracker }
