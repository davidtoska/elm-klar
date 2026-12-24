module Api.CloseOut exposing (Check, CheckForm, Closed, Return, Sheet, checkFormDecoder, sheetDecoder)

{-| The start and the end of a route as the server answers them: the vehicle check
(`GET`/`POST /api/my/route/check`) and the close-out (`/api/routes/{id}/closeout`).
-}

import Json.Decode as D exposing (Decoder)
import Time


{-| A check that was made. `severity` is empty (no defect), `minor` or `unsafe`.
-}
type alias Check =
    { at : Time.Posix
    , plate : String
    , odometerKm : Int
    , defects : String
    , severity : String
    , workOrderId : Maybe Int
    , workOrderNumber : String
    }


{-| What the check form needs. `state` is missing, ok or unsafe.
-}
type alias CheckForm =
    { code : String
    , status : String
    , plate : String
    , vehicleStatus : String
    , odometerKm : Int
    , items : List String
    , state : String
    , check : Maybe Check
    }


{-| A stop whose parcels the vehicle should bring back.
-}
type alias Return =
    { orderId : Int
    , orderNumber : String
    , seq : Int
    , customer : String
    , parcels : Int
    , reason : String
    }


type alias Closed =
    { at : Time.Posix
    , odometerKm : Int
    , codExpectedMinor : Int
    , codHandedMinor : Int
    , returnedParcels : Int
    , missingParcels : Int
    , note : String
    , closedBy : String
    }


type alias Sheet =
    { routeId : Int
    , code : String
    , status : String
    , version : Int
    , plate : String
    , openStops : Int
    , startKm : Int
    , plannedKm : Int
    , codExpectedMinor : Int
    , returns : List Return
    , check : Maybe Check
    , closed : Maybe Closed
    }


checkFormDecoder : Decoder CheckForm
checkFormDecoder =
    D.map8 CheckForm
        (D.field "code" D.string)
        (D.field "status" D.string)
        (D.field "plate" D.string)
        (D.field "vehicleStatus" D.string)
        (D.field "odometerKm" D.int)
        (D.field "items" (D.list D.string))
        (D.field "state" D.string)
        (D.field "check" (D.nullable checkDecoder))


checkDecoder : Decoder Check
checkDecoder =
    D.map7 Check
        (D.field "at" instant)
        (D.field "plate" D.string)
        (D.field "odometerKm" D.int)
        (D.field "defects" D.string)
        (D.field "severity" D.string)
        (D.field "workOrderId" (D.nullable D.int))
        (D.field "workOrderNumber" D.string)


sheetDecoder : Decoder Sheet
sheetDecoder =
    D.succeed Sheet
        |> with "routeId" D.int
        |> with "code" D.string
        |> with "status" D.string
        |> with "version" D.int
        |> with "plate" D.string
        |> with "openStops" D.int
        |> with "startKm" D.int
        |> with "plannedKm" D.int
        |> with "codExpectedMinor" D.int
        |> with "returns" (D.list returnDecoder)
        |> with "check" (D.nullable checkDecoder)
        |> with "closeout" (D.nullable closedDecoder)


returnDecoder : Decoder Return
returnDecoder =
    D.map6 Return
        (D.field "orderId" D.int)
        (D.field "orderNumber" D.string)
        (D.field "seq" D.int)
        (D.field "customer" D.string)
        (D.field "parcels" D.int)
        (D.field "reason" D.string)


closedDecoder : Decoder Closed
closedDecoder =
    D.map8 Closed
        (D.field "at" instant)
        (D.field "odometerKm" D.int)
        (D.field "codExpectedMinor" D.int)
        (D.field "codHandedMinor" D.int)
        (D.field "returnedParcels" D.int)
        (D.field "missingParcels" D.int)
        (D.field "note" D.string)
        (D.field "closedBy" D.string)


instant : Decoder Time.Posix
instant =
    D.map Time.millisToPosix D.int


with : String -> Decoder a -> Decoder (a -> b) -> Decoder b
with name field =
    D.map2 (|>) (D.field name field)
