module Klar.Table.Numeric exposing (..)

{-| Exact monetary aggregates and locale-aware numeric values shared by table columns and export.
-}

import Dict exposing (Dict)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Table.Types exposing (MoneyTotal)


{-| An amount in whole units of its currency (12.5 for 12,50 kroner), for sorting
and the range filter.
-}
majorAmount : Money -> Float
majorAmount amount =
    toFloat (Money.toMinor amount) / toFloat (10 ^ Money.decimals (Money.currencyOf amount))


{-| The amounts of a money column added up exactly, one total for each currency in
the order of the currency codes (so that sorting or filtering the rows never moves
them), with the number of amounts in each.
-}
moneyTotals : (row -> Money) -> List row -> List MoneyTotal
moneyTotals toMoney someRows =
    let
        add row groups =
            let
                amount =
                    toMoney row

                code =
                    Money.currencyCode (Money.currencyOf amount)
            in
            case Dict.get code groups of
                Just group ->
                    Dict.insert code
                        { total = group.total |> Maybe.andThen (\running -> Result.toMaybe (Money.add running amount))
                        , count = group.count + 1
                        }
                        groups

                Nothing ->
                    Dict.insert code { total = Just amount, count = 1 } groups
    in
    List.foldl add Dict.empty someRows
        |> Dict.values


{-| The smallest (`LT`) or largest (`GT`) amount of each currency, in the order of
the currency codes. The amounts of one currency are compared as `Money`, exactly.
-}
moneyExtremes : Order -> (row -> Money) -> List row -> List Money
moneyExtremes wanted toMoney someRows =
    let
        keep row found =
            let
                amount =
                    toMoney row

                code =
                    Money.currencyCode (Money.currencyOf amount)
            in
            case Dict.get code found of
                Just best ->
                    if Money.compare amount best == wanted then
                        Dict.insert code amount found

                    else
                        found

                Nothing ->
                    Dict.insert code amount found
    in
    List.foldl keep Dict.empty someRows
        |> Dict.values


{-| A number with the locale's decimal separator and no thousands separator,
which spreadsheets read as a number.
-}
plainDecimal : Locale -> Int -> Float -> String
plainDecimal loc decimals n =
    Format.decimal loc decimals n
        |> String.replace (Locale.thousandSeparator loc) ""
        |> String.replace "−" "-"


{-| Like `plainDecimal`, with up to this many decimals and no zeros at the end
(`62.5`, `100`). A negative zero is written `0`.
-}
plainDecimalUpTo : Locale -> Int -> Float -> String
plainDecimalUpTo loc decimals n =
    Format.decimalUpTo loc decimals (n + 0)
        |> String.replace (Locale.thousandSeparator loc) ""
        |> String.replace "−" "-"
        |> (\text ->
                if text == "-0" then
                    "0"

                else
                    text
           )


{-| A percentage from 0 to 100 as the cells of `Table.progress` show it: rounded
down (with a margin for the error of a float, so 29 is not 28.999… and "28 %"),
so that only 100 reads "100 %".
-}
percentFloor : Locale -> Float -> String
percentFloor loc p =
    Format.percent loc 0 (toFloat (floor (p + 1.0e-9)) / 100)


{-| A number of a column as its range filter hint and filter chip show it: a
percentage column with up to two decimals and the locale's percent sign (`62.5%`,
`62,5 %`; a bound is shown as typed, not rounded down), else with the given decimals.
-}
columnNumber : Locale -> { a | percent : Bool } -> Int -> Float -> String
columnNumber loc col decimals n =
    if col.percent then
        Format.decimalUpTo loc 2 n ++ String.dropLeft 1 (Format.percent loc 0 0)

    else
        formatNumber loc decimals n


formatNumber : Locale -> Int -> Float -> String
formatNumber loc decimals n =
    if decimals <= 0 && toFloat (round n) == n then
        Format.int loc (round n)

    else
        Format.decimal loc (max 1 decimals) n
