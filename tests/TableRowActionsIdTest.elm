module TableRowActionsIdTest exposing (suite)

{-| `Table.rowActionsId`: the DOM id of a row's "more" button, for the opener of a
dialog that a `rowActions` item opens. It follows the row, not its place.
-}

import Expect
import Html.Attributes as Attr
import Klar.Menu as Menu
import Klar.Table as Table
import Set
import Support.Ids as Ids
import Support.Orders as Orders exposing (render)
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


start : Table.State String
start =
    Table.init "orders"


suite : Test
suite =
    let
        withMenu =
            [ Table.rowLabel .customer
            , Table.rowActions (\_ -> [ Menu.item "Open" Orders.Deleted ])
            ]

        buttonOf orderNumber state =
            render withMenu state
                |> Query.fromHtml
                |> Query.find [ Selector.id (Table.rowActionsId Ids.strings orderNumber state) ]
    in
    describe "Table.rowActionsId"
        [ test "names the menu button of that row" <|
            \_ ->
                buttonOf "ORD-2004" start
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Actions for Initech"), Selector.attribute (Attr.attribute "aria-haspopup" "menu") ]
        , test "follows the row when the order changes" <|
            \_ ->
                buttonOf "ORD-2004" (Table.setSort [ ( Table.columnId "total", Table.Descending ) ] start)
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Actions for Initech") ]
        , test "starts with the table's id" <|
            \_ ->
                Table.rowActionsId Ids.strings "ORD-2004" start
                    |> String.startsWith "orders-"
                    |> Expect.equal True
        , test "keys that differ only in characters an id cannot hold give different ids" <|
            \_ ->
                [ "a b", "a_b", "a-b", "a%2Db", "a" ]
                    |> List.map (\key -> Table.rowActionsId Ids.strings key start)
                    |> Set.fromList
                    |> Set.size
                    |> Expect.equal 5
        ]
