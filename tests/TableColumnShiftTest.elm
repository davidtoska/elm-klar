module TableColumnShiftTest exposing (suite)

{-| Alt+Shift+ArrowLeft and Alt+Shift+ArrowRight on a header control move its
column, as the Move items of the column menu do.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Table as Table
import Support.Orders as Orders exposing (Msg, Order)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.Table column moves by keyboard"
        [ test "Alt+Shift+ArrowRight on a sort button moves the column one place right" <|
            \_ ->
                shift "ArrowRight" "Order" start
                    |> Result.map Table.columnOrder
                    |> Expect.equal (Ok [ customer, number, city ])
        , test "Alt+Shift+ArrowLeft moves it one place left" <|
            \_ ->
                shift "ArrowLeft" "City" start
                    |> Result.map Table.columnOrder
                    |> Expect.equal (Ok [ number, city, customer ])
        , test "at the edge of the table nothing moves" <|
            \_ ->
                shift "ArrowLeft" "Order" start
                    |> Result.map Table.columnOrder
                    |> Expect.equal (Ok (Table.columnOrder start))
        , test "a column does not move across the edge of its pinned group" <|
            \_ ->
                let
                    pinned =
                        Table.setColumnPin number (Just Table.PinStart) start
                in
                shift "ArrowRight" "Order" pinned
                    |> Result.map Table.columnOrder
                    |> Expect.equal (Ok (Table.columnOrder pinned))
        , test "a hidden column is skipped, as by the menu" <|
            \_ ->
                let
                    hidden =
                        Table.setColumnVisible customer False start
                in
                shift "ArrowRight" "Order" hidden
                    |> Result.map
                        (\state ->
                            Orders.render attributes state
                                |> Query.fromHtml
                                |> Query.findAll [ Selector.tag "th" ]
                                |> Query.index 0
                                |> Query.has [ Selector.text "City" ]
                        )
                    |> Result.withDefault (Expect.fail "the key did not work")
        , test "the live region says where the column is now" <|
            \_ ->
                shift "ArrowRight" "Order" start
                    |> Result.map
                        (\state ->
                            Orders.render attributes state
                                |> Query.fromHtml
                                |> Query.find [ Selector.attribute (Attr.attribute "role" "status"), Selector.attribute (Attr.attribute "aria-live" "polite") ]
                                |> Query.has [ Selector.text "Order moved to column 2 of 3." ]
                        )
                    |> Result.withDefault (Expect.fail "the key did not work")
        , test "the moved column's header is the tab stop of the header row" <|
            \_ ->
                shift "ArrowLeft" "City" start
                    |> Result.map
                        (\state ->
                            Orders.render attributes state
                                |> Query.fromHtml
                                |> Query.find (Orders.sortButton "City")
                                |> Query.has [ Selector.attribute (Attr.tabindex 0) ]
                        )
                    |> Result.withDefault (Expect.fail "the key did not work")
        , test "without columnMenu the keys do nothing" <|
            \_ ->
                Orders.send [ Table.columns columns ] (Orders.sortButton "Order") (altShift "ArrowRight") start
                    |> Result.toMaybe
                    |> Expect.equal Nothing
        ]


start : Table.State String
start =
    Table.init "orders"


number : Table.ColumnId
number =
    Table.columnId "number"


customer : Table.ColumnId
customer =
    Table.columnId "customer"


city : Table.ColumnId
city =
    Table.columnId "city"


columns : List (Table.Column Order Msg)
columns =
    [ Table.text number "Order" .number []
    , Table.text customer "Customer" .customer []
    , Table.text city "City" .city []
    ]


attributes : List (Table.Attribute String Order Msg)
attributes =
    [ Table.columns columns, Table.columnMenu ]


altShift : String -> ( String, Encode.Value )
altShift name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool True )
            , ( "shiftKey", Encode.bool True )
            , ( "isComposing", Encode.bool False )
            , ( "keyCode", Encode.int 0 )
            , ( "repeat", Encode.bool False )
            ]
        )


shift : String -> String -> Table.State String -> Result String (Table.State String)
shift arrow title state =
    Orders.press attributes (Orders.sortButton title) (altShift arrow) state
