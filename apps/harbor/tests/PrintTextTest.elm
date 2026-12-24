module PrintTextTest exposing (suite)

import Api.Print
import Expect
import PrintText exposing (Language(..), Word(..), fromCode, word)
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "PrintText"
        [ test "the customer's code picks the language, English otherwise" <|
            \_ ->
                Expect.equal [ Nb, En, En, En ] (List.map fromCode [ "nb", "en", "", "de" ])
        , test "the delivery note is named in the counterpart's language" <|
            \_ ->
                Expect.equal ( "Følgeseddel", "Delivery note" ) ( word Nb DeliveryNote, word En DeliveryNote )
        , test "every word differs between the two languages" <|
            \_ ->
                [ DeliveryNote, Order, Customer, Site, DeliveryDate, Product, Quantity, Batches, Print, Quotation, ValidUntil, Price, Net, Vat, Total, PickList, Bin, Batch, ToPick, Day, Invoice, CreditNote, ForInvoice, Issued, PayBy, Discount, Reason ]
                    |> List.filter (\w -> word Nb w == word En w)
                    |> Expect.equal []
        ]
