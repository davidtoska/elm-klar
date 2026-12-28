module DataGridFillTest exposing (suite)

{-| `Klar.DataGrid`: fill down and right (Mod+D, Mod+R), Shift+Space to select a row,
and the status line that says why a read-only cell does not edit.
-}

import Expect
import Html exposing (Html)
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Product =
    { sku : String, name : String, unit : String }


products : List Product
products =
    List.map (\i -> { sku = "p" ++ String.fromInt i, name = "Product " ++ String.fromInt i, unit = "box" }) (List.range 1 5)


attributes : List (Grid.Attribute String Product Grid.Msg)
attributes =
    [ Grid.ariaLabel "Price list"
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded products)
    , Grid.columns
        [ Grid.text (Grid.columnId "sku") { header = "SKU", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly
        , Grid.text (Grid.columnId "name") { header = "Product", get = .name, set = \v p -> { p | name = v } }
        , Grid.text (Grid.columnId "unit") { header = "Unit", get = .unit, set = \v p -> { p | unit = v } }
        ]
    ]


norwegian : List (Grid.Attribute String Product Grid.Msg)
norwegian =
    Grid.settings (Settings.withLocale Locale.nb Settings.default) :: attributes


view : List (Grid.Attribute String Product Grid.Msg) -> Grid.State String -> Html Grid.Msg
view attrs state =
    Grid.view identity attrs state


start : Grid.State String
start =
    Grid.init "prices"


cell : String -> String -> String
cell row column =
    Grid.cellId Ids.string start row (Grid.columnId column)


simulate : List (Grid.Attribute String Product Grid.Msg) -> String -> ( String, Encode.Value ) -> Grid.State String -> Result String (Grid.State String)
simulate attrs domId event state =
    view attrs state
        |> Query.fromHtml
        |> Query.find [ S.id domId ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Grid.update msg state))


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


pressWith : List (Grid.Attribute String Product Grid.Msg) -> { shift : Bool, mod : Bool } -> String -> String -> String -> Grid.State String -> Result String (Grid.State String)
pressWith attrs mods row column name =
    simulate attrs (cell row column) (key mods name)


press : String -> String -> String -> Grid.State String -> Result String (Grid.State String)
press =
    pressWith attributes { shift = False, mod = False }


shift : String -> String -> String -> Grid.State String -> Result String (Grid.State String)
shift =
    pressWith attributes { shift = True, mod = False }


mod : String -> String -> String -> Grid.State String -> Result String (Grid.State String)
mod =
    pressWith attributes { shift = False, mod = True }


focusedAt : String -> String -> Result String (Grid.State String)
focusedAt row column =
    simulate attributes (cell row column) Event.focus start


{-| Edit a cell: Enter, type, Enter.
-}
typed : String -> String -> String -> Grid.State String -> Result String (Grid.State String)
typed row column value state =
    let
        box =
            Grid.inputId Ids.string start row (Grid.columnId column)
    in
    press row column "Enter" state
        |> Result.andThen (simulate attributes box (Event.input value))
        |> Result.andThen (simulate attributes box (key { shift = False, mod = False } "Enter"))


changedRows : Grid.State String -> List ( String, String, String )
changedRows state =
    Grid.changes attributes state |> List.map (\c -> ( c.id, c.after.name, c.after.unit ))


saysIn : List (Grid.Attribute String Product Grid.Msg) -> String -> Result String (Grid.State String) -> Expect.Expectation
saysIn attrs words result =
    case result of
        Ok state ->
            view attrs state |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__status" ] |> Query.has [ S.text words ]

        Err problem ->
            Expect.fail problem


says : String -> Result String (Grid.State String) -> Expect.Expectation
says =
    saysIn attributes


{-| Product of p1, p2 and p3 selected, the focus on p3.
-}
threeNames : Result String (Grid.State String)
threeNames =
    focusedAt "p1" "name"
        |> Result.andThen (shift "p1" "name" "ArrowDown")
        |> Result.andThen (shift "p2" "name" "ArrowDown")


suite : Test
suite =
    describe "Klar.DataGrid fill, row selection and read-only feedback"
        [ describe "fill down (Mod+D)"
            [ test "the top row of the range is written into the rows below it" <|
                \_ ->
                    threeNames
                        |> Result.andThen (mod "p3" "name" "d")
                        |> Expect.all
                            [ Result.map changedRows >> Expect.equal (Ok [ ( "p2", "Product 1", "box" ), ( "p3", "Product 1", "box" ) ])
                            , says "Filled 2 cells."
                            ]
            , test "a fill is one undo step" <|
                \_ ->
                    threeNames
                        |> Result.andThen (mod "p3" "name" "d")
                        |> Result.andThen (mod "p1" "name" "z")
                        |> Expect.all
                            [ Result.map (\state -> ( changedRows state, Grid.canUndo state, Grid.canRedo state )) >> Expect.equal (Ok ( [], False, True ))
                            , says "Undone: fill of 2 cells."
                            ]
            , test "a cell alone takes the cell above" <|
                \_ ->
                    focusedAt "p3" "unit"
                        |> Result.andThen (typed "p2" "unit" "crate")
                        |> Result.andThen (mod "p3" "unit" "D")
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p2", "Product 2", "crate" ), ( "p3", "Product 3", "crate" ) ])
            , test "the typed text of the source is what is written" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (typed "p1" "name" "Crate")
                        |> Result.andThen (focusedAtFrom "p1" "name")
                        |> Result.andThen (shift "p1" "name" "ArrowDown")
                        |> Result.andThen (mod "p2" "name" "d")
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p1", "Crate", "box" ), ( "p2", "Crate", "box" ) ])
            , test "on the first row there is nothing to fill from, and the key is still the grid's" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (mod "p1" "name" "d")
                        |> Result.map (\state -> ( changedRows state, Grid.canUndo state ))
                        |> Expect.equal (Ok ( [], False ))
            , test "read-only cells are skipped and counted" <|
                \_ ->
                    focusedAt "p1" "sku"
                        |> Result.andThen (shift "p1" "sku" "ArrowDown")
                        |> Result.andThen (shift "p2" "sku" "ArrowRight")
                        |> Result.andThen (mod "p2" "name" "d")
                        |> Expect.all
                            [ Result.map changedRows >> Expect.equal (Ok [ ( "p2", "Product 1", "box" ) ])
                            , says "Filled 1 of 2 cells."
                            ]
            , test "a range of read-only cells only: nothing changes and the status line says so" <|
                \_ ->
                    focusedAt "p1" "sku"
                        |> Result.andThen (shift "p1" "sku" "ArrowDown")
                        |> Result.andThen (mod "p2" "sku" "d")
                        |> says "Nothing changed: the cell is read-only."
            , test "in Norwegian" <|
                \_ ->
                    threeNames
                        |> Result.andThen (pressWith norwegian { shift = False, mod = True } "p3" "name" "d")
                        |> saysIn norwegian "Fylte ut 2 celler."
            ]
        , describe "fill right (Mod+R)"
            [ test "the left column of the range is written into the columns to its right" <|
                \_ ->
                    focusedAt "p1" "name"
                        |> Result.andThen (shift "p1" "name" "ArrowRight")
                        |> Result.andThen (shift "p1" "unit" "ArrowDown")
                        |> Result.andThen (mod "p2" "unit" "r")
                        |> Expect.all
                            [ Result.map changedRows >> Expect.equal (Ok [ ( "p1", "Product 1", "Product 1" ), ( "p2", "Product 2", "Product 2" ) ])
                            , says "Filled 2 cells."
                            ]
            , test "a cell alone takes the cell to its left" <|
                \_ ->
                    focusedAt "p2" "unit"
                        |> Result.andThen (mod "p2" "unit" "r")
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p2", "Product 2", "Product 2" ) ])
            ]
        , describe "Shift+Space"
            [ test "selects the row, the focus staying on its cell" <|
                \_ ->
                    focusedAt "p2" "name"
                        |> Result.andThen (shift "p2" "name" " ")
                        |> Result.map
                            (\state ->
                                ( Grid.selection Ids.string state |> Maybe.map (\r -> ( ( r.from.row, Grid.columnName r.from.column ), ( r.to.row, Grid.columnName r.to.column ) ))
                                , Grid.focusedCell Ids.string state |> Maybe.map (\c -> ( c.row, Grid.columnName c.column ))
                                , Grid.editing Ids.string state
                                )
                            )
                        |> Expect.equal (Ok ( Just ( ( "p2", "sku" ), ( "p2", "unit" ) ), Just ( "p2", "name" ), Nothing ))
            , test "says how many cells are selected" <|
                \_ ->
                    focusedAt "p2" "name"
                        |> Result.andThen (shift "p2" "name" " ")
                        |> says "3 cells selected."
            , test "then Mod+R fills the row from its first cell" <|
                \_ ->
                    focusedAt "p2" "name"
                        |> Result.andThen (shift "p2" "name" " ")
                        |> Result.andThen (mod "p2" "name" "r")
                        |> Result.map changedRows
                        |> Expect.equal (Ok [ ( "p2", "p2", "p2" ) ])
            ]
        , describe "read-only cells say why they do not edit"
            [ test "Enter on a read-only cell" <|
                \_ ->
                    focusedAt "p2" "sku"
                        |> Result.andThen (press "p2" "sku" "Enter")
                        |> Expect.all
                            [ Result.map (Grid.editing Ids.string) >> Expect.equal (Ok Nothing)
                            , says "SKU is read-only."
                            ]
            , test "a printable key on a read-only cell, in Norwegian" <|
                \_ ->
                    focusedAt "p2" "sku"
                        |> Result.andThen (pressWith norwegian { shift = False, mod = False } "p2" "sku" "x")
                        |> saysIn norwegian "SKU er skrivebeskyttet."
            , test "a move clears the explanation" <|
                \_ ->
                    focusedAt "p2" "sku"
                        |> Result.andThen (press "p2" "sku" "Enter")
                        |> Result.andThen (press "p2" "sku" "ArrowRight")
                        |> Result.map (\state -> view attributes state |> Query.fromHtml |> Query.find [ S.class "klar-data-grid__status" ] |> Query.hasNot [ S.text "read-only" ])
                        |> Result.withDefault (Expect.fail "no move")
            ]
        ]


focusedAtFrom : String -> String -> Grid.State String -> Result String (Grid.State String)
focusedAtFrom row column =
    simulate attributes (cell row column) Event.focus
