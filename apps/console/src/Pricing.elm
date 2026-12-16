module Pricing exposing (Line, Tier, priceUsage, quantityOf, roundMicro)

{-| The price of a month's usage: the same function as `priceUsage` on the server
(`server/billing.go`), with the same eight vectors in `tests/PricingTest.elm`. Tiers are graduated
over the units above the included amount; `upTo` is the cumulative number of billable units a
tier reaches (`Nothing` for the last). Prices are millionths of the major unit; the total is
rounded once, half away from zero, to minor units.
-}


type alias Tier =
    { upTo : Maybe Int
    , unitMicro : Int
    }


type alias Line =
    { from : Int
    , upTo : Maybe Int
    , units : Int
    , unitMicro : Int
    , amountMinor : Int
    }


{-| Millionths of a major unit to hundredths, half away from zero.
-}
roundMicro : Int -> Int
roundMicro micro =
    if micro >= 0 then
        (micro + 5000) // 10000

    else
        -((-micro + 5000) // 10000)


{-| A month's quantity from its days: the sum, except storage, where it is the peak day.
-}
quantityOf : String -> List Int -> Int
quantityOf metric days =
    if metric == "storage_gb" then
        List.foldl max 0 days

    else
        List.sum days


{-| The total in minor units and the priced lines.
-}
priceUsage : Int -> Int -> List Tier -> ( Int, List Line )
priceUsage included quantity tiers =
    let
        billable =
            max 0 (quantity - included)

        step tier ( from, micro, lines ) =
            let
                top =
                    case tier.upTo of
                        Just limit ->
                            min billable limit

                        Nothing ->
                            billable
            in
            if billable <= from || top <= from then
                ( from, micro, lines )

            else
                let
                    units =
                        top - from
                in
                ( top
                , micro + units * tier.unitMicro
                , lines ++ [ { from = from, upTo = tier.upTo, units = units, unitMicro = tier.unitMicro, amountMinor = roundMicro (units * tier.unitMicro) } ]
                )

        ( _, totalMicro, priced ) =
            List.foldl step ( 0, 0, [] ) tiers
    in
    ( roundMicro totalMicro, priced )
