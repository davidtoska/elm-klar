module Api.Catalogue exposing
    ( Counts
    , Dependency
    , Deploy
    , Host
    , Note
    , ServiceDetail
    , ServiceRow
    , TeamRef
    , answerDecoder
    , deployDecoder
    , pickerUrl
    , serviceDecoder
    , serviceRowDecoder
    )

{-| The services catalogue as the server sends it: the list rows, one service with its edges,
hosts and trail, and its deploys.
-}

import Api
import Json.Decode as D
import Klar.ServerList as ServerList
import Time
import Url


type alias TeamRef =
    { id : Int, key : String, name : String, colorHex : String }


type alias ServiceRow =
    { key : String
    , name : String
    , kind : String
    , tier : Int
    , team : TeamRef
    , status : String
    , statusSince : Time.Posix
    , errorRate : Float
    , p95 : Float
    , spark : List Float
    , openIncidents : Int
    , tags : List String
    , language : String
    , version : Int
    }


type alias Dependency =
    { key : String, name : String, kind : String, tier : Int, status : String, mode : String, critical : Bool }


type alias Host =
    { id : Int, name : String, region : String, zone : String }


type alias Counts =
    { hosts : Int, deploys : Int, dependencies : Int, dependents : Int, openIncidents : Int }


type alias Note =
    { id : Int, at : Time.Posix, userName : String, action : String, summary : String }


type alias ServiceDetail =
    { row : ServiceRow
    , description : String
    , runbookUrl : String
    , repo : String
    , dependsOn : List Dependency
    , dependents : List Dependency
    , hosts : List Host
    , counts : Counts
    , trail : List Note
    , archived : Bool
    }


type alias Deploy =
    { id : Int
    , versionTag : String
    , commitSha : String
    , authorName : String
    , at : Time.Posix
    , status : String
    , note : String
    , rolledBackBy : String
    }


answerDecoder : D.Decoder row -> D.Decoder (ServerList.Answer row)
answerDecoder row =
    D.map2 (\rows total -> { rows = rows, total = total })
        (D.field "items" (D.list row))
        (D.field "total" (D.map Just D.int))


serviceRowDecoder : D.Decoder ServiceRow
serviceRowDecoder =
    D.succeed ServiceRow
        |> andMap (D.field "key" D.string)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "tier" D.int)
        |> andMap (D.field "team" teamDecoder)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "statusSince" Api.moment)
        |> andMap (D.field "errorRate" D.float)
        |> andMap (D.field "p95" D.float)
        |> andMap (D.field "spark" (D.list D.float))
        |> andMap (D.field "openIncidents" D.int)
        |> andMap (D.field "tags" (D.list D.string))
        |> andMap (D.field "language" D.string)
        |> andMap (D.field "version" D.int)


{-| The twenty services a picker shows for what is typed: a name that begins with it before one that only holds it.
-}
pickerUrl : String -> String
pickerUrl typed =
    "/services?pageSize=20&sort="
        ++ (if String.isEmpty (String.trim typed) then
                "name"

            else
                "match"
           )
        ++ "&dir=asc&q="
        ++ Url.percentEncode typed


andMap : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
andMap value fn =
    D.map2 (\f v -> f v) fn value


teamDecoder : D.Decoder TeamRef
teamDecoder =
    D.map4 TeamRef (D.field "id" D.int) (D.field "key" D.string) (D.field "name" D.string) (D.field "colorHex" D.string)


serviceDecoder : D.Decoder ServiceDetail
serviceDecoder =
    D.succeed ServiceDetail
        |> andMap serviceRowDecoder
        |> andMap (D.field "description" D.string)
        |> andMap (D.field "runbookUrl" D.string)
        |> andMap (D.field "repo" D.string)
        |> andMap (D.field "dependsOn" (D.list dependencyDecoder))
        |> andMap (D.field "dependents" (D.list dependencyDecoder))
        |> andMap (D.field "hosts" (D.list hostDecoder))
        |> andMap (D.field "counts" countsDecoder)
        |> andMap (D.field "trail" (D.list noteDecoder))
        |> andMap (D.field "archivedAt" (D.map ((/=) Nothing) (D.nullable D.int)))


dependencyDecoder : D.Decoder Dependency
dependencyDecoder =
    D.succeed Dependency
        |> andMap (D.field "key" D.string)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "tier" D.int)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "mode" D.string)
        |> andMap (D.field "critical" D.bool)


hostDecoder : D.Decoder Host
hostDecoder =
    D.map4 Host (D.field "id" D.int) (D.field "name" D.string) (D.field "region" D.string) (D.field "zone" D.string)


countsDecoder : D.Decoder Counts
countsDecoder =
    D.map5 Counts
        (D.field "hosts" D.int)
        (D.field "deploys" D.int)
        (D.field "dependencies" D.int)
        (D.field "dependents" D.int)
        (D.field "openIncidents" D.int)


noteDecoder : D.Decoder Note
noteDecoder =
    D.map5 Note
        (D.field "id" D.int)
        (D.field "at" Api.moment)
        (D.field "userName" D.string)
        (D.field "action" D.string)
        (D.field "summary" D.string)


deployDecoder : D.Decoder Deploy
deployDecoder =
    D.succeed Deploy
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "versionTag" D.string)
        |> andMap (D.field "commitSha" D.string)
        |> andMap (D.field "authorName" D.string)
        |> andMap (D.field "at" Api.moment)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "note" D.string)
        |> andMap (D.field "rolledBackBy" D.string)
