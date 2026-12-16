module Ledger.InvoiceTotals exposing (Line, Totals, totals)

{-| The totals card of the invoice editor, as the server computes them (`priceLines` in
`server/invoices.go`): a line's net is quantity times unit price (minor units) less the
discount in basis points, rounded half up; VAT is computed per rate group on the group's net,
rounded half up. `InvoiceTotalsTest` holds the client to the server's vectors.
-}

import Dict


type alias Line =
    { quantity : Int
    , unitMinor : Int
    , discountBp : Int
    , rateBp : Int
    }


type alias Totals =
    { net : Int
    , groups : List ( Int, Int, Int )
    , vat : Int
    }


lineNet : Line -> Int
lineNet l =
    (l.quantity * l.unitMinor * (10000 - l.discountBp) + 5000) // 10000


{-| `groups` is (rate in basis points, net, VAT), by rate.
-}
totals : List Line -> Totals
totals lines =
    let
        perLine =
            List.map (\l -> ( l.rateBp, lineNet l )) lines

        groups =
            List.foldl (\( bp, n ) -> Dict.update bp (\cur -> Just (Maybe.withDefault 0 cur + n))) Dict.empty perLine
                |> Dict.toList
                |> List.map (\( bp, n ) -> ( bp, n, (n * bp + 5000) // 10000 ))
    in
    { net = List.sum (List.map Tuple.second perLine)
    , groups = groups
    , vat = List.sum (List.map (\( _, _, v ) -> v) groups)
    }
