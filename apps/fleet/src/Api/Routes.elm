module Api.Routes exposing
    ( Crew
    , Day
    , Detail
    , Plan
    , PlanStop
    , Point
    , Row
    , Stop
    , Violation
    , dayDecoder
    , decoder
    , planDecoder
    , rowDecoder
    , statusBody
    )

{-| The route answers: a row of `GET /api/routes`, and the route page's answer of
`GET /api/routes/{id}` (also the answer of a status move): the route as stored, its stops, the plan
computed now (times, totals, violations, the schematic's points and `extentKm`) and the trail.
Instants are Unix milliseconds on the wire and `Time.Posix` here.
-}

import Api
import Api.Orders as Orders
import Api.Problem as Problem
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Time


type alias Row =
    { id : Int
    , code : String
    , depotId : Int
    , depotName : String
    , plannedOn : String
    , driverId : Maybe Int
    , driverName : Maybe String
    , vehicleId : Maybe Int
    , plate : Maybe String
    , status : String
    , departsAt : Time.Posix
    , plannedEndAt : Time.Posix
    , plannedKmX10 : Int
    , plannedDriveMin : Int
    , plannedBreakMin : Int
    , peakG : Int
    , peakL : Int
    , hardViolations : Int
    , lateStops : Int
    , stopsTotal : Int
    , stopsDone : Int
    , note : String
    , version : Int
    , capacityG : Maybe Int
    , capacityL : Maybe Int
    , shiftStatus : Maybe String
    , actualKmX10 : Maybe Int
    }


type alias Stop =
    { id : Int
    , orderId : Int
    , orderNumber : String
    , customer : String
    , street : String
    , city : String
    , attempt : Int
    , seq : Int
    , status : String
    , plannedArrivalAt : Time.Posix
    , etaAt : Time.Posix
    , arrivedAt : Maybe Time.Posix
    , completedAt : Maybe Time.Posix
    , onTime : Maybe Bool
    , lateMin : Int
    , windowFromMin : Int
    , windowToMin : Int
    , weightG : Int
    , parcels : Int
    , recipientName : String
    , recipientPhone : String
    , service : String
    , parcelsDone : Int
    }


{-| A rule the plan breaks: a code, whether it is a hard rule, and the stop or numbers it names.
-}
type alias Violation =
    { code : String
    , hard : Bool
    , seq : Int
    , order : String
    , minutes : Int
    , other : String
    }


{-| A point of the schematic, in metres from the depot. `kind` is depot, done, remaining or late.
-}
type alias Point =
    { kind : String, seq : Int, label : String, xM : Int, yM : Int }


type alias PlanStop =
    { seq : Int
    , orderId : Int
    , orderNumber : String
    , arrivalAt : Time.Posix
    , slackMin : Int
    , lateMin : Int
    , loadG : Int
    }


type alias Plan =
    { departsAt : Time.Posix
    , returnsAt : Time.Posix
    , kmX10 : Int
    , driveMin : Int
    , serviceMin : Int
    , waitMin : Int
    , breakMin : Int
    , peakG : Int
    , peakL : Int
    , lateStops : Int
    , stops : List PlanStop
    , violations : List Violation
    , points : List Point
    , extentKm : Int
    }


type alias Detail =
    { route : Row
    , stops : List Stop
    , plan : Plan
    , trail : List Orders.Trail
    , problem : String
    , unseen : List Problem.Change
    }


{-| A driver or a vehicle of the depot on the day: free or not, and why not (onRoute, absent,
inactive, workshop, retired, workOrder) with the route that holds it. A vehicle also says what it
carries and whether the driving rules apply to it.
-}
type alias Crew =
    { id : Int
    , name : String
    , free : Bool
    , reason : String
    , route : String
    , capacityG : Int
    , cooled : Bool
    , tailLift : Bool
    , regulated : Bool
    }


{-| `GET /api/plan/{date}?depot=`, as the sequence editor reads it: the day's unplanned orders, the
depot's drivers and vehicles, and the daily driving limit.
-}
type alias Day =
    { unplanned : List Api.Order
    , drivers : List Crew
    , vehicles : List Crew
    , maxDailyDriveMin : Int
    }


dayDecoder : Decoder Day
dayDecoder =
    D.map4 Day
        (D.field "unplanned" (D.list Api.orderDecoder))
        (D.field "drivers" (D.list crewDecoder))
        (D.field "vehicles" (D.list crewDecoder))
        (D.field "maxDailyDriveMin" D.int)


crewDecoder : Decoder Crew
crewDecoder =
    let
        optional name field fallback =
            D.oneOf [ D.field name field, D.succeed fallback ]
    in
    D.succeed Crew
        |> with "id" D.int
        |> with "name" D.string
        |> with "free" D.bool
        |> D.map2 (|>) (optional "reason" D.string "")
        |> D.map2 (|>) (optional "route" D.string "")
        |> D.map2 (|>) (optional "capacityG" D.int 0)
        |> D.map2 (|>) (optional "cooled" D.bool False)
        |> D.map2 (|>) (optional "tailLift" D.bool False)
        |> D.map2 (|>) (optional "regulated" D.bool False)


instant : Decoder Time.Posix
instant =
    D.map Time.millisToPosix D.int


with : String -> Decoder a -> Decoder (a -> b) -> Decoder b
with name field =
    D.map2 (|>) (D.field name field)


{-| The body of a status move: the state to go to, and the version the person saw.
-}
statusBody : String -> Int -> E.Value
statusBody to version =
    E.object [ ( "to", E.string to ), ( "version", E.int version ) ]


decoder : Decoder Detail
decoder =
    D.map6 Detail
        rowDecoder
        (D.field "stops" (D.list stopDecoder))
        (D.field "plan" planDecoder)
        (D.field "trail" (D.list Orders.trailDecoder))
        (D.field "problem" D.string)
        (D.field "unseen" (D.list Problem.changeDecoder))


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> with "id" D.int
        |> with "code" D.string
        |> with "depotId" D.int
        |> with "depotName" D.string
        |> with "plannedOn" D.string
        |> with "driverId" (D.nullable D.int)
        |> with "driverName" (D.nullable D.string)
        |> with "vehicleId" (D.nullable D.int)
        |> with "plate" (D.nullable D.string)
        |> with "status" D.string
        |> with "departsAt" instant
        |> with "plannedEndAt" instant
        |> with "plannedKmX10" D.int
        |> with "plannedDriveMin" D.int
        |> with "plannedBreakMin" D.int
        |> with "peakG" D.int
        |> with "peakL" D.int
        |> with "hardViolations" D.int
        |> with "lateStops" D.int
        |> with "stopsTotal" D.int
        |> with "stopsDone" D.int
        |> with "note" D.string
        |> with "version" D.int
        |> with "capacityG" (D.nullable D.int)
        |> with "capacityL" (D.nullable D.int)
        |> with "shiftStatus" (D.nullable D.string)
        |> with "actualKmX10" (D.nullable D.int)


stopDecoder : Decoder Stop
stopDecoder =
    D.succeed Stop
        |> with "id" D.int
        |> with "orderId" D.int
        |> with "orderNumber" D.string
        |> with "customer" D.string
        |> with "street" D.string
        |> with "city" D.string
        |> with "attempt" D.int
        |> with "seq" D.int
        |> with "status" D.string
        |> with "plannedArrivalAt" instant
        |> with "etaAt" instant
        |> with "arrivedAt" (D.nullable instant)
        |> with "completedAt" (D.nullable instant)
        |> with "onTime" (D.nullable D.bool)
        |> with "lateMin" D.int
        |> with "windowFromMin" D.int
        |> with "windowToMin" D.int
        |> with "weightG" D.int
        |> with "parcels" D.int
        |> with "recipientName" D.string
        |> with "recipientPhone" D.string
        |> with "service" D.string
        |> with "parcelsDone" D.int


planDecoder : Decoder Plan
planDecoder =
    D.succeed Plan
        |> with "departsAt" instant
        |> with "returnsAt" instant
        |> with "kmX10" D.int
        |> with "driveMin" D.int
        |> with "serviceMin" D.int
        |> with "waitMin" D.int
        |> with "breakMin" D.int
        |> with "peakG" D.int
        |> with "peakL" D.int
        |> with "lateStops" D.int
        |> with "stops" (D.list planStopDecoder)
        |> with "violations" (D.oneOf [ D.list violationDecoder, D.null [] ])
        |> with "points" (D.list pointDecoder)
        |> with "extentKm" D.int


planStopDecoder : Decoder PlanStop
planStopDecoder =
    D.map7 PlanStop
        (D.field "seq" D.int)
        (D.field "orderId" D.int)
        (D.field "orderNumber" D.string)
        (D.field "arrivalAt" instant)
        (D.field "slackMin" D.int)
        (D.field "lateMin" D.int)
        (D.field "loadG" D.int)


violationDecoder : Decoder Violation
violationDecoder =
    D.map6 Violation
        (D.field "code" D.string)
        (D.field "hard" D.bool)
        (D.oneOf [ D.field "seq" D.int, D.succeed 0 ])
        (D.oneOf [ D.field "order" D.string, D.succeed "" ])
        (D.oneOf [ D.field "minutes" D.int, D.succeed 0 ])
        (D.oneOf [ D.field "other" D.string, D.succeed "" ])


pointDecoder : Decoder Point
pointDecoder =
    D.map5 Point
        (D.field "kind" D.string)
        (D.field "seq" D.int)
        (D.field "label" D.string)
        (D.field "xM" D.int)
        (D.field "yM" D.int)
