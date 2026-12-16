module Api.Usage exposing (ByKey, Heatmap, Meter, Series, SeriesAnswer, Summary, byKeyDecoder, heatmapDecoder, seriesDecoder, summaryDecoder)

{-| The usage of one tenant: `GET /api/tenants/{id}/usage/summary`, `/series`, `/heatmap`, `/by-key`.
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Time


type alias Meter =
    { metric : String
    , used : Int
    , included : Int
    , hardCap : Bool
    , percent : Float
    , projected : Int
    , projectedPercent : Float
    , over : Bool
    }


type alias Summary =
    { period : String
    , meters : List Meter
    , seatsUsed : Int
    , seatsIncluded : Int
    , planName : String
    , planKey : String
    , hardCapReached : Bool
    }


type alias Series =
    { metric : String
    , included : Int
    , values : List Int
    }


type alias SeriesAnswer =
    { granularity : String
    , labels : List String
    , series : List Series
    }


type alias Heatmap =
    { cells : List (List Int)
    , total : Int
    }


type alias ByKey =
    { keyId : Int
    , name : String
    , prefix : String
    , calls : Int
    , errors : Int
    , lastAt : Time.Posix
    }


meterDecoder : Decoder Meter
meterDecoder =
    Decode.map8 Meter
        (Decode.field "metric" Decode.string)
        (Decode.field "used" Decode.int)
        (Decode.field "included" Decode.int)
        (Decode.field "hardCap" Decode.bool)
        (Decode.field "percent" Decode.float)
        (Decode.field "projected" Decode.int)
        (Decode.field "projectedPercent" Decode.float)
        (Decode.field "over" Decode.bool)


summaryDecoder : Decoder Summary
summaryDecoder =
    Decode.map7 Summary
        (Decode.field "period" Decode.string)
        (Decode.field "meters" (Decode.list meterDecoder))
        (Decode.at [ "seats", "used" ] Decode.int)
        (Decode.at [ "seats", "included" ] Decode.int)
        (Decode.at [ "plan", "name" ] Decode.string)
        (Decode.at [ "plan", "key" ] Decode.string)
        (Decode.field "hardCapReached" Decode.bool)


seriesDecoder : Decoder SeriesAnswer
seriesDecoder =
    Decode.map3 SeriesAnswer
        (Decode.field "granularity" Decode.string)
        (Decode.field "labels" (Decode.list Decode.string))
        (Decode.field "series"
            (Decode.list
                (Decode.map3 Series
                    (Decode.field "metric" Decode.string)
                    (Decode.field "included" Decode.int)
                    (Decode.field "values" (Decode.list Decode.int))
                )
            )
        )


heatmapDecoder : Decoder Heatmap
heatmapDecoder =
    Decode.map2 Heatmap
        (Decode.field "cells" (Decode.list (Decode.list Decode.int)))
        (Decode.field "total" Decode.int)


byKeyDecoder : Decoder (List ByKey)
byKeyDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.map6 ByKey
                (Decode.field "keyId" Decode.int)
                (Decode.field "name" Decode.string)
                (Decode.field "prefix" Decode.string)
                (Decode.field "calls" Decode.int)
                (Decode.field "errors" Decode.int)
                (Decode.field "lastAt" Json.momentOr)
            )
        )
