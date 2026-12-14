module DataGridServerProblemsTest exposing (suite)

{-| `Klar.DataGrid.rejected`: the problems the server found in cells, shown and counted
as the column's rules' problems, held against the value that was sent and gone when the
cell is edited, saved or reverted.
-}

import Expect
import Html.Attributes as Attr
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


columns : Grid.Attribute String Product Grid.Msg
columns =
    Grid.columns
        [ Grid.text sku { header = "SKU", get = .sku, set = \v p -> { p | sku = v } } |> Grid.readOnly
        , Grid.text name { header = "Product", get = .name, set = \v p -> { p | name = v } } |> Grid.required
        , Grid.number stock { header = "In stock", get = .stock, set = \v p -> { p | stock = v } }
        ]


attributesWith : Locale -> List Product -> List (Grid.Attribute String Product Grid.Msg)
attributesWith locale rows =
    [ Grid.ariaLabel "Products"
    , Grid.settings (Settings.withLocale locale Settings.default)
    , Grid.rowId Ids.string .sku
    , Grid.remote (Remote.Loaded rows)
    , columns
    ]


attributes : List (Grid.Attribute String Product Grid.Msg)
attributes =
    attributesWith Locale.en products


start : Grid.State String
start =
    Grid.init "products"


html : Locale -> Grid.State String -> Query.Single Grid.Msg
html locale state =
    Grid.view identity (attributesWith locale products) state |> Query.fromHtml


cell : String -> Grid.ColumnId -> String
cell row column =
    Grid.cellId Ids.string start row column


product : String -> Product
product id =
    List.filter (\p -> p.sku == id) products |> List.head |> Maybe.withDefault { sku = id, name = "", stock = Nothing }


named : String -> Product
named value =
    let
        p =
            product "p2"
    in
    { p | name = value }


{-| The server refused p2's name as it was sent (the row's own "Saw").
-}
locked : Grid.State String -> Grid.State String
locked =
    Grid.rejected attributes [ { row = product "p2", column = name, problem = "Name is taken" } ]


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


{-| Start editing a cell with Enter, type, and press Enter (the focus moves down).
-}
editCell : String -> Grid.ColumnId -> String -> Grid.State String -> Result String (Grid.State String)
editCell row column value state =
    let
        apply domId event s =
            html Locale.en s
                |> Query.find [ S.id domId ]
                |> Event.simulate event
                |> Event.toResult
                |> Result.map (\msg -> Tuple.first (Grid.update msg s))

        box =
            Grid.inputId Ids.string start row column
    in
    Ok state
        |> Result.andThen (apply (cell row column) (keyDown "Enter"))
        |> Result.andThen (apply box (Event.input value))
        |> Result.andThen (apply box (keyDown "Enter"))


edit : String -> String -> Grid.State String -> Result String (Grid.State String)
edit row =
    editCell row name


problemTexts : Grid.State String -> List String
problemTexts state =
    Grid.problems attributes state |> List.map .problem


{-| The mapping of the module docs: a server path `lines.<index>.<field>` to the row
sent at that index and the column of that name.
-}
cellOf : List Product -> { field : String, message : String } -> Maybe { row : Product, column : Grid.ColumnId, problem : String }
cellOf sent found =
    case String.split "." found.field of
        [ "lines", index, field ] ->
            Maybe.map2 (\row column -> { row = row, column = column, problem = found.message })
                (String.toInt index |> Maybe.andThen (\i -> List.head (List.drop i sent)))
                (List.head (List.filter (\column -> Grid.columnName column == field) [ sku, name, stock ]))

        _ ->
            Nothing


suite : Test
suite =
    describe "Klar.DataGrid.rejected"
        [ describe "shown as a rule's problem"
            [ test "the cell is invalid and described by the message" <|
                \_ ->
                    html Locale.en (locked start)
                        |> Expect.all
                            [ Query.find [ S.id (cell "p2" name) ]
                                >> Query.has
                                    [ S.class "klar-data-grid__cell--invalid"
                                    , S.attribute (Attr.attribute "aria-invalid" "true")
                                    , S.attribute (Attr.attribute "aria-describedby" (cell "p2" name ++ "_-_problem"))
                                    ]
                            , Query.find [ S.id (cell "p2" name ++ "_-_problem") ] >> Query.has [ S.text "Name is taken" ]
                            , Query.find [ S.id (cell "p3" name) ] >> Query.hasNot [ S.class "klar-data-grid__cell--invalid" ]
                            ]
            , test "it is listed by problems with the text the cell shows, and canSave is False" <|
                \_ ->
                    Expect.all
                        [ \s -> Grid.problems attributes s |> Expect.equal [ { id = "p2", column = name, typed = "Saw", problem = "Name is taken" } ]
                        , \s -> Grid.canSave attributes s |> Expect.equal False
                        ]
                        (locked start)
            , test "the status line counts it, in English" <|
                \_ ->
                    html Locale.en (locked start)
                        |> Query.find [ S.class "klar-data-grid__status" ]
                        |> Query.has [ S.text "1 cell needs attention" ]
            , test "the status line counts it, in Norwegian" <|
                \_ ->
                    html Locale.nb (locked start)
                        |> Query.find [ S.class "klar-data-grid__status" ]
                        |> Query.has [ S.text "1 celle må rettes" ]
            , test "a problem on a read-only cell shows too" <|
                \_ ->
                    Grid.rejected attributes [ { row = product "p3", column = sku, problem = "SKU is retired" } ] start
                        |> Grid.problems attributes
                        |> Expect.equal [ { id = "p3", column = sku, typed = "p3", problem = "SKU is retired" } ]
            , test "problems keep the order of the rows and columns, whatever order they were given in" <|
                \_ ->
                    Grid.rejected attributes
                        [ { row = product "p3", column = name, problem = "c" }
                        , { row = product "p1", column = name, problem = "b" }
                        , { row = product "p1", column = sku, problem = "a" }
                        ]
                        start
                        |> problemTexts
                        |> Expect.equal [ "a", "b", "c" ]
            , test "the first problem given for a cell is shown" <|
                \_ ->
                    Grid.rejected attributes [ { row = product "p2", column = name, problem = "first" }, { row = product "p2", column = name, problem = "second" } ] start
                        |> problemTexts
                        |> Expect.equal [ "first" ]
            , test "a row that is not in the grid, or a column that is not, shows nothing" <|
                \_ ->
                    Grid.rejected attributes
                        [ { row = product "p9", column = name, problem = "Gone" }
                        , { row = product "p2", column = Grid.columnId "price", problem = "No column" }
                        ]
                        start
                        |> problemTexts
                        |> Expect.equal []
            , test "the problem follows its row when the rows come in another order" <|
                \_ ->
                    Grid.problems (attributesWith Locale.en (List.reverse products)) (locked start)
                        |> List.map .id
                        |> Expect.equal [ "p2" ]
            , test "a rule's problem wins on a cell that has both" <|
                \_ ->
                    edit "p2" "" start
                        |> Result.map (Grid.rejected attributes [ { row = named "", column = name, problem = "Name is taken" } ] >> problemTexts)
                        |> Expect.equal (Ok [ "Required" ])
            , test "a number typed otherwise than the row shows it is the value sent" <|
                \_ ->
                    let
                        p2 =
                            product "p2"
                    in
                    editCell "p2" stock "1000.0" start
                        |> Result.map (Grid.rejected attributes [ { row = { p2 | stock = Just 1000 }, column = stock, problem = "Too many" } ] >> problemTexts)
                        |> Expect.equal (Ok [ "Too many" ])
            , test "without rowId nothing is shown or listed" <|
                \_ ->
                    let
                        noIds =
                            [ Grid.ariaLabel "Products", Grid.remote (Remote.Loaded products), columns ]

                        state =
                            Grid.rejected noIds [ { row = product "p2", column = name, problem = "Name is taken" } ] start
                    in
                    Expect.all
                        [ \_ -> Grid.problems noIds state |> Expect.equal []
                        , \_ ->
                            Grid.view identity noIds state
                                |> Query.fromHtml
                                |> Query.findAll [ S.class "klar-data-grid__cell--invalid" ]
                                |> Query.count (Expect.equal 0)
                        ]
                        ()
            ]
        , describe "held against the value that was sent"
            [ test "a cell changed while the request was on its way shows nothing, and an undo to the sent value shows it" <|
                \_ ->
                    edit "p2" "Saw 2" start
                        |> Result.andThen (edit "p2" "Saw 3")
                        |> Result.map
                            (\s ->
                                let
                                    refused =
                                        Grid.rejected attributes [ { row = named "Saw 2", column = name, problem = "Name is taken" } ] s
                                in
                                [ problemTexts refused, problemTexts (Grid.undo refused) ]
                            )
                        |> Expect.equal (Ok [ [], [ "Name is taken" ] ])
            , test "a refresh that changes an untouched cell's value hides the problem" <|
                \_ ->
                    Grid.problems (attributesWith Locale.en [ product "p1", named "Saw (new)", product "p3" ]) (locked start)
                        |> Expect.equal []
            ]
        , describe "gone when the cell is edited"
            [ test "editing the cell hides the problem" <|
                \_ ->
                    case edit "p2" "Saw 2" (locked start) of
                        Ok s ->
                            Expect.all
                                [ \_ -> problemTexts s |> Expect.equal []
                                , \_ ->
                                    html Locale.en s
                                        |> Query.find [ S.id (cell "p2" name) ]
                                        |> Query.hasNot [ S.class "klar-data-grid__cell--invalid", S.attribute (Attr.attribute "aria-invalid" "true") ]
                                ]
                                ()

                        Err problem ->
                            Expect.fail problem
            , test "editing another cell keeps it" <|
                \_ ->
                    edit "p3" "Drill 2" (locked start)
                        |> Result.map problemTexts
                        |> Expect.equal (Ok [ "Name is taken" ])
            , test "a problem on typed text shows until that text is edited, and an undo brings it back" <|
                \_ ->
                    edit "p2" "Saw 2" start
                        |> Result.map (Grid.rejected attributes [ { row = named "Saw 2", column = name, problem = "Name is taken" } ])
                        |> Result.andThen
                            (\refused ->
                                edit "p2" "Saw 3" refused
                                    |> Result.map (\again -> [ problemTexts refused, problemTexts again, problemTexts (Grid.undo again) ])
                            )
                        |> Expect.equal (Ok [ [ "Name is taken" ], [], [ "Name is taken" ] ])
            ]
        , describe "rows saved one by one"
            [ test "the problems of the rows named replace those rows' own; other rows keep theirs" <|
                \_ ->
                    start
                        |> Grid.rejected attributes [ { row = product "p1", column = name, problem = "p1 first" } ]
                        |> Grid.rejected attributes [ { row = product "p2", column = name, problem = "p2 first" } ]
                        |> Grid.rejected attributes [ { row = product "p2", column = sku, problem = "p2 again" } ]
                        |> problemTexts
                        |> Expect.equal [ "p1 first", "p2 again" ]
            , test "accept forgets every problem of a row the save took, untouched cells included" <|
                \_ ->
                    edit "p2" "Saw 2" start
                        |> Result.map
                            (\s ->
                                let
                                    saved =
                                        List.map
                                            (\p ->
                                                if p.sku == "p2" then
                                                    named "Saw 2"

                                                else
                                                    p
                                            )
                                            products
                                in
                                Grid.rejected attributes
                                    [ { row = named "Saw 2", column = name, problem = "Name is taken" }
                                    , { row = named "Saw 2", column = sku, problem = "SKU is retired" }
                                    ]
                                    s
                                    |> Grid.accept (attributesWith Locale.en saved)
                                    |> Grid.problems (attributesWith Locale.en saved)
                            )
                        |> Expect.equal (Ok [])
            , test "accept keeps the problems of a row that was not saved" <|
                \_ ->
                    edit "p2" "Saw 2" start
                        |> Result.map
                            (Grid.rejected attributes [ { row = named "Saw 2", column = name, problem = "Name is taken" } ]
                                >> Grid.accept attributes
                                >> problemTexts
                            )
                        |> Expect.equal (Ok [ "Name is taken" ])
            ]
        , describe "reverts"
            [ test "revertAll forgets every problem the server found" <|
                \_ ->
                    start
                        |> Grid.rejected attributes [ { row = product "p1", column = name, problem = "a" }, { row = product "p2", column = name, problem = "b" } ]
                        |> Grid.revertAll
                        |> problemTexts
                        |> Expect.equal []
            , test "revertRow forgets the problems of its row only" <|
                \_ ->
                    start
                        |> Grid.rejected attributes [ { row = product "p1", column = name, problem = "a" }, { row = product "p2", column = name, problem = "b" } ]
                        |> Grid.revertRow Ids.string "p2"
                        |> problemTexts
                        |> Expect.equal [ "a" ]
            ]
        , describe "mapping the server's paths"
            [ test "lines.<index>.<field> names the row sent at that index and the column of that name" <|
                \_ ->
                    List.filterMap (cellOf [ product "p2", product "p3" ])
                        [ { field = "lines.1.name", message = "Name is taken" }
                        , { field = "lines.0.price", message = "No such column" }
                        , { field = "lines.5.name", message = "No such row" }
                        , { field = "items.0.name", message = "Another list" }
                        , { field = "", message = "The whole save" }
                        ]
                        |> Expect.equal [ { row = product "p3", column = name, problem = "Name is taken" } ]
            ]
        ]
