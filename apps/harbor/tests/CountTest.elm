module CountTest exposing (suite)

import Api.Stock as Stock
import Copy
import Copy.Order
import Copy.Stock
import Copy.Supply
import Expect
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


batch : String -> Stock.Batch
batch status =
    { id = "b", title = "LOT-1", status = status, revision = 1, actions = [], bin = "", received = "", product = "", productTitle = "", warehouse = "", warehouseTitle = "", inScope = True, onHand = 27, reserved = 11, ledger = [], balances = [], reservations = [], shipments = [] }


suite : Test
suite =
    describe "Counts"
        [ test "nothing of a batch on hold is available" <|
            \_ -> List.map (batch >> Stock.free) [ "available", "quarantined" ] |> Expect.equal [ 16, 0 ]
        , test "one is told in the singular, any other number in the plural" <|
            \_ -> List.map (\n -> Copy.counted n "unit" "units") [ 0, 1, 2 ] |> Expect.equal [ "0 units", "1 unit", "2 units" ]
        , test "one suggestion becomes one draft, in both languages" <|
            \_ ->
                List.map (\locale -> Copy.Supply.confirmMessage locale 1) [ Locale.en, Locale.nb ]
                    |> Expect.equal
                        [ "The selected suggestion becomes a draft purchase. Nothing is sent to a supplier."
                        , "Det valgte forslaget blir et innkjøpsutkast. Ingenting sendes til leverandør."
                        ]
        , test "a hold on one order, one unit and one delivery" <|
            \_ ->
                Copy.Stock.affectedHold Locale.en 1 1 1
                    |> Expect.equal "A hold affects 1 order, 1 reserved unit and 1 delivery that has not left."
        , test "one unit that is short" <|
            \_ -> Copy.Order.shortBy Locale.en 1 "" "" |> String.startsWith "1 unit is not in stock" |> Expect.equal True
        ]
