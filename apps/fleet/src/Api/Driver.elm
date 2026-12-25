module Api.Driver exposing
    ( Outcome(..)
    , Route
    , Sheet
    , Stop
    , outcomeName
    , replaceStop
    , sheetDecoder
    , stopDecoder
    )

{-| The driver's run sheet as the server answers it (`GET /api/my/route`, and the stop that an
arrival or a recording answers with): the route, and each stop with the recipient, the address,
the access note and what the stop needs. The delivery code is never in it: only `codeRequired`.
-}

import Api.Orders as Orders
import Api.Problem as Problem exposing (Change)
import Json.Decode as D exposing (Decoder)
import Time


type alias Route =
    { id : Int
    , code : String
    , plannedOn : String
    , status : String
    , version : Int
    , plate : String
    , stopsTotal : Int
    , stopsDone : Int
    , checkState : String
    , closedOut : Bool
    , problem : String
    , changes : List Change
    }


type alias Stop =
    { id : Int
    , routeId : Int
    , seq : Int
    , version : Int
    , status : String
    , attempt : Int
    , orderId : Int
    , orderNumber : String
    , customer : String
    , recipient : String
    , phone : String
    , street : String
    , postalCode : String
    , city : String
    , accessNote : String
    , instructions : String
    , service : String
    , parcels : Int
    , weightG : Int
    , cooled : Bool
    , windowFromMin : Int
    , windowToMin : Int
    , etaAt : Time.Posix
    , arrivedAt : Maybe Time.Posix
    , completedAt : Maybe Time.Posix
    , podRequired : Bool
    , codeRequired : Bool
    , codMinor : Int
    , failureReason : String
    , lateMin : Int
    , parcelsDone : Int
    , files : List Orders.File
    }


type alias Sheet =
    { route : Route, stops : List Stop }


{-| The three results of a stop.
-}
type Outcome
    = Delivered
    | Partial
    | Failed


outcomeName : Outcome -> String
outcomeName outcome =
    case outcome of
        Delivered ->
            "delivered"

        Partial ->
            "partial"

        Failed ->
            "failed"


{-| A stop the server just answered with takes the place of the one on the sheet; the route's
count of recorded stops follows the stops.
-}
replaceStop : Stop -> Sheet -> Sheet
replaceStop stop sheet =
    let
        stops =
            List.map
                (\old ->
                    if old.id == stop.id then
                        stop

                    else
                        old
                )
                sheet.stops

        route =
            sheet.route
    in
    { route = { route | stopsDone = List.length (List.filter (\s -> s.status /= "pending" && s.status /= "arrived") stops) }
    , stops = stops
    }


sheetDecoder : Decoder Sheet
sheetDecoder =
    D.map2 Sheet
        (D.field "route" routeDecoder)
        (D.field "stops" (D.list stopDecoder))


routeDecoder : Decoder Route
routeDecoder =
    D.succeed Route
        |> with "id" D.int
        |> with "code" D.string
        |> with "plannedOn" D.string
        |> with "status" D.string
        |> with "version" D.int
        |> with "plate" D.string
        |> with "stopsTotal" D.int
        |> with "stopsDone" D.int
        |> with "checkState" D.string
        |> with "closedOut" D.bool
        |> with "problem" D.string
        |> with "changes" (D.list Problem.changeDecoder)


instant : Decoder Time.Posix
instant =
    D.map Time.millisToPosix D.int


stopDecoder : Decoder Stop
stopDecoder =
    D.succeed Stop
        |> with "id" D.int
        |> with "routeId" D.int
        |> with "seq" D.int
        |> with "version" D.int
        |> with "status" D.string
        |> with "attempt" D.int
        |> with "orderId" D.int
        |> with "orderNumber" D.string
        |> with "customer" D.string
        |> with "recipientName" D.string
        |> with "recipientPhone" D.string
        |> with "street" D.string
        |> with "postalCode" D.string
        |> with "city" D.string
        |> with "accessNote" D.string
        |> with "instructions" D.string
        |> with "service" D.string
        |> with "parcels" D.int
        |> with "weightG" D.int
        |> with "cooled" D.bool
        |> with "windowFromMin" D.int
        |> with "windowToMin" D.int
        |> with "etaAt" instant
        |> with "arrivedAt" (D.nullable instant)
        |> with "completedAt" (D.nullable instant)
        |> with "podRequired" D.bool
        |> with "codeRequired" D.bool
        |> with "codMinor" D.int
        |> with "failureReason" D.string
        |> with "lateMin" D.int
        |> with "parcelsDone" D.int
        |> with "files" (D.list Orders.fileDecoder)


with : String -> Decoder a -> Decoder (a -> b) -> Decoder b
with name field =
    D.map2 (|>) (D.field name field)
