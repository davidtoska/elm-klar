module InvoiceTotalsTest exposing (suite)

{-| The vectors of `server/testdata/invoice_totals_vectors.json`, copied by hand: the Go test
`TestInvoiceVatPerRateGroupVectors` and this one hold the same cases, so the totals card of the
editor and the saved invoice agree.
-}

import Expect
import Ledger.InvoiceTotals as InvoiceTotals
import Test exposing (Test, describe, test)


type alias Vector =
    { name : String
    , lines : List InvoiceTotals.Line
    , net : Int
    , vat : Int
    }


line : Int -> Int -> Int -> Int -> InvoiceTotals.Line
line q price disc bp =
    { quantity = q, unitMinor = price, discountBp = disc, rateBp = bp }


vectors : List Vector
vectors =
    [ Vector "one line with a discount" [ line 3 10000 1000 2500 ] 27000 6750
    , Vector "VAT on the group, not per line" [ line 1 333 0 2500, line 1 333 0 2500 ] 666 167
    , Vector "a half ore of discount rounds up" [ line 1 1 5000 2500 ] 1 0
    , Vector "three rate groups" [ line 1 1000 0 2500, line 1 500 0 0, line 2 1250 0 1500 ] 4000 625
    , Vector "15 percent group rounds down" [ line 3 333 0 1500 ] 999 150
    , Vector "full discount" [ line 5 9999 10000 2500 ] 0 0
    ]


suite : Test
suite =
    describe "the editor's totals against the server's rounding rule"
        (vectors
            |> List.map
                (\v ->
                    test v.name <|
                        \_ ->
                            let
                                t =
                                    InvoiceTotals.totals v.lines
                            in
                            Expect.equal ( v.net, v.vat ) ( t.net, t.vat )
                )
        )
