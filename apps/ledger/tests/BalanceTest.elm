module BalanceTest exposing (suite)

import Expect
import Klar.Money as Money exposing (Money)
import Ledger.Balance as Balance
import Test exposing (Test, describe, test)


eur : Int -> Maybe Money
eur n =
    Money.fromMinor Money.eur n


debit : Int -> Balance.Amounts
debit n =
    { debit = eur n, credit = Nothing }


credit : Int -> Balance.Amounts
credit n =
    { debit = Nothing, credit = eur n }


empty : Balance.Amounts
empty =
    { debit = Nothing, credit = Nothing }


differenceOf : List Balance.Amounts -> Result Money.Problem Int
differenceOf lines =
    Balance.totals Money.eur lines |> Result.map (.difference >> Money.toMinor)


suite : Test
suite =
    describe "Ledger.Balance"
        [ test "the difference is debit less credit" <|
            \_ -> Expect.equal (Ok 250) (differenceOf [ debit 1000, credit 750 ])
        , test "an entry balances when both sides are equal and above zero" <|
            \_ ->
                Expect.equal [ True, False, False ]
                    (List.map (Balance.totals Money.eur >> Result.map Balance.balanced >> Result.withDefault False)
                        [ [ debit 500, credit 500 ], [ debit 500, credit 400 ], [ empty, empty ] ]
                    )
        , test "the last line takes what is missing on the credit side" <|
            \_ ->
                Expect.equal (Ok { debit = Nothing, credit = eur 1000 })
                    (Balance.balancing Money.eur 1 [ debit 1000, empty ])
        , test "the last line takes what is missing on the debit side" <|
            \_ ->
                Expect.equal (Ok { debit = eur 1000, credit = Nothing })
                    (Balance.balancing Money.eur 1 [ credit 1000, empty ])
        , test "a line with an amount already is adjusted" <|
            \_ ->
                Expect.equal (Ok { debit = Nothing, credit = eur 1000 })
                    (Balance.balancing Money.eur 1 [ debit 1000, credit 600 ])
        ]
