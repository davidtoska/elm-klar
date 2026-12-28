module Api.Slos exposing
    ( BurnPoint
    , Detail
    , Draft
    , Incident
    , Slo
    , create
    , decoder
    , delete
    , detailDecoder
    , loadDetail
    , rowsOf
    , update
    )

{-| The SLOs as the server sends them (plan X12): the list row with its budget numbers, the detail with
its 48 hourly points and the incidents inside the window, and the three writes.
-}

import Api
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Time


type alias Slo =
    { id : Int
    , name : String
    , serviceKey : String
    , serviceName : String
    , team : { id : Int, name : String }
    , sli : String
    , latencyMs : Maybe Int
    , targetPpm : Int
    , windowDays : Int
    , version : Int
    , unit : String
    , budget : Float
    , consumed : Float
    , remaining : Float
    , consumedShare : Float
    , sliValue : Maybe Float
    , burn1h : Maybe Float
    , burn6h : Maybe Float
    , status : String
    }


type alias BurnPoint =
    { at : Time.Posix
    , burn1h : Maybe Float
    , burn6h : Maybe Float
    , remaining : Maybe Float
    }


type alias Incident =
    { number : Int, title : String, severity : String, status : String, openedAt : Time.Posix }


type alias Detail =
    { slo : Slo
    , burn : List BurnPoint
    , burnDown : List BurnPoint
    , incidents : List Incident
    }


type alias Draft =
    { name : String
    , serviceKey : String
    , sli : String
    , latencyMs : Maybe Int
    , targetPpm : Int
    , windowDays : Int
    }


decoder : D.Decoder Slo
decoder =
    D.succeed Slo
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "serviceKey" D.string)
        |> andMap (D.field "serviceName" D.string)
        |> andMap (D.field "team" (D.map2 (\id name -> { id = id, name = name }) (D.field "id" D.int) (D.field "name" D.string)))
        |> andMap (D.field "sli" D.string)
        |> andMap (D.field "latencyMs" (D.nullable D.int))
        |> andMap (D.field "targetPpm" D.int)
        |> andMap (D.field "windowDays" D.int)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "unit" D.string)
        |> andMap (D.field "budget" D.float)
        |> andMap (D.field "consumed" D.float)
        |> andMap (D.field "remaining" D.float)
        |> andMap (D.field "consumedShare" D.float)
        |> andMap (D.field "sliValue" (D.nullable D.float))
        |> andMap (D.field "burn1h" (D.nullable D.float))
        |> andMap (D.field "burn6h" (D.nullable D.float))
        |> andMap (D.field "status" D.string)


pointDecoder : D.Decoder BurnPoint
pointDecoder =
    D.map4 BurnPoint
        (D.field "at" Api.moment)
        (D.field "burn1h" (D.nullable D.float))
        (D.field "burn6h" (D.nullable D.float))
        (D.field "remaining" (D.nullable D.float))


incidentDecoder : D.Decoder Incident
incidentDecoder =
    D.map5 Incident
        (D.field "number" D.int)
        (D.field "title" D.string)
        (D.field "severity" D.string)
        (D.field "status" D.string)
        (D.field "openedAt" Api.moment)


detailDecoder : D.Decoder Detail
detailDecoder =
    D.map4 Detail
        decoder
        (D.field "burn" (D.list pointDecoder))
        (D.field "burnDown" (D.list pointDecoder))
        (D.field "incidents" (D.list incidentDecoder))


{-| The rows of a list answer.
-}
rowsOf : D.Decoder { a | rows : List b } -> D.Decoder (List b)
rowsOf =
    D.map .rows


loadDetail : Locale -> Int -> (Result Remote.Problem Detail -> msg) -> Cmd msg
loadDetail locale id toMsg =
    Api.get locale ("/slos/" ++ String.fromInt id) detailDecoder toMsg


body : Draft -> List ( String, E.Value ) -> E.Value
body draft extra =
    E.object
        ([ ( "name", E.string draft.name )
         , ( "serviceKey", E.string draft.serviceKey )
         , ( "sli", E.string draft.sli )
         , ( "latencyMs", Maybe.map E.int draft.latencyMs |> Maybe.withDefault E.null )
         , ( "targetPpm", E.int draft.targetPpm )
         , ( "windowDays", E.int draft.windowDays )
         ]
            ++ extra
        )


create : Locale -> Draft -> (KlarApi.Reply Slo -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
create locale draft toMsg =
    Api.send locale "POST" "/slos" (Just (body draft [])) decoder toMsg


{-| PUT with the version the form was opened on: a stale one is a 409.
-}
update : Locale -> Slo -> Draft -> (KlarApi.Reply Slo -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
update locale old draft toMsg =
    Api.send locale
        "PUT"
        ("/slos/" ++ String.fromInt old.id)
        (Just (body draft [ ( "version", E.int old.version ) ]))
        decoder
        toMsg


delete : Locale -> Int -> (KlarApi.Reply () -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
delete locale id toMsg =
    Api.send locale "DELETE" ("/slos/" ++ String.fromInt id) Nothing (D.succeed ()) toMsg


andMap : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
andMap value fn =
    D.map2 (\f v -> f v) fn value
