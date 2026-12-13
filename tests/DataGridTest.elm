module DataGridTest exposing (suite)

{-| Slice 1 of `Klar.DataGrid`: the ARIA of a data grid, one Tab stop and the keys
that move it.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Product =
    { sku : String, name : String, unit : String }


products : List Product
products =
    List.map (\i -> { sku = "p" ++ String.fromInt i, name = "Product " ++ String.fromInt i, unit = "box" }) (List.range 1 25)


attributes : List Product -> List (Grid.Attribute String Product Grid.Msg)
attributes list =
    [ Grid.ariaLabel "Price list"
    , Grid.rowId Ids.string .sku
    , Grid.rows list
    , Grid.columns
        [ Grid.text "sku" { header = "SKU", get = .sku }
        , Grid.text "name" { header = "Product", get = .name }
        , Grid.text "unit" { header = "Unit", get = .unit }
        ]
    ]


view : Grid.State String -> Html Grid.Msg
view state =
    Grid.view identity (attributes products) state


start : Grid.State String
start =
    Grid.init "prices"


cell : String -> String -> String
cell row column =
    Grid.cellDomId "prices" row column


keyDown : String -> Bool -> ( String, Encode.Value )
keyDown key ctrl =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool ctrl )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


{-| Press a key on a cell and apply the message.
-}
press : String -> String -> String -> Bool -> Grid.State String -> Result String (Grid.State String)
press row column key ctrl state =
    view state
        |> Query.fromHtml
        |> Query.find [ S.id (cell row column) ]
        |> Event.simulate (keyDown key ctrl)
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


focusedOf : Grid.State String -> Maybe ( String, String )
focusedOf state =
    Grid.focusedCell Ids.string state |> Maybe.map (\c -> ( c.row, c.column ))


expectMove : String -> String -> String -> Bool -> ( String, String ) -> Expect.Expectation
expectMove row column key ctrl target =
    press row column key ctrl start
        |> Result.map focusedOf
        |> Expect.equal (Ok (Just target))


expectNoKey : String -> String -> String -> Expect.Expectation
expectNoKey row column key =
    view start
        |> Query.fromHtml
        |> Query.find [ S.id (cell row column) ]
        |> Event.simulate (keyDown key False)
        |> Event.toResult
        |> Expect.err


suite : Test
suite =
    describe "Klar.DataGrid"
        [ describe "ARIA"
            [ test "the grid has its role, name and counts (the header row is row 1)" <|
                \_ ->
                    view start
                        |> Query.fromHtml
                        |> Query.has
                            [ S.attribute (Attr.attribute "role" "grid")
                            , S.attribute (Attr.attribute "aria-label" "Price list")
                            , S.attribute (Attr.attribute "aria-rowcount" "26")
                            , S.attribute (Attr.attribute "aria-colcount" "3")
                            ]
            , test "headers and cells say their column, rows their index" <|
                \_ ->
                    let
                        html =
                            view start |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> html |> Query.findAll [ S.attribute (Attr.attribute "role" "columnheader") ] |> Query.count (Expect.equal 3)
                        , \_ -> html |> Query.findAll [ S.attribute (Attr.attribute "role" "row") ] |> Query.count (Expect.equal 26)
                        , \_ -> html |> Query.find [ S.id (cell "p2" "unit") ] |> Query.has [ S.attribute (Attr.attribute "aria-colindex" "3"), S.attribute (Attr.attribute "aria-readonly" "true"), S.text "box" ]
                        , \_ -> html |> Query.findAll [ S.attribute (Attr.attribute "aria-rowindex" "3") ] |> Query.count (Expect.equal 1)
                        ]
                        ()
            ]
        , describe "one Tab stop"
            [ test "exactly one cell is in the Tab order, the first" <|
                \_ ->
                    view start
                        |> Query.fromHtml
                        |> Query.findAll [ S.attribute (Attr.attribute "role" "gridcell"), S.attribute (Attr.tabindex 0) ]
                        |> Expect.all
                            [ Query.count (Expect.equal 1)
                            , Query.first >> Query.has [ S.id (cell "p1" "sku") ]
                            ]
            , test "a cell that gets focus becomes the stop" <|
                \_ ->
                    view start
                        |> Query.fromHtml
                        |> Query.find [ S.id (cell "p3" "name") ]
                        |> Event.simulate Event.focus
                        |> Event.toResult
                        |> Result.map (\msg -> Tuple.first (Grid.update msg start))
                        |> Result.map (\state -> view state |> Query.fromHtml |> Query.find [ S.id (cell "p3" "name") ] |> Query.has [ S.attribute (Attr.tabindex 0) ])
                        |> Result.withDefault (Expect.fail "no focus message")
            , test "a stop whose row is gone goes back to the first cell" <|
                \_ ->
                    press "p1" "sku" "ArrowDown" False start
                        |> Result.map
                            (\state ->
                                Grid.view identity (attributes (List.drop 2 products)) state
                                    |> Query.fromHtml
                                    |> Query.find [ S.id (cell "p3" "sku") ]
                                    |> Query.has [ S.attribute (Attr.tabindex 0) ]
                            )
                        |> Result.withDefault (Expect.fail "no move")
            , test "the stop follows its row when the rows are sorted the other way" <|
                \_ ->
                    press "p1" "sku" "ArrowDown" False start
                        |> Result.map
                            (\state ->
                                Grid.view identity (attributes (List.reverse products)) state
                                    |> Query.fromHtml
                                    |> Query.find [ S.id (cell "p2" "sku") ]
                                    |> Query.has [ S.attribute (Attr.tabindex 0) ]
                            )
                        |> Result.withDefault (Expect.fail "no move")
            ]
        , describe "keys"
            [ test "the arrows move one cell" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectMove "p2" "name" "ArrowUp" False ( "p1", "name" )
                        , \_ -> expectMove "p2" "name" "ArrowDown" False ( "p3", "name" )
                        , \_ -> expectMove "p2" "name" "ArrowLeft" False ( "p2", "sku" )
                        , \_ -> expectMove "p2" "name" "ArrowRight" False ( "p2", "unit" )
                        ]
                        ()
            , test "Home and End go to the ends of the row, Mod+Home and Mod+End to the ends of the grid" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectMove "p5" "name" "Home" False ( "p5", "sku" )
                        , \_ -> expectMove "p5" "name" "End" False ( "p5", "unit" )
                        , \_ -> expectMove "p5" "name" "Home" True ( "p1", "sku" )
                        , \_ -> expectMove "p5" "name" "End" True ( "p25", "unit" )
                        ]
                        ()
            , test "PageUp and PageDown move ten rows and stop at the ends" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectMove "p5" "name" "PageDown" False ( "p15", "name" )
                        , \_ -> expectMove "p20" "name" "PageDown" False ( "p25", "name" )
                        , \_ -> expectMove "p5" "name" "PageUp" False ( "p1", "name" )
                        ]
                        ()
            , test "a key that goes nowhere is left to the browser" <|
                \_ ->
                    Expect.all
                        [ \_ -> expectNoKey "p1" "sku" "ArrowUp"
                        , \_ -> expectNoKey "p1" "sku" "ArrowLeft"
                        , \_ -> expectNoKey "p25" "unit" "ArrowDown"
                        , \_ -> expectNoKey "p25" "unit" "ArrowRight"
                        , \_ -> expectNoKey "p1" "sku" "Home"
                        , \_ -> expectNoKey "p3" "name" "Tab"
                        ]
                        ()
            ]
        ]
