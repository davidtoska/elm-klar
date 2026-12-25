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
        (List.map
            (\( name, typed, expected ) ->
                test name <| \_ -> InvoiceTotals.line typed |> Expect.equal expected
            )
            [ ( "a typed line in the units of the server", { quantity = 3, unitPrice = 8400.5, discount = 12.5, rateBp = 2500 }, Just (line 3 840050 1250 2500) )
            , ( "an empty line counts nothing", { quantity = 1, unitPrice = 0, discount = 0, rateBp = 2500 }, Just (line 1 0 0 2500) )
            , ( "ledger-r-4: 2.5 units are left out, not counted as 3", { quantity = 2.5, unitPrice = 8400, discount = 0, rateBp = 2500 }, Nothing )
            , ( "ledger-r-4: nor 1.4 as 1", { quantity = 1.4, unitPrice = 8400, discount = 0, rateBp = 2500 }, Nothing )
            , ( "a discount over 100 percent is left out", { quantity = 1, unitPrice = 8400, discount = 120, rateBp = 2500 }, Nothing )
            ]
            ++ (vectors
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
        )
