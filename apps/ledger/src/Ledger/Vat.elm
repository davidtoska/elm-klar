module Ledger.Vat exposing (Split, splitGross, taxOnNet, toBase)

{-| The VAT arithmetic of a journal line, the same as the server's `vat.go` (plan 3.4). Only
`Klar.Money` does the sums: an amount never meets `//`, `*` or `toFloat`, so a 25 million
amount does not wrap. The vectors in `server/testdata/vat_vectors.json` are copied into
`tests/VatTest.elm`.
-}

import Klar.Money as Money exposing (Currency, Money)


{-| A gross amount split into its net and its tax.
-}
type alias Split =
    { net : Money
    , tax : Money
    }


{-| An amount that includes VAT at `rateBp` (2500 is 25 %): net = round(gross \* 10000 /
(10000 + rate)), half away from zero, and tax = gross - net.
-}
splitGross : Int -> Money -> Result Money.Problem Split
splitGross rateBp gross =
    Money.fraction 10000 (10000 + rateBp) gross
        |> Result.andThen
            (\net ->
                Money.subtract gross net
                    |> Result.map (\tax -> { net = net, tax = tax })
            )


{-| The tax on a net amount (a reverse-charge code): round(net \* rate / 10000).
-}
taxOnNet : Int -> Money -> Result Money.Problem Money
taxOnNet rateBp net =
    Money.fraction rateBp 10000 net


{-| An amount in the base currency (NOK) at a rate in millionths of NOK per unit.
-}
toBase : Int -> Currency -> Money -> Result Money.Problem Money
toBase ratePpm base amount =
    Money.convert { numerator = ratePpm, denominator = 1000000 } base amount
