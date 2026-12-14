module TableGroupingCoreTest exposing (suite)

import Array
import Expect
import Klar.Remote as Remote
import Klar.Table.Columns as Columns
import Klar.Table.Config as Config
import Klar.Table.Processing as Processing
import Klar.Table.State as State
import Klar.Table.Types exposing (Attribute, Column(..), ColumnId(..), Data, Direction(..), Model, Msg(..), State(..), VisualRow(..))
import Klar.Table.Update as Update
import Set
import Test exposing (Test, describe, test)


type alias Item =
    { name : String, status : String, qty : Int }


items : List Item
items =
    [ Item "a" "open" 5
    , Item "b" "done" 3
    , Item "c" "open" 1
    , Item "d" "late" 9
    , Item "e" "done" 7
    , Item "f" "open" 3
    ]


statusColumn : Column Item msg
statusColumn =
    Columns.text (ColumnId "status") "Status" .status []


nameColumn : Column Item msg
nameColumn =
    Columns.text (ColumnId "name") "Name" .name []


qtyColumn : Column Item msg
qtyColumn =
    Columns.int (ColumnId "qty") "Qty" .qty []


run : List (Attribute () Item msg) -> (Model -> Model) -> Data Item
run attributes change =
    let
        (Column status) =
            statusColumn

        (Column name) =
            nameColumn

        (Column qty) =
            qtyColumn

        config =
            Config.configure
                ([ Config.columns [ nameColumn, statusColumn, qtyColumn ], Config.remote (Remote.Loaded items) ] ++ attributes)

        (State model) =
            State.init "items"
    in
    Processing.process config (change model) [ name, status, qty ] [ name, status, qty ]


grouped : List (Attribute () Item msg)
grouped =
    [ Config.groupBy (ColumnId "status") ]


sorted : String -> Direction -> Model -> Model
sorted column direction model =
    { model | sort = [ ( column, direction ) ] }


{-| The visual rows as text: "# key (count)" for a group row, the name of the row otherwise.
-}
shape : Data Item -> List String
shape data =
    let
        rows =
            Array.fromList items
    in
    data.visual
        |> Array.toList
        |> List.map
            (\item ->
                case item of
                    GroupRow group ->
                        "# " ++ group.key ++ " (" ++ String.fromInt group.count ++ ")"

                    DataRow position ->
                        Array.get position rows |> Maybe.map .name |> Maybe.withDefault "?"

                    SubtotalRow subtotal ->
                        "= " ++ subtotal.key ++ " (" ++ String.fromInt subtotal.count ++ ")"
            )


names : Data Item -> List String
names data =
    List.map .name data.pageRows


suite : Test
suite =
    describe "row grouping"
        [ test "groups come by key ascending, rows keep the sort on another column" <|
            \_ ->
                run grouped (sorted "qty" Ascending)
                    |> shape
                    |> Expect.equal [ "# done (2)", "b", "e", "# late (1)", "d", "# open (3)", "c", "f", "a" ]
        , test "the rows of a group keep the original order without a sort" <|
            \_ ->
                run grouped identity
                    |> shape
                    |> Expect.equal [ "# done (2)", "b", "e", "# late (1)", "d", "# open (3)", "a", "c", "f" ]
        , test "a sort on the group column, descending, orders the groups descending" <|
            \_ ->
                run grouped (sorted "status" Descending)
                    |> shape
                    |> Expect.equal [ "# open (3)", "a", "c", "f", "# late (1)", "d", "# done (2)", "b", "e" ]
        , test "a sort on the group column, ascending, orders the groups ascending" <|
            \_ ->
                run grouped (sorted "status" Ascending)
                    |> shape
                    |> Expect.equal [ "# done (2)", "b", "e", "# late (1)", "d", "# open (3)", "a", "c", "f" ]
        , test "a filter removes empty groups and the counts follow" <|
            \_ ->
                run (Config.rowFilter (\item -> item.qty >= 5) :: grouped) identity
                    |> shape
                    |> Expect.equal [ "# done (1)", "e", "# late (1)", "d", "# open (1)", "a" ]
        , test "a filter that leaves one group leaves one group" <|
            \_ ->
                run (Config.rowFilter (\item -> item.qty >= 8) :: grouped) identity
                    |> shape
                    |> Expect.equal [ "# late (1)", "d" ]
        , test "a collapsed group drops its data rows from the visual rows and from rowCount" <|
            \_ ->
                let
                    data =
                        run grouped (\model -> { model | collapsedGroups = Set.fromList [ "open" ] } |> sorted "qty" Ascending)
                in
                Expect.equal
                    ( [ "# done (2)", "b", "e", "# late (1)", "d", "# open (3)" ], 6, [ "b", "e", "d" ] )
                    ( shape data, data.rowCount, names data )
        , test "a collapsed group still counts all its matching rows" <|
            \_ ->
                run grouped (\model -> { model | collapsedGroups = Set.fromList [ "done" ] })
                    |> shape
                    |> List.take 1
                    |> Expect.equal [ "# done (2)" ]
        , test "GroupToggled collapses and opens a group" <|
            \_ ->
                let
                    ( State collapsed, _ ) =
                        Update.update (GroupToggled "open") (State.init "items")

                    ( State opened, _ ) =
                        Update.update (GroupToggled "open") (State collapsed)
                in
                Expect.equal ( Set.fromList [ "open" ], Set.empty ) ( collapsed.collapsedGroups, opened.collapsedGroups )
        , test "a page counts data rows; a group row goes with the first row of its group, never alone at the end of a page" <|
            \_ ->
                let
                    page n model =
                        { model | pageSize = 3, page = n } |> sorted "qty" Ascending

                    first =
                        run grouped (page 1)

                    second =
                        run grouped (page 2)
                in
                Expect.equal
                    ( ( [ "# done (2)", "b", "e", "# late (1)", "d" ], [ "# open (3)", "c", "f", "a" ] )
                    , ( 2, 6, 6 )
                    , ( [ 0, 3 ], [ 0, 5 ] )
                    )
                    ( ( shape first, shape second )
                    , ( first.pageCount, first.pagedTotal, first.total )
                    , ( [ first.offset, second.offset ], [ first.visualOffset, second.visualOffset ] )
                    )
        , test "a page that starts inside a group repeats its group row, and the positions stay true" <|
            \_ ->
                let
                    page n model =
                        { model | pageSize = 2, page = n } |> sorted "qty" Ascending

                    pages =
                        List.map (\n -> run grouped (page n)) [ 1, 2, 3 ]
                in
                Expect.equal
                    ( [ [ "# done (2)", "b", "e" ], [ "# late (1)", "d", "# open (3)", "c" ], [ "# open (3)", "f", "a" ] ]
                    , [ 0, 2, 4 ]
                    , [ 0, 3, 6 ]
                    )
                    ( List.map shape pages
                    , List.map .offset pages
                    , List.map .visualOffset pages
                    )
        , test "with a group collapsed the pages count only the rows of the open groups" <|
            \_ ->
                let
                    page n model =
                        { model | pageSize = 2, page = n, collapsedGroups = Set.fromList [ "done" ] } |> sorted "qty" Ascending

                    first =
                        run grouped (page 1)

                    second =
                        run grouped (page 2)
                in
                Expect.equal
                    ( ( [ "# done (2)", "# late (1)", "d", "# open (3)", "c" ], [ "# open (3)", "f", "a" ] )
                    , ( 2, 4, 6 )
                    , 7
                    )
                    ( ( shape first, shape second )
                    , ( first.pageCount, first.pagedTotal, first.total )
                    , first.allRows
                    )
        , test "with every group collapsed there is one page of group rows" <|
            \_ ->
                let
                    data =
                        run grouped (\model -> { model | pageSize = 2, page = 2, collapsedGroups = Set.fromList [ "done", "late", "open" ] })
                in
                Expect.equal
                    ( [ "# done (2)", "# late (1)", "# open (3)" ], ( 1, 0, 6 ) )
                    ( shape data, ( data.pageCount, data.pagedTotal, data.total ) )
        , test "dataBefore says a visual position as the number of data rows before it" <|
            \_ ->
                let
                    data =
                        run grouped (sorted "qty" Ascending)
                in
                -- # done, b, e, # late, d, # open, c, f, a
                Expect.equal [ 0, 0, 1, 2, 2, 3, 3, 4, 5, 6 ] (List.map data.dataBefore (List.range 0 9))
        , describe "without grouping"
            [ test "nothing is grouped and the data is what it was" <|
                \_ ->
                    let
                        data =
                            run [] (sorted "qty" Ascending)
                    in
                    Expect.equal
                        { visual = 0, rowCount = 6, names = [ "c", "b", "f", "a", "e", "d" ], total = 6, pageCount = 1, offset = 0 }
                        { visual = Array.length data.visual, rowCount = data.rowCount, names = names data, total = data.total, pageCount = data.pageCount, offset = data.offset }
            , test "a group column that does not exist groups nothing" <|
                \_ ->
                    let
                        data =
                            run [ Config.groupBy (ColumnId "missing") ] identity
                    in
                    Expect.equal ( 0, 6 ) ( Array.length data.visual, data.rowCount )
            ]
        ]
