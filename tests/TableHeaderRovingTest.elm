module TableHeaderRovingTest exposing (suite)

{-| The header row of a table is one Tab stop: the current header holds it, the
arrow keys move it, and the resize handles follow.
-}

import Expect exposing (Expectation)
import Html.Attributes as Attr
import Klar.Table as Table
import Support.Orders as Orders exposing (Msg, Order)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "Klar.Table header roving"
        [ describe "the Tab stop"
            [ test "exactly one sort button has tabindex 0, the first" <|
                \_ ->
                    Expect.all
                        [ \state -> sortStops state |> Expect.equal [ ( "Order", True ), ( "Customer", False ), ( "City", False ) ]
                        , \state ->
                            view plain state
                                |> Query.findAll [ Selector.class "klar-table__sort", Selector.attribute (Attr.tabindex 0) ]
                                |> Query.count (Expect.equal 1)
                        ]
                        start
            , test "a header that gets focus becomes the stop" <|
                \_ ->
                    Orders.press plain (Orders.sortButton "City") Event.focus start
                        |> Result.map sortStops
                        |> Expect.equal (Ok [ ( "Order", False ), ( "Customer", False ), ( "City", True ) ])
            , test "a hidden current header hands the stop back to the first" <|
                \_ ->
                    Orders.press plain (Orders.sortButton "City") Event.focus start
                        |> Result.map (Table.setColumnVisible city False >> sortStops)
                        |> Expect.equal (Ok [ ( "Order", True ), ( "Customer", False ) ])
            , test "when the first header is hidden the first visible one holds the stop" <|
                \_ ->
                    start
                        |> Table.setColumnVisible (Table.columnId "number") False
                        |> sortStops
                        |> Expect.equal [ ( "Customer", True ), ( "City", False ) ]
            , test "a click still sorts" <|
                \_ ->
                    Orders.press plain (Orders.sortButton "Customer") (Orders.sortClick False) start
                        |> Result.map Table.sort
                        |> Expect.equal (Ok [ ( customer, Table.Ascending ) ])
            ]
        , describe "the keys"
            [ test "ArrowRight moves the stop to the next header" <|
                \_ ->
                    arrow "Order" "ArrowRight" start
                        |> Result.map sortStops
                        |> Expect.equal (Ok [ ( "Order", False ), ( "Customer", True ), ( "City", False ) ])
            , test "End moves it to the last header and Home back to the first" <|
                \_ ->
                    arrow "Order" "End" start
                        |> Result.andThen (arrow "City" "Home")
                        |> Result.map sortStops
                        |> Expect.equal (Ok [ ( "Order", True ), ( "Customer", False ), ( "City", False ) ])
            , test "ArrowLeft on the first header and ArrowRight on the last do nothing" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectNoMessage (Orders.send plain (Orders.sortButton "Order") (Orders.keyDown "orders-sort-number" "ArrowLeft") start)
                        , \_ -> expectNoMessage (Orders.send plain (Orders.sortButton "City") (Orders.keyDown "orders-sort-city" "ArrowRight") start)
                        ]
                        ()
            , test "ArrowRight skips a hidden column" <|
                \_ ->
                    arrow "Order" "ArrowRight" (Table.setColumnVisible customer False start)
                        |> Result.map sortStops
                        |> Expect.equal (Ok [ ( "Order", False ), ( "City", True ) ])
            , test "Enter and Space are left to the button, which sorts" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectNoMessage (Orders.send plain (Orders.sortButton "Order") (Orders.keyDown "orders-sort-number" "Enter") start)
                        , \_ -> expectNoMessage (Orders.send plain (Orders.sortButton "Order") (Orders.keyDown "orders-sort-number" " ") start)
                        ]
                        ()
            , test "the arrows work from the filter button of a header too" <|
                \_ ->
                    Orders.press withFilter [ Selector.class "klar-table__filter-button" ] (Orders.keyDown "orders-trigger-filter-customer" "ArrowRight") start
                        |> Result.map (\state -> sortStopsWith withFilter state)
                        |> Expect.equal (Ok [ ( "Order", False ), ( "Customer", False ), ( "City", True ) ])
            ]
        , describe "the resize handles"
            [ test "only the handle of the current header is a tab stop" <|
                \_ ->
                    handleStops start
                        |> Expect.equal [ ( "Order", True ), ( "Customer", False ), ( "City", False ) ]
            , test "the handle follows the current header" <|
                \_ ->
                    arrow "Order" "ArrowRight" start
                        |> Result.map handleStops
                        |> Expect.equal (Ok [ ( "Order", False ), ( "Customer", True ), ( "City", False ) ])
            , test "a handle that gets focus makes its header current" <|
                \_ ->
                    Orders.press resizable (handle "City") Event.focus start
                        |> Result.map sortStops
                        |> Expect.equal (Ok [ ( "Order", False ), ( "Customer", False ), ( "City", True ) ])
            ]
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


plain : List (Table.Attribute String Order Msg)
plain =
    [ Table.columns columns ]


resizable : List (Table.Attribute String Order Msg)
resizable =
    [ Table.columns columns, Table.resizable ]


withFilter : List (Table.Attribute String Order Msg)
withFilter =
    [ Table.columns
        [ Table.text (Table.columnId "number") "Order" .number []
        , Table.text customer "Customer" .customer [ Table.filterText ]
        , Table.text city "City" .city []
        ]
    ]


view : List (Table.Attribute String Order Msg) -> Table.State String -> Query.Single Msg
view attributes state =
    Orders.render attributes state |> Query.fromHtml


handle : String -> List Selector
handle title =
    [ Selector.class "klar-table__resize", Selector.attribute (Attr.attribute "aria-label" ("Resize column " ++ title)) ]


{-| Press an arrow, Home or End on the sort button of this header and give the
message to the table.
-}
arrow : String -> String -> Table.State String -> Result String (Table.State String)
arrow title key state =
    Orders.press plain (Orders.sortButton title) (Orders.keyDown ("orders-sort-" ++ String.toLower (idOf title)) key) state


idOf : String -> String
idOf title =
    case title of
        "Order" ->
            "number"

        other ->
            other


{-| For each drawn sort button, its header and whether it is a Tab stop.
-}
sortStops : Table.State String -> List ( String, Bool )
sortStops =
    sortStopsWith plain


sortStopsWith : List (Table.Attribute String Order Msg) -> Table.State String -> List ( String, Bool )
sortStopsWith attributes state =
    List.filterMap
        (\title ->
            if Orders.passes (Query.has [] (Query.find (Orders.sortButton title) (view attributes state))) then
                Just ( title, hasStop attributes (Orders.sortButton title) state )

            else
                Nothing
        )
        [ "Order", "Customer", "City" ]


handleStops : Table.State String -> List ( String, Bool )
handleStops state =
    List.map (\title -> ( title, hasStop resizable (handle title) state )) [ "Order", "Customer", "City" ]


hasStop : List (Table.Attribute String Order Msg) -> List Selector -> Table.State String -> Bool
hasStop attributes selectors state =
    Orders.passes (Query.has [ Selector.attribute (Attr.tabindex 0) ] (Query.find selectors (view attributes state)))


expectNoMessage : Result String Msg -> Expectation
expectNoMessage result =
    case result of
        Ok _ ->
            Expect.fail "The key sent a message, but the button should keep it."

        Err _ ->
            Expect.pass
