module Api.Reports exposing
    ( Currency(..)
    , Group
    , Rate
    , Revenue
    , RevenueMonth
    , UsageReport
    , UsageTenant
    , UsageTenants
    , param
    , revenueDecoder
    , tenantsDecoder
    , usageDecoder
    )

{-| The two reports (`GET /api/reports/revenue`, `/usage`, `/usage/tenants`). Amounts are minor
units: NOK for the converted table, the currency's own for a group.
-}

import Json.Decode as Decode exposing (Decoder)
import Klar.ServerList as ServerList


type Currency
    = Nok
    | Each


type alias RevenueMonth =
    { month : String
    , opening : Int
    , new : Int
    , expansion : Int
    , contraction : Int
    , churn : Int
    , reactivation : Int
    , net : Int
    , closing : Int
    }


type alias Group =
    { currency : String
    , months : List RevenueMonth
    , total : RevenueMonth
    }


type alias Rate =
    { month : String
    , currency : String
    , rate : Float
    }


type alias Revenue =
    { from : String
    , to : String
    , currency : Currency
    , months : List RevenueMonth
    , total : RevenueMonth
    , groups : List Group
    , rates : List Rate
    }


type alias UsageReport =
    { metric : String
    , from : String
    , to : String
    , months : List { month : String, total : Int }
    , total : Int
    }


type alias UsageTenant =
    { tenantId : Int
    , name : String
    , planKey : String
    , planName : String
    , quantity : Int
    , included : Int
    , share : Float
    , overQuota : Bool
    }


type alias UsageTenants =
    { answer : ServerList.Answer UsageTenant
    , monthTotal : Int
    , month : String
    }


monthDecoder : Decoder RevenueMonth
monthDecoder =
    Decode.map8
        (\month opening new expansion contraction churn reactivation net ->
            \closing -> RevenueMonth month opening new expansion contraction churn reactivation net closing
        )
        (Decode.field "month" Decode.string)
        (Decode.field "opening" Decode.int)
        (Decode.field "new" Decode.int)
        (Decode.field "expansion" Decode.int)
        (Decode.field "contraction" Decode.int)
        (Decode.field "churn" Decode.int)
        (Decode.field "reactivation" Decode.int)
        (Decode.field "net" Decode.int)
        |> Decode.andThen (\partial -> Decode.map partial (Decode.field "closing" Decode.int))


revenueDecoder : Decoder Revenue
revenueDecoder =
    Decode.map7 Revenue
        (Decode.field "from" Decode.string)
        (Decode.field "to" Decode.string)
        (Decode.field "currency" Decode.string
            |> Decode.map
                (\c ->
                    if c == "each" then
                        Each

                    else
                        Nok
                )
        )
        (Decode.field "months" (Decode.list monthDecoder))
        (Decode.field "total" monthDecoder)
        (Decode.field "currencies" (Decode.list groupDecoder))
        (Decode.field "rates" (Decode.list rateDecoder))


groupDecoder : Decoder Group
groupDecoder =
    Decode.map3 Group
        (Decode.field "currency" Decode.string)
        (Decode.field "months" (Decode.list monthDecoder))
        (Decode.field "total" monthDecoder)


rateDecoder : Decoder Rate
rateDecoder =
    Decode.map3 Rate
        (Decode.field "month" Decode.string)
        (Decode.field "currency" Decode.string)
        (Decode.field "rate" Decode.float)


usageDecoder : Decoder UsageReport
usageDecoder =
    Decode.map5 UsageReport
        (Decode.field "metric" Decode.string)
        (Decode.field "from" Decode.string)
        (Decode.field "to" Decode.string)
        (Decode.field "months" (Decode.list (Decode.map2 (\m t -> { month = m, total = t }) (Decode.field "month" Decode.string) (Decode.field "total" Decode.int))))
        (Decode.field "total" Decode.int)


tenantDecoder : Decoder UsageTenant
tenantDecoder =
    Decode.map8 UsageTenant
        (Decode.field "tenantId" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "planKey" Decode.string)
        (Decode.field "planName" Decode.string)
        (Decode.field "quantity" Decode.int)
        (Decode.field "included" Decode.int)
        (Decode.field "share" Decode.float)
        (Decode.field "overQuota" Decode.bool)


tenantsDecoder : Decoder UsageTenants
tenantsDecoder =
    Decode.map3 UsageTenants
        (Decode.map2 (\rows total -> { rows = rows, total = Just total })
            (Decode.field "items" (Decode.list tenantDecoder))
            (Decode.field "total" Decode.int)
        )
        (Decode.field "monthTotal" Decode.int)
        (Decode.field "month" Decode.string)


{-| One parameter of an address query (`from=2026-01&to=2026-12`), empty text when absent.
-}
param : String -> String -> String
param name query =
    String.split "&" query
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    key :: value :: _ ->
                        if key == name then
                            Just value

                        else
                            Nothing

                    _ ->
                        Nothing
            )
        |> List.head
        |> Maybe.withDefault ""
