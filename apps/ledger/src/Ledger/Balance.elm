module Ledger.Balance exposing (Amounts, Totals, balanced, balancing, totals)

{-| The sums of the lines of an entry as they are typed, with `Klar.Money` only. A line holds
a debit or a credit (or neither yet); `difference` is debit less credit.
-}

import Klar.Money as Money exposing (Currency, Money)


type alias Amounts =
    { debit : Maybe Money
    , credit : Maybe Money
    }


type alias Totals =
    { debit : Money
    , credit : Money
    , difference : Money
    }


totals : Currency -> List Amounts -> Result Money.Problem Totals
totals currency lines =
    Result.map2
        (\debit credit ->
            Result.map (\difference -> { debit = debit, credit = credit, difference = difference })
                (Money.subtract debit credit)
        )
        (Money.sum currency (List.filterMap .debit lines))
        (Money.sum currency (List.filterMap .credit lines))
        |> Result.andThen identity


{-| The entry has an amount and its two sides are equal.
-}
balanced : Totals -> Bool
balanced t =
    Money.isZero t.difference && Money.isPositive t.debit


{-| The amounts the line at `index` must hold so that the entry balances: the line keeps its
side unless the balance turns it over.
-}
balancing : Currency -> Int -> List Amounts -> Result Money.Problem Amounts
balancing currency index lines =
    totals currency lines
        |> Result.andThen
            (\t ->
                let
                    own =
                        List.drop index lines |> List.head |> Maybe.withDefault { debit = Nothing, credit = Nothing }

                    signed =
                        Result.map2 Money.subtract
                            (Ok (Maybe.withDefault (Money.zero currency) own.debit))
                            (Ok (Maybe.withDefault (Money.zero currency) own.credit))
                            |> Result.andThen identity
                in
                signed
                    |> Result.andThen (\s -> Money.subtract s t.difference)
                    |> Result.map
                        (\wanted ->
                            if Money.isZero wanted then
                                { debit = Nothing, credit = Nothing }

                            else if Money.isPositive wanted then
                                { debit = Just wanted, credit = Nothing }

                            else
                                { debit = Nothing, credit = Just (Money.negate wanted) }
                        )
            )
