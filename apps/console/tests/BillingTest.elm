module BillingTest exposing (suite)

import Api.Billing as Billing
import Expect
import Json.Decode as Decode
import Klar.Money as Money
import Test exposing (Test, describe, test)


invoiceJson : String
invoiceJson =
    """{"id":7,"number":"INV-2026-000007","tenantId":3,"tenantName":"Nordlys Energi AS","tenantSlug":"nordlys","kind":"invoice","reason":"period","status":"open","currency":"NOK","netMinor":100000,"vatMinor":25000,"totalMinor":125000,"remainingMinor":125000,"issuedOn":"2026-12-01","dueOn":"2026-12-15","periodStart":"2026-11-01","periodEnd":"2026-11-30","paidAt":null,"dunningStep":1,"overdue":true}"""


answerJson : String
answerJson =
    """{"items":[""" ++ invoiceJson ++ """],"total":1,"page":1,"pageSize":25,"totals":[{"currency":"NOK","netMinor":100000,"totalMinor":125000,"remainingMinor":125000},{"currency":"EUR","netMinor":5000,"totalMinor":5000,"remainingMinor":0}]}"""


minor : Result e Money.Money -> Maybe Int
minor result =
    Result.toMaybe result |> Maybe.map Money.toMinor


suite : Test
suite =
    describe "Api.Billing"
        [ test "an invoice row reads its money in the row's currency" <|
            \_ ->
                Decode.decodeString Billing.invoiceDecoder invoiceJson
                    |> Result.map (\i -> { number = i.number, total = Money.toMinor i.total, currency = Money.currencyCode i.currency, overdue = i.overdue, step = i.dunningStep })
                    |> Expect.equal (Ok { number = "INV-2026-000007", total = 125000, currency = "NOK", overdue = True, step = 1 })
        , test "the list answer carries rows, the count and the totals per currency" <|
            \_ ->
                Decode.decodeString Billing.answerDecoder answerJson
                    |> Result.map (\( answer, totals ) -> ( List.length answer.rows, answer.total, List.map (\t -> ( Money.currencyCode (Money.currencyOf t.total), Money.toMinor t.total )) totals ))
                    |> Expect.equal (Ok ( 1, Just 1, [ ( "NOK", 125000 ), ( "EUR", 5000 ) ] ))
        , test "an answer without totals has none" <|
            \_ ->
                Decode.decodeString Billing.answerDecoder """{"items":[],"total":0,"page":1,"pageSize":25}"""
                    |> Result.map (\( _, totals ) -> List.length totals)
                    |> Expect.equal (Ok 0)
        , test "a day that is not a day is refused" <|
            \_ ->
                Decode.decodeString Billing.invoiceDecoder (String.replace "2026-12-01" "yesterday" invoiceJson)
                    |> Result.map .number
                    |> Result.toMaybe
                    |> Expect.equal Nothing
        , test "an unknown currency is refused" <|
            \_ ->
                Decode.decodeString Billing.invoiceDecoder (String.replace "\"currency\":\"NOK\"" "\"currency\":\"XXQ\"" invoiceJson)
                    |> Result.toMaybe
                    |> Expect.equal Nothing
        , test "the first-invoice estimate" <|
            \_ ->
                Decode.decodeString Billing.estimateDecoder
                    """{"firstInvoice":{"currency":"SEK","netMinor":1000,"vatRateBp":0,"vatMinor":0,"totalMinor":1000,"vatNote":"Reverse charge","lines":[{"kind":"plan","metric":"","description":"Growth","quantity":1,"unitPriceMicro":10000000,"amountMinor":1000}]}}"""
                    |> Result.map (\e -> ( minor (Ok e.total), e.vatNote, List.length e.lines ))
                    |> Expect.equal (Ok ( Just 1000, "Reverse charge", 1 ))
        , test "the detail path of the platform and of the organisation" <|
            \_ ->
                ( Billing.detailPath Nothing 9, Billing.detailPath (Just 4) 9 )
                    |> Expect.equal ( "/api/invoices/9", "/api/tenants/4/invoices/9" )
        , test "the preview of an upgrade that applies now" <|
            \_ ->
                Decode.decodeString Billing.previewDecoder
                    """{"effect":"now","effectiveOn":"2026-12-13","currency":"NOK","planKey":"scale","planName":"Scale","interval":"month","seats":90,"oldPriceMinor":100000,"newPriceMinor":300000,"lines":[{"kind":"credit","metric":"","description":"Credit","quantity":1,"unitPriceMicro":-10000000,"amountMinor":-1000},{"kind":"proration","metric":"","description":"Scale","quantity":1,"unitPriceMicro":30000000,"amountMinor":3000}],"netMinor":2000,"vatRateBp":2500,"vatMinor":500,"totalMinor":2500,"vatNote":"","usageMinor":0}"""
                    |> Result.map (\p -> { effect = p.effect, total = Money.toMinor p.total, price = Money.toMinor p.newPrice, lines = List.length p.lines })
                    |> Expect.equal (Ok { effect = "now", total = 2500, price = 300000, lines = 2 })
        , test "a preview with a day that is not a day is refused" <|
            \_ ->
                Decode.decodeString Billing.previewDecoder
                    """{"effect":"scheduled","effectiveOn":"soon","currency":"NOK","planKey":"starter","planName":"Starter","interval":"month","seats":9,"oldPriceMinor":1,"newPriceMinor":1,"lines":[],"netMinor":0,"vatRateBp":2500,"vatMinor":0,"totalMinor":0,"vatNote":"","usageMinor":0}"""
                    |> Result.toMaybe
                    |> Expect.equal Nothing
        ]
