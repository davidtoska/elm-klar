module Api.Events exposing (Detail, Link, Row, detailDecoder, listParams, rowDecoder)

{-| The event log: a row of the list, one event with its payload and the deliveries it caused,
and the mapping from the filter bar's rule to the server's query (COMMON 1.12).
-}

import Api.Deliveries as Deliveries
import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Time


type alias Row =
    { rowId : Int
    , id : String
    , eventType : String
    , tenantId : Int
    , tenantName : String
    , createdAt : Time.Posix
    , deliveries : Int
    }


{-| One delivery of the event.
-}
type alias Link =
    { id : String
    , endpointHost : String
    , status : String
    , attempts : Int
    , statusCode : Int
    }


type alias Detail =
    { event : Row
    , payload : Decode.Value
    , deliveries : List Link
    }


rowDecoder : Decoder Row
rowDecoder =
    Decode.map7 Row
        (Decode.field "rowId" Decode.int)
        (Decode.field "id" Decode.string)
        (Decode.field "type" Decode.string)
        (Decode.field "tenantId" Decode.int)
        (Decode.field "tenantName" Decode.string)
        (Decode.field "createdAt" Json.momentOr)
        (Decode.field "deliveries" Decode.int)


linkDecoder : Decoder Link
linkDecoder =
    Decode.map5 Link
        (Decode.field "id" Decode.string)
        (Decode.field "endpointHost" Decode.string)
        (Decode.field "status" Decode.string)
        (Decode.field "attempts" Decode.int)
        (Decode.field "statusCode" Decode.int)


detailDecoder : Decoder Detail
detailDecoder =
    Decode.map3 Detail
        (Decode.field "event" rowDecoder)
        (Decode.field "payload" Decode.value)
        (Decode.field "deliveries" (Decode.list linkDecoder))


{-| The filter bar's rule as the server's parameters: `type` (one value or several), and `from`
and `to` for the date of creation (the same condition as the delivery log's).
-}
listParams : List (Rule.Field row) -> ServerList.Request -> List ( String, String )
listParams =
    Deliveries.listParams
