module Api.Reports exposing
    ( AlertNoise
    , Day
    , Reliability
    , RuleRow
    , ServiceRow
    , Week
    , alertNoiseDecoder
    , reliabilityDecoder
    )

{-| What the two reports read (plan screen 31, X10): one answer per report holds the tiles, the chart
series and the table rows, so the three always agree.
-}

import Json.Decode as D


type alias Week =
    { start : String
    , sev1 : Int
    , sev2 : Int
    , sev3 : Int
    , sev4 : Int
    , total : Int
    , mttaSeconds : Maybe Int
    , mttrSeconds : Maybe Int
    }


type alias ServiceRow =
    { key : String
    , name : String
    , incidents : Int
    , impactMinutes : Int
    , mttrSeconds : Maybe Int
    }


type alias Reliability =
    { incidents : Int
    , mttaSeconds : Maybe Int
    , mttrSeconds : Maybe Int
    , impactMinutes : Int
    , weeks : List Week
    , services : List ServiceRow
    }


reliabilityDecoder : D.Decoder Reliability
reliabilityDecoder =
    D.map6 Reliability
        (D.at [ "tiles", "incidents" ] D.int)
        (D.at [ "tiles", "mttaSeconds" ] (D.nullable D.int))
        (D.at [ "tiles", "mttrSeconds" ] (D.nullable D.int))
        (D.at [ "tiles", "impactMinutes" ] D.int)
        (D.field "weeks" (D.list weekDecoder))
        (D.field "services" (D.list serviceDecoder))


weekDecoder : D.Decoder Week
weekDecoder =
    D.map8 Week
        (D.field "start" D.string)
        (D.field "sev1" D.int)
        (D.field "sev2" D.int)
        (D.field "sev3" D.int)
        (D.field "sev4" D.int)
        (D.field "total" D.int)
        (D.field "mttaSeconds" (D.nullable D.int))
        (D.field "mttrSeconds" (D.nullable D.int))


serviceDecoder : D.Decoder ServiceRow
serviceDecoder =
    D.map5 ServiceRow
        (D.field "key" D.string)
        (D.field "name" D.string)
        (D.field "incidents" D.int)
        (D.field "impactMinutes" D.int)
        (D.field "mttrSeconds" (D.nullable D.int))


type alias Day =
    { date : String
    , firings : Int
    }


type alias RuleRow =
    { id : Int
    , name : String
    , firings : Int
    , paged : Int
    , medianSeconds : Maybe Int
    , recoveredQuickly : Int
    }


type alias AlertNoise =
    { firings : Int
    , rules : Int
    , paged : Int
    , medianSeconds : Maybe Int
    , days : List Day
    , ruleRows : List RuleRow
    }


alertNoiseDecoder : D.Decoder AlertNoise
alertNoiseDecoder =
    D.map6 AlertNoise
        (D.at [ "tiles", "firings" ] D.int)
        (D.at [ "tiles", "rules" ] D.int)
        (D.at [ "tiles", "paged" ] D.int)
        (D.at [ "tiles", "medianSeconds" ] (D.nullable D.int))
        (D.field "days" (D.list (D.map2 Day (D.field "date" D.string) (D.field "firings" D.int))))
        (D.field "rules" (D.list ruleDecoder))


ruleDecoder : D.Decoder RuleRow
ruleDecoder =
    D.map6 RuleRow
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "firings" D.int)
        (D.field "paged" D.int)
        (D.field "medianSeconds" (D.nullable D.int))
        (D.field "recoveredQuickly" D.int)
