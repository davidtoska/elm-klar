module Lines exposing
    ( Amounts
    , Totals
    , VatGroup
    , basisPointsToPercent
    , marginBasisPoints
    , net
    , percentToBasisPoints
    , roundHalfAway
    , totals
    )

{-| The arithmetic of a document's lines (signature A), the same rules as `server/quotations.go`:
a line's net is quantity x unit price less the discount, rounded half away from zero; VAT is
rounded once per rate group; gross is net plus the VAT of every group. Money is integer minor
units; a discount is basis points (500 = 5 %).
-}


type alias Amounts =
    { quantity : Int, price : Int, discountBp : Int, vatBp : Int, cost : Int }


type alias VatGroup =
    { rate : Int, net : Int, vat : Int }


type alias Totals =
    { net : Int, vat : List VatGroup, vatTotal : Int, gross : Int, cost : Int, margin : Int, marginBp : Int }


{-| `roundHalfAway n d`: n / d rounded half away from zero (d > 0).
-}
roundHalfAway : Int -> Int -> Int
roundHalfAway n d =
    if n < 0 then
        negate ((negate n + d // 2) // d)

    else
        (n + d // 2) // d


net : Amounts -> Int
net line =
    roundHalfAway (line.quantity * line.price * (10000 - line.discountBp)) 10000


totals : List Amounts -> Totals
totals lines =
    let
        nets =
            List.map (\l -> ( l.vatBp, net l )) lines

        rates =
            nets |> List.map Tuple.first |> unique |> List.sort |> List.reverse

        groups =
            List.map
                (\rate ->
                    let
                        groupNet =
                            nets |> List.filter (\( r, _ ) -> r == rate) |> List.map Tuple.second |> List.sum
                    in
                    { rate = rate, net = groupNet, vat = roundHalfAway (groupNet * rate) 10000 }
                )
                rates

        netTotal =
            List.sum (List.map Tuple.second nets)

        vatTotal =
            List.sum (List.map .vat groups)

        cost =
            List.sum (List.map (\l -> l.cost * l.quantity) lines)
    in
    { net = netTotal
    , vat = groups
    , vatTotal = vatTotal
    , gross = netTotal + vatTotal
    , cost = cost
    , margin = netTotal - cost
    , marginBp = marginBasisPoints { net = netTotal, cost = cost }
    }


{-| (net - cost) / net in basis points, rounded half away from zero; 0 for no net.
-}
marginBasisPoints : { net : Int, cost : Int } -> Int
marginBasisPoints m =
    if m.net == 0 then
        0

    else
        roundHalfAway ((m.net - m.cost) * 10000) m.net


{-| A typed percentage (5.25) as basis points (525), rounded half away from zero.
-}
percentToBasisPoints : Float -> Int
percentToBasisPoints percent =
    if percent < 0 then
        negate (round (negate percent * 100))

    else
        round (percent * 100)


basisPointsToPercent : Int -> Float
basisPointsToPercent bp =
    toFloat bp / 100


unique : List Int -> List Int
unique =
    List.foldl
        (\x acc ->
            if List.member x acc then
                acc

            else
                x :: acc
        )
        []
