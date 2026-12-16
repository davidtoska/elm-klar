module Api.Requests exposing (Detail, Row, decoder, detailDecoder, listParams)

{-| The request log of one tenant: `GET /api/tenants/{id}/api-requests` (a row of the list), the
single request with the JSON it showed, and the seven-day counts of a key.
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Time


type alias Row =
    { id : String
    , at : Time.Posix
    , keyId : Int
    , keyName : String
    , keyPrefix : String
    , method : String
    , path : String
    , status : Int
    , durationMs : Int
    , errorCode : String
    , ip : String
    }


type alias Detail =
    { row : Row
    , explain : String
    , json : Decode.Value
    }


decoder : Decoder Row
decoder =
    Decode.map8
        (\id at keyId keyName keyPrefix method path status ->
            \durationMs errorCode ip -> Row id at keyId keyName keyPrefix method path status durationMs errorCode ip
        )
        (Decode.field "id" Decode.string)
        (Decode.field "at" Json.momentOr)
        (Decode.field "keyId" Decode.int)
        (Decode.field "keyName" Decode.string)
        (Decode.field "keyPrefix" Decode.string)
        (Decode.field "method" Decode.string)
        (Decode.field "path" Decode.string)
        (Decode.field "status" Decode.int)
        |> Decode.andThen
            (\partial ->
                Decode.map3 partial
                    (Decode.field "durationMs" Decode.int)
                    (Decode.field "errorCode" Decode.string)
                    (Decode.field "ip" Decode.string)
            )


detailDecoder : Decoder Detail
detailDecoder =
    Decode.map3 Detail
        (Decode.field "request" decoder)
        (Decode.field "explain" Decode.string)
        (Decode.field "json" Decode.value)


{-| The filter bar's `status` field as the server's `statusClass`.
-}
listParams : List (Rule.Field row) -> ServerList.Request -> List ( String, String )
listParams fields request =
    List.filterMap identity
        [ Rule.valuesOf fields "status" request.rule
            |> Maybe.map (\values -> ( "statusClass", String.join "," values ))
        ]
