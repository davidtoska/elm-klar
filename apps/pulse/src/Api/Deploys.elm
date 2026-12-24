module Api.Deploys exposing
    ( BlastItem
    , DepNode
    , Feed
    , Impact
    , ImpactIncident
    , ImpactWindow
    , blastDecoder
    , depNodesDecoder
    , feedDecoder
    , impactDecoder
    )

{-| The deploy feed, the two records of a deploy's impact, and the dependency tree's levels (plan X11).
-}

import Api
import Json.Decode as D
import Time


type alias Feed =
    { id : Int
    , serviceKey : String
    , serviceName : String
    , teamKey : String
    , versionTag : String
    , commitSha : String
    , authorName : String
    , at : Time.Posix
    , status : String
    , note : String
    , rolledBackBy : String
    , followedByFault : Bool
    }


type alias ImpactWindow =
    { minutes : Int
    , errorRate : Maybe Float
    , p95 : Maybe Float
    , requests : Maybe Float
    , cpu : Maybe Float
    }


type alias ImpactIncident =
    { number : Int, title : String, severity : String, status : String }


type alias Impact =
    { before : ImpactWindow
    , after : ImpactWindow
    , incidents : List ImpactIncident
    }


type alias DepNode =
    { key : String
    , name : String
    , kind : String
    , tier : Int
    , status : String
    , critical : Bool
    , hasMore : Bool
    }


type alias BlastItem =
    { key : String, name : String, status : String, hops : Int, critical : Bool }


feedDecoder : D.Decoder Feed
feedDecoder =
    D.succeed Feed
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "serviceKey" D.string)
        |> andMap (D.field "serviceName" D.string)
        |> andMap (D.field "teamKey" D.string)
        |> andMap (D.field "versionTag" D.string)
        |> andMap (D.field "commitSha" D.string)
        |> andMap (D.field "authorName" D.string)
        |> andMap (D.field "at" Api.moment)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "note" D.string)
        |> andMap (D.field "rolledBackBy" D.string)
        |> andMap (D.field "followedByFault" D.bool)


windowDecoder : D.Decoder ImpactWindow
windowDecoder =
    D.map5 ImpactWindow
        (D.field "minutes" D.int)
        (D.field "errorRate" (D.nullable D.float))
        (D.field "p95" (D.nullable D.float))
        (D.field "requests" (D.nullable D.float))
        (D.field "cpu" (D.nullable D.float))


impactDecoder : D.Decoder Impact
impactDecoder =
    D.map3 Impact
        (D.field "before" windowDecoder)
        (D.field "after" windowDecoder)
        (D.field "incidents"
            (D.list
                (D.map4 ImpactIncident
                    (D.field "number" D.int)
                    (D.field "title" D.string)
                    (D.field "severity" D.string)
                    (D.field "status" D.string)
                )
            )
        )


{-| The children one level below a service, from `/services/:key/dependencies`.
-}
depNodesDecoder : D.Decoder (List DepNode)
depNodesDecoder =
    D.field "children"
        (D.list
            (D.map7 DepNode
                (D.field "key" D.string)
                (D.field "name" D.string)
                (D.field "kind" D.string)
                (D.field "tier" D.int)
                (D.field "status" D.string)
                (D.field "critical" D.bool)
                (D.field "hasMore" D.bool)
            )
        )


blastDecoder : D.Decoder (List BlastItem)
blastDecoder =
    D.field "items"
        (D.list
            (D.map5 BlastItem
                (D.field "key" D.string)
                (D.field "name" D.string)
                (D.field "status" D.string)
                (D.field "hops" D.int)
                (D.field "critical" D.bool)
            )
        )


andMap : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
andMap value fn =
    D.map2 (\f v -> f v) fn value
