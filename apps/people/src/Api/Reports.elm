module Api.Reports exposing
    ( AbsenceMonth
    , AbsenceReport
    , AbsenceRow
    , AbsenceTiles
    , Group
    , HeatRow
    , Reason
    , WorkforceMonth
    , WorkforceReport
    , absenceDecoder
    , absencePath
    , workforceDecoder
    , workforcePath
    )

{-| The two reports of the server (`GET /api/reports/workforce` and `/absence`): the period
is `from` and `to` as ISO days, both optional (the server answers the last 24 months).
-}

import Api exposing (andMap)
import Json.Decode as D exposing (Decoder)
import Url.Builder


period : Maybe ( String, String ) -> List Url.Builder.QueryParameter
period range =
    case range of
        Just ( from, to ) ->
            [ Url.Builder.string "from" from, Url.Builder.string "to" to ]

        Nothing ->
            []


workforcePath : Maybe ( String, String ) -> String -> String
workforcePath range by =
    Url.Builder.absolute [ "api", "reports", "workforce" ] (period range ++ [ Url.Builder.string "by" by ])


absencePath : Maybe ( String, String ) -> String
absencePath range =
    Url.Builder.absolute [ "api", "reports", "absence" ] (period range)



-- Workforce


type alias WorkforceMonth =
    { month : String
    , headcount : Int
    , hires : Int
    , leavers : Int
    , voluntary : Int
    , involuntary : Int
    , turnover : Float
    }


type alias Group =
    { name : String
    , headcount : Int
    , hires : Int
    , leavers : Int
    , voluntary : Int
    , turnover : Float
    }


type alias Reason =
    { reason : String, count : Int }


type alias WorkforceReport =
    { from : String
    , to : String
    , by : String
    , months : List WorkforceMonth
    , groups : List Group
    , reasons : List Reason
    , firstYearLeavers : Int
    , totalLeavers : Int
    }


workforceDecoder : Decoder WorkforceReport
workforceDecoder =
    D.succeed WorkforceReport
        |> andMap (D.field "from" D.string)
        |> andMap (D.field "to" D.string)
        |> andMap (D.field "by" D.string)
        |> andMap (D.field "months" (D.list monthDecoder))
        |> andMap (D.field "groups" (D.list groupDecoder))
        |> andMap (D.field "reasons" (D.list reasonDecoder))
        |> andMap (D.at [ "firstYear", "leavers" ] D.int)
        |> andMap (D.at [ "firstYear", "totalLeavers" ] D.int)


monthDecoder : Decoder WorkforceMonth
monthDecoder =
    D.succeed WorkforceMonth
        |> andMap (D.field "month" D.string)
        |> andMap (D.field "headcount" D.int)
        |> andMap (D.field "hires" D.int)
        |> andMap (D.field "leavers" D.int)
        |> andMap (D.field "voluntary" D.int)
        |> andMap (D.field "involuntary" D.int)
        |> andMap (D.field "turnover" D.float)


groupDecoder : Decoder Group
groupDecoder =
    D.succeed Group
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "headcount" D.int)
        |> andMap (D.field "hires" D.int)
        |> andMap (D.field "leavers" D.int)
        |> andMap (D.field "voluntary" D.int)
        |> andMap (D.field "turnover" D.float)


reasonDecoder : Decoder Reason
reasonDecoder =
    D.map2 Reason (D.field "reason" D.string) (D.field "count" D.int)



-- Absence


type alias AbsenceMonth =
    { month : String, sickC : Int, possibleC : Int, rate : Float }


type alias HeatRow =
    { weekday : Int, sickC : List Int }


type alias AbsenceRow =
    { department : String, kind : String, daysC : Int, people : Int }


type alias AbsenceTiles =
    { rate : Float
    , spells : Int
    , spellsPerPerson : Float
    , certified : Int
    , certificateShare : Float
    }


type alias AbsenceReport =
    { from : String
    , to : String
    , months : List AbsenceMonth
    , heat : List HeatRow
    , rows : List AbsenceRow
    , tiles : AbsenceTiles
    }


absenceDecoder : Decoder AbsenceReport
absenceDecoder =
    D.succeed AbsenceReport
        |> andMap (D.field "from" D.string)
        |> andMap (D.field "to" D.string)
        |> andMap (D.field "months" (D.list absenceMonthDecoder))
        |> andMap (D.field "heat" (D.list heatDecoder))
        |> andMap (D.field "rows" (D.list absenceRowDecoder))
        |> andMap (D.field "tiles" tilesDecoder)


absenceMonthDecoder : Decoder AbsenceMonth
absenceMonthDecoder =
    D.map4 AbsenceMonth
        (D.field "month" D.string)
        (D.field "sickC" D.int)
        (D.field "possibleC" D.int)
        (D.field "rate" D.float)


heatDecoder : Decoder HeatRow
heatDecoder =
    D.map2 HeatRow (D.field "weekday" D.int) (D.field "sickC" (D.list D.int))


absenceRowDecoder : Decoder AbsenceRow
absenceRowDecoder =
    D.map4 AbsenceRow
        (D.field "department" D.string)
        (D.field "type" D.string)
        (D.field "daysC" D.int)
        (D.field "people" D.int)


tilesDecoder : Decoder AbsenceTiles
tilesDecoder =
    D.map5 AbsenceTiles
        (D.field "rate" D.float)
        (D.field "spells" D.int)
        (D.field "spellsPerPerson" D.float)
        (D.field "certified" D.int)
        (D.field "certificateShare" D.float)
