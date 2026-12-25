module Api.Exceptions exposing
    ( Crew
    , Detail
    , Option
    , Order
    , Page
    , Remaining
    , Row
    , Stop
    , Target
    , detailDecoder
    , pageDecoder
    )

{-| The exception queue's answers (`GET /api/exceptions`, `/api/exceptions/{id}` and the answers of
acknowledge, assign and resolve, which are the detail again). Instants are Unix milliseconds on
the wire and `Time.Posix` here.
-}

import Json.Decode as D exposing (Decoder)
import Time


type alias Row =
    { id : Int
    , number : String
    , kind : String
    , severity : String
    , status : String
    , orderNumber : Maybe String
    , customer : Maybe String
    , routeId : Maybe Int
    , routeCode : Maybe String
    , depotId : Int
    , depotName : String
    , dueAt : Time.Posix
    , assignedName : Maybe String
    , resolution : String
    , note : String
    , version : Int
    }


type alias Page =
    { items : List Row, total : Int }


type alias Order =
    { id : Int
    , number : String
    , status : String
    , customer : String
    , street : String
    , city : String
    , recipientName : String
    , recipientPhone : String
    , windowFromMin : Int
    , windowToMin : Int
    , attempts : Int
    , attemptsMade : Int
    , maxAttempts : Int
    }


type alias Stop =
    { id : Int, seq : Int, status : String, failureReason : String, etaAt : Time.Posix, service : String, parcels : Int, parcelsDone : Int }


type alias Option =
    { code : String, enabled : Bool, reason : String }


type alias Target =
    { id : Int, code : String, status : String, freeG : Int, cooled : Bool }


{-| A stop that a rescue hands over.
-}
type alias Remaining =
    { orderId : Int, orderNumber : String, seq : Int, recipient : String, weightG : Int, cooled : Bool, routeId : Maybe Int }


type alias Crew =
    { id : Int, name : String, free : Bool, reason : String, route : String }


type alias Detail =
    { row : Row
    , order : Maybe Order
    , stop : Maybe Stop
    , routeStatus : Maybe String
    , resolutions : List Option
    , default : String
    , targets : List Target
    , drivers : List Crew
    , vehicles : List Crew
    , message : String
    , remaining : List Remaining
    }


remainingDecoder : Decoder Remaining
remainingDecoder =
    D.map7 Remaining
        (D.field "orderId" D.int)
        (D.field "orderNumber" D.string)
        (D.field "seq" D.int)
        (D.field "recipient" D.string)
        (D.field "weightG" D.int)
        (D.field "cooled" D.bool)
        (D.field "routeId" (D.nullable D.int))


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    andMap (D.field name decoder)


time : Decoder Time.Posix
time =
    D.map Time.millisToPosix D.int


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> field "id" D.int
        |> field "number" D.string
        |> field "kind" D.string
        |> field "severity" D.string
        |> field "status" D.string
        |> field "orderNumber" (D.nullable D.string)
        |> field "customer" (D.nullable D.string)
        |> field "routeId" (D.nullable D.int)
        |> field "routeCode" (D.nullable D.string)
        |> field "depotId" D.int
        |> field "depotName" D.string
        |> field "dueAt" time
        |> field "assignedName" (D.nullable D.string)
        |> field "resolution" D.string
        |> field "note" D.string
        |> field "version" D.int


pageDecoder : Decoder Page
pageDecoder =
    D.map2 Page (D.field "items" (D.list rowDecoder)) (D.field "total" D.int)


orderDecoder : Decoder Order
orderDecoder =
    D.succeed Order
        |> field "id" D.int
        |> field "number" D.string
        |> field "status" D.string
        |> field "customer" D.string
        |> field "street" D.string
        |> field "city" D.string
        |> field "recipientName" D.string
        |> field "recipientPhone" D.string
        |> field "windowFromMin" D.int
        |> field "windowToMin" D.int
        |> field "attempts" D.int
        |> field "attemptsMade" D.int
        |> field "maxAttempts" D.int


stopDecoder : Decoder Stop
stopDecoder =
    D.map8 Stop
        (D.field "id" D.int)
        (D.field "seq" D.int)
        (D.field "status" D.string)
        (D.field "failureReason" D.string)
        (D.field "etaAt" time)
        (D.field "service" D.string)
        (D.field "parcels" D.int)
        (D.field "parcelsDone" D.int)


optionDecoder : Decoder Option
optionDecoder =
    D.map3 Option
        (D.field "code" D.string)
        (D.field "enabled" D.bool)
        (D.oneOf [ D.field "reason" D.string, D.succeed "" ])


crewDecoder : Decoder Crew
crewDecoder =
    D.map5 Crew
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "free" D.bool)
        (D.oneOf [ D.field "reason" D.string, D.succeed "" ])
        (D.oneOf [ D.field "route" D.string, D.succeed "" ])


targetDecoder : Decoder Target
targetDecoder =
    D.map5 Target (D.field "id" D.int) (D.field "code" D.string) (D.field "status" D.string) (D.field "freeG" D.int) (D.field "cooled" D.bool)


detailDecoder : Decoder Detail
detailDecoder =
    D.succeed Detail
        |> andMap rowDecoder
        |> field "order" (D.nullable orderDecoder)
        |> field "stop" (D.nullable stopDecoder)
        |> field "route" (D.nullable (D.field "status" D.string))
        |> field "resolutions" (D.list optionDecoder)
        |> field "defaultResolution" D.string
        |> field "targets" (D.list targetDecoder)
        |> field "drivers" (D.list crewDecoder)
        |> field "vehicles" (D.list crewDecoder)
        |> field "message" D.string
        |> field "remaining" (D.list remainingDecoder)
