module Api.Inbox exposing (Incident, Paging, Row, ackAlert, ackIncident, ackMany, get, rowDecoder)

{-| The alert inbox as the server sends it: one row per open incident with its paging alerts, and one per firing
alert that nobody has taken (screen 10).
-}

import Api
import Json.Decode as D
import Json.Encode as E
import Klar.Locale exposing (Locale)
import Time


type alias Row =
    { key : String
    , level : String
    , needsAck : Bool
    , title : String
    , serviceKey : String
    , serviceName : String
    , at : Time.Posix
    , eventId : Maybe Int
    , ruleId : Maybe Int
    , action : String
    , values : List ( String, Float )
    , incident : Maybe Incident
    , alerts : List Paging
    , sameService : Int
    }


type alias Incident =
    { number : Int, severity : String, status : String, ackedBy : Maybe String }


type alias Paging =
    { id : Int, ruleId : Int, ruleName : String, level : String, serviceName : String, at : Time.Posix }


andMap : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
andMap value fn =
    D.map2 (\f v -> f v) fn value


rowDecoder : D.Decoder Row
rowDecoder =
    D.succeed Row
        |> andMap (D.field "key" D.string)
        |> andMap (D.field "level" D.string)
        |> andMap (D.field "needsAck" D.bool)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "serviceKey" D.string)
        |> andMap (D.field "serviceName" D.string)
        |> andMap (D.field "at" Api.moment)
        |> andMap (D.field "eventId" (D.nullable D.int))
        |> andMap (D.field "ruleId" (D.nullable D.int))
        |> andMap (D.oneOf [ D.field "action" D.string, D.succeed "" ])
        |> andMap (D.field "values" valuesDecoder)
        |> andMap (D.field "incident" (D.nullable incidentDecoder))
        |> andMap (D.field "alerts" (D.list pagingDecoder))
        |> andMap (D.field "sameService" D.int)


{-| The measured values of the rule's fields; a field with no data is left out.
-}
valuesDecoder : D.Decoder (List ( String, Float ))
valuesDecoder =
    D.nullable (D.keyValuePairs (D.nullable D.float))
        |> D.map (Maybe.withDefault [] >> List.filterMap (\( name, value ) -> Maybe.map (Tuple.pair name) value))


incidentDecoder : D.Decoder Incident
incidentDecoder =
    D.map4 Incident
        (D.field "number" D.int)
        (D.field "severity" D.string)
        (D.field "status" D.string)
        (D.maybe (D.at [ "ackedBy", "name" ] D.string))


pagingDecoder : D.Decoder Paging
pagingDecoder =
    D.map6 Paging
        (D.field "id" D.int)
        (D.field "ruleId" D.int)
        (D.field "ruleName" D.string)
        (D.field "level" D.string)
        (D.field "serviceName" D.string)
        (D.field "at" Api.moment)


get : Locale -> (Result Api.Failure (List Row) -> msg) -> Cmd msg
get locale toMsg =
    Api.get locale "/alerts/inbox" (D.list rowDecoder) toMsg


ackAlert : Locale -> String -> Int -> (Result Api.Failure (List Int) -> msg) -> Cmd msg
ackAlert locale key id toMsg =
    Api.send locale "POST" ("/alerts/" ++ String.fromInt id ++ "/ack") key (Just (E.object [])) (D.succeed [ id ]) toMsg


{-| Everything of one service, or of one rule; the answer is the events that were taken, which Undo gives back.
-}
ackMany : Locale -> String -> ( String, E.Value ) -> (Result Api.Failure (List Int) -> msg) -> Cmd msg
ackMany locale key target toMsg =
    Api.send locale "POST" "/alerts/ack" key (Just (E.object [ target ])) (D.field "eventIds" (D.list D.int)) toMsg


ackIncident : Locale -> String -> Int -> (Result Api.Failure (List Int) -> msg) -> Cmd msg
ackIncident locale key number toMsg =
    Api.send locale "POST" ("/incidents/" ++ String.fromInt number ++ "/ack") key (Just (E.object [])) (D.succeed []) toMsg
