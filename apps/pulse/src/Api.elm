module Api exposing
    ( DemoUser
    , Event
    , Failure
    , Firing
    , Incident
    , LogDetail
    , LogRow
    , Overview
    , Paged
    , Point
    , Series
    , Service
    , SessionInfo
    , User
    , demoUsersDecoder
    , failureProblem
    , get
    , incidentDecoder
    , incidentDetailDecoder
    , logDecoder
    , logDetailDecoder
    , overviewDecoder
    , pagedDecoder
    , pagedLogs
    , send
    , seriesListDecoder
    , sessionDecoder
    , toFailure
    )

{-| Transport of Pulse: the JSON API under `/api/v1`. Every write sends `X-Pulse-Request: 1`
and an `Idempotency-Key`; every failure is read into a `Failure` with the field errors.
-}

import Dict exposing (Dict)
import Http
import Json.Decode as D
import Json.Encode as E
import Klar.Remote as Remote


type alias Failure =
    { status : Int, code : String, message : String, fields : Dict String String }


type alias User =
    { id : Int, name : String, email : String, role : String }


type alias SessionInfo =
    { user : User, preferences : D.Value }


type alias DemoUser =
    { name : String, email : String, role : String }


type alias Service =
    { id : Int, key : String, name : String, tier : Int, team : String, openIncidents : Int }


type alias Incident =
    { id : Int
    , title : String
    , summary : String
    , severity : String
    , status : String
    , service : String
    , serviceName : String
    , commander : Maybe String
    , startedAt : String
    , resolvedAt : String
    }


type alias Event =
    { id : Int, at : String, actor : Maybe String, kind : String, body : String, oldValue : String, newValue : String }


type alias Firing =
    { rule : Int, name : String, severity : String, service : String, metric : String, value : Float }


type alias Overview =
    { services : List Service
    , errorRates : Dict String Float
    , openIncidents : List Incident
    , firing : List Firing
    , levels : Dict String Int
    }


type alias Point =
    { t : Int, v : Float }


type alias Series =
    { service : String, metric : String, unit : String, points : List Point }


type alias LogRow =
    { id : Int
    , time : String
    , service : String
    , level : String
    , host : String
    , message : String
    , traceId : String
    , status : Int
    , durationMs : Int
    }


type alias LogDetail =
    { line : LogRow, before : List LogRow, after : List LogRow, sameTrace : Int }


type alias Paged a =
    { items : List a, total : Int }



-- REQUESTS


get : String -> D.Decoder a -> (Result Failure a -> msg) -> Cmd msg
get path decoder toMsg =
    Http.request
        { method = "GET"
        , headers = []
        , url = "/api/v1" ++ path
        , body = Http.emptyBody
        , expect = expect decoder toMsg
        , timeout = Just 20000
        , tracker = Nothing
        }


{-| A write. The key is the Idempotency-Key; a retry of the same change sends the same key.
-}
send : String -> String -> String -> Maybe E.Value -> D.Decoder a -> (Result Failure a -> msg) -> Cmd msg
send method path key body decoder toMsg =
    Http.request
        { method = method
        , headers = [ Http.header "X-Pulse-Request" "1", Http.header "Idempotency-Key" key ]
        , url = "/api/v1" ++ path
        , body = Maybe.map Http.jsonBody body |> Maybe.withDefault Http.emptyBody
        , expect = expect decoder toMsg
        , timeout = Just 15000
        , tracker = Nothing
        }


expect : D.Decoder a -> (Result Failure a -> msg) -> Http.Expect msg
expect decoder toMsg =
    Http.expectStringResponse toMsg
        (\response ->
            case response of
                Http.GoodStatus_ _ body ->
                    if String.isEmpty body then
                        D.decodeString decoder "null" |> Result.mapError (\_ -> badBody 200)

                    else
                        D.decodeString decoder body |> Result.mapError (\_ -> badBody 200)

                Http.BadStatus_ meta body ->
                    Err (D.decodeString (failureDecoder meta.statusCode) body |> Result.withDefault (badBody meta.statusCode))

                Http.Timeout_ ->
                    Err (Failure 0 "timeout" "The server did not answer in time." Dict.empty)

                Http.NetworkError_ ->
                    Err (Failure 0 "network" "The server cannot be reached." Dict.empty)

                Http.BadUrl_ _ ->
                    Err (Failure 0 "network" "Bad address." Dict.empty)
        )


badBody : Int -> Failure
badBody status =
    Failure status "bad_body" "The server sent an answer that could not be read." Dict.empty


failureDecoder : Int -> D.Decoder Failure
failureDecoder status =
    D.map3 (Failure status)
        (D.oneOf [ D.field "code" D.string, D.succeed "" ])
        (D.oneOf [ D.field "message" D.string, D.succeed "" ])
        (D.oneOf [ D.field "fields" (D.dict D.string), D.succeed Dict.empty ])


toFailure : Http.Error -> Failure
toFailure error =
    case error of
        Http.BadStatus status ->
            Failure status "" "" Dict.empty

        Http.Timeout ->
            Failure 0 "timeout" "" Dict.empty

        _ ->
            Failure 0 "network" "" Dict.empty


failureProblem : Failure -> Remote.Problem
failureProblem failure =
    Remote.problem
        (if failure.status == 401 then
            Remote.unauthorized

         else if failure.status == 403 then
            Remote.forbidden

         else if failure.status == 404 then
            Remote.notFound

         else if failure.status == 422 then
            Remote.validation

         else if failure.code == "timeout" then
            Remote.timeout

         else if failure.status == 0 then
            Remote.network

         else
            Remote.server
        )



-- DECODERS


sessionDecoder : D.Decoder SessionInfo
sessionDecoder =
    D.map2 SessionInfo
        (D.field "user"
            (D.map4 User
                (D.field "id" D.int)
                (D.field "name" D.string)
                (D.field "email" D.string)
                (D.field "role" D.string)
            )
        )
        (D.oneOf [ D.field "preferences" D.value, D.succeed (E.object []) ])


demoUsersDecoder : D.Decoder (List DemoUser)
demoUsersDecoder =
    D.field "items" (D.list (D.map3 DemoUser (D.field "name" D.string) (D.field "email" D.string) (D.field "role" D.string)))


serviceDecoder : D.Decoder Service
serviceDecoder =
    D.map6 Service
        (D.field "id" D.int)
        (D.field "key" D.string)
        (D.field "name" D.string)
        (D.field "tier" D.int)
        (D.field "team" D.string)
        (D.field "openIncidents" D.int)


incidentDecoder : D.Decoder Incident
incidentDecoder =
    D.map8 (\id title summary severity status service serviceName commander -> Incident id title summary severity status service serviceName commander)
        (D.field "id" D.int)
        (D.field "title" D.string)
        (D.field "summary" D.string)
        (D.field "severity" D.string)
        (D.field "status" D.string)
        (D.field "service" D.string)
        (D.field "serviceName" D.string)
        (D.field "commander" (D.nullable (D.field "name" D.string)))
        |> D.andThen (\make -> D.map2 make (D.field "startedAt" D.string) (D.field "resolvedAt" D.string))


eventDecoder : D.Decoder Event
eventDecoder =
    D.map7 Event
        (D.field "id" D.int)
        (D.field "at" D.string)
        (D.field "actor" (D.nullable (D.field "name" D.string)))
        (D.field "kind" D.string)
        (D.field "body" D.string)
        (D.field "oldValue" D.string)
        (D.field "newValue" D.string)


incidentDetailDecoder : D.Decoder ( Incident, List Event )
incidentDetailDecoder =
    D.map2 Tuple.pair (D.field "incident" incidentDecoder) (D.field "events" (D.list eventDecoder))


firingDecoder : D.Decoder Firing
firingDecoder =
    D.map6 Firing
        (D.field "rule" D.int)
        (D.field "name" D.string)
        (D.field "severity" D.string)
        (D.field "service" D.string)
        (D.field "metric" D.string)
        (D.field "value" D.float)


{-| The overview, with the latest error rate of each service taken from its metric list.
-}
overviewDecoder : D.Decoder Overview
overviewDecoder =
    let
        lastErrorRate =
            D.list (D.map2 Tuple.pair (D.field "name" D.string) (D.field "last" D.float))
                |> D.map (List.filter (\( name, _ ) -> name == "error_rate_percent") >> List.head >> Maybe.map Tuple.second >> Maybe.withDefault 0)
    in
    D.map5 Overview
        (D.field "services" (D.list serviceDecoder))
        (D.field "metrics" (D.dict lastErrorRate))
        (D.field "openIncidents" (D.list incidentDecoder))
        (D.field "firing" (D.list firingDecoder))
        (D.field "logLevels1h" (D.dict D.int))


seriesListDecoder : D.Decoder (List Series)
seriesListDecoder =
    D.field "series"
        (D.list
            (D.map4 Series
                (D.field "service" D.string)
                (D.field "metric" D.string)
                (D.field "unit" D.string)
                (D.field "points" (D.list (D.map2 Point (D.field "t" D.int) (D.field "v" D.float))))
            )
        )


logDecoder : D.Decoder LogRow
logDecoder =
    D.map8 (\id time service level host message traceId status -> LogRow id time service level host message traceId status)
        (D.field "id" D.int)
        (D.field "time" D.string)
        (D.field "service" D.string)
        (D.field "level" D.string)
        (D.field "host" D.string)
        (D.field "message" D.string)
        (D.field "traceId" D.string)
        (D.field "status" D.int)
        |> D.andThen (\make -> D.map make (D.field "durationMs" D.int))


logDetailDecoder : D.Decoder LogDetail
logDetailDecoder =
    D.map4 LogDetail
        (D.field "line" logDecoder)
        (D.field "before" (D.list logDecoder))
        (D.field "after" (D.list logDecoder))
        (D.field "sameTrace" D.int)


pagedDecoder : D.Decoder a -> D.Decoder (Paged a)
pagedDecoder item =
    D.map2 Paged (D.field "items" (D.list item)) (D.field "total" D.int)


{-| A page of the log list in the shape `Klar.ServerList` reads.
-}
pagedLogs : D.Decoder { rows : List LogRow, total : Maybe Int }
pagedLogs =
    D.map2 (\rows total -> { rows = rows, total = Just total })
        (D.field "rows" (D.list logDecoder))
        (D.field "total" D.int)
