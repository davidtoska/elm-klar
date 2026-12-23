module Api.Reports exposing
    ( FailureRow
    , Failures
    , HeatCell
    , LateReason
    , OnTime
    , OnTimeRow
    , Reason
    , failuresDecoder
    , onTimeDecoder
    )

{-| What the report screens (plan screens 25 and 26) ask the server for. Each answer is one
`{ summary, series, rows }`, so the chart, the table and the headline are the same numbers.
-}

import Json.Decode as D exposing (Decoder)


type alias OnTimeRow =
    { key : String
    , label : String
    , windowed : Int
    , onTime : Int
    , late : Int
    , lateMin : Int
    , rate : Maybe Float
    }


type alias LateReason =
    { reason : String, count : Int, minutes : Int }


type alias OnTime =
    { windowed : Int
    , onTime : Int
    , late : Int
    , lateMin : Int
    , rate : Maybe Float
    , targetPercent : Int
    , rows : List OnTimeRow
    , lateReasons : List LateReason
    }


type alias FailureRow =
    { key : String
    , label : String
    , delivered : Int
    , failed : Int
    , firstOk : Int
    , attempts : Int
    , failureRate : Maybe Float
    , perDelivered : Maybe Float
    }


type alias Reason =
    { reason : String, count : Int }


type alias HeatCell =
    { areaId : Int, weekday : Int, failed : Int, total : Int, rate : Maybe Float }


type alias Failures =
    { delivered : Int
    , failed : Int
    , firstOk : Int
    , firstAttemptRate : Maybe Float
    , failureRate : Maybe Float
    , rows : List FailureRow
    , reasons : List Reason
    , areas : List ( Int, String )
    , cells : List HeatCell
    }


onTimeRowDecoder : Decoder OnTimeRow
onTimeRowDecoder =
    D.map7 OnTimeRow
        (D.field "key" D.string)
        (D.field "label" D.string)
        (D.field "windowed" D.int)
        (D.field "onTime" D.int)
        (D.field "late" D.int)
        (D.field "lateMin" D.int)
        (D.field "rate" (D.nullable D.float))


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


summaryField : String -> Decoder a -> Decoder (a -> b) -> Decoder b
summaryField name decoder =
    D.map2 (|>) (D.at [ "summary", name ] decoder)


onTimeDecoder : Decoder OnTime
onTimeDecoder =
    D.succeed OnTime
        |> summaryField "windowed" D.int
        |> summaryField "onTime" D.int
        |> summaryField "late" D.int
        |> summaryField "lateMin" D.int
        |> summaryField "rate" (D.nullable D.float)
        |> summaryField "targetPercent" D.int
        |> field "rows" (D.list onTimeRowDecoder)
        |> field "lateReasons" (D.list (D.map3 LateReason (D.field "reason" D.string) (D.field "count" D.int) (D.field "minutes" D.int)))


failureRowDecoder : Decoder FailureRow
failureRowDecoder =
    D.map8 FailureRow
        (D.field "key" D.string)
        (D.field "label" D.string)
        (D.field "delivered" D.int)
        (D.field "failed" D.int)
        (D.field "firstOk" D.int)
        (D.field "attempts" D.int)
        (D.field "failureRate" (D.nullable D.float))
        (D.field "attemptsPerDelivered" (D.nullable D.float))


failuresDecoder : Decoder Failures
failuresDecoder =
    D.succeed Failures
        |> summaryField "delivered" D.int
        |> summaryField "failed" D.int
        |> summaryField "firstOk" D.int
        |> summaryField "firstAttemptRate" (D.nullable D.float)
        |> summaryField "failureRate" (D.nullable D.float)
        |> field "rows" (D.list failureRowDecoder)
        |> field "series" (D.list (D.map2 Reason (D.field "reason" D.string) (D.field "count" D.int)))
        |> D.map2 (|>) (D.at [ "heat", "areas" ] (D.list (D.map2 Tuple.pair (D.field "id" D.int) (D.field "name" D.string))))
        |> D.map2 (|>)
            (D.at [ "heat", "cells" ]
                (D.list
                    (D.map5 HeatCell
                        (D.field "areaId" D.int)
                        (D.field "weekday" D.int)
                        (D.field "failed" D.int)
                        (D.field "total" D.int)
                        (D.field "rate" (D.nullable D.float))
                    )
                )
            )
