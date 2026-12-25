module BudgetTest exposing (suite)

import Api.Budget exposing (Line)
import Expect
import Klar.Budget as Budget
import Klar.Locale as Locale
import Klar.Money as Money
import Ledger.Budget as Sheet
import Test exposing (Test, describe, test)


line : Line
line =
    { code = "3100"
    , name = "Sales of services"
    , nameNb = "Salg av tjenester"
    , kind = "revenue"
    , quarters = List.filterMap (Money.fromMinor Money.nok) [ 100000, 200050, 300000, 400000 ]
    }


suite : Test
suite =
    describe "Ledger.Budget"
        [ test "the account code is the digits at the start of the cell" <|
            \_ -> Sheet.accountCode " 3100 Sales of services" |> Expect.equal "3100"
        , test "a cell without a code has none" <|
            \_ -> Sheet.accountCode "Sales" |> Expect.equal ""
        , test "rows go to the API lines and back (English)" <|
            \_ ->
                Sheet.rowsOf Locale.en .name [ line ]
                    |> Sheet.saveLines Locale.en
                    |> Expect.equal (Ok [ ( "3100", [ 100000, 200050, 300000, 400000 ] ) ])
        , test "rows go to the API lines and back (Norwegian)" <|
            \_ ->
                Sheet.rowsOf Locale.nb .nameNb [ line ]
                    |> Sheet.saveLines Locale.nb
                    |> Expect.equal (Ok [ ( "3100", [ 100000, 200050, 300000, 400000 ] ) ])
        , test "the year of a line is the four quarters added" <|
            \_ ->
                Budget.init "t" Money.nok
                    |> Budget.setColumns (Sheet.columns "Account")
                    |> Budget.setFormula Sheet.formula
                    |> Budget.setRows (Sheet.rowsOf Locale.en .name [ line ])
                    |> Budget.total Locale.en
                    |> Result.map Money.toMinor
                    |> Result.toMaybe
                    |> Expect.equal (Just 1000050)
        , test "an amount that is not one is named" <|
            \_ ->
                Sheet.saveLines Locale.en [ Budget.row [ ( "account", "3100" ), ( "q1", "abc" ), ( "q2", "1" ), ( "q3", "1" ), ( "q4", "1" ) ] ]
                    |> Expect.equal (Err "abc")
        , test "ledger-f2-3: the first bad cell is named by its account and quarter" <|
            \_ ->
                let
                    row account q3 =
                        Budget.row [ ( "account", account ), ( "q1", "1" ), ( "q2", "1" ), ( "q3", q3 ), ( "q4", "1" ) ]

                    named rows =
                        Sheet.badCell Locale.en rows |> Maybe.map (\c -> ( c.line, c.account, ( c.quarter, c.problem == Nothing ) ))
                in
                [ named [ row "3100 Sales" "1", row "3200 Freight" "1x" ]
                , named [ row "3100 Sales" "", row "3200 Freight" "1x" ]
                , named [ row "3100 Sales" "1" ]
                ]
                    |> Expect.equal [ Just ( 2, "3200 Freight", ( "Q3", False ) ), Just ( 1, "3100 Sales", ( "Q3", True ) ), Nothing ]
        , test "whole months" <|
            \_ ->
                [ Sheet.wholeMonths "2026-01-01" "2026-03-31"
                , Sheet.wholeMonths "2024-02-01" "2024-02-29"
                , Sheet.wholeMonths "2026-01-05" "2026-03-31"
                , Sheet.wholeMonths "2026-01-01" "2026-03-30"
                ]
                    |> Expect.equal [ True, True, False, False ]
        ]
