module Api.Board exposing (Data, Open, Route, decoder)

{-| The answer of `GET /api/board/{date}?depot=`: the day's routes by status (board A), and the
unassigned orders with the routes that can still take work (board B).
-}

import Api
import Json.Decode as D exposing (Decoder)


type alias Route =
    { id : Int
    , code : String
    , driverName : Maybe String
    , plate : Maybe String
    , status : String
    , version : Int
    , stopsTotal : Int
    , stopsDone : Int
    , lateMin : Int
    , slackMin : Maybe Int
    , loadPct : Int
    , lateStops : Int
    , hardViolations : Int
    , shiftStatus : Maybe String
    }


{-| A route of board B: free capacity (none without a vehicle), the smallest slack and its pending orders.
-}
type alias Open =
    { id : Int
    , code : String
    , status : String
    , version : Int
    , freeG : Maybe Int
    , slackMin : Maybe Int
    , orders : List Api.Order
    }


type alias Data =
    { date : String
    , depotId : Int
    , depotName : String
    , loadingBays : Int
    , columns : List ( String, List Route )
    , unassigned : List Api.Order
    , open : List Open
    }


decoder : Decoder Data
decoder =
    D.succeed Data
        |> with "date" D.string
        |> with "depotId" D.int
        |> with "depotName" D.string
        |> with "loadingBays" D.int
        |> with "columns" (D.list (D.map2 Tuple.pair (D.field "status" D.string) (D.field "routes" (D.list routeDecoder))))
        |> with "unassigned" (D.list Api.orderDecoder)
        |> with "open" (D.list openDecoder)


routeDecoder : Decoder Route
routeDecoder =
    D.succeed Route
        |> with "id" D.int
        |> with "code" D.string
        |> with "driverName" (D.nullable D.string)
        |> with "plate" (D.nullable D.string)
        |> with "status" D.string
        |> with "version" D.int
        |> with "stopsTotal" D.int
        |> with "stopsDone" D.int
        |> with "lateMin" D.int
        |> with "slackMin" (D.nullable D.int)
        |> with "loadPct" D.int
        |> with "lateStops" D.int
        |> with "hardViolations" D.int
        |> with "shiftStatus" (D.nullable D.string)


openDecoder : Decoder Open
openDecoder =
    D.succeed Open
        |> with "id" D.int
        |> with "code" D.string
        |> with "status" D.string
        |> with "version" D.int
        |> with "freeG" (D.nullable D.int)
        |> with "slackMin" (D.nullable D.int)
        |> with "orders" (D.list Api.orderDecoder)


with : String -> Decoder a -> Decoder (a -> b) -> Decoder b
with name field =
    D.map2 (|>) (D.field name field)
