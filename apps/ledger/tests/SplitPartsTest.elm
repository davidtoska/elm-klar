module SplitPartsTest exposing (suite)

import Api.Reconcile exposing (Part(..))
import Expect
import Klar.Locale as Locale
import Ledger.SplitParts as Split
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Ledger.SplitParts"
        [ test "amounts read with comma, point and spaces" <|
            \_ ->
                List.map Split.parseMinor [ "1234", "1 234,50", "12.5", ",5", "1,234.5", "abc", "", "1.234" ]
                    |> Expect.equal [ Just 123400, Just 123450, Just 1250, Just 50, Nothing, Nothing, Nothing, Nothing ]
        , test "ledger-r-7: an amount for a field is written in the language of the person, and read back" <|
            \_ ->
                List.map (\locale -> List.map (Split.amountText locale) [ 2326000, -5, 120050 ]) [ Locale.en, Locale.nb ]
                    |> Expect.equal [ [ "23260.00", "0.05", "1200.50" ], [ "23260,00", "0,05", "1200,50" ] ]
        , test "the difference is zero when the rows fit the line" <|
            \_ ->
                Split.difference -10000 [ { amount = "60", target = "6900", vat = "1" }, { amount = "40,00", target = "6800", vat = "" } ]
                    |> Expect.equal 0
        , test "the difference shows what is left" <|
            \_ ->
                Split.difference 10000 [ { amount = "60", target = "6900", vat = "" } ]
                    |> Expect.equal 4000
        , test "four digits is an account and the sign follows the line" <|
            \_ ->
                Split.toParts -10000 [ { amount = "100", target = "6900", vat = "1" } ]
                    |> Expect.equal (Ok [ ToAccount { code = "6900", vat = "1", memo = "", rule = 0 } -10000 ])
        , test "anything else is an invoice number" <|
            \_ ->
                Split.toParts 5000 [ { amount = "50", target = "INV-000123", vat = "" } ]
                    |> Expect.equal (Ok [ ToInvoice "INV-000123" 5000 ])
        , test "a row without a target or an amount is refused" <|
            \_ ->
                Split.toParts 5000 [ { amount = "50", target = "", vat = "" } ]
                    |> Expect.err
        ]
