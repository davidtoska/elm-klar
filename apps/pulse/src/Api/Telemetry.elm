module Api.Telemetry exposing
    ( Fault
    , Matrix
    , MatrixRow
    , OverviewDeploy
    , Query
    , Series
    , Simulator
    , Step
    , Tile
    , matrix
    , overviewDeploys
    , query
    , queryBy
    , simulator
    , tile
    )

{-| What the telemetry routes answer: the overview's tiles and matrix, the metric query behind every
chart, the last deploys and the simulator. Requests are built here; the page keeps the `Remote`.
-}

import Api
import Json.Decode as D
import Json.Encode as E
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Rule as Rule exposing (Rule)
import Time
import TimeRange exposing (Compare(..))
import Url.Builder


nullable : D.Decoder a -> D.Decoder (Maybe a)
nullable decoder =
    D.oneOf [ D.null Nothing, D.map Just decoder ]



-- TILES


type alias Tile =
    { value : Maybe Float, previous : Maybe Float, trend : List Float }


tileDecoder : D.Decoder Tile
tileDecoder =
    D.map3 Tile
        (D.field "value" (nullable D.float))
        (D.oneOf [ D.field "previous" (nullable D.float), D.succeed Nothing ])
        (D.oneOf [ D.field "trend" (D.list (nullable D.float) |> D.map (List.filterMap identity)), D.succeed [] ])


tile : Locale -> String -> (Result Remote.Problem Tile -> msg) -> Cmd msg
tile locale name toMsg =
    Api.get locale ("/overview/tiles/" ++ name) tileDecoder toMsg



-- MATRIX


type alias MatrixRow =
    { key : String, name : String, tier : Int, cells : List (Maybe Float) }


type alias Matrix =
    { hours : List Time.Posix, rows : List MatrixRow }


matrix : Locale -> (Result Remote.Problem Matrix -> msg) -> Cmd msg
matrix locale toMsg =
    Api.get locale
        "/metrics/matrix?hours=24"
        (D.map2 Matrix
            (D.field "hours" (D.list Api.moment))
            (D.field "rows"
                (D.list
                    (D.map4 MatrixRow
                        (D.field "key" D.string)
                        (D.field "name" D.string)
                        (D.field "tier" D.int)
                        (D.field "cells" (D.list (nullable D.float)))
                    )
                )
            )
        )
        toMsg



-- METRIC QUERY


type alias Series =
    { key : String, name : String, values : List (Maybe Float), compare : List (Maybe Float) }


type alias Query =
    { metric : String, unit : String, step : Int, times : List Time.Posix, series : List Series }


{-| One metric of the services a rule names, in groups: the query of the explorer and of a dashboard's panel.
-}
queryBy :
    Locale
    -> { metric : String, agg : String, groupBy : String, scope : Rule, since : Int, until : Int, compare : TimeRange.Compare }
    -> (Result Remote.Problem Query -> msg)
    -> Cmd msg
queryBy locale request toMsg =
    ask locale
        ([ Url.Builder.string "metric" request.metric
         , Url.Builder.string "agg" request.agg
         , Url.Builder.string "groupBy" request.groupBy
         , Url.Builder.int "since" request.since
         , Url.Builder.int "until" request.until
         , Url.Builder.string "compare" (TimeRange.compareCode request.compare)
         ]
            ++ (if Rule.isEmpty request.scope then
                    []

                else
                    [ Url.Builder.string "rule" (E.encode 0 (Rule.encode request.scope)) ]
               )
        )
        toMsg


{-| One metric over the range for the services (all of them when the list is empty, summed into one series).
-}
query :
    Locale
    -> { metric : String, services : List String, since : Int, until : Int, compare : TimeRange.Compare }
    -> (Result Remote.Problem Query -> msg)
    -> Cmd msg
query locale request toMsg =
    ask locale
        ([ Url.Builder.string "metric" request.metric
         , Url.Builder.int "since" request.since
         , Url.Builder.int "until" request.until
         , Url.Builder.string "compare" (TimeRange.compareCode request.compare)
         , Url.Builder.string "groupBy"
            (if List.isEmpty request.services then
                "none"

             else
                "service"
            )
         ]
            ++ (if List.isEmpty request.services then
                    []

                else
                    [ Url.Builder.string "services" (String.join "," request.services) ]
               )
        )
        toMsg


ask : Locale -> List Url.Builder.QueryParameter -> (Result Remote.Problem Query -> msg) -> Cmd msg
ask locale params toMsg =
    Api.get locale
        ("/metrics/query" ++ Url.Builder.toQuery params)
        (D.map5 Query
            (D.field "metric" D.string)
            (D.field "unit" D.string)
            (D.field "step" D.int)
            (D.field "times" (D.list Api.moment))
            (D.field "series"
                (D.list
                    (D.map4 Series
                        (D.field "key" D.string)
                        (D.field "name" D.string)
                        (D.field "values" (D.list (nullable D.float)))
                        (D.oneOf [ D.field "compare" (D.list (nullable D.float)), D.succeed [] ])
                    )
                )
            )
        )
        toMsg



-- RECENT DEPLOYS


type alias OverviewDeploy =
    { id : Int
    , serviceKey : String
    , serviceName : String
    , versionTag : String
    , authorName : String
    , at : Time.Posix
    , status : String
    , followedByFault : Bool
    }


overviewDeploys : Locale -> (Result Remote.Problem (List OverviewDeploy) -> msg) -> Cmd msg
overviewDeploys locale toMsg =
    Api.get locale
        "/overview/deploys"
        (D.list
            (D.map8 OverviewDeploy
                (D.field "id" D.int)
                (D.field "serviceKey" D.string)
                (D.field "serviceName" D.string)
                (D.field "versionTag" D.string)
                (D.field "authorName" D.string)
                (D.field "at" Api.moment)
                (D.field "status" D.string)
                (D.field "followedByFault" D.bool)
            )
        )
        toMsg



-- SIMULATOR


type alias Fault =
    { id : Int
    , serviceKey : String
    , serviceName : String
    , kind : String
    , scenario : String
    , startedAt : Time.Posix
    , waiting : Bool
    }


type alias Step =
    { key : String, at : Maybe Time.Posix, ref : String }


type alias Simulator =
    { mode : String
    , running : Bool
    , now : Time.Posix
    , scenarios : List ( String, String )
    , faults : List Fault
    , chain : List Step
    , limit : Int
    }


simulator : Locale -> (Result Remote.Problem Simulator -> msg) -> Cmd msg
simulator locale toMsg =
    Api.get locale
        "/simulator"
        (D.map7 Simulator
            (D.field "mode" D.string)
            (D.field "running" D.bool)
            (D.field "now" Api.moment)
            (D.field "scenarios" (D.list (D.map2 Tuple.pair (D.field "key" D.string) (D.field "name" D.string))))
            (D.field "faults"
                (D.list
                    (D.map7 Fault
                        (D.field "id" D.int)
                        (D.field "serviceKey" D.string)
                        (D.field "serviceName" D.string)
                        (D.field "kind" D.string)
                        (D.field "scenario" D.string)
                        (D.field "startedAt" Api.moment)
                        (D.field "waiting" D.bool)
                    )
                )
            )
            (D.field "chain" (D.list (D.map3 Step (D.field "key" D.string) (D.field "at" (nullable Api.moment)) (D.field "ref" D.string))))
            (D.field "limit" D.int)
        )
        toMsg
