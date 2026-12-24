module LinesTest exposing (suite)

import Expect
import Lines exposing (Amounts)
import Test exposing (Test, describe, test)


type alias Row =
    { id : String, quantity : String, due : String }


replay : List Row -> List Row -> List Row -> Lines.Replayed Row
replay base mine theirs =
    Lines.replay
        { id = .id
        , cells =
            [ { name = "quantity", text = .quantity, copy = \from to -> { to | quantity = from.quantity } }
            , { name = "due", text = .due, copy = \from to -> { to | due = from.due } }
            ]
        }
        { base = base, mine = mine, theirs = theirs }


dock : Amounts
dock =
    { quantity = 10, price = 200000, discountBp = 500, vatBp = 2500, cost = 133000 }


suite : Test
suite =
    let
        base =
            [ Row "a" "1" "", Row "b" "2" "" ]
    in
    describe "Lines"
        [ test "replay puts my cells onto their version, also in a row they changed elsewhere" <|
            \_ ->
                replay base [ Row "a" "5" "", Row "b" "2" "" ] [ Row "a" "1" "2026-12-01", Row "b" "7" "" ]
                    |> Expect.equal { rows = [ Row "a" "5" "2026-12-01", Row "b" "7" "" ], both = [], removed = [] }
        , test "replay keeps their value in a cell we both changed and names mine" <|
            \_ ->
                replay base [ Row "a" "5" "", Row "b" "7" "" ] [ Row "a" "6" "", Row "b" "7" "" ]
                    |> Expect.equal { rows = [ Row "a" "6" "", Row "b" "7" "" ], both = [ { row = Row "a" "6" "", cell = "quantity", mine = "5" } ], removed = [] }
        , test "replay names a row I changed and they removed, and leaves an unchanged one out" <|
            \_ ->
                replay (Row "c" "3" "" :: base) [ Row "c" "3" "", Row "a" "5" "", Row "b" "2" "" ] [ Row "b" "2" "" ]
                    |> Expect.equal { rows = [ Row "b" "2" "" ], both = [], removed = [ Row "a" "5" "" ] }
        , test "replay keeps my new row, and my removal unless they changed the row" <|
            \_ ->
                replay base [ Row "new-1" "9" "" ] [ Row "a" "1" "", Row "b" "3" "" ]
                    |> Expect.equal { rows = [ Row "b" "3" "", Row "new-1" "9" "" ], both = [ { row = Row "b" "3" "", cell = "quantity", mine = "" } ], removed = [] }
        , test "a flagship line: 10 x 2 000,00 less 5 %" <|
            \_ -> Lines.net dock |> Expect.equal 1900000
        , test "the flagship: twelve lines give the server's net, VAT and gross" <|
            \_ ->
                Lines.totals (List.repeat 12 dock)
                    |> (\t -> ( t.net, t.vatTotal, t.gross ))
                    |> Expect.equal ( 22800000, 5700000, 28500000 )
        , test "the flagship margin is 30,0 %" <|
            \_ -> (Lines.totals (List.repeat 12 dock)).marginBp |> Expect.equal 3000
        , test "VAT is rounded once per rate group, highest rate first" <|
            \_ ->
                Lines.totals
                    [ { dock | quantity = 1, price = 3, discountBp = 0 }
                    , { dock | quantity = 1, price = 3, discountBp = 0 }
                    , { dock | quantity = 1, price = 1000, discountBp = 0, vatBp = 1500 }
                    ]
                    |> .vat
                    |> Expect.equal [ { rate = 2500, net = 6, vat = 2 }, { rate = 1500, net = 1000, vat = 150 } ]
        , test "half rounds away from zero, both signs" <|
            \_ ->
                [ Lines.roundHalfAway 5 10, Lines.roundHalfAway -5 10, Lines.roundHalfAway 4 10, Lines.net { dock | quantity = 1, price = 333, discountBp = 5000 } ]
                    |> Expect.equal [ 1, -1, 0, 167 ]
        , test "percent and basis points convert both ways" <|
            \_ ->
                ( Lines.percentToBasisPoints 5.25, Lines.percentToBasisPoints 0.5, Lines.basisPointsToPercent 1550 )
                    |> Expect.equal ( 525, 50, 15.5 )
        ]
