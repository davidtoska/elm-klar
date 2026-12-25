module Ledger.Budget exposing (CellProblem, accountCode, badCell, columns, formula, rowsOf, saveLines, snapshot, wholeMonths)

{-| The budget sheet of screen 37, pure: the API lines as `Klar.Budget` rows and back. The Account
cell holds the code and the name ("3100 Sales of services"); the code, the digits at the start of
the cell, is what is saved. The sheet's calculated column is the year, the four quarters added.
-}

import Api.Budget exposing (Line)
import Klar.Budget as Budget
import Klar.Locale exposing (Locale)
import Klar.Money as Money


quarterKeys : List String
quarterKeys =
    [ "q1", "q2", "q3", "q4" ]


columns : String -> List Budget.Column
columns accountLabel =
    Budget.textColumn "account" accountLabel
        :: List.map (\key -> Budget.moneyColumn key (String.toUpper key)) quarterKeys


formula : Budget.Formula
formula =
    Budget.add
        (Budget.add (Budget.amount "q1") (Budget.amount "q2"))
        (Budget.add (Budget.amount "q3") (Budget.amount "q4"))


{-| The rows of API lines, the account named in the language of the locale.
-}
rowsOf : Locale -> (Line -> String) -> List Line -> List Budget.Row
rowsOf locale nameOf lines =
    List.map
        (\line ->
            Budget.row
                (( "account", line.code ++ " " ++ nameOf line )
                    :: List.map2 (\key money -> ( key, Money.toAmountString locale money )) quarterKeys line.quarters
                )
        )
        lines


{-| Whether a range starts on the first and ends on the last day of a month (ISO dates): the
only ranges the budget is compared for.
-}
wholeMonths : String -> String -> Bool
wholeMonths from to =
    case ( String.split "-" from |> List.map String.toInt, String.split "-" to |> List.map String.toInt ) of
        ( [ Just _, Just _, Just 1 ], [ Just year, Just month, Just day ] ) ->
            day == daysIn year month

        _ ->
            False


daysIn : Int -> Int -> Int
daysIn year month =
    if month == 2 then
        if (modBy 4 year == 0 && modBy 100 year /= 0) || modBy 400 year == 0 then
            29

        else
            28

    else if List.member month [ 4, 6, 9, 11 ] then
        30

    else
        31


{-| The account code of an Account cell: its leading digits.
-}
accountCode : String -> String
accountCode text =
    String.trim text |> String.toList |> takeDigits |> String.fromList


takeDigits : List Char -> List Char
takeDigits chars =
    case chars of
        c :: rest ->
            if Char.isDigit c then
                c :: takeDigits rest

            else
                []

        [] ->
            []


{-| What the PUT sends: a code and four minor-unit amounts per row, or the first quarter text that is not an amount.
-}
saveLines : Locale -> List Budget.Row -> Result String (List ( String, List Int ))
saveLines locale rows =
    let
        one row =
            quarterKeys
                |> List.map (\key -> Money.parse locale Money.nok (Budget.cellValue key row) |> Result.map Money.toMinor |> Result.mapError (\_ -> Budget.cellValue key row))
                |> combine
                |> Result.map (\quarters -> ( accountCode (Budget.cellValue "account" row), quarters ))
    in
    combine (List.map one rows)


{-| A cell that is not an amount: the line (from 1) and its account, the quarter as the heading
writes it, and what is wrong (`Nothing`: it is empty).
-}
type alias CellProblem =
    { line : Int, account : String, quarter : String, problem : Maybe Money.Problem }


{-| The first cell of a sheet that is not an amount.
-}
badCell : Locale -> List Budget.Row -> Maybe CellProblem
badCell locale rows =
    let
        cell line row key =
            let
                found problem =
                    Just { line = line, account = String.trim (Budget.cellValue "account" row), quarter = String.toUpper key, problem = problem }
            in
            if String.trim (Budget.cellValue key row) == "" then
                found Nothing

            else
                case Money.parse locale Money.nok (Budget.cellValue key row) of
                    Ok _ ->
                        Nothing

                    Err problem ->
                        found (Just problem)
    in
    rows
        |> List.indexedMap (\index row -> List.filterMap (cell (index + 1) row) quarterKeys)
        |> List.concat
        |> List.head


combine : List (Result e a) -> Result e (List a)
combine =
    List.foldr (Result.map2 (::)) (Ok [])


{-| The typed text of the sheets, to know whether anything changed since they were loaded.
-}
snapshot : List Budget.Row -> List (List String)
snapshot rows =
    List.map (\row -> List.map (\key -> Budget.cellValue key row) ("account" :: quarterKeys)) rows
