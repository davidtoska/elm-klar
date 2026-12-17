module Api.Vehicles exposing
    ( Detail
    , Plan
    , Row
    , Use
    , UseWeek
    , WorkOrder
    , detailDecoder
    , rowDecoder
    , useDecoder
    , useUrl
    )

{-| What the vehicle screens (plan screens 20-22) ask the server for: a vehicle as the list shows
it, the detail with its plans, work orders and history, and the use per week.
-}

import Api.Customers exposing (Change, TrailEntry)
import Json.Decode as D exposing (Decoder)


type alias Row =
    { id : Int
    , plate : String
    , depotId : Int
    , depotName : String
    , kind : String
    , model : String
    , capacityG : Int
    , capacityL : Int
    , minLicence : String
    , cooled : Bool
    , regulated : Bool
    , rangeKm : Maybe Int
    , tailLift : Bool
    , status : String
    , odometerKm : Int
    , nextDueOn : Maybe String
    , version : Int
    }


type alias Plan =
    { id : Int
    , title : String
    , kind : String
    , basis : String
    , everyDays : Maybe Int
    , everyKm : Maybe Int
    , lastDoneOn : Maybe String
    , lastDoneKm : Maybe Int
    , nextDueOn : Maybe String
    , nextDueKm : Maybe Int
    }


type alias WorkOrder =
    { id : Int
    , number : String
    , kind : String
    , title : String
    , status : String
    , dueOn : String
    , fromOn : Maybe String
    , toOn : Maybe String
    }


type alias Detail =
    { row : Row
    , kmMinor : Int
    , dayMinor : Int
    , registeredOn : String
    , plans : List Plan
    , workOrders : List WorkOrder
    , trail : List TrailEntry
    }


type alias UseWeek =
    { weekStart : String
    , km : Int
    , loadPct : Int
    , routes : Int
    , workshopDays : Int
    }


type alias Use =
    { from : String
    , to : String
    , weeks : List UseWeek
    }


required : String -> Decoder a -> Decoder (a -> b) -> Decoder b
required name decoder =
    D.map2 (|>) (D.field name decoder)


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> required "id" D.int
        |> required "plate" D.string
        |> required "depotId" D.int
        |> required "depotName" D.string
        |> required "kind" D.string
        |> required "model" D.string
        |> required "capacityG" D.int
        |> required "capacityL" D.int
        |> required "minLicence" D.string
        |> required "cooled" D.bool
        |> required "regulated" D.bool
        |> required "rangeKm" (D.nullable D.int)
        |> required "tailLift" D.bool
        |> required "status" D.string
        |> required "odometerKm" D.int
        |> required "nextDueOn" (D.nullable D.string)
        |> required "version" D.int


planDecoder : Decoder Plan
planDecoder =
    D.succeed Plan
        |> required "id" D.int
        |> required "title" D.string
        |> required "kind" D.string
        |> required "basis" D.string
        |> required "everyDays" (D.nullable D.int)
        |> required "everyKm" (D.nullable D.int)
        |> required "lastDoneOn" (D.nullable D.string)
        |> required "lastDoneKm" (D.nullable D.int)
        |> required "nextDueOn" (D.nullable D.string)
        |> required "nextDueKm" (D.nullable D.int)


workOrderDecoder : Decoder WorkOrder
workOrderDecoder =
    D.succeed WorkOrder
        |> required "id" D.int
        |> required "number" D.string
        |> required "kind" D.string
        |> required "title" D.string
        |> required "status" D.string
        |> required "dueOn" D.string
        |> required "fromOn" (D.nullable D.string)
        |> required "toOn" (D.nullable D.string)


trailDecoder : Decoder TrailEntry
trailDecoder =
    let
        text =
            D.oneOf [ D.string, D.map String.fromInt D.int, D.succeed "" ]

        change =
            D.map3 Change (D.field "field" D.string) (D.field "from" text) (D.field "to" text)
    in
    D.succeed TrailEntry
        |> required "id" D.int
        |> required "at" D.int
        |> required "userName" D.string
        |> required "action" D.string
        |> required "summary" D.string
        |> required "detail" (D.oneOf [ D.field "changes" (D.list change), D.succeed [] ])


detailDecoder : Decoder Detail
detailDecoder =
    D.map7 Detail
        rowDecoder
        (D.field "kmMinor" D.int)
        (D.field "dayMinor" D.int)
        (D.field "registeredOn" D.string)
        (D.field "plans" (D.list planDecoder))
        (D.field "workOrders" (D.list workOrderDecoder))
        (D.field "trail" (D.list trailDecoder))


useUrl : Int -> String
useUrl id =
    "/api/vehicles/" ++ String.fromInt id ++ "/use"


useDecoder : Decoder Use
useDecoder =
    D.map3 Use
        (D.field "from" D.string)
        (D.field "to" D.string)
        (D.field "weeks"
            (D.list
                (D.succeed UseWeek
                    |> required "weekStart" D.string
                    |> required "km" D.int
                    |> required "loadPct" D.int
                    |> required "routes" D.int
                    |> required "workshopDays" D.int
                )
            )
        )
