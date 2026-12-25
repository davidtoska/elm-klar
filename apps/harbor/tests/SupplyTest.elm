module SupplyTest exposing (suite)

import Api.Supply as Supply
import Expect
import Json.Decode as D
import Klar.Money as Money
import Test exposing (Test, describe, test)


suggestion : String
suggestion =
    """{"items":[{"id":"p|w","product":"p","number":"CH-1","title":"Chair","warehouse":"w","warehouseTitle":"Oslo","available":3,"demand":4,"incoming":0,"point":20,"projected":-1,"drafted":7,"quantity":41,"supplier":"s","supplierTitle":"Supplier","currency":"NOK","amount":7416080,"amountNok":7416080,"due":"2027-01-11"}]}"""


suite : Test
suite =
    describe "Api.Supply"
        [ test "a suggestion keeps its projection, quantity and NOK cost" <|
            \_ ->
                D.decodeString Supply.suggestionsDecoder suggestion
                    |> Result.map (List.map (\s -> { projected = s.projected, drafted = s.drafted, quantity = s.quantity, cost = Money.toMinor s.amount, supplier = s.supplierTitle }))
                    |> Expect.equal (Ok [ { projected = -1, drafted = 7, quantity = 41, cost = 7416080, supplier = "Supplier" } ])
        , test "a suggestion without its cost is refused" <|
            \_ ->
                D.decodeString Supply.suggestionsDecoder """{"items":[{"id":"p|w"}]}"""
                    |> Result.toMaybe
                    |> Expect.equal Nothing
        ]
