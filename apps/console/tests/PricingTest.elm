module PricingTest exposing (suite)

import Expect
import Pricing exposing (Tier)
import Test exposing (Test, describe, test)


callTiers : List Tier
callTiers =
    [ { upTo = Just 1000000, unitMicro = 400 }, { upTo = Just 10000000, unitMicro = 250 }, { upTo = Nothing, unitMicro = 100 } ]


{-| The same eight vectors as `TestPriceUsageVectors` in server/billing\_test.go.
-}
vectors : List { name : String, metric : String, included : Int, days : List Int, tiers : List Tier, want : Int }
vectors =
    [ { name = "under the included amount", metric = "api_calls", included = 1000000, days = [ 500000, 300000 ], tiers = callTiers, want = 0 }
    , { name = "exactly the included amount", metric = "api_calls", included = 1000000, days = [ 600000, 400000 ], tiers = callTiers, want = 0 }
    , { name = "1000 units into the first tier", metric = "api_calls", included = 1000000, days = [ 1001000 ], tiers = callTiers, want = 40 }
    , { name = "exactly on the tier boundary", metric = "api_calls", included = 1000000, days = [ 2000000 ], tiers = callTiers, want = 40000 }
    , { name = "one unit past the boundary", metric = "api_calls", included = 1000000, days = [ 2000001 ], tiers = callTiers, want = 40000 }
    , { name = "into the third tier", metric = "api_calls", included = 1000000, days = [ 13000000 ], tiers = callTiers, want = 285000 }
    , { name = "half a minor unit rounds away from zero", metric = "events_delivered", included = 0, days = [ 600, 400 ], tiers = [ { upTo = Nothing, unitMicro = 5 } ], want = 1 }
    , { name = "storage is the peak day", metric = "storage_gb", included = 100, days = [ 90, 130, 110 ], tiers = [ { upTo = Nothing, unitMicro = 20000000 } ], want = 60000 }
    ]


suite : Test
suite =
    describe "Pricing"
        [ describe "the eight vectors"
            (List.map
                (\v ->
                    test v.name <|
                        \_ ->
                            Pricing.priceUsage v.included (Pricing.quantityOf v.metric v.days) v.tiers
                                |> Tuple.first
                                |> Expect.equal v.want
                )
                vectors
            )
        , test "the lines of the third tier" <|
            \_ ->
                Pricing.priceUsage 1000000 13000000 callTiers
                    |> Tuple.second
                    |> List.map .units
                    |> Expect.equal [ 1000000, 9000000, 2000000 ]
        , test "rounding goes away from zero" <|
            \_ -> Expect.equal ( -1, 0 ) ( Pricing.roundMicro -5000, Pricing.roundMicro 4999 )
        ]
