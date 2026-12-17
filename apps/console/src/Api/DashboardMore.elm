module Api.DashboardMore exposing
    ( Attention
    , AttentionItem
    , DeliverySeries
    , MrrSeries
    , MrrTile
    , Overdue
    , Requests
    , Signups
    , Webhooks
    , attentionDecoder
    , deliveriesDecoder
    , mrrDecoder
    , mrrSeriesDecoder
    , overdueDecoder
    , requestsDecoder
    , signupsDecoder
    , webhooksDecoder
    )

{-| The tiles and series that S22 adds to the dashboard (`GET /api/dashboard/{tile}`) and the
attention list (`GET /api/attention`). Amounts are NOK minor units, as the server keeps them.
-}

import Json.Decode as Decode exposing (Decoder)


type alias MrrTile =
    { nokMinor : Int
    , paying : Int
    }


type alias Overdue =
    { count : Int
    , nokMinor : Int
    , steps : List Int
    }


type alias Webhooks =
    { deliveries : Int
    , failed : Int
    , waiting : Int
    , disabledEndpoints : Int
    }


type alias Requests =
    { last24h : Int
    , errors24h : Int
    }


type alias MrrSeries =
    { months : List String
    , series : List { plan : String, name : String, values : List Int }
    }


type alias Signups =
    { months : List String
    , signups : List Int
    , churn : List Int
    }


type alias DeliverySeries =
    { days : List String
    , delivered : List Int
    , failed : List Int
    , waiting : List Int
    }


type alias AttentionItem =
    { kind : String
    , tenantId : Int
    , tenantName : String
    , subject : String
    , ref : String
    , n : Int
    , detail : String
    }


type alias Attention =
    { items : List AttentionItem
    , counts : List ( String, Int )
    }


mrrDecoder : Decoder MrrTile
mrrDecoder =
    Decode.map2 MrrTile (Decode.field "mrrNokMinor" Decode.int) (Decode.field "payingTenants" Decode.int)


overdueDecoder : Decoder Overdue
overdueDecoder =
    let
        nok =
            Decode.list
                (Decode.map2 Tuple.pair (Decode.field "currency" Decode.string) (Decode.field "remainingMinor" Decode.int))
                |> Decode.map (List.filter (\( code, _ ) -> code == "NOK") >> List.map Tuple.second >> List.sum)
    in
    Decode.map3 Overdue
        (Decode.field "count" Decode.int)
        (Decode.field "byCurrency" nok)
        (Decode.field "byStep" (Decode.list Decode.int))


webhooksDecoder : Decoder Webhooks
webhooksDecoder =
    Decode.map4 Webhooks
        (Decode.field "deliveries24h" Decode.int)
        (Decode.field "failed24h" Decode.int)
        (Decode.field "waiting" Decode.int)
        (Decode.field "disabledEndpoints" Decode.int)


requestsDecoder : Decoder Requests
requestsDecoder =
    Decode.map2 Requests (Decode.field "last24h" Decode.int) (Decode.field "errors24h" Decode.int)


mrrSeriesDecoder : Decoder MrrSeries
mrrSeriesDecoder =
    Decode.map2 MrrSeries
        (Decode.field "months" (Decode.list Decode.string))
        (Decode.field "series"
            (Decode.list
                (Decode.map3 (\plan name values -> { plan = plan, name = name, values = values })
                    (Decode.field "plan" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "values" (Decode.list Decode.int))
                )
            )
        )


signupsDecoder : Decoder Signups
signupsDecoder =
    Decode.map3 Signups
        (Decode.field "months" (Decode.list Decode.string))
        (Decode.field "signups" (Decode.list Decode.int))
        (Decode.field "churn" (Decode.list Decode.int))


deliveriesDecoder : Decoder DeliverySeries
deliveriesDecoder =
    Decode.map4 DeliverySeries
        (Decode.field "days" (Decode.list Decode.string))
        (Decode.field "delivered" (Decode.list Decode.int))
        (Decode.field "failed" (Decode.list Decode.int))
        (Decode.field "waiting" (Decode.list Decode.int))


attentionDecoder : Decoder Attention
attentionDecoder =
    Decode.map2 Attention
        (Decode.field "items"
            (Decode.list
                (Decode.map7 AttentionItem
                    (Decode.field "kind" Decode.string)
                    (Decode.field "tenantId" Decode.int)
                    (Decode.field "tenantName" Decode.string)
                    (Decode.field "subject" Decode.string)
                    (Decode.field "ref" Decode.string)
                    (Decode.field "n" Decode.int)
                    (Decode.field "detail" Decode.string)
                )
            )
        )
        (Decode.field "counts" (Decode.keyValuePairs Decode.int))
