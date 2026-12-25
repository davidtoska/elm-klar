module DataGridImportTest exposing (suite)

{-| The module doc's "An import": the rows that were read are the grid's rows, and what the
server found is shown with `rejected` before anything is edited.
-}

import Dict
import Expect
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Remote as Remote exposing (Remote)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Line =
    { id : String, item : String, count : Maybe Float }


type alias Preview =
    { lines : List Line, found : List { line : String, column : Grid.ColumnId, message : String } }


type alias Model =
    { lines : Remote (List Line), grid : Grid.State String }


item : Grid.ColumnId
item =
    Grid.columnId "item"


count : Grid.ColumnId
count =
    Grid.columnId "count"


gridAttributes : Model -> List (Grid.Attribute String Line Grid.Msg)
gridAttributes model =
    [ Grid.ariaLabel "Import"
    , Grid.rowId Ids.string .id
    , Grid.remote model.lines
    , Grid.columns
        [ Grid.text item { header = "Item", get = .item, set = \v l -> { l | item = v } }
        , Grid.number count { header = "Count", get = .count, set = \v l -> { l | count = v } }
        ]
    ]


preview : Preview
preview =
    { lines = [ { id = "1", item = "Hammer", count = Just 3 }, { id = "2", item = "Saw", count = Nothing } ]
    , found = [ { line = "2", column = count, message = "“12 pcs” is not a number" } ]
    }


fileRead : Preview -> Model -> Model
fileRead read model =
    let
        next =
            { model | lines = Remote.Loaded read.lines }

        problemOf p =
            List.filter (\line -> line.id == p.line) read.lines
                |> List.head
                |> Maybe.map (\line -> { row = line, column = p.column, problem = p.message })
    in
    { next | grid = Grid.rejected (gridAttributes next) (List.filterMap problemOf read.found) (Grid.init "import-grid") }


corrected : Model -> List Line -> List Line
corrected model lines =
    let
        edited =
            Dict.fromList (List.map (\change -> ( change.id, change.after )) (Grid.changes (gridAttributes model) model.grid))
    in
    List.map (\line -> Dict.get line.id edited |> Maybe.withDefault line) lines


loaded : Model
loaded =
    fileRead preview { lines = Remote.Loading, grid = Grid.init "import-grid" }


suite : Test
suite =
    describe "Klar.DataGrid, an import"
        [ test "the problem shows on a row nobody has edited, with nothing changed and nothing to undo" <|
            \_ ->
                Expect.equal
                    { problems = [ "“12 pcs” is not a number" ], canSave = False, changes = 0, canUndo = False }
                    { problems = List.map .problem (Grid.problems (gridAttributes loaded) loaded.grid)
                    , canSave = Grid.canSave (gridAttributes loaded) loaded.grid
                    , changes = List.length (Grid.changes (gridAttributes loaded) loaded.grid)
                    , canUndo = Grid.canUndo loaded.grid
                    }
        , test "the cell is described by it" <|
            \_ ->
                Grid.view identity (gridAttributes loaded) loaded.grid
                    |> Query.fromHtml
                    |> Query.find [ S.id (Grid.cellId Ids.string loaded.grid "2" count) ]
                    |> Query.has [ S.text "“12 pcs” is not a number" ]
        , test "a corrected cell clears it, and every row is there to save" <|
            \_ ->
                let
                    done =
                        { loaded | grid = Grid.setCells (gridAttributes loaded) [ { id = "2", column = count, text = "12" } ] loaded.grid }
                in
                Expect.equal
                    ( True, [ { id = "1", item = "Hammer", count = Just 3 }, { id = "2", item = "Saw", count = Just 12 } ] )
                    ( Grid.canSave (gridAttributes done) done.grid, corrected done preview.lines )
        , test "Delete on the empty cell leaves it empty: the problem is answered, with nothing changed" <|
            \_ ->
                let
                    read =
                        fileRead preview { lines = Remote.NotAsked, grid = Grid.init "import-grid" }

                    keyDown =
                        Event.custom "keydown"
                            (Encode.object
                                [ ( "key", Encode.string "Delete" )
                                , ( "ctrlKey", Encode.bool False )
                                , ( "metaKey", Encode.bool False )
                                , ( "shiftKey", Encode.bool False )
                                , ( "altKey", Encode.bool False )
                                ]
                            )
                in
                Grid.view identity (gridAttributes read) read.grid
                    |> Query.fromHtml
                    |> Query.find [ S.id (Grid.cellId Ids.string read.grid "2" count) ]
                    |> Event.simulate keyDown
                    |> Event.toResult
                    |> Result.map
                        (\msg ->
                            let
                                after =
                                    Tuple.first (Grid.update msg read.grid)
                            in
                            { problems = Grid.problems (gridAttributes read) after |> List.length
                            , canSave = Grid.canSave (gridAttributes read) after
                            , changes = Grid.changes (gridAttributes read) after |> List.length
                            }
                        )
                    |> Expect.equal (Ok { problems = 0, canSave = True, changes = 0 })
        , test "filling an empty grid with setCells is the user's change, which an undo takes away" <|
            \_ ->
                let
                    empty =
                        { lines = Remote.Loaded [ { id = "1", item = "", count = Nothing } ], grid = Grid.init "import-grid" }

                    filled =
                        Grid.setCells (gridAttributes empty) [ { id = "1", column = item, text = "Hammer" } ] empty.grid
                in
                Expect.equal ( True, 1 ) ( Grid.canUndo filled, List.length (Grid.changes (gridAttributes empty) filled) )
        ]
