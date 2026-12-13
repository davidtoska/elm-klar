module TableColumnMenuTest exposing (suite)

{-| The column menu: sort, move and hide a column from its header.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Table as Table
import Support.Orders as Orders exposing (Msg, Order)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "Klar.Table.columnMenu"
        [ test "without columnMenu the headers have no menu" <|
            \_ ->
                Orders.render [ Table.columns columns ] start
                    |> Query.fromHtml
                    |> Query.findAll [ trigger "City" ]
                    |> Query.count (Expect.equal 0)
        , test "every header has a menu button named after its column" <|
            \_ ->
                view start
                    |> Query.findAll [ Selector.attribute (Attr.attribute "aria-haspopup" "menu") ]
                    |> Query.count (Expect.equal 3)
        , test "only the current column's menu button is a Tab stop" <|
            \_ ->
                view start
                    |> Query.findAll [ Selector.attribute (Attr.attribute "aria-haspopup" "menu"), Selector.attribute (Attr.tabindex 0) ]
                    |> Query.count (Expect.equal 1)
        , test "the menu offers only what can be done: the first column cannot move left" <|
            \_ ->
                case openMenu "Order" start of
                    Ok opened ->
                        view opened
                            |> Query.findAll [ Selector.attribute (Attr.attribute "role" "menuitem") ]
                            |> Expect.all
                                -- Sort ascending, Sort descending, Move right, Pin to start, Pin to end, Hide
                                [ Query.count (Expect.equal 6)
                                , Query.index 2 >> Query.has [ Selector.text "Move right" ]
                                ]

                    Err problem ->
                        Expect.fail problem
        , test "Sort descending sorts by the column alone" <|
            \_ ->
                openMenu "City" start
                    |> Result.andThen (pick "Sort descending")
                    |> Result.map Table.sort
                    |> Expect.equal (Ok [ ( city, Table.Descending ) ])
        , test "Move left swaps the column with the visible one before it" <|
            \_ ->
                openMenu "City" start
                    |> Result.andThen (pick "Move left")
                    |> Result.map Table.columnOrder
                    |> Expect.equal (Ok [ Table.columnId "number", city, customer ])
        , test "Move right skips a hidden column" <|
            \_ ->
                let
                    hidden =
                        Table.setColumnVisible customer False start
                in
                openMenu "Order" hidden
                    |> Result.andThen (pick "Move right")
                    |> Result.map (\state -> view state |> Query.findAll [ Selector.tag "th" ] |> Query.index 0 |> Query.has [ Selector.text "City" ])
                    |> Result.withDefault (Expect.fail "the menu did not work")
        , test "Enter runs the highlighted item: from a menu opened by click, ArrowDown three times and Enter moves the column left" <|
            \_ ->
                openMenu "City" start
                    |> Result.andThen (key "ArrowDown")
                    |> Result.andThen (key "ArrowDown")
                    |> Result.andThen (key "ArrowDown")
                    |> Result.andThen (key "Enter")
                    |> Result.map (\state -> ( Table.columnOrder state, Table.sort state ))
                    |> Expect.equal (Ok ( [ Table.columnId "number", city, customer ], [] ))
        , test "Hide column hides it" <|
            \_ ->
                openMenu "Customer" start
                    |> Result.andThen (pick "Hide column")
                    |> Result.map (Table.isColumnVisible customer)
                    |> Expect.equal (Ok (Just False))
        , test "the last column shown cannot be hidden" <|
            \_ ->
                let
                    alone =
                        start |> Table.setColumnVisible customer False |> Table.setColumnVisible city False
                in
                case openMenu "Order" alone of
                    Ok opened ->
                        view opened
                            |> Query.findAll [ Selector.attribute (Attr.attribute "role" "menuitem"), Selector.containing [ Selector.text "Hide column" ] ]
                            |> Query.count (Expect.equal 0)

                    Err problem ->
                        Expect.fail problem
        ]


start : Table.State String
start =
    Table.init "orders"


customer : Table.ColumnId
customer =
    Table.columnId "customer"


city : Table.ColumnId
city =
    Table.columnId "city"


columns : List (Table.Column Order Msg)
columns =
    [ Table.text (Table.columnId "number") "Order" .number []
    , Table.text customer "Customer" .customer []
    , Table.text city "City" .city []
    ]


attributes : List (Table.Attribute String Order Msg)
attributes =
    [ Table.columns columns, Table.columnMenu ]


view : Table.State String -> Query.Single Msg
view state =
    Orders.render attributes state |> Query.fromHtml


trigger : String -> Selector
trigger title =
    Selector.attribute (Attr.attribute "aria-label" ("Options for column " ++ title))


openMenu : String -> Table.State String -> Result String (Table.State String)
openMenu title state =
    Orders.press attributes [ Selector.tag "button", trigger title ] Event.click state


pick : String -> Table.State String -> Result String (Table.State String)
pick label state =
    Orders.press attributes [ Selector.attribute (Attr.attribute "role" "menuitem"), Selector.containing [ Selector.text label ] ] Event.click state


key : String -> Table.State String -> Result String (Table.State String)
key name state =
    Orders.press attributes
        [ Selector.attribute (Attr.attribute "role" "menu") ]
        (Event.custom "keydown" (Encode.object [ ( "key", Encode.string name ), ( "ctrlKey", Encode.bool False ), ( "metaKey", Encode.bool False ), ( "altKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "isComposing", Encode.bool False ), ( "keyCode", Encode.int 0 ), ( "repeat", Encode.bool False ) ]))
        state
