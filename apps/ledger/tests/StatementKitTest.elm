module StatementKitTest exposing (suite)

import Expect
import Klar.Locale as Locale
import Klar.Money as Money
import Page.ProfitLoss as ProfitLoss
import Page.StatementKit as Kit
import Route
import Test exposing (Test, describe, test)
import Url


suite : Test
suite =
    describe "the statements' address and drill-down links"
        [ test "the address is read, a malformed date is dropped" <|
            \_ ->
                Kit.fromQuery "from=2026-01-01&to=nope&compare=lastYear&at=2026-06-30"
                    |> Expect.equal { from = "2026-01-01", to = "", at = "2026-06-30", compare = "lastYear" }
        , test "ledger-f1-3: the budget is compared for whole months only, any other range has no comparison" <|
            \_ ->
                [ "from=2026-11-01&to=2026-11-30&compare=budget"
                , "from=2026-11-01&to=2026-11-15&compare=budget"
                , "from=2026-10-31&to=2026-11-30&compare=budget"
                , "compare=budget"
                , "from=2026-11-01&to=2026-11-15&compare=lastYear"
                ]
                    |> List.map (Kit.fromQuery >> ProfitLoss.comparable >> .compare)
                    |> Expect.equal [ "budget", "none", "none", "none", "lastYear" ]
        , test "an amount links to the ledger of the same range" <|
            \_ ->
                Kit.ledgerHref 12 "2026-01-01" "2026-12-13"
                    |> Expect.equal "/accounts/12?from=2026-01-01&to=2026-12-13"
        , test "a balance sheet amount links to the ledger up to the date" <|
            \_ ->
                Kit.ledgerHref 12 "" "2026-06-30" |> Expect.equal "/accounts/12?to=2026-06-30"
        , test "the report routes are read from their paths" <|
            \_ ->
                [ "/reports/trial-balance", "/reports/profit-loss?compare=previous", "/reports/balance-sheet", "/print/report/trial-balance" ]
                    |> List.filterMap (\path -> Url.fromString ("http://localhost" ++ path))
                    |> List.map Route.parse
                    |> Expect.equal [ Route.TrialBalance, Route.ProfitLoss, Route.BalanceSheet, Route.PrintTrialBalance ]
        , test "the total of the sections is the first less the others, and of one section its sum" <|
            \_ ->
                let
                    row section minor =
                        { section = section, amount = Money.fromMinor Money.nok minor |> Maybe.withDefault (Money.zero Money.nok) }

                    rows =
                        [ row "revenue" 1000, row "goods" 300, row "payroll" 200, row "goods" 50 ]
                in
                [ rows, List.take 1 rows, List.filter (\r -> r.section == "goods") rows ]
                    |> List.map (Kit.sectionTotal "revenue" .amount >> Money.toMinor)
                    |> Expect.equal [ 450, 1000, 350 ]
        , test "no change in percent without a comparison" <|
            \_ ->
                Kit.compareText Locale.en (Money.zero Money.nok) (Money.zero Money.nok) |> Expect.equal "-"
        ]
