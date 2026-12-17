module Api.Drivers exposing
    ( Absence
    , Detail
    , Hours
    , Impact
    , ImpactRoute
    , ImpactShift
    , Row
    , Saved
    , Shift
    , TripRow
    , absenceDecoder
    , detailDecoder
    , impactDecoder
    , impactUrl
    , rowDecoder
    , savedDecoder
    )

{-| What the driver screens (plan screens 17-19) ask the server for: a driver as the list and
the page show them, the hours block, the shifts, routes and absences of the page, and what an
absence would hit before it is saved.
-}

import Api.Customers exposing (Change, TrailEntry)
import Json.Decode as D exposing (Decoder)


type alias Row =
    { id : Int
    , employeeNo : String
    , name : String
    , phone : String
    , depotId : Int
    , depotName : String
    , licence : String
    , licenceExpiresOn : String
    , coldChain : Bool
    , contractMinWeek : Int
    , hourlyMinor : Int
    , active : Bool
    , absent : Bool
    , version : Int
    }


type alias Hours =
    { weekStart : String
    , weekMin : Int
    , avg4Min : Int
    , contractMin : Int
    , driveWeekMin : Int
    , driveLimitMin : Int
    , subject : Bool
    }


type alias Shift =
    { id : Int, startsAt : Int, endsAt : Int, kind : String, status : String }


type alias TripRow =
    { id : Int, code : String, plannedOn : String, status : String, stops : Int }


type alias Absence =
    { id : Int, driverId : Int, driverName : String, fromOn : String, toOn : String, kind : String, note : String }


type alias Detail =
    { row : Row
    , licenceDays : Int
    , hours : Hours
    , onTimeRate : Maybe Float
    , shifts : List Shift
    , routes : List TripRow
    , absences : List Absence
    , trail : List TrailEntry
    }


type alias ImpactShift =
    { id : Int, startsAt : Int, endsAt : Int, status : String }


type alias ImpactRoute =
    { id : Int, code : String, plannedOn : String, status : String, stops : Int, effect : String }


type alias Impact =
    { shifts : List ImpactShift, routes : List ImpactRoute }


{-| What entering an absence answered.
-}
type alias Saved =
    { absence : Absence
    , cancelledShifts : Int
    , unassignedRoutes : List String
    , exceptions : List String
    }


required : String -> Decoder a -> Decoder (a -> b) -> Decoder b
required name decoder =
    D.map2 (|>) (D.field name decoder)


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> required "id" D.int
        |> required "employeeNo" D.string
        |> required "name" D.string
        |> required "phone" D.string
        |> required "depotId" D.int
        |> required "depotName" D.string
        |> required "licence" D.string
        |> required "licenceExpiresOn" D.string
        |> required "coldChain" D.bool
        |> required "contractMinWeek" D.int
        |> required "hourlyMinor" D.int
        |> required "active" D.bool
        |> required "absent" D.bool
        |> required "version" D.int


hoursDecoder : Decoder Hours
hoursDecoder =
    D.succeed Hours
        |> required "weekStart" D.string
        |> required "weekMin" D.int
        |> required "avg4Min" D.int
        |> required "contractMin" D.int
        |> required "driveWeekMin" D.int
        |> required "driveLimitMin" D.int
        |> required "subject" D.bool


shiftDecoder : Decoder Shift
shiftDecoder =
    D.succeed Shift
        |> required "id" D.int
        |> required "startsAt" D.int
        |> required "endsAt" D.int
        |> required "kind" D.string
        |> required "status" D.string


tripDecoder : Decoder TripRow
tripDecoder =
    D.succeed TripRow
        |> required "id" D.int
        |> required "code" D.string
        |> required "plannedOn" D.string
        |> required "status" D.string
        |> required "stops" D.int


absenceDecoder : Decoder Absence
absenceDecoder =
    D.succeed Absence
        |> required "id" D.int
        |> required "driverId" D.int
        |> required "driverName" D.string
        |> required "fromOn" D.string
        |> required "toOn" D.string
        |> required "kind" D.string
        |> required "note" D.string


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
    D.map8 Detail
        rowDecoder
        (D.field "licenceDays" D.int)
        (D.field "hours" hoursDecoder)
        (D.field "onTimeRate" (D.nullable D.float))
        (D.field "shifts" (D.list shiftDecoder))
        (D.field "routes" (D.list tripDecoder))
        (D.field "absences" (D.list absenceDecoder))
        (D.field "trail" (D.list trailDecoder))


impactUrl : Int -> String -> String -> String
impactUrl driver from to =
    "/api/absences/impact?driver=" ++ String.fromInt driver ++ "&from=" ++ from ++ "&to=" ++ to


impactDecoder : Decoder Impact
impactDecoder =
    D.map2 Impact
        (D.field "shifts"
            (D.list
                (D.map4 ImpactShift (D.field "id" D.int) (D.field "startsAt" D.int) (D.field "endsAt" D.int) (D.field "status" D.string))
            )
        )
        (D.field "routes"
            (D.list
                (D.succeed ImpactRoute
                    |> required "id" D.int
                    |> required "code" D.string
                    |> required "plannedOn" D.string
                    |> required "status" D.string
                    |> required "stops" D.int
                    |> required "effect" D.string
                )
            )
        )


savedDecoder : Decoder Saved
savedDecoder =
    D.map4 Saved
        (D.field "absence" absenceDecoder)
        (D.field "cancelledShifts" D.int)
        (D.field "unassignedRoutes" (D.list D.string))
        (D.field "exceptions" (D.list D.string))
