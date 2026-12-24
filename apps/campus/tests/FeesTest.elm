module FeesTest exposing (suite)

import Api.Fees exposing (FeeItem)
import Api.People
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Date as Date
import Klar.Form as Form
import Klar.Locale as Locale
import Klar.Money as Money exposing (Money)
import Page.InvoiceActionSpec as Action
import Page.InvoiceSpec as Spec
import Test exposing (Test, describe, test)


nok : Int -> Money
nok units =
    Money.fromMinor Money.nok units |> Maybe.withDefault (Money.zero Money.nok)


item : FeeItem
item =
    { id = 7, version = 1, code = "ACT", name = "Activity fee", kind = "activity", per = "term", active = True, yearLevel = Nothing, currency = Money.nok, amount = nok 180000 }


{-| A form with one line on which the item is chosen.
-}
chosen : Form.State ()
chosen =
    let
        before =
            Form.init (Spec.form Money.nok) |> Spec.addFirstLine Money.nok

        after =
            Spec.rows Money.nok before |> List.foldl (\row -> Form.set row.item (Just 7)) before
    in
    Spec.pickItems Money.nok [ item ] before after


{-| What the payment form says about an amount when 500.00 is open.
-}
pays : Int -> Bool
pays amount =
    let
        spec =
            Action.pay (nok 50000)

        state =
            Form.init spec
                |> Form.set Action.payFields.amount (Just (nok amount))
                |> Form.set Action.payFields.receivedOn (Date.fromParts 2026 12 14)
                |> Form.set Action.payFields.method (Just "bank")
    in
    (Form.submit Locale.en spec state).request /= Nothing


suite : Test
suite =
    describe "Fees"
        [ test "choosing from the price list fills the description and the price, and the total follows the quantity" <|
            \_ ->
                let
                    three =
                        Spec.rows Money.nok chosen |> List.foldl (\row -> Form.set row.quantity (Just 3)) chosen
                in
                Expect.equal ( [ "Activity fee" ], Just (nok 180000), Just (nok 540000) )
                    ( Spec.rows Money.nok chosen |> List.map (\row -> Form.get row.description chosen)
                    , Spec.total Money.nok chosen
                    , Spec.total Money.nok three
                    )
        , test "a payment is more than nothing and at most what is open" <|
            \_ -> Expect.equal [ False, True, True, False ] (List.map pays [ 0, 1, 50000, 50001 ])
        , test "a payment is sent in minor units" <|
            \_ ->
                Date.fromParts 2026 12 14
                    |> Maybe.map (\day -> Encode.encode 0 (Encode.object (Action.encodePay { amount = nok 12345, receivedOn = day, method = "bank", reference = Nothing })))
                    |> Expect.equal (Just "{\"amountMinor\":12345,\"receivedOn\":\"2026-12-14\",\"method\":\"bank\",\"reference\":\"\"}")
        , test "the sums of a list stay apart by currency" <|
            \_ ->
                Decode.decodeString Api.Fees.totalsDecoder """{"totals":[{"currency":"NOK","totalMinor":100,"balanceMinor":50},{"currency":"EUR","totalMinor":7,"balanceMinor":0}]}"""
                    |> Result.map (List.map (\t -> ( Money.currencyCode (Money.currencyOf t.total), Money.toMinor t.balance )))
                    |> Expect.equal (Ok [ ( "NOK", 50 ), ( "EUR", 0 ) ])
        , test "a balance in an unknown currency is an error, not a wrong amount" <|
            \_ -> Decode.decodeString Api.People.balanceDecoder """{"minor":5,"currency":"XXQ"}""" |> Expect.err
        ]
