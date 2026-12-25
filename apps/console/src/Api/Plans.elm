module Api.Plans exposing (Limit, Plan, Preview, Price, Tier, Version, decoder, listDecoder, previewBody, previewDecoder, tiersOf, unitPriceText)

{-| The plans (`GET /api/plans`) with their prices, limits, usage tiers, included features and
price history, and the price preview (`POST /api/plans/price-preview`). How many organisations are on
a plan or a price version is only in the answer to staff.
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Date exposing (Date)
import Pricing


type alias Price =
    { currency : String
    , monthlyMinor : Int
    , annualMinor : Int
    , seatMinor : Int
    }


type alias Limit =
    { metric : String
    , included : Int
    , hardCap : Bool
    }


type alias Tier =
    { metric : String
    , currency : String
    , upTo : Maybe Int
    , unitMicro : Int
    }


type alias Version =
    { version : Int
    , effectiveFrom : Date
    , current : Bool
    , subscriptions : Maybe Int
    , prices : List Price
    }


type alias Plan =
    { id : Int
    , key : String
    , name : String
    , description : String
    , prices : List Price
    , limits : List Limit
    , tiers : List Tier
    , features : List String
    , history : List Version
    , tenants : Maybe Int
    , version : Int
    , featureKeys : List String
    , archived : Bool
    }


type alias Preview =
    { totalMinor : Int
    , billable : Int
    , included : Int
    , hardCap : Bool
    }


priceDecoder : Decoder Price
priceDecoder =
    Decode.map4 Price
        (Decode.field "currency" Decode.string)
        (Decode.field "monthlyMinor" Decode.int)
        (Decode.field "annualMinor" Decode.int)
        (Decode.field "seatMinor" Decode.int)


limitDecoder : Decoder Limit
limitDecoder =
    Decode.map3 Limit
        (Decode.field "metric" Decode.string)
        (Decode.field "included" Decode.int)
        (Decode.field "hardCap" Decode.bool)


tierDecoder : Decoder Tier
tierDecoder =
    Decode.map4 Tier
        (Decode.field "metric" Decode.string)
        (Decode.field "currency" Decode.string)
        (Decode.field "upTo" (Decode.nullable Decode.int))
        (Decode.field "unitPriceMicro" Decode.int)


versionDecoder : Decoder Version
versionDecoder =
    Decode.map5 Version
        (Decode.field "version" Decode.int)
        (Decode.field "effectiveFrom" Json.day)
        (Decode.field "current" Decode.bool)
        (Decode.maybe (Decode.field "subscriptions" Decode.int))
        (Decode.field "prices" (Decode.list priceDecoder))


decoder : Decoder Plan
decoder =
    Decode.map8
        (\id key name description prices limits tiers features ->
            \history tenants version featureKeys archived -> Plan id key name description prices limits tiers features history tenants version featureKeys archived
        )
        (Decode.field "id" Decode.int)
        (Decode.field "key" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "description" Decode.string)
        (Decode.field "prices" (Decode.list priceDecoder))
        (Decode.field "limits" (Decode.list limitDecoder))
        (Decode.field "tiers" (Decode.list tierDecoder))
        (Decode.field "featureNames" (Decode.list (Decode.field "name" Decode.string)))
        |> Decode.andThen
            (\partial ->
                Decode.map5 partial
                    (Decode.field "history" (Decode.list versionDecoder))
                    (Decode.maybe (Decode.field "tenants" Decode.int))
                    (Decode.field "version" Decode.int)
                    (Decode.field "features" (Decode.list Decode.string))
                    (Decode.field "archivedAt" (Decode.nullable Decode.int) |> Decode.map (\a -> a /= Nothing))
            )


listDecoder : Decoder (List Plan)
listDecoder =
    Decode.field "items" (Decode.list decoder)


{-| The tiers of one metric in one currency, ready for `Pricing.priceUsage`.
-}
tiersOf : String -> String -> Plan -> List Pricing.Tier
tiersOf metric currency plan =
    plan.tiers
        |> List.filter (\t -> t.metric == metric && t.currency == currency)
        |> List.map (\t -> { upTo = t.upTo, unitMicro = t.unitMicro })


{-| A unit price in millionths as text: 400 is "0.0004".
-}
unitPriceText : Int -> String
unitPriceText micro =
    let
        whole =
            micro // 1000000

        fraction =
            String.padLeft 6 '0' (String.fromInt (modBy 1000000 micro))
                |> dropZeros
    in
    String.fromInt whole
        ++ (if String.isEmpty fraction then
                ""

            else
                "." ++ fraction
           )


dropZeros : String -> String
dropZeros text =
    if String.endsWith "0" text then
        dropZeros (String.dropRight 1 text)

    else
        text


previewBody : { plan : String, metric : String, quantity : Int, currency : String } -> Encode.Value
previewBody q =
    Encode.object
        [ ( "plan", Encode.string q.plan )
        , ( "metric", Encode.string q.metric )
        , ( "quantity", Encode.int q.quantity )
        , ( "currency", Encode.string q.currency )
        ]


previewDecoder : Decoder Preview
previewDecoder =
    Decode.map4 Preview
        (Decode.field "totalMinor" Decode.int)
        (Decode.field "billable" Decode.int)
        (Decode.field "included" Decode.int)
        (Decode.field "hardCap" Decode.bool)
