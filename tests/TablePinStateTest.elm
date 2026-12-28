module TablePinStateTest exposing (suite)

{-| Pins kept in the table state: `setColumnPin` over the declared pins, the column
menu's Pin to start, Pin to end and Unpin, and the pins in a kept layout.
-}

import Expect
import Html.Attributes as Attr
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Table as Table
import Support.Orders as Orders exposing (Msg, Order)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "Klar.Table pins in the state"
        [ describe "setColumnPin"
            [ test "pins a column that was not declared pinned, at the start, with its offset" <|
                \_ ->
                    start
                        |> Table.setColumnPin city (Just Table.PinStart)
                        |> headers
                        |> Expect.all
                            [ Query.index 0 >> Query.has [ Selector.text "City", pinnedStart, style "--_pin-left:0px", Selector.class "klar-table__cell--pin-edge" ]
                            , Query.index 1 >> Query.hasNot [ pinnedStart ]
                            ]
            , test "two pins at the start: the second sits after the first, which keeps its width" <|
                \_ ->
                    start
                        |> Table.setColumnPin city (Just Table.PinStart)
                        |> Table.setColumnPin customer (Just Table.PinStart)
                        |> headers
                        |> Expect.all
                            [ Query.index 0 >> Query.has [ Selector.text "Customer", style "--_pin-left:0px" ]
                            , Query.index 1 >> Query.has [ Selector.text "City", pinnedStart, style "--_pin-left:150px" ]
                            , Query.index 2 >> Query.hasNot [ pinnedStart ]
                            ]
            , test "pins a column at the end" <|
                \_ ->
                    start
                        |> Table.setColumnPin customer (Just Table.PinEnd)
                        |> headers
                        |> Expect.all
                            [ Query.index 3 >> Query.has [ Selector.text "Customer", pinnedEndCell, style "--_pin-right:0px" ]
                            , Query.index 0 >> Query.hasNot [ pinnedEndCell ]
                            ]
            , test "the pin chosen is read back" <|
                \_ ->
                    start
                        |> Table.setColumnPin city (Just Table.PinEnd)
                        |> Expect.all
                            [ Table.columnPin city >> Expect.equal (Just Table.PinEnd)
                            , Table.columnPin customer >> Expect.equal Nothing
                            ]
            , test "a pin overrides the declared pin: Unpinned lets a declared column scroll" <|
                \_ ->
                    declared
                        |> Table.setColumnPin number (Just Table.Unpinned)
                        |> Orders.render declaredAttributes
                        |> Query.fromHtml
                        |> Query.findAll [ pinnedStart ]
                        |> Query.count (Expect.equal 0)
            , test "clearing the pin restores the declared pin" <|
                \_ ->
                    declared
                        |> Table.setColumnPin number (Just Table.Unpinned)
                        |> Table.setColumnPin number Nothing
                        |> Orders.render declaredAttributes
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "th", Selector.containing [ Selector.text "Order" ] ]
                        |> Query.has [ pinnedStart, style "--_pin-left:0px" ]
            ]
        , describe "the column menu"
            [ test "a scrolling column is offered Pin to start and Pin to end, not Unpin" <|
                \_ ->
                    case openMenu "City" start of
                        Ok opened ->
                            let
                                has label =
                                    view opened
                                        |> Query.findAll [ item label ]
                                        |> Query.count (Expect.equal 1)
                            in
                            Expect.all
                                [ \_ -> has "Pin to start"
                                , \_ -> has "Pin to end"
                                , \_ ->
                                    view opened
                                        |> Query.findAll [ item "Unpin" ]
                                        |> Query.count (Expect.equal 0)
                                ]
                                ()

                        Err problem ->
                            Expect.fail problem
            , test "a column pinned at the start is offered Pin to end and Unpin, not Pin to start" <|
                \_ ->
                    case openMenu "Order" (Table.setColumnPin number (Just Table.PinStart) start) of
                        Ok opened ->
                            Expect.all
                                [ \_ -> view opened |> Query.findAll [ item "Pin to start" ] |> Query.count (Expect.equal 0)
                                , \_ -> view opened |> Query.findAll [ item "Pin to end" ] |> Query.count (Expect.equal 1)
                                , \_ -> view opened |> Query.findAll [ item "Unpin" ] |> Query.count (Expect.equal 1)
                                ]
                                ()

                        Err problem ->
                            Expect.fail problem
            , test "Pin to start pins the column and moves it first" <|
                \_ ->
                    openMenu "City" start
                        |> Result.andThen (pick "Pin to start")
                        |> Result.map (\state -> ( Table.columnPin city state, Table.columnOrder state ))
                        |> Expect.equal (Ok ( Just Table.PinStart, [ city, number, customer, status ] ))
            , test "Pin to start puts the column after those already pinned there" <|
                \_ ->
                    openMenu "City" (Table.setColumnPin customer (Just Table.PinStart) start)
                        |> Result.andThen (pick "Pin to start")
                        |> Result.map Table.columnOrder
                        |> Expect.equal (Ok [ customer, city, number, status ])
            , test "Pin to end pins the column and moves it last" <|
                \_ ->
                    openMenu "Customer" start
                        |> Result.andThen (pick "Pin to end")
                        |> Result.map (\state -> ( Table.columnPin customer state, Table.columnOrder state ))
                        |> Expect.equal (Ok ( Just Table.PinEnd, [ number, city, status, customer ] ))
            , test "Unpin on a column pinned by state removes the override and moves it out of the pinned group" <|
                \_ ->
                    openMenu "Order" (Table.setColumnPin number (Just Table.PinStart) start)
                        |> Result.andThen (pick "Unpin")
                        |> Result.map (\state -> ( Table.columnPin number state, Table.columnOrder state ))
                        |> Expect.equal (Ok ( Nothing, [ number, customer, city, status ] ))
            , test "Pin to start on a declared pinned column stores no override" <|
                \_ ->
                    Orders.press declaredAttributes [ Selector.tag "button", trigger "Order" ] Event.click (Table.setColumnPin number (Just Table.PinEnd) declared)
                        |> Result.andThen (Orders.press declaredAttributes [ item "Pin to start" ] Event.click)
                        |> Result.map (Table.columnPin number)
                        |> Expect.equal (Ok Nothing)
            , test "Move right is not offered across the pin boundary" <|
                \_ ->
                    Orders.press declaredAttributes [ Selector.tag "button", trigger "Order" ] Event.click declared
                        |> Result.map (\opened -> Orders.render declaredAttributes opened |> Query.fromHtml |> Query.findAll [ item "Move right" ] |> Query.count (Expect.equal 0))
                        |> Result.withDefault (Expect.fail "the menu did not open")
            , test "a column the cap leaves scrolling is offered Pin to start" <|
                \_ ->
                    let
                        allPinned =
                            [ Table.text number "Order" .number [ Table.pinned ], Table.text customer "Customer" .customer [ Table.pinned ] ]

                        attrs =
                            [ Table.columns allPinned, Table.columnMenu ]
                    in
                    Orders.press attrs [ Selector.tag "button", trigger "Customer" ] Event.click declared
                        |> Result.map (\opened -> Orders.render attrs opened |> Query.fromHtml |> Query.findAll [ item "Pin to start" ] |> Query.count (Expect.equal 1))
                        |> Result.withDefault (Expect.fail "the menu did not open")
            , test "Unpin on a declared pin lets the column scroll" <|
                \_ ->
                    Orders.press declaredAttributes [ Selector.tag "button", trigger "Order" ] Event.click declared
                        |> Result.andThen (Orders.press declaredAttributes [ item "Unpin" ] Event.click)
                        |> Result.map (\state -> Table.columnPin number state)
                        |> Expect.equal (Ok (Just Table.Unpinned))
            ]
        , describe "the layout"
            [ test "pins round-trip through encodeLayout and layoutDecoder" <|
                \_ ->
                    let
                        pinned =
                            start
                                |> Table.setColumnPin city (Just Table.PinStart)
                                |> Table.setColumnPin status (Just Table.PinEnd)
                                |> Table.setColumnPin number (Just Table.Unpinned)
                    in
                    Table.layout pinned
                        |> Table.encodeLayout
                        |> Decode.decodeValue Table.layoutDecoder
                        |> Result.map (\saved -> Table.setLayout saved start)
                        |> Result.map (\state -> List.map (\id -> Table.columnPin id state) [ city, status, number, customer ])
                        |> Expect.equal (Ok [ Just Table.PinStart, Just Table.PinEnd, Just Table.Unpinned, Nothing ])
            , test "a layout written before pins existed still decodes, with no pins" <|
                \_ ->
                    Decode.decodeString Table.layoutDecoder """{"v":1,"visibility":{"city":false},"order":["city","number"],"widths":{"city":120},"density":"compact"}"""
                        |> Result.map (\saved -> Table.setLayout saved (Table.setColumnPin city (Just Table.PinEnd) start))
                        |> Result.map (\state -> ( Table.columnPin city state, Table.columnOrder state, Table.isColumnVisible city state ))
                        |> Expect.equal (Ok ( Nothing, [ city, number ], Just False ))
            , test "a pin of an unknown kind is dropped without losing the rest" <|
                \_ ->
                    Decode.decodeString Table.layoutDecoder """{"v":1,"pins":{"city":"sideways","number":"start"}}"""
                        |> Result.map (\saved -> Table.setLayout saved start)
                        |> Result.map (\state -> ( Table.columnPin city state, Table.columnPin number state ))
                        |> Expect.equal (Ok ( Nothing, Just Table.PinStart ))
            , test "a layout with no pins round-trips and is written without a pins field" <|
                \_ ->
                    let
                        encoded =
                            Table.layout start |> Table.encodeLayout
                    in
                    Expect.all
                        [ \_ -> Encode.encode 0 encoded |> String.contains "pins" |> Expect.equal False
                        , \_ ->
                            Decode.decodeValue Table.layoutDecoder encoded
                                |> Result.map (\saved -> Table.columnPin city (Table.setLayout saved start))
                                |> Expect.equal (Ok Nothing)
                        ]
                        ()
            , test "the encoded layout names the pins" <|
                \_ ->
                    Table.layout (Table.setColumnPin city (Just Table.PinEnd) start)
                        |> Table.encodeLayout
                        |> Encode.encode 0
                        |> String.contains "\"pins\":{\"city\":\"end\"}"
                        |> Expect.equal True
            ]
        ]


start : Table.State String
start =
    Table.init "orders"


declared : Table.State String
declared =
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


status : Table.ColumnId
status =
    Table.columnId "status"


columns : List (Table.Column Order Msg)
columns =
    [ Table.text number "Order" .number [ Table.width 150 ]
    , Table.text customer "Customer" .customer [ Table.width 150 ]
    , Table.text city "City" .city [ Table.width 150 ]
    , Table.text status "Status" .status [ Table.width 150 ]
    ]


declaredColumns : List (Table.Column Order Msg)
declaredColumns =
    [ Table.text number "Order" .number [ Table.pinned, Table.width 150 ]
    , Table.text customer "Customer" .customer []
    , Table.text city "City" .city []
    ]


attributes : List (Table.Attribute String Order Msg)
attributes =
    [ Table.columns columns, Table.columnMenu ]


declaredAttributes : List (Table.Attribute String Order Msg)
declaredAttributes =
    [ Table.columns declaredColumns, Table.columnMenu ]


view : Table.State String -> Query.Single Msg
view state =
    Orders.render attributes state |> Query.fromHtml


headers : Table.State String -> Query.Multiple Msg
headers state =
    -- without the column menu, whose button widens the header and so the offsets
    Orders.render [ Table.columns columns ] state
        |> Query.fromHtml
        |> Query.findAll [ Selector.tag "th", Selector.attribute (Attr.scope "col") ]


pinnedStart : Selector
pinnedStart =
    Selector.class "klar-table__cell--pinned"


pinnedEndCell : Selector
pinnedEndCell =
    Selector.class "klar-table__cell--pinned-end"


style : String -> Selector
style text =
    Selector.attribute (Attr.attribute "style" text)


item : String -> Selector
item label =
    Selector.all [ Selector.attribute (Attr.attribute "role" "menuitem"), Selector.containing [ Selector.text label ] ]


trigger : String -> Selector
trigger title =
    Selector.attribute (Attr.attribute "aria-label" ("Options for column " ++ title))


openMenu : String -> Table.State String -> Result String (Table.State String)
openMenu title state =
    Orders.press attributes [ Selector.tag "button", trigger title ] Event.click state


pick : String -> Table.State String -> Result String (Table.State String)
pick label state =
    Orders.press attributes [ item label ] Event.click state
