module Lines exposing
    ( Amounts
    , Cell
    , Replayed
    , Totals
    , VatGroup
    , basisPointsToPercent
    , marginBasisPoints
    , net
    , percentToBasisPoints
    , replay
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


{-| One editable value of a row: its name, its text (what "changed" compares) and how to copy it from
another version of the row.
-}
type alias Cell row =
    { name : String, text : row -> String, copy : row -> row -> row }


{-| My changes on their version. `both` are the values we both changed: the row keeps theirs, and `mine`
is what I had. `removed` are rows I changed and they removed.
-}
type alias Replayed row =
    { rows : List row
    , both : List { row : row, cell : String, mine : String }
    , removed : List row
    }


{-| Put my changes (from `base` to `mine`) onto `theirs`, row by row on the id. A row I added comes
last; a row I removed stays removed unless they changed it.
-}
replay : { id : row -> String, cells : List (Cell row) } -> { base : List row, mine : List row, theirs : List row } -> Replayed row
replay config { base, mine, theirs } =
    let
        find rows row =
            List.filter (\r -> config.id r == config.id row) rows |> List.head

        changedCells before after =
            List.filter (\cell -> cell.text before /= cell.text after) config.cells

        onto their =
            case ( find base their, find mine their ) of
                ( Just before, Just my ) ->
                    List.foldl
                        (\cell ( row, both ) ->
                            if cell.text their == cell.text my then
                                ( row, both )

                            else if cell.text their == cell.text before then
                                ( cell.copy my row, both )

                            else
                                ( row, both ++ [ { row = their, cell = cell.name, mine = cell.text my } ] )
                        )
                        ( their, [] )
                        (changedCells before my)
                        |> (\( row, both ) -> ( Just row, both ))

                ( Just before, Nothing ) ->
                    case changedCells before their of
                        [] ->
                            ( Nothing, [] )

                        cell :: _ ->
                            ( Just their, [ { row = their, cell = cell.name, mine = "" } ] )

                _ ->
                    ( Just their, [] )

        done =
            List.map onto theirs

        gone row =
            case find base row of
                Just before ->
                    find theirs row == Nothing && not (List.isEmpty (changedCells before row))

                Nothing ->
                    False
    in
    { rows = List.filterMap Tuple.first done ++ List.filter (\row -> find base row == Nothing) mine
    , both = List.concatMap Tuple.second done
    , removed = List.filter gone mine
    }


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
