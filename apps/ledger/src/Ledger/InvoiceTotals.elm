module Ledger.InvoiceTotals exposing (Line, Totals, line, totals)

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


{-| A line as it is typed, or nothing while one of its numbers cannot be saved (2.5 units, a discount of
120 percent): the totals leave it out rather than count a number nobody typed.
-}
line : { quantity : Float, unitPrice : Float, discount : Float, rateBp : Int } -> Maybe Line
line typed =
    if
        (typed.quantity == toFloat (round typed.quantity))
            && (typed.quantity >= 0)
            && (typed.unitPrice >= 0)
            && (typed.discount >= 0)
            && (typed.discount <= 100)
    then
        Just
            { quantity = round typed.quantity
            , unitMinor = round (typed.unitPrice * 100)
            , discountBp = round (typed.discount * 100)
            , rateBp = typed.rateBp
            }

    else
        Nothing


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
