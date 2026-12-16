module Api.Dashboard exposing
    ( AtRisk
    , Count
    , DayRate
    , Hour
    , Manager
    , OnTime
    , Status
    , Tiles
    , atRiskDecoder
    , hourlyDecoder
    , managerDecoder
    , onTimeDecoder
    , statusDecoder
    , tilesDecoder
    , url
    )

{-| The six endpoints of the operations dashboard, `GET /api/dashboard/<part>?depot=`. Each part
has its own type and decoder, so each tile and chart loads, fails and retries alone. A rate is a
fraction (0.94) or `Nothing` when no stop had a time window.
-}

import Json.Decode as D exposing (Decoder)


{-| The address of one part; depot 0 is every depot.
-}
url : String -> Int -> String
url part depot =
    "/api/dashboard/"
        ++ part
        ++ (if depot > 0 then
                "?depot=" ++ String.fromInt depot

            else
                ""
           )


type alias Tiles =
    { today : String
    , ordersDue : Int
    , routes : Int
    , routesOut : Int
    , exceptionsPastDue : Int
    , unplannedTomorrow : Int
    , vehiclesInWorkshop : Int
    , stopsWindowed : Int
    , stopsOnTime : Int
    , onTimeRate : Maybe Float
    , lastWeekRate : Maybe Float
    , targetPercent : Int
    }


type alias DayRate =
    { day : String, rate : Maybe Float }


type alias OnTime =
    { days : List DayRate, targetPercent : Int }


type alias Count =
    { key : String, count : Int }


type alias Hour =
    { hour : Int, planned : Int, done : Int }


type alias AtRisk =
    { routeId : Int
    , code : String
    , depot : String
    , driver : String
    , status : String
    , riskStops : Int
    , minutesBehind : Int
    }


type alias Manager =
    { targetPercent : Int
    , weekRate : Maybe Float
    , weekWindowed : Int
    , weekOnTime : Int
    , firstAttemptRate : Maybe Float
    , firstAttemptStops : Int
    , costPerStopMinor : Maybe Int
    , costStops : Int
    }


required : String -> Decoder a -> Decoder (a -> b) -> Decoder b
required name decoder =
    D.map2 (|>) (D.field name decoder)


tilesDecoder : Decoder Tiles
tilesDecoder =
    D.succeed Tiles
        |> required "today" D.string
        |> required "ordersDue" D.int
        |> required "routes" D.int
        |> required "routesOut" D.int
        |> required "exceptionsPastDue" D.int
        |> required "unplannedTomorrow" D.int
        |> required "vehiclesInWorkshop" D.int
        |> required "stopsWindowed" D.int
        |> required "stopsOnTime" D.int
        |> required "onTimeRate" (D.nullable D.float)
        |> required "lastWeekRate" (D.nullable D.float)
        |> required "targetPercent" D.int


onTimeDecoder : Decoder OnTime
onTimeDecoder =
    D.map2 OnTime
        (D.field "days" (D.list (D.map2 DayRate (D.field "day" D.string) (D.field "rate" (D.nullable D.float)))))
        (D.field "targetPercent" D.int)


type alias Status =
    { date : String, items : List Count }


statusDecoder : Decoder Status
statusDecoder =
    D.map2 Status
        (D.field "date" D.string)
        (D.field "items" (D.list (D.map2 Count (D.field "key" D.string) (D.field "count" D.int))))


hourlyDecoder : Decoder (List Hour)
hourlyDecoder =
    D.field "hours" (D.list (D.map3 Hour (D.field "hour" D.int) (D.field "planned" D.int) (D.field "done" D.int)))


atRiskDecoder : Decoder (List AtRisk)
atRiskDecoder =
    D.field "items"
        (D.list
            (D.succeed AtRisk
                |> required "routeId" D.int
                |> required "code" D.string
                |> required "depot" D.string
                |> required "driver" D.string
                |> required "status" D.string
                |> required "riskStops" D.int
                |> required "minutesBehind" D.int
            )
        )


managerDecoder : Decoder Manager
managerDecoder =
    D.succeed Manager
        |> required "targetPercent" D.int
        |> required "weekRate" (D.nullable D.float)
        |> required "weekWindowed" D.int
        |> required "weekOnTime" D.int
        |> required "firstAttemptRate" (D.nullable D.float)
        |> required "firstAttemptStops" D.int
        |> required "costPerStopMinor" (D.nullable D.int)
        |> required "costStops" D.int
