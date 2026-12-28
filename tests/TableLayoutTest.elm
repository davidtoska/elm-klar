module TableLayoutTest exposing (suite)

{-| Keeping a table's layout: the round trip through JSON, tolerant reading, and
what `setLayout` does with columns added or removed since the layout was kept.
-}

import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Table as Table
import Klar.Theme as Theme
import Support.Orders as Orders exposing (Msg, Order)
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.Table layout"
        [ roundTrip
        , reading
        , columns
        , order
        ]


customer : Table.ColumnId
customer =
    Table.columnId "customer"


city : Table.ColumnId
city =
    Table.columnId "city"


arranged : Table.State String
arranged =
    Table.init "orders"
        |> Table.setColumnVisible city False
        |> Table.setColumnWidth customer (Just 260)
        |> Table.setDensity Theme.Compact
        |> Table.setColumnOrder [ city, customer ]


decode : String -> Result Decode.Error Table.Layout
decode text =
    Decode.decodeString Table.layoutDecoder text


restored : String -> Result Decode.Error (Table.State String)
restored text =
    decode text |> Result.map (\layout -> Table.setLayout layout (Table.init "orders"))


roundTrip : Test
roundTrip =
    describe "round trip"
        [ test "visibility, widths and density come back" <|
            \_ ->
                Encode.encode 0 (Table.encodeLayout (Table.layout arranged))
                    |> restored
                    |> Result.map (\state -> ( Table.isColumnVisible city state, Table.columnWidth customer state, Table.density state ))
                    |> Expect.equal (Ok ( Just False, Just 260, Theme.Compact ))
        , test "the JSON has a version and names the columns" <|
            \_ ->
                Encode.encode 0 (Table.encodeLayout (Table.layout arranged))
                    |> Expect.equal "{\"v\":1,\"visibility\":{\"city\":false},\"order\":[\"city\",\"customer\"],\"widths\":{\"customer\":260},\"density\":\"compact\"}"
        , test "setLayout replaces: what the layout does not mention goes back to its default" <|
            \_ ->
                restored "{}"
                    |> Result.map (\_ -> Table.setLayout (Table.layout (Table.init "x")) arranged)
                    |> Result.map (\state -> ( Table.isColumnVisible city state, Table.columnWidth customer state, Table.density state ))
                    |> Expect.equal (Ok ( Nothing, Nothing, Theme.Normal ))
        , test "the query is left alone" <|
            \_ ->
                Table.init "orders"
                    |> Table.setSearch "acme"
                    |> Table.setLayout (Table.layout arranged)
                    |> Table.search
                    |> Expect.equal "acme"
        ]


reading : Test
reading =
    describe "reading kept text"
        [ test "an empty object is the default layout" <|
            \_ ->
                restored "{}"
                    |> Result.map (\state -> ( Table.isColumnVisible city state, Table.columnWidth customer state, Table.density state ))
                    |> Expect.equal (Ok ( Nothing, Nothing, Theme.Normal ))
        , test "a newer version is refused" <|
            \_ ->
                decode "{\"v\":2}"
                    |> Result.toMaybe
                    |> Expect.equal Nothing
        , test "unknown fields are ignored" <|
            \_ ->
                restored "{\"v\":1,\"future\":[\"city\"],\"density\":\"comfortable\"}"
                    |> Result.map Table.density
                    |> Expect.equal (Ok Theme.Comfortable)
        , test "an entry of the wrong type is left out, the others kept" <|
            \_ ->
                restored "{\"widths\":{\"customer\":\"wide\",\"city\":180}}"
                    |> Result.map (\state -> ( Table.columnWidth customer state, Table.columnWidth city state ))
                    |> Expect.equal (Ok ( Nothing, Just 180 ))
        , test "widths are kept between 24 and 960 pixels" <|
            \_ ->
                restored "{\"widths\":{\"customer\":5000,\"city\":3}}"
                    |> Result.map (\state -> ( Table.columnWidth customer state, Table.columnWidth city state ))
                    |> Expect.equal (Ok ( Just 960, Just 24 ))
        , test "an unknown density is normal" <|
            \_ ->
                restored "{\"density\":\"roomy\"}"
                    |> Result.map Table.density
                    |> Expect.equal (Ok Theme.Normal)
        ]


headerTitles : List (Table.Column Order Msg) -> Table.State String -> Query.Multiple Msg
headerTitles cols state =
    Orders.render [ Table.columns cols ] state
        |> Query.fromHtml
        |> Query.findAll [ Selector.tag "th" ]


columns : Test
columns =
    describe "columns that changed since the layout was kept"
        [ test "a column added since is shown or hidden as declared, a removed one is ignored" <|
            \_ ->
                case restored "{\"visibility\":{\"city\":false,\"ghost\":false}}" of
                    Ok state ->
                        headerTitles
                            [ Table.text (Table.columnId "number") "Order" .number []
                            , Table.text customer "Customer" .customer []
                            , Table.text city "City" .city []
                            , Table.text (Table.columnId "status") "Status" .status []
                            , Table.text (Table.columnId "note") "Note" .customer [ Table.hiddenByDefault ]
                            ]
                            state
                            |> Expect.all
                                [ Query.count (Expect.equal 3)
                                , Query.index 2 >> Query.has [ Selector.text "Status" ]
                                ]

                    Err error ->
                        Expect.fail (Decode.errorToString error)
        ]


fourColumns : List (Table.Column Order Msg)
fourColumns =
    [ Table.text (Table.columnId "number") "Order" .number [ Table.pinned ]
    , Table.text customer "Customer" .customer []
    , Table.text city "City" .city []
    , Table.text (Table.columnId "status") "Status" .status []
    ]


headerAt : Int -> String -> Table.State String -> Expect.Expectation
headerAt index title state =
    headerTitles fourColumns state |> Query.index index |> Query.has [ Selector.text title ]


order : Test
order =
    describe "column order"
        [ test "the named columns come first in the order given, the rest as declared" <|
            \_ ->
                Table.init "orders"
                    |> Table.setColumnOrder [ Table.columnId "status", city ]
                    |> Expect.all
                        [ headerAt 0 "Status"
                        , headerAt 1 "City"
                        , headerAt 2 "Order"
                        , headerAt 3 "Customer"
                        ]
        , test "ids the table does not have are ignored, and each id counts once" <|
            \_ ->
                Table.init "orders"
                    |> Table.setColumnOrder [ Table.columnId "ghost", city, city ]
                    |> Expect.all
                        [ headerAt 0 "City"
                        , \state -> Expect.equal (Table.columnOrder state) [ Table.columnId "ghost", city ]
                        ]
        , test "an empty order is the declared order" <|
            \_ ->
                Table.init "orders"
                    |> Table.setColumnOrder [ city ]
                    |> Table.setColumnOrder []
                    |> headerAt 0 "Order"
        , test "a pinned column that no longer leads is not pinned" <|
            \_ ->
                Table.init "orders"
                    |> Table.setColumnOrder [ city ]
                    |> (\state -> Orders.render [ Table.columns fourColumns ] state)
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-table__cell--pinned" ]
                    |> Query.count (Expect.equal 0)
        , test "the order comes back from JSON, without duplicates or other types" <|
            \_ ->
                restored "{\"order\":[\"city\",3,\"city\",\"customer\"]}"
                    |> Result.map Table.columnOrder
                    |> Expect.equal (Ok [ city, customer ])
        , test "searching still finds rows after the columns are reordered" <|
            \_ ->
                Table.init "orders"
                    |> Table.setColumnOrder [ city ]
                    |> Table.setSearch "Bergen"
                    |> (\state -> Orders.render [ Table.columns fourColumns, Table.searchable ] state)
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "tbody", Selector.containing [ Selector.text "Bergen" ] ]
                    |> Query.count (Expect.atLeast 1)
        ]
