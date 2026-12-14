module TableSortableColumnsTest exposing (suite)

import Expect
import Html.Attributes as Attr
import Klar.Remote exposing (Remote(..))
import Klar.Table as Table
import Support.Ids as Ids
import Support.Orders as Orders exposing (Msg(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


start : Table.State String
start =
    Table.init "orders"


named : Table.Attribute String Orders.Order Msg
named =
    Table.sortableColumns [ Table.columnId "customer", Table.columnId "total" ]


sortButtons : Query.Single Msg -> Query.Multiple Msg
sortButtons =
    Query.findAll [ Selector.class "klar-table__sort" ]


suite : Test
suite =
    describe "Table.sortableColumns"
        [ test "only the named columns have a sort button" <|
            \_ ->
                Orders.render [ named ] start
                    |> Query.fromHtml
                    |> sortButtons
                    |> Query.count (Expect.equal 2)
        , test "a column that is not named has a plain title" <|
            \_ ->
                Orders.render [ named ] start
                    |> Query.fromHtml
                    |> Query.findAll (Orders.sortButton "Order")
                    |> Query.count (Expect.equal 0)
        , test "a named column sorts" <|
            \_ ->
                Orders.render [ named ] start
                    |> Query.fromHtml
                    |> Query.findAll (Orders.sortButton "Customer")
                    |> Query.count (Expect.equal 1)
        , test "only the named headers carry aria-sort" <|
            \_ ->
                Orders.render [ named ] start
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "th", Selector.attribute (Attr.attribute "aria-sort" "none") ]
                    |> Query.count (Expect.equal 2)
        , test "it works given before the columns too" <|
            \_ ->
                Table.view TableMsg
                    [ named
                    , Table.columns Orders.columns
                    , Table.remote (Loaded Orders.curated)
                    , Table.rowId Ids.strings .number
                    , Table.ariaLabel "Orders"
                    ]
                    start
                    |> Query.fromHtml
                    |> sortButtons
                    |> Query.count (Expect.equal 2)
        , test "a named column that is unsortable still does not sort" <|
            \_ ->
                Orders.render
                    [ Table.columns [ Table.text (Table.columnId "number") "Order" .number [ Table.unsortable ] ]
                    , Table.sortableColumns [ Table.columnId "number" ]
                    ]
                    start
                    |> Query.fromHtml
                    |> sortButtons
                    |> Query.count (Expect.equal 0)
        , test "an unknown id in the list is ignored" <|
            \_ ->
                Orders.render [ Table.sortableColumns [ Table.columnId "nothing", Table.columnId "customer" ] ] start
                    |> Query.fromHtml
                    |> sortButtons
                    |> Query.count (Expect.equal 1)
        , test "in client mode a sort on a column that is not named is ignored" <|
            \_ ->
                Orders.render [ named ] (Table.setSort [ ( Table.columnId "number", Table.Descending ) ] start)
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "orders-row-0" ]
                    |> Query.has [ Selector.text "ORD-2001" ]
        , test "without the attribute the same sort applies" <|
            \_ ->
                Orders.render [] (Table.setSort [ ( Table.columnId "number", Table.Descending ) ] start)
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "orders-row-0" ]
                    |> Query.hasNot [ Selector.text "ORD-2001" ]
        ]
