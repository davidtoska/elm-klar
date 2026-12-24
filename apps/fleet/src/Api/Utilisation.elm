module Api.Utilisation exposing (Report, Row, decoder, kmPerStop, load, stopsPerHour, usedDays, workShare)

{-| The utilisation report (`GET /api/reports/utilisation`, D5): rows of whole numbers and `Money`,
and the ratios the page shows. A ratio is worked out from the sums, so the footer of the table and
the headline are the same calculation.
-}

import Json.Decode as D exposing (Decoder)
import Klar.Money as Money exposing (Money)


type alias Row =
    { key : String
    , label : String
    , routes : Int
    , stops : Int
    , kmX10 : Int
    , loadG : Int
    , capacityG : Int
    , driveMin : Int
    , workMin : Int
    , shiftMin : Int
    , daysUsed : Int
    , daysOpen : Int
    , cost : Money
    , perStop : Maybe Money
    }


type alias Report =
    { summary : Row, rows : List Row }


with : String -> Decoder a -> Decoder (a -> b) -> Decoder b
with name field =
    D.map2 (|>) (D.field name field)


{-| Whole øre from the server; never a number with decimals.
-}
money : Decoder Money
money =
    Money.minorDecoder Money.nok


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> with "key" D.string
        |> with "label" D.string
        |> with "routes" D.int
        |> with "stops" D.int
        |> with "kmX10" D.int
        |> with "loadG" D.int
        |> with "capacityG" D.int
        |> with "driveMin" D.int
        |> with "workMin" D.int
        |> with "shiftMin" D.int
        |> with "daysUsed" D.int
        |> with "daysOpen" D.int
        |> with "costMinor" money
        |> with "costPerStopMinor" (D.nullable money)


decoder : Decoder Report
decoder =
    D.map2 Report (D.field "summary" rowDecoder) (D.field "rows" (D.list rowDecoder))


ratio : (Row -> Int) -> (Row -> Int) -> Float -> List Row -> Maybe Float
ratio over under factor rows =
    let
        below =
            List.sum (List.map under rows)
    in
    if below == 0 then
        Nothing

    else
        Just (toFloat (List.sum (List.map over rows)) * factor / toFloat below)


load : List Row -> Maybe Float
load =
    ratio .loadG .capacityG 1


stopsPerHour : List Row -> Maybe Float
stopsPerHour =
    ratio .stops .driveMin 60


kmPerStop : List Row -> Maybe Float
kmPerStop =
    ratio .kmX10 .stops 0.1


usedDays : List Row -> Maybe Float
usedDays =
    ratio .daysUsed .daysOpen 1


workShare : List Row -> Maybe Float
workShare =
    ratio .workMin .shiftMin 1
