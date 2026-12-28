module DataGridSetCellsTest exposing (suite)

{-| `Klar.DataGrid.setCells`: values the application writes into cells, as typed text:
checked by the column, marked, in `changes`, one undo step, hiding a server problem.
-}

import Expect
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Product =
    { sku : String, name : String, stock : Maybe Float }


products : List Product
products =
    [ { sku = "p1", name = "Hammer", stock = Just 1 }, { sku = "p2", name = "Saw", stock = Just 2 }, { sku = "p3", name = "Drill", stock = Just 3 } ]


sku : Grid.ColumnId
sku =
    Grid.columnId "sku"


name : Grid.ColumnId
name =
    Grid.columnId "name"


stock : Grid.ColumnId
stock =
    Grid.columnId "stock"


attributesWith : Locale -> Remote.Remote (List Product) -> List (Grid.Attribute String Product Grid.Msg)
attributesWith locale rows =
    [ Grid.ariaLabel "Products"
    , Grid.settings (Settings.withLocale locale Settings.default)
    , Grid.rowId Ids.string .sku
    , Grid.remote rows
    , Grid.columns
        [ Grid.text sku { header = "SKU", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly
        , Grid.text name { header = "Product", get = .name, set = \v p -> { p | name = v } } |> Grid.required
        , Grid.number stock { header = "In stock", get = .stock, set = \v p -> { p | stock = v } } |> Grid.range 0 100
        ]
    ]


attributes : List (Grid.Attribute String Product Grid.Msg)
attributes =
    attributesWith Locale.en (Remote.Loaded products)


start : Grid.State String
start =
    Grid.init "products"


set : List { id : String, column : Grid.ColumnId, text : String } -> Grid.State String -> Grid.State String
set =
    Grid.setCells attributes


html : Locale -> Grid.State String -> Query.Single Grid.Msg
html locale state =
    Grid.view identity (attributesWith locale (Remote.Loaded products)) state |> Query.fromHtml


cell : String -> Grid.ColumnId -> String
cell row column =
    Grid.cellId Ids.string start row column


product : String -> Product
product id =
    List.filter (\p -> p.sku == id) products |> List.head |> Maybe.withDefault { sku = id, name = "", stock = Nothing }


keyDown : String -> ( String, Encode.Value )
keyDown key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


stockOf : Grid.State String -> List ( String, Maybe Float )
stockOf state =
    Grid.changes attributes state |> List.map (\c -> ( c.id, c.after.stock ))


suite : Test
suite =
    describe "Klar.DataGrid.setCells"
        [ test "the values are typed text, read by the column and reported by changes" <|
            \_ ->
                set [ { id = "p1", column = stock, text = "40" }, { id = "p3", column = stock, text = "7.5" } ] start
                    |> stockOf
                    |> Expect.equal [ ( "p1", Just 40 ), ( "p3", Just 7.5 ) ]
        , test "a whole column at once (\"All present\")" <|
            \_ ->
                set (List.map (\p -> { id = p.sku, column = stock, text = "0" }) products) start
                    |> stockOf
                    |> Expect.equal [ ( "p1", Just 0 ), ( "p2", Just 0 ), ( "p3", Just 0 ) ]
        , test "the changed cell is marked" <|
            \_ ->
                html Locale.en (set [ { id = "p2", column = name, text = "Handsaw" } ] start)
                    |> Query.find [ S.id (cell "p2" name) ]
                    |> Query.has [ S.class "klar-data-grid__cell--changed", S.text "Handsaw" ]
        , test "a text the rules refuse is kept with its problem, never moved into range" <|
            \_ ->
                let
                    state =
                        set [ { id = "p1", column = stock, text = "500" } ] start
                in
                Expect.all
                    [ \s -> Grid.problems attributes s |> List.map (\p -> ( p.id, p.typed )) |> Expect.equal [ ( "p1", "500" ) ]
                    , \s -> Grid.changes attributes s |> Expect.equal []
                    , \s -> Grid.canSave attributes s |> Expect.equal False
                    ]
                    state
        , test "the row's own text leaves nothing typed and no undo step" <|
            \_ ->
                set [ { id = "p2", column = name, text = "Saw" } ] start
                    |> Expect.all
                        [ \s -> Grid.changes attributes s |> Expect.equal []
                        , \s -> Grid.canUndo s |> Expect.equal False
                        ]
        , test "all the cells are one undo step, and redo writes them again" <|
            \_ ->
                let
                    state =
                        set [ { id = "p1", column = stock, text = "40" }, { id = "p2", column = stock, text = "50" } ] start
                in
                Expect.all
                    [ \s -> Grid.undo s |> stockOf |> Expect.equal []
                    , \s -> Grid.undo s |> Grid.redo |> stockOf |> Expect.equal [ ( "p1", Just 40 ), ( "p2", Just 50 ) ]
                    ]
                    state
        , test "a read-only column is skipped and the status line says so" <|
            \_ ->
                html Locale.en (set [ { id = "p1", column = sku, text = "X" }, { id = "p1", column = name, text = "Mallet" } ] start)
                    |> Query.find [ S.class "klar-data-grid__status" ]
                    |> Query.has [ S.text "Changed 1 of 2 cells" ]
        , test "the status line in Norwegian, and the number read in Norwegian" <|
            \_ ->
                let
                    state =
                        Grid.setCells (attributesWith Locale.nb (Remote.Loaded products)) [ { id = "p1", column = stock, text = "12,5" }, { id = "p2", column = stock, text = "3" } ] start
                in
                Expect.all
                    [ \s -> Grid.changes (attributesWith Locale.nb (Remote.Loaded products)) s |> List.map (\c -> c.after.stock) |> Expect.equal [ Just 12.5, Just 3 ]
                    , \s -> html Locale.nb s |> Query.find [ S.class "klar-data-grid__status" ] |> Query.has [ S.text "Endret 2 celler" ]
                    ]
                    state
        , test "a row that is not in the rows, or no rows yet, changes nothing" <|
            \_ ->
                Expect.all
                    [ \_ -> set [ { id = "p9", column = name, text = "Gone" } ] start |> Grid.canUndo |> Expect.equal False
                    , \_ -> Grid.setCells (attributesWith Locale.en Remote.Loading) [ { id = "p1", column = name, text = "Mallet" } ] start |> Grid.canUndo |> Expect.equal False
                    ]
                    ()
        , test "the cell being edited is left as the user has it" <|
            \_ ->
                let
                    editing =
                        html Locale.en start
                            |> Query.find [ S.id (cell "p1" name) ]
                            |> Event.simulate (keyDown "F2")
                            |> Event.toResult
                            |> Result.map (\msg -> Tuple.first (Grid.update msg start))
                in
                case editing of
                    Ok s ->
                        set [ { id = "p1", column = name, text = "Mallet" }, { id = "p2", column = name, text = "Handsaw" } ] s
                            |> Grid.changes attributes
                            |> List.map (\c -> ( c.id, c.after.name ))
                            |> Expect.equal [ ( "p2", "Handsaw" ) ]

                    Err problem ->
                        Expect.fail problem
        , test "it hides a problem the server found in the cell, as typing does" <|
            \_ ->
                let
                    refused =
                        Grid.rejected attributes [ { row = product "p2", column = name, problem = "Name is taken" } ] start
                in
                Expect.all
                    [ \s -> set [ { id = "p2", column = name, text = "Handsaw" } ] s |> Grid.problems attributes |> Expect.equal []
                    , \s -> set [ { id = "p2", column = name, text = "Handsaw" } ] s |> Grid.undo |> Grid.problems attributes |> List.map .problem |> Expect.equal [ "Name is taken" ]
                    ]
                    refused
        , test "cells that already hold the text are not counted, and say nothing when none changes" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        html Locale.en (set [ { id = "p1", column = name, text = "Mallet" }, { id = "p2", column = name, text = "Saw" } ] start)
                            |> Query.find [ S.class "klar-data-grid__status" ]
                            |> Query.has [ S.text "Changed 1 cell" ]
                    , \_ ->
                        html Locale.en (set [ { id = "p2", column = name, text = "Saw" } ] start)
                            |> Query.find [ S.class "klar-data-grid__status" ]
                            |> Query.hasNot [ S.text "Changed" ]
                    ]
                    ()
        , test "a cell named twice is written once, with the last text" <|
            \_ ->
                let
                    state =
                        set [ { id = "p1", column = name, text = "Mallet" }, { id = "p1", column = name, text = "Claw hammer" } ] start
                in
                Expect.all
                    [ \s -> Grid.changes attributes s |> List.map (\c -> c.after.name) |> Expect.equal [ "Claw hammer" ]
                    , \s -> html Locale.en s |> Query.find [ S.class "klar-data-grid__status" ] |> Query.has [ S.text "Changed 1 cell" ]
                    ]
                    state
        , test "the cell being edited is counted as one that could not be changed" <|
            \_ ->
                let
                    editing =
                        html Locale.en start
                            |> Query.find [ S.id (cell "p1" name) ]
                            |> Event.simulate (keyDown "F2")
                            |> Event.toResult
                            |> Result.map (\msg -> Tuple.first (Grid.update msg start))
                in
                case editing of
                    Ok s ->
                        html Locale.en (set [ { id = "p1", column = name, text = "Mallet" }, { id = "p2", column = name, text = "Handsaw" } ] s)
                            |> Query.find [ S.class "klar-data-grid__status" ]
                            |> Query.has [ S.text "Changed 1 of 2 cells" ]

                    Err problem ->
                        Expect.fail problem
        , test "a line break becomes a space" <|
            \_ ->
                set [ { id = "p1", column = name, text = "Claw\nhammer" } ] start
                    |> Grid.changes attributes
                    |> List.map (\c -> c.after.name)
                    |> Expect.equal [ "Claw hammer" ]
        ]
