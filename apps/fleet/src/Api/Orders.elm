module Api.Orders exposing
    ( Address
    , Attempt
    , Detail
    , Exception
    , File
    , Message
    , Stop
    , Tracking
    , Trail
    , decoder
    , fileDecoder
    , trailDecoder
    )

{-| The order answer of `GET /api/orders/{id}` and of the four actions on it: the order, its
address and recipient, the current stop, and the lists the page's tabs show. Instants are Unix
milliseconds on the wire and `Time.Posix` here.
-}

import Json.Decode as D exposing (Decoder)
import Time


type alias Address =
    { id : Int
    , kind : String
    , label : String
    , street : String
    , postalCode : String
    , city : String
    , accessNote : String
    }


type alias Stop =
    { id : Int
    , routeId : Int
    , attempt : Int
    , seq : Int
    , status : String
    , plannedArrivalAt : Time.Posix
    , etaAt : Time.Posix
    }


type alias Attempt =
    { stopId : Int
    , attempt : Int
    , routeId : Int
    , routeCode : String
    , status : String
    , completedAt : Maybe Time.Posix
    , lateMin : Int
    , failureReason : String
    , recipient : String
    , service : String
    , parcels : Int
    , parcelsDone : Int
    }


type alias Tracking =
    { at : Time.Posix, kind : String, actor : String, detail : String }


type alias File =
    { id : Int
    , kind : String
    , filename : String
    , contentType : String
    , size : Int
    , uploadedBy : String
    , at : Time.Posix
    , url : String
    }


type alias Message =
    { id : Int, at : Time.Posix, channel : String, template : String, recipient : String, body : String }


type alias Exception =
    { id : Int
    , number : String
    , kind : String
    , severity : String
    , status : String
    , openedAt : Time.Posix
    , resolution : String
    }


type alias Trail =
    { at : Time.Posix, userName : String, action : String, summary : String }


type alias Detail =
    { id : Int
    , number : String
    , customerId : Int
    , customer : String
    , city : String
    , depotId : Int
    , depotName : String
    , language : String
    , service : String
    , status : String
    , dueOn : String
    , windowFromMin : Int
    , windowToMin : Int
    , priority : String
    , weightG : Int
    , volumeL : Int
    , parcels : Int
    , cooled : Bool
    , needsTailLift : Bool
    , podRequired : Bool
    , codeRequired : Bool
    , codMinor : Int
    , priceMinor : Int
    , attempts : Int
    , routeId : Maybe Int
    , routeCode : Maybe String
    , version : Int
    , address : Address
    , recipientName : String
    , recipientPhone : String
    , reference : String
    , instructions : String
    , deliveryCode : Maybe String
    , deliveredAt : Maybe Time.Posix
    , createdAt : Time.Posix
    , stop : Maybe Stop
    , attemptsMade : Int
    , maxAttempts : Int
    , attemptList : List Attempt
    , tracking : List Tracking
    , files : List File
    , messages : List Message
    , exceptions : List Exception
    , trail : List Trail
    , standing : Maybe Standing
    }


{-| The standing order this order was made from: its rule text and first day.
-}
type alias Standing =
    { id : Int, rrule : String, startOn : String }


instant : Decoder Time.Posix
instant =
    D.map Time.millisToPosix D.int


with : String -> Decoder a -> Decoder (a -> b) -> Decoder b
with name field =
    D.map2 (|>) (D.field name field)


optional : String -> Decoder a -> a -> Decoder (a -> b) -> Decoder b
optional name field fallback =
    D.map2 (|>) (D.oneOf [ D.field name field, D.succeed fallback ])


decoder : Decoder Detail
decoder =
    D.succeed Detail
        |> with "id" D.int
        |> with "number" D.string
        |> with "customerId" D.int
        |> with "customer" D.string
        |> with "city" D.string
        |> with "depotId" D.int
        |> with "depotName" D.string
        |> with "language" D.string
        |> with "service" D.string
        |> with "status" D.string
        |> with "dueOn" D.string
        |> with "windowFromMin" D.int
        |> with "windowToMin" D.int
        |> with "priority" D.string
        |> with "weightG" D.int
        |> with "volumeL" D.int
        |> with "parcels" D.int
        |> with "cooled" D.bool
        |> with "needsTailLift" D.bool
        |> with "podRequired" D.bool
        |> with "codeRequired" D.bool
        |> with "codMinor" D.int
        |> with "priceMinor" D.int
        |> with "attempts" D.int
        |> with "routeId" (D.nullable D.int)
        |> with "routeCode" (D.nullable D.string)
        |> with "version" D.int
        |> with "address" addressDecoder
        |> with "recipientName" D.string
        |> with "recipientPhone" D.string
        |> with "reference" D.string
        |> with "instructions" D.string
        |> optional "deliveryCode" (D.nullable D.string) Nothing
        |> with "deliveredAt" (D.nullable instant)
        |> with "createdAt" instant
        |> with "stop" (D.nullable stopDecoder)
        |> with "attemptsMade" D.int
        |> with "maxAttempts" D.int
        |> with "attemptList" (D.list attemptDecoder)
        |> with "tracking" (D.list trackingDecoder)
        |> with "files" (D.list fileDecoder)
        |> with "messages" (D.list messageDecoder)
        |> with "exceptions" (D.list exceptionDecoder)
        |> with "trail" (D.list trailDecoder)
        |> with "standing" (D.nullable (D.map3 Standing (D.field "id" D.int) (D.field "rrule" D.string) (D.field "startOn" D.string)))


addressDecoder : Decoder Address
addressDecoder =
    D.map7 Address
        (D.field "id" D.int)
        (D.field "kind" D.string)
        (D.field "label" D.string)
        (D.field "street" D.string)
        (D.field "postalCode" D.string)
        (D.field "city" D.string)
        (D.field "accessNote" D.string)


stopDecoder : Decoder Stop
stopDecoder =
    D.map7 Stop
        (D.field "id" D.int)
        (D.field "routeId" D.int)
        (D.field "attempt" D.int)
        (D.field "seq" D.int)
        (D.field "status" D.string)
        (D.field "plannedArrivalAt" instant)
        (D.field "etaAt" instant)


attemptDecoder : Decoder Attempt
attemptDecoder =
    D.succeed Attempt
        |> with "stopId" D.int
        |> with "attempt" D.int
        |> with "routeId" D.int
        |> with "routeCode" D.string
        |> with "status" D.string
        |> with "completedAt" (D.nullable instant)
        |> with "lateMin" D.int
        |> with "failureReason" D.string
        |> with "recipient" D.string
        |> with "service" D.string
        |> with "parcels" D.int
        |> with "parcelsDone" D.int


trackingDecoder : Decoder Tracking
trackingDecoder =
    D.map4 Tracking
        (D.field "at" instant)
        (D.field "kind" D.string)
        (D.field "actor" D.string)
        (D.field "detail" D.string)


fileDecoder : Decoder File
fileDecoder =
    D.succeed File
        |> with "id" D.int
        |> with "kind" D.string
        |> with "filename" D.string
        |> with "contentType" D.string
        |> with "size" D.int
        |> with "uploadedBy" D.string
        |> with "at" instant
        |> with "url" D.string


messageDecoder : Decoder Message
messageDecoder =
    D.map6 Message
        (D.field "id" D.int)
        (D.field "at" instant)
        (D.field "channel" D.string)
        (D.field "template" D.string)
        (D.field "recipient" D.string)
        (D.field "body" D.string)


exceptionDecoder : Decoder Exception
exceptionDecoder =
    D.succeed Exception
        |> with "id" D.int
        |> with "number" D.string
        |> with "kind" D.string
        |> with "severity" D.string
        |> with "status" D.string
        |> with "openedAt" instant
        |> with "resolution" D.string


trailDecoder : Decoder Trail
trailDecoder =
    D.map4 Trail
        (D.field "at" instant)
        (D.field "userName" D.string)
        (D.field "action" D.string)
        (D.field "summary" D.string)
