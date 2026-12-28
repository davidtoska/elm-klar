module TableResizeTest exposing (suite)

{-| Resizable columns: the width rule, the handle in the header, the keys on it,
the pointer drag, and that the widths live in the state.
-}

import Expect exposing (Expectation)
import Html
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.Remote exposing (Remote(..))
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Table.Resize as Resize
import Support.Orders as Orders exposing (Msg, Order, generated)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "Klar.Table.resizable"
        [ rule
        , handles
        , keys
        , pointer
        , virtualMode
        ]


start : Table.State String
start =
    Table.init "orders"


customer : Table.ColumnId
customer =
    Table.columnId "customer"


{-| Customer is 200 pixels wide, City has a minimum of 150, the others share the rest.
-}
sized : Table.Attribute String Order Msg
sized =
    Table.columns
        [ Table.text (Table.columnId "number") "Order" .number []
        , Table.text customer "Customer" .customer [ Table.width 200 ]
        , Table.text (Table.columnId "city") "City" .city [ Table.minWidth 150 ]
        ]


attributes : List (Table.Attribute String Order Msg)
attributes =
    [ sized, Table.resizable ]


handle : String -> List Selector
handle title =
    [ Selector.class "klar-table__resize", Selector.attribute (Attr.attribute "aria-label" ("Resize column " ++ title)) ]


view : List (Table.Attribute String Order Msg) -> Table.State String -> Query.Single Msg
view attrs state =
    Orders.render attrs state |> Query.fromHtml


widthStyle : Int -> Selector
widthStyle px =
    Selector.attribute (Attr.attribute "style" ("width:" ++ String.fromInt px ++ "px"))


{-| The `<col>` of the second column (Customer) has this width.
-}
customerCol : Int -> Table.State String -> Expectation
customerCol px state =
    view attributes state
        |> Query.findAll [ Selector.tag "col" ]
        |> Query.index 1
        |> Query.has [ widthStyle px ]


onHandle : ( String, Encode.Value ) -> Table.State String -> Result String (Table.State String)
onHandle event state =
    Orders.press attributes (handle "Customer") event state


key : String -> ( String, Encode.Value )
key name =
    Orders.keyDown "orders-resize-customer" name


shiftKey : String -> ( String, Encode.Value )
shiftKey name =
    Orders.keyDownWith { shift = True, ctrl = False } "orders-resize-customer" name


expectWidth : Maybe Int -> Result String (Table.State String) -> Expectation
expectWidth expected result =
    case result of
        Ok state ->
            Table.columnWidth customer state |> Expect.equal expected

        Err problem ->
            Expect.fail problem



-- THE RULE


rule : Test
rule =
    describe "the width rule"
        [ test "a width is held between the minimum and 960" <|
            \_ ->
                Expect.equal [ 120, 120, 300, 960 ]
                    [ Resize.clamp 120 10, Resize.clamp 120 120, Resize.clamp 120 300, Resize.clamp 120 5000 ]
        , test "the stored width wins over the declared width, and is clamped" <|
            \_ ->
                Expect.equal [ Just 200, Just 250, Just 120, Just 960, Nothing ]
                    [ Resize.drawn 120 Nothing (Just 200)
                    , Resize.drawn 120 (Just 250) (Just 200)
                    , Resize.drawn 120 (Just 30) (Just 200)
                    , Resize.drawn 120 (Just 2000) (Just 200)
                    , Resize.drawn 120 Nothing Nothing
                    ]
        , test "the state keeps widths between 24 and 960" <|
            \_ ->
                Expect.equal [ 24, 500, 960 ] [ Resize.store 1, Resize.store 500, Resize.store 4000 ]
        , test "keys" <|
            \_ ->
                let
                    press name shift =
                        Resize.key { key = name, shift = shift, minWidth = 120, current = 300 }
                in
                Expect.equal
                    [ Just (Just 284), Just (Just 316), Just (Just 236), Just (Just 364), Just (Just 120), Just (Just 960), Just Nothing, Nothing ]
                    [ press "ArrowLeft" False
                    , press "ArrowRight" False
                    , press "ArrowLeft" True
                    , press "ArrowRight" True
                    , press "Home" False
                    , press "End" False
                    , press "Enter" False
                    , press "a" False
                    ]
        , test "a drag moves the width by the distance and is held to the rule" <|
            \_ ->
                Expect.equal [ 250, 120, 960 ]
                    [ Resize.dragged 120 200 50, Resize.dragged 120 200 -500, Resize.dragged 120 200 5000 ]
        ]



-- THE HANDLES


handles : Test
handles =
    describe "the handles"
        [ test "without resizable there are none" <|
            \_ ->
                view [ sized ] start
                    |> Query.findAll [ Selector.class "klar-table__resize" ]
                    |> Query.count (Expect.equal 0)
        , test "a column declared narrower than the default minimum gets narrower with ArrowLeft, not wider" <|
            \_ ->
                let
                    narrow =
                        Table.columns
                            [ Table.text (Table.columnId "number") "Nr" .number [ Table.width 100 ]
                            , Table.text customer "Customer" .customer []
                            ]

                    attrs =
                        [ narrow, Table.resizable ]
                in
                Orders.press attrs (handle "Nr") (Orders.keyDown "orders-resize-number" "ArrowLeft") start
                    |> Result.map (Table.columnWidth (Table.columnId "number"))
                    |> Result.map (Maybe.map (\px -> px < 100))
                    |> Expect.equal (Ok (Just True))
        , test "when every column has a width, the table is as wide as its columns" <|
            \_ ->
                view
                    [ Table.columns
                        [ Table.text (Table.columnId "number") "Order" .number [ Table.width 150 ]
                        , Table.text customer "Customer" .customer [ Table.width 200 ]
                        ]
                    , Table.resizable
                    ]
                    start
                    |> Query.find [ Selector.class "klar-table__table" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "style" "min-width:350px;width:350px") ]
        , test "with a column that shares the space, the table fills its frame" <|
            \_ ->
                view attributes start
                    |> Query.find [ Selector.class "klar-table__table" ]
                    |> Query.hasNot [ Selector.attribute (Attr.attribute "style" "min-width:350px;width:350px") ]
        , test "with resizable there is one for each column" <|
            \_ ->
                view attributes start
                    |> Query.findAll [ Selector.class "klar-table__resize" ]
                    |> Query.count (Expect.equal 3)
        , test "a handle is a vertical separator with the width and its limits" <|
            \_ ->
                view attributes start
                    |> Query.find (handle "Customer")
                    |> Query.has
                        [ Selector.attribute (Attr.attribute "role" "separator")
                        , Selector.attribute (Attr.attribute "aria-orientation" "vertical")
                        , Selector.attribute (Attr.attribute "aria-valuenow" "200")
                        , Selector.attribute (Attr.attribute "aria-valuemin" "120")
                        , Selector.attribute (Attr.attribute "aria-valuemax" "960")
                        , Selector.attribute (Attr.tabindex -1)
                        ]
        , test "a column without a width starts at its minimum" <|
            \_ ->
                view attributes start
                    |> Query.find (handle "City")
                    |> Query.has
                        [ Selector.attribute (Attr.attribute "aria-valuenow" "150")
                        , Selector.attribute (Attr.attribute "aria-valuemin" "150")
                        ]
        , test "the label is in the language of the table" <|
            \_ ->
                view (Table.settings (Settings.withLocale Locale.nb Settings.default) :: attributes) start
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Endre bredden på kolonnen Customer") ]
        ]



-- KEYS


keys : Test
keys =
    describe "the keys on the handle"
        [ test "ArrowRight adds 16 pixels to the declared width, and the column follows" <|
            \_ ->
                onHandle (key "ArrowRight") start
                    |> Result.map (\state -> Expect.all [ \_ -> Table.columnWidth customer state |> Expect.equal (Just 216), \_ -> customerCol 216 state ] ())
                    |> Result.withDefault (Expect.fail "ArrowRight was not used")
        , test "the handle shows the new width" <|
            \_ ->
                onHandle (key "ArrowRight") start
                    |> Result.map (\state -> view attributes state |> Query.find (handle "Customer") |> Query.has [ Selector.attribute (Attr.attribute "aria-valuenow" "216") ])
                    |> Result.withDefault (Expect.fail "no state")
        , test "ArrowLeft takes 16 pixels" <|
            \_ -> onHandle (key "ArrowLeft") start |> expectWidth (Just 184)
        , test "Shift moves by 64 pixels" <|
            \_ ->
                Expect.all
                    [ \_ -> onHandle (shiftKey "ArrowRight") start |> expectWidth (Just 264)
                    , \_ -> onHandle (shiftKey "ArrowLeft") start |> expectWidth (Just 136)
                    ]
                    ()
        , test "Home is the minimum width and End the maximum" <|
            \_ ->
                Expect.all
                    [ \_ -> onHandle (key "Home") start |> expectWidth (Just 120)
                    , \_ -> onHandle (key "End") start |> expectWidth (Just 960)
                    ]
                    ()
        , test "the width stops at the minimum" <|
            \_ ->
                onHandle (key "Home") start
                    |> Result.andThen (onHandle (key "ArrowLeft"))
                    |> expectWidth (Just 120)
        , test "Enter brings back the declared width" <|
            \_ ->
                onHandle (key "ArrowRight") start
                    |> Result.andThen (onHandle (key "Enter"))
                    |> expectWidth Nothing
        , test "a double click brings back the declared width" <|
            \_ ->
                onHandle (key "End") start
                    |> Result.andThen (onHandle (Event.custom "dblclick" (Encode.object [])))
                    |> expectWidth Nothing
        , test "a key with Ctrl is left to the browser" <|
            \_ ->
                case Orders.send attributes (handle "Customer") (Orders.keyDownWith { shift = False, ctrl = True } "orders-resize-customer" "ArrowRight") start of
                    Ok _ ->
                        Expect.fail "Ctrl+ArrowRight was used"

                    Err _ ->
                        Expect.pass
        , test "a key of an input method composition is left alone" <|
            \_ ->
                let
                    composing =
                        Event.custom "keydown"
                            (Encode.object
                                [ ( "key", Encode.string "Enter" )
                                , ( "ctrlKey", Encode.bool False )
                                , ( "metaKey", Encode.bool False )
                                , ( "altKey", Encode.bool False )
                                , ( "shiftKey", Encode.bool False )
                                , ( "isComposing", Encode.bool True )
                                ]
                            )
                in
                case Orders.send attributes (handle "Customer") composing start of
                    Ok _ ->
                        Expect.fail "Enter of a composition was used"

                    Err _ ->
                        Expect.pass
        , test "setColumnWidth holds the width between 24 and 960, and Nothing brings back the declared width" <|
            \_ ->
                Expect.equal [ Just 24, Just 960, Just 300, Nothing ]
                    [ start |> Table.setColumnWidth customer (Just 1) |> Table.columnWidth customer
                    , start |> Table.setColumnWidth customer (Just 5000) |> Table.columnWidth customer
                    , start |> Table.setColumnWidth customer (Just 300) |> Table.columnWidth customer
                    , start |> Table.setColumnWidth customer (Just 300) |> Table.setColumnWidth customer Nothing |> Table.columnWidth customer
                    ]
        , test "a width set from outside draws the column" <|
            \_ -> start |> Table.setColumnWidth customer (Just 333) |> customerCol 333
        , test "a stored width below the column's minimum is drawn at the minimum" <|
            \_ -> start |> Table.setColumnWidth customer (Just 50) |> customerCol 120
        ]



-- THE POINTER


pointerDown : Float -> ( String, Encode.Value )
pointerDown x =
    Event.custom "pointerdown"
        (Encode.object
            [ ( "pointerType", Encode.string "mouse" )
            , ( "button", Encode.int 0 )
            , ( "isPrimary", Encode.bool True )
            , ( "pageX", Encode.float x )
            ]
        )


pageX : String -> Float -> ( String, Encode.Value )
pageX name x =
    Event.custom name (Encode.object [ ( "pageX", Encode.float x ), ( "buttons", Encode.int 1 ) ])


onTable : ( String, Encode.Value ) -> Table.State String -> Result String (Table.State String)
onTable event state =
    -- The table's root is the element with the id, so it is wrapped to be found.
    Html.div [] [ Orders.render attributes state ]
        |> Query.fromHtml
        |> Query.find [ Selector.id "orders" ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Orders.applyMsg msg state)


pointer : Test
pointer =
    describe "the pointer"
        [ test "a drag changes the width by the distance" <|
            \_ ->
                onHandle (pointerDown 100) start
                    |> Result.andThen (onTable (pageX "mousemove" 160))
                    |> Result.andThen (onTable (pageX "mousemove" 180))
                    |> Result.andThen (onTable (Event.custom "mouseup" (Encode.object [])))
                    |> expectWidth (Just 280)
        , test "the drag is held to the minimum" <|
            \_ ->
                onHandle (pointerDown 400) start
                    |> Result.andThen (onTable (pageX "mousemove" 100))
                    |> expectWidth (Just 120)
        , test "the table only listens to the mouse while a drag is going on" <|
            \_ ->
                case onTable (pageX "mousemove" 100) start of
                    Ok _ ->
                        Expect.fail "the table listened"

                    Err _ ->
                        Expect.pass
        , test "after the first move there is a layer over the window, and after the end it is gone" <|
            \_ ->
                let
                    layers state expect =
                        view attributes state |> Query.findAll [ Selector.class "klar-table__layer" ] |> Query.count expect
                in
                case onHandle (pointerDown 100) start |> Result.andThen (onTable (pageX "mousemove" 120)) of
                    Ok moving ->
                        Expect.all
                            [ \_ -> layers moving (Expect.equal 1)
                            , \_ ->
                                case onTable (Event.custom "mouseup" (Encode.object [])) moving of
                                    Ok ended ->
                                        layers ended (Expect.equal 0)

                                    Err problem ->
                                        Expect.fail problem
                            ]
                            ()

                    Err problem ->
                        Expect.fail problem
        , test "a column pinned at the end has its handle on its start edge, and moving left widens it" <|
            \_ ->
                let
                    endAttributes =
                        [ Table.columns
                            [ Table.text (Table.columnId "number") "Order" .number []
                            , Table.text (Table.columnId "city") "City" .city []
                            , Table.text customer "Customer" .customer [ Table.width 200, Table.pinnedEnd ]
                            ]
                        , Table.resizable
                        ]

                    onEndTable event state =
                        Html.div [] [ Orders.render endAttributes state ]
                            |> Query.fromHtml
                            |> Query.find [ Selector.id "orders" ]
                            |> Event.simulate event
                            |> Event.toResult
                            |> Result.map (\msg -> Orders.applyMsg msg state)
                in
                Expect.all
                    [ \_ ->
                        view endAttributes start
                            |> Query.find (handle "Customer")
                            |> Query.has [ Selector.class "klar-table__resize--start" ]
                    , \_ ->
                        Orders.press endAttributes (handle "Customer") (pointerDown 300) start
                            |> Result.andThen (onEndTable (pageX "mousemove" 260))
                            |> expectWidth (Just 240)
                    , \_ ->
                        view attributes start
                            |> Query.find (handle "Customer")
                            |> Query.hasNot [ Selector.class "klar-table__resize--start" ]
                    ]
                    ()
        , test "Escape during a drag puts the width back" <|
            \_ ->
                onHandle (pointerDown 100) start
                    |> Result.andThen (onTable (pageX "mousemove" 160))
                    |> Result.andThen (onHandle (key "Escape"))
                    |> expectWidth Nothing
        , test "Escape puts back the width the column had before the drag" <|
            \_ ->
                (start |> Table.setColumnWidth customer (Just 240) |> Ok)
                    |> Result.andThen (onHandle (pointerDown 100))
                    |> Result.andThen (onTable (pageX "mousemove" 160))
                    |> Result.andThen (onHandle (key "Escape"))
                    |> expectWidth (Just 240)
        , test "a drag does not sort" <|
            \_ ->
                onHandle (pointerDown 100) start
                    |> Result.andThen (onTable (pageX "mousemove" 160))
                    |> Result.andThen (onTable (Event.custom "mouseup" (Encode.object [])))
                    |> Result.map (\state -> Table.sort state)
                    |> Expect.equal (Ok [])
        , test "a finger drags with pointer events" <|
            \_ ->
                let
                    touch =
                        Event.custom "pointerdown"
                            (Encode.object
                                [ ( "pointerType", Encode.string "touch" )
                                , ( "button", Encode.int 0 )
                                , ( "isPrimary", Encode.bool True )
                                , ( "pageX", Encode.float 50 )
                                ]
                            )
                in
                onHandle touch start
                    |> Result.andThen (onTable (pageX "pointermove" 90))
                    |> expectWidth (Just 240)
        ]



-- VIRTUAL


virtualMode : Test
virtualMode =
    describe "with virtual"
        [ test "the handle and the width work as in a paged table" <|
            \_ ->
                let
                    long =
                        [ Table.remote (Loaded (generated 1000)), Table.virtual ] ++ attributes

                    result =
                        Orders.press long (handle "Customer") (key "ArrowRight") start
                in
                case result of
                    Ok state ->
                        Expect.all
                            [ \_ -> Table.columnWidth customer state |> Expect.equal (Just 216)
                            , \_ ->
                                Orders.render long state
                                    |> Query.fromHtml
                                    |> Query.findAll [ Selector.tag "col" ]
                                    |> Query.index 1
                                    |> Query.has [ widthStyle 216 ]
                            ]
                            ()

                    Err problem ->
                        Expect.fail problem
        ]
