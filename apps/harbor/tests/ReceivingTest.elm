module ReceivingTest exposing (suite)

import Api.Receiving exposing (Item)
import Expect
import Page.ReceivingParts exposing (addressOf, chosenIn, nextAfter, successorOf)
import Test exposing (Test, describe, test)


item : String -> Item
item id =
    { id = id, kind = "purchases", title = id, status = "placed", supplier = "", warehouse = "", warehouseTitle = "", due = "", bucket = "week", open = 1, revision = 1, lines = [] }


next : Maybe String -> List String -> Maybe String
next successor ids =
    nextAfter successor (List.map item ids) |> Maybe.map .id


suite : Test
suite =
    describe "What is chosen once a receipt is posted"
        [ test "the purchase after it" <|
            \_ -> next (successorOf "b" (List.map item [ "a", "b", "c" ])) [ "a", "c" ] |> Expect.equal (Just "c")
        , test "the only purchase again when a part of it is still expected" <|
            \_ -> next (successorOf "a" [ item "a" ]) [ "a" ] |> Expect.equal (Just "a")
        , test "the first when the successor is gone as well" <|
            \_ -> next (Just "c") [ "a" ] |> Expect.equal (Just "a")
        , test "nothing when nothing is left" <|
            \_ -> next Nothing [] |> Expect.equal Nothing
        , test "the address names the chosen delivery" <|
            \_ -> [ Just "harbor-purchase-open-001", Just "a & b", Nothing ] |> List.map (addressOf >> chosenIn) |> Expect.equal [ Just "harbor-purchase-open-001", Just "a & b", Nothing ]
        ]
