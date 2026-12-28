module Api.Incidents exposing
    ( AlertLine
    , Bulk
    , BulkRequest
    , Detail
    , Event
    , EventsPage
    , PageRow
    , Person
    , Policy
    , Row
    , Runbook
    , ServiceRef
    , Similar
    , Skip
    , Suspect
    , addNote
    , bulk
    , bulkDecoder
    , detailDecoder
    , eventDecoder
    , eventsDecoder
    , eventsPath
    , rowDecoder
    , transition
    )

{-| Incidents as the server sends them (plan 3.1, 6.1): list rows, one incident with its side cards, the
events of the timeline and the answers of the actions. `version` guards an edit; `revision` is the newest event of the
timeline, which everything that happens to the incident changes.
-}

import Api
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Time


type alias Person =
    { id : Int, name : String }


type alias ServiceRef =
    { key : String, name : String }


type alias Row =
    { number : Int
    , title : String
    , severity : String
    , status : String
    , service : ServiceRef
    , commander : Maybe Person
    , comms : Maybe Person
    , openedAt : Time.Posix
    , ackedAt : Maybe Time.Posix
    , ackedBy : Maybe Person
    , mitigatedAt : Maybe Time.Posix
    , resolvedAt : Maybe Time.Posix
    , source : String
    , customerImpact : Bool
    , escalationLevel : Int
    , nextEscalationAt : Maybe Time.Posix
    , mergedInto : Maybe Int
    , serviceCount : Int
    , version : Int
    , revision : Int
    }


type alias AlertLine =
    { id : Int
    , ruleId : Int
    , ruleName : String
    , level : String
    , serviceKey : String
    , serviceName : String
    , to : String
    , state : String
    , at : Time.Posix
    }


type alias PageRow =
    { id : Int, user : Maybe Person, level : Int, channel : String, sentAt : Time.Posix, ackedAt : Maybe Time.Posix, result : String }


type alias Suspect =
    { id : Int
    , serviceKey : String
    , serviceName : String
    , versionTag : String
    , author : Maybe Person
    , at : Time.Posix
    , minutesBefore : Int
    , rolledBack : Bool
    , teamId : Int
    , teamName : String
    }


type alias Runbook =
    { kind : String, title : String, markdown : String, url : String }


type alias Similar =
    { number : Int, title : String, severity : String, status : String, openedAt : Time.Posix, resolvedAt : Maybe Time.Posix }


type alias Policy =
    { id : Int, name : String, levels : Int }


type alias Detail =
    { row : Row
    , summary : String
    , policy : Maybe Policy
    , services : List ServiceRef
    , alerts : List AlertLine
    , pages : List PageRow
    , suspect : Maybe Suspect
    , runbooks : List Runbook
    , similar : List Similar
    , postmortemId : Maybe Int
    , eventCount : Int
    , paged : Maybe PageRow
    }


type alias Event =
    { id : Int, at : Time.Posix, kind : String, actor : Maybe Person, body : String, isPublic : Bool }


type alias EventsPage =
    { items : List Event, total : Int, nextBefore : Maybe Int }


type alias Skip =
    { number : Int, code : String, reason : String }


type alias Bulk =
    { done : List Int, skipped : List Skip }


andMap : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
andMap value fn =
    D.map2 (\f v -> f v) fn value


field : String -> D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
field name decoder =
    andMap (D.field name decoder)


personDecoder : D.Decoder Person
personDecoder =
    D.map2 Person (D.field "id" D.int) (D.field "name" D.string)


serviceDecoder : D.Decoder ServiceRef
serviceDecoder =
    D.map2 ServiceRef (D.field "key" D.string) (D.field "name" D.string)


maybeField : String -> D.Decoder a -> D.Decoder (Maybe a -> b) -> D.Decoder b
maybeField name decoder =
    andMap (D.oneOf [ D.field name (D.nullable decoder), D.succeed Nothing ])


rowDecoder : D.Decoder Row
rowDecoder =
    D.succeed Row
        |> field "number" D.int
        |> field "title" D.string
        |> field "severity" D.string
        |> field "status" D.string
        |> field "service" serviceDecoder
        |> maybeField "commander" personDecoder
        |> maybeField "comms" personDecoder
        |> field "openedAt" Api.moment
        |> maybeField "ackedAt" Api.moment
        |> maybeField "ackedBy" personDecoder
        |> maybeField "mitigatedAt" Api.moment
        |> maybeField "resolvedAt" Api.moment
        |> field "source" D.string
        |> field "customerImpact" D.bool
        |> field "escalationLevel" D.int
        |> maybeField "nextEscalationAt" Api.moment
        |> maybeField "mergedInto" D.int
        |> field "serviceCount" D.int
        |> field "version" D.int
        |> field "revision" D.int


alertDecoder : D.Decoder AlertLine
alertDecoder =
    D.succeed AlertLine
        |> field "id" D.int
        |> field "ruleId" D.int
        |> field "ruleName" D.string
        |> field "level" D.string
        |> field "serviceKey" D.string
        |> field "serviceName" D.string
        |> field "to" D.string
        |> field "state" D.string
        |> field "at" Api.moment


pageDecoder : D.Decoder PageRow
pageDecoder =
    D.succeed PageRow
        |> field "id" D.int
        |> maybeField "user" personDecoder
        |> field "level" D.int
        |> field "channel" D.string
        |> field "sentAt" Api.moment
        |> maybeField "ackedAt" Api.moment
        |> field "result" D.string


suspectDecoder : D.Decoder Suspect
suspectDecoder =
    D.succeed Suspect
        |> field "id" D.int
        |> field "serviceKey" D.string
        |> field "serviceName" D.string
        |> field "versionTag" D.string
        |> maybeField "author" personDecoder
        |> field "at" Api.moment
        |> field "minutesBefore" D.int
        |> field "rolledBack" D.bool
        |> andMap (D.at [ "team", "id" ] D.int)
        |> andMap (D.at [ "team", "name" ] D.string)


runbookDecoder : D.Decoder Runbook
runbookDecoder =
    D.map4 Runbook (D.field "kind" D.string) (D.field "title" D.string) (D.field "markdown" D.string) (D.field "url" D.string)


similarDecoder : D.Decoder Similar
similarDecoder =
    D.succeed Similar
        |> field "number" D.int
        |> field "title" D.string
        |> field "severity" D.string
        |> field "status" D.string
        |> field "openedAt" Api.moment
        |> maybeField "resolvedAt" Api.moment


policyDecoder : D.Decoder Policy
policyDecoder =
    D.map3 Policy (D.field "id" D.int) (D.field "name" D.string) (D.field "levels" D.int)


detailDecoder : D.Decoder Detail
detailDecoder =
    D.succeed Detail
        |> andMap rowDecoder
        |> field "summary" D.string
        |> maybeField "policy" policyDecoder
        |> field "services" (D.list serviceDecoder)
        |> field "alerts" (D.list alertDecoder)
        |> field "pages" (D.list pageDecoder)
        |> maybeField "suspectDeploy" suspectDecoder
        |> field "runbooks" (D.list runbookDecoder)
        |> field "similar" (D.list similarDecoder)
        |> maybeField "postmortemId" D.int
        |> field "eventCount" D.int
        |> maybeField "paged" pageDecoder


eventDecoder : D.Decoder Event
eventDecoder =
    D.succeed Event
        |> field "id" D.int
        |> field "at" Api.moment
        |> field "kind" D.string
        |> maybeField "actor" personDecoder
        |> field "body" D.string
        |> field "isPublic" D.bool


eventsDecoder : D.Decoder EventsPage
eventsDecoder =
    D.map3 EventsPage
        (D.field "items" (D.list eventDecoder))
        (D.field "total" D.int)
        (D.oneOf [ D.field "nextBefore" (D.nullable D.int), D.succeed Nothing ])


bulkDecoder : D.Decoder Bulk
bulkDecoder =
    D.map2 Bulk
        (D.field "done" (D.list D.int))
        (D.field "skipped" (D.list (D.map3 Skip (D.field "number" D.int) (D.field "code" D.string) (D.field "reason" D.string))))


{-| One page of the timeline, newest first; `before` is the id the last page ended at.
-}
eventsPath : Int -> Maybe Int -> String
eventsPath number before =
    "/incidents/"
        ++ String.fromInt number
        ++ "/events?limit=40"
        ++ (case before of
                Just id ->
                    "&before=" ++ String.fromInt id

                Nothing ->
                    ""
           )


{-| `ack`, `mitigate`, `resolve` or `reopen`. The server answers the incident, or 409 with its sentence and the incident as
it is now. A transition is not checked against what the person saw (rule V), but says it (`Api.seen`): a press after
the incident was opened again is a new one.
-}
transition : Locale -> { row | number : Int, revision : Int } -> String -> Bool -> (KlarApi.Reply Detail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
transition l row action force =
    Api.send l "POST" ("/incidents/" ++ String.fromInt row.number ++ "/" ++ action) (Just (E.object [ ( "force", E.bool force ), Api.seen (String.fromInt row.revision) ])) detailDecoder


addNote : Locale -> Int -> String -> (KlarApi.Reply Event -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
addNote l number body =
    Api.send l "POST" ("/incidents/" ++ String.fromInt number ++ "/notes") (Just (E.object [ ( "body", E.string body ) ])) eventDecoder


type alias BulkRequest =
    { action : String, numbers : List Int, matching : Maybe { q : String, rule : String, except : List Int }, commanderId : Maybe Int, force : Bool, seen : ( String, E.Value ) }


{-| A bulk action over picked numbers, or over everything the query matches except some.
-}
bulk :
    Locale
    -> BulkRequest
    -> (KlarApi.Reply Bulk -> msg)
    -> KlarApi.Keys
    -> ( KlarApi.Keys, Cmd msg )
bulk l request =
    Api.send l
        "POST"
        "/incidents/bulk"
        (Just
            (E.object
                (( "action", E.string request.action )
                    :: ( "force", E.bool request.force )
                    :: request.seen
                    :: (case request.matching of
                            Just m ->
                                [ ( "matching", E.bool True ), ( "q", E.string m.q ), ( "rule", E.string m.rule ), ( "except", E.list E.int m.except ) ]

                            Nothing ->
                                [ ( "numbers", E.list E.int request.numbers ) ]
                       )
                    ++ (case request.commanderId of
                            Just id ->
                                [ ( "commanderId", E.int id ) ]

                            Nothing ->
                                []
                       )
                )
            )
        )
        bulkDecoder
