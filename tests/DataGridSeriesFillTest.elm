module DataGridSeriesFillTest exposing (suite)

{-| `Klar.DataGrid`: series fill with the fill handle. Two or more numbers, amounts or
dates with one step between them go on with that step (1, 2 then 3, 4); a single value,
text and Mod held at the release repeat. A double click on the handle fills down to the
end of the block beside the source.
-}

import Expect
import Html exposing (Html)
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.DataGrid.Series as Series
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Order =
    { id : String, name : String, qty : Maybe Float, price : Maybe Money, due : Maybe Date }


blank : String -> String -> Order
blank id name =
    { id = id, name = name, qty = Nothing, price = Nothing, due = Nothing }


{-| p3 and p4 hold a series in every typed column; p6 has no name, so the block beside
the quantity column ends at p5.
-}
orders : List Order
orders =
    [ blank "p1" "Bolts"
    , blank "p2" "Nuts"
    , { id = "p3", name = "Washers", qty = Just 1, price = Money.fromMinor Money.nok 10000, due = Date.fromParts 2026 1 1 }
    , { id = "p4", name = "Screws", qty = Just 2, price = Money.fromMinor Money.nok 15000, due = Date.fromParts 2026 1 8 }
    , blank "p5" "Rivets"
    , blank "p6" ""
    ]


attributes : List (Grid.Attribute String Order Grid.Msg)
attributes =
    [ Grid.ariaLabel "Orders"
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded orders)
    , Grid.columns
        [ Grid.text (Grid.columnId "id") { header = "Order", get = .id, set = \v o -> { o | id = v } } |> Grid.readOnly
        , Grid.text (Grid.columnId "name") { header = "Name", get = .name, set = \v o -> { o | name = v } }
        , Grid.number (Grid.columnId "qty") { header = "Quantity", get = .qty, set = \v o -> { o | qty = v } } |> Grid.whole |> Grid.range 0 100
        , Grid.money Money.nok (Grid.columnId "price") { header = "Price", get = .price, set = \v o -> { o | price = v } }
        , Grid.date (Grid.columnId "due") { header = "Due", get = .due, set = \v o -> { o | due = v } }
        ]
    ]


view : Grid.State String -> Html Grid.Msg
view state =
    Grid.view identity attributes state


start : Grid.State String
start =
    Grid.init "orders"


cell : String -> String -> String
cell row column =
    Grid.cellId Ids.string start row (Grid.columnId column)


type alias Step =
    Grid.State String -> Result String (Grid.State String)


on : List S.Selector -> ( String, Encode.Value ) -> Step
on selector event state =
    view state
        |> Query.fromHtml
        |> Query.find selector
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


onCell : String -> String -> ( String, Encode.Value ) -> Step
onCell row column =
    on [ S.id (cell row column) ]


handle : List S.Selector
handle =
    [ S.class "klar-data-grid__fill-handle" ]


key : { shift : Bool, mod : Bool } -> String -> ( String, Encode.Value )
key mods name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool mods.mod )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool mods.shift )
            , ( "altKey", Encode.bool False )
            ]
        )


{-| The cells of p3 and p4 in this column selected, the focus on p4.
-}
twoRows : String -> Result String (Grid.State String)
twoRows column =
    onCell "p3" column Event.focus start
        |> Result.andThen (onCell "p3" column (key { shift = True, mod = False } "ArrowDown"))


grab : Step
grab =
    on handle (Event.custom "pointerdown" (Encode.object [ ( "pointerType", Encode.string "mouse" ), ( "button", Encode.int 0 ) ]))


enter : String -> String -> Step
enter row column =
    onCell row column (Event.custom "pointerenter" (Encode.object [ ( "buttons", Encode.int 1 ) ]))


{-| The mouse let go on this cell, with Mod held or not.
-}
letGoOn : Bool -> String -> String -> Step
letGoOn modHeld row column =
    onCell row column (Event.custom "pointerup" (Encode.object [ ( "ctrlKey", Encode.bool modHeld ), ( "metaKey", Encode.bool False ) ]))


dragTo : String -> String -> Step
dragTo row column state =
    grab state |> Result.andThen (enter row column) |> Result.andThen (letGoOn False row column)


doubleClick : Float -> Step
doubleClick x =
    on handle (Event.custom "dblclick" (Encode.object [ ( "offsetX", Encode.float x ), ( "offsetY", Encode.float 2 ), ( "ctrlKey", Encode.bool False ), ( "metaKey", Encode.bool False ) ]))


quantities : Grid.State String -> List ( String, Maybe Float )
quantities state =
    Grid.changes attributes state |> List.map (\c -> ( c.id, c.after.qty ))


suite : Test
suite =
    describe "Klar.DataGrid series fill"
        [ describe "Series (the pure detection)"
            [ test "two values make a step" <|
                \_ -> Series.step [ 1, 2 ] |> Expect.equal (Just 1)
            , test "every step has to be the same" <|
                \_ -> Expect.equal ( Series.step [ 10, 20, 30 ], Series.step [ 1, 2, 4 ] ) ( Just 10, Nothing )
            , test "one value or none makes no series" <|
                \_ -> Expect.equal ( Series.step [ 5 ], Series.step [] ) ( Nothing, Nothing )
            , test "a falling series and equal values" <|
                \_ -> Expect.equal ( Series.step [ 9, 6, 3 ], Series.step [ 4, 4 ] ) ( Just -3, Just 0 )
            , test "whole: a place is counted from the first value, before it negative" <|
                \_ ->
                    Series.whole [ 1, 2 ]
                        |> Maybe.map (\at -> List.map at [ 2, 3, -1 ])
                        |> Expect.equal (Just [ 3, 4, 0 ])
            , test "decimal: extended at the source's decimals, no float drift" <|
                \_ ->
                    Series.decimal [ 0.1, 0.2 ]
                        |> Maybe.map (\at -> List.map at [ 2, 9 ])
                        |> Expect.equal (Just [ 0.3, 1 ])
            , test "decimal: mixed decimals" <|
                \_ ->
                    Series.decimal [ 1.5, 2 ]
                        |> Maybe.map (\at -> at 2)
                        |> Expect.equal (Just 2.5)
            , test "decimal: not evenly stepped" <|
                \_ -> Series.decimal [ 1, 2.5, 3 ] |> Maybe.map (\at -> at 0) |> Expect.equal Nothing
            ]
        , describe "a drag of the handle"
            [ test "two numbers down go on with their step" <|
                \_ ->
                    twoRows "qty"
                        |> Result.andThen (dragTo "p6" "qty")
                        |> Result.map quantities
                        |> Expect.equal (Ok [ ( "p5", Just 3 ), ( "p6", Just 4 ) ])
            , test "one number repeats" <|
                \_ ->
                    onCell "p4" "qty" Event.focus start
                        |> Result.andThen (dragTo "p6" "qty")
                        |> Result.map quantities
                        |> Expect.equal (Ok [ ( "p5", Just 2 ), ( "p6", Just 2 ) ])
            , test "Mod held at the release repeats the values" <|
                \_ ->
                    twoRows "qty"
                        |> Result.andThen grab
                        |> Result.andThen (enter "p6" "qty")
                        |> Result.andThen (letGoOn True "p6" "qty")
                        |> Result.map quantities
                        |> Expect.equal (Ok [ ( "p5", Just 1 ), ( "p6", Just 2 ) ])
            , test "up goes back along the series; a value that breaks the column's rule is kept with its problem" <|
                \_ ->
                    twoRows "qty"
                        |> Result.andThen (dragTo "p1" "qty")
                        |> Result.map
                            (\state ->
                                ( quantities state
                                , Grid.problems attributes state |> List.map (\p -> ( p.id, Grid.columnName p.column, String.endsWith "1" p.typed ))
                                )
                            )
                        |> Expect.equal (Ok ( [ ( "p2", Just 0 ) ], [ ( "p1", "qty", True ) ] ))
            , test "amounts go on in the currency's minor units" <|
                \_ ->
                    twoRows "price"
                        |> Result.andThen (dragTo "p6" "price")
                        |> Result.map (Grid.changes attributes >> List.map (\c -> ( c.id, Maybe.map Money.toMinor c.after.price )))
                        |> Expect.equal (Ok [ ( "p5", Just 20000 ), ( "p6", Just 25000 ) ])
            , test "dates go on by their step in days" <|
                \_ ->
                    twoRows "due"
                        |> Result.andThen (dragTo "p5" "due")
                        |> Result.map (Grid.changes attributes >> List.map (\c -> ( c.id, Maybe.map Date.toIso c.after.due )))
                        |> Expect.equal (Ok [ ( "p5", Just "2026-01-15" ) ])
            , test "text repeats" <|
                \_ ->
                    twoRows "name"
                        |> Result.andThen (dragTo "p6" "name")
                        |> Result.map (Grid.changes attributes >> List.map (\c -> ( c.id, c.after.name )))
                        |> Expect.equal (Ok [ ( "p5", "Washers" ), ( "p6", "Screws" ) ])
            , test "a series fill is one undo step" <|
                \_ ->
                    twoRows "qty"
                        |> Result.andThen (dragTo "p6" "qty")
                        |> Result.andThen (onCell "p4" "qty" (key { shift = False, mod = True } "z"))
                        |> Result.map (\state -> ( quantities state, Grid.canUndo state, Grid.canRedo state ))
                        |> Expect.equal (Ok ( [], False, True ))
            ]
        , describe "a double click on the handle"
            [ test "fills down to the end of the block beside the source" <|
                \_ ->
                    twoRows "qty"
                        |> Result.andThen (doubleClick 3)
                        |> Result.map (\state -> ( quantities state, Grid.canUndo state ))
                        |> Expect.equal (Ok ( [ ( "p5", Just 3 ) ], True ))
            , test "the range then covers the source and the filled cells" <|
                \_ ->
                    twoRows "qty"
                        |> Result.andThen (doubleClick 3)
                        |> Result.map (Grid.selection Ids.string >> Maybe.map (\r -> ( r.from.row, r.to.row )))
                        |> Expect.equal (Ok (Just ( "p3", "p5" )))
            , test "is one undo step" <|
                \_ ->
                    twoRows "qty"
                        |> Result.andThen (doubleClick 3)
                        |> Result.andThen (onCell "p4" "qty" (key { shift = False, mod = True } "z"))
                        |> Result.map quantities
                        |> Expect.equal (Ok [])
            , test "on the press area around the square it is the cell's own (which edits)" <|
                \_ ->
                    twoRows "qty"
                        |> Result.andThen (doubleClick -4)
                        |> Result.map (always ())
                        |> Expect.err
            , test "with nothing beside the row below, nothing is filled" <|
                \_ ->
                    onCell "p5" "due" Event.focus start
                        |> Result.andThen (doubleClick 3)
                        |> Result.map (\state -> ( Grid.changes attributes state |> List.length, Grid.canUndo state ))
                        |> Expect.equal (Ok ( 0, False ))
            ]
        ]
