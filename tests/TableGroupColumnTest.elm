module TableGroupColumnTest exposing (suite)

{-| The column a table is grouped by (`groupBy`) is hidden while grouped: its group
rows name the value. The user's own choice wins, an `alwaysVisible` column stays,
and the column is still searched and exported.
-}

import Dict
import Expect
import Html exposing (Html)
import Html.Attributes
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Table.ColumnLogic as Logic
import Klar.Table.Columns as Columns
import Klar.Table.Config as Config
import Klar.Table.CsvRows as CsvRows
import Klar.Table.State as State
import Klar.Table.Types exposing (ColumnAttribute, ColumnId(..), Msg, Popup(..), State(..))
import Klar.Table.View as View
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Order =
    { id : String, status : String }


orders : List Order
orders =
    [ Order "o1" "Open", Order "o2" "Shipped", Order "o3" "Open", Order "o4" "Late" ]


{-| The table, grouped by `groupedBy` when it is given, with these attributes on the
status column.
-}
view : Maybe String -> List (ColumnAttribute Order Msg) -> State String -> Html Msg
view groupedBy statusAttributes state =
    View.view identity
        ([ Config.columns
            [ Columns.text (ColumnId "id") "Order" .id []
            , Columns.text (ColumnId "status") "Status" .status statusAttributes
            ]
         , Config.remote (Remote.Loaded orders)
         , Config.rowId Ids.string .id
         , Config.ariaLabel "Orders"
         , Config.columnChooser
         ]
            ++ (case groupedBy of
                    Just colId ->
                        [ Config.groupBy (ColumnId colId) ]

                    Nothing ->
                        []
               )
        )
        state


start : State String
start =
    State.init "orders"


statusHeaders : Html Msg -> Query.Multiple Msg
statusHeaders html =
    html |> Query.fromHtml |> Query.findAll [ S.tag "th", S.containing [ S.text "Status" ] ]


showStatus : Bool -> State String -> State String
showStatus visible =
    State.setColumnVisible (ColumnId "status") visible


searching : String -> State String -> State String
searching text (State model) =
    State { model | search = text }


suite : Test
suite =
    describe "Table.groupBy hides the column it groups by"
        [ test "while grouped, the group column has no header" <|
            \_ -> view (Just "status") [] start |> statusHeaders |> Query.count (Expect.equal 0)
        , test "without the grouping, or grouped by another column, it is back" <|
            \_ ->
                Expect.all
                    [ \_ -> view Nothing [] start |> statusHeaders |> Query.count (Expect.equal 1)
                    , \_ -> view (Just "id") [] start |> statusHeaders |> Query.count (Expect.equal 1)
                    ]
                    ()
        , test "the group rows still name the value, and the data rows do not repeat it" <|
            \_ ->
                let
                    html =
                        view (Just "status") [] start |> Query.fromHtml
                in
                Expect.all
                    [ \_ -> html |> Query.findAll [ S.class "klar-table__group-row" ] |> Query.index 1 |> Query.has [ S.text "Open" ]
                    , \_ -> html |> Query.findAll [ S.tag "tr", S.attribute (ariaLevel "2"), S.containing [ S.text "Open" ] ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "the user's choice to show it wins while grouped" <|
            \_ -> view (Just "status") [] (showStatus True start) |> statusHeaders |> Query.count (Expect.equal 1)
        , test "a column the user hid stays hidden when the grouping ends" <|
            \_ -> view Nothing [] (showStatus False start) |> statusHeaders |> Query.count (Expect.equal 0)
        , test "an alwaysVisible group column is not hidden" <|
            \_ -> view (Just "status") [ Columns.alwaysVisible ] start |> statusHeaders |> Query.count (Expect.equal 1)
        , test "the column chooser shows it unticked and can tick it" <|
            \_ ->
                let
                    (State model) =
                        start
                in
                view (Just "status") [] (State { model | popup = ColumnsPopup })
                    |> Query.fromHtml
                    |> Query.find [ S.tag "input", S.id "orders-column-1" ]
                    |> Query.has [ S.checked False, S.disabled False ]
        , test "the search still finds rows by the hidden group column" <|
            \_ ->
                view (Just "status") [] (searching "late" start)
                    |> Query.fromHtml
                    |> Query.findAll [ S.tag "tr", S.attribute (ariaLevel "2") ]
                    |> Query.count (Expect.equal 1)
        , describe "the column logic"
            [ test "visibleColumns leaves out the group column unless chosen" <|
                \_ ->
                    let
                        (State model) =
                            start

                        columns =
                            [ Columns.baseColumn "a" "A" (\_ row -> row), Columns.baseColumn "b" "B" (\_ row -> row) ]

                        ids m =
                            Logic.visibleColumns (Just "b") m columns |> List.map .id
                    in
                    Expect.equal
                        [ [ "a" ], [ "a", "b" ], [ "b" ] ]
                        [ ids model
                        , ids { model | visibility = Dict.fromList [ ( "b", True ) ] }
                        , ids { model | visibility = Dict.fromList [ ( "a", False ) ] }
                        ]
            , test "searchedColumns adds the hidden group column once" <|
                \_ ->
                    let
                        a =
                            Columns.baseColumn "a" "A" (\_ row -> row)

                        b =
                            Columns.baseColumn "b" "B" (\_ row -> row)

                        ids columns =
                            List.map .id columns
                    in
                    Expect.equal
                        [ [ "a", "b" ], [ "a", "b" ], [ "a" ] ]
                        [ ids (Logic.searchedColumns (Just "b") [ a, b ] [ a ])
                        , ids (Logic.searchedColumns (Just "b") [ a, b ] [ a, b ])
                        , ids (Logic.searchedColumns Nothing [ a, b ] [ a ])
                        ]
            , test "groupColumn: client mode only, and only a column the table has" <|
                \_ ->
                    let
                        columns =
                            [ Columns.baseColumn "a" "A" (\_ row -> row) ]
                    in
                    Expect.equal
                        [ Just "a", Nothing, Nothing, Nothing ]
                        [ Logic.groupColumn Nothing (Just "a") columns
                        , Logic.groupColumn (Just 10) (Just "a") columns
                        , Logic.groupColumn Nothing (Just "missing") columns
                        , Logic.groupColumn Nothing Nothing columns
                        ]
            , test "the CSV export puts the auto-hidden group column first" <|
                \_ ->
                    let
                        a =
                            Columns.baseColumn "a" "A" (\_ row -> row)

                        b =
                            Columns.baseColumn "b" "B" (\_ row -> row)

                        (State model) =
                            start
                    in
                    CsvRows.exportedColumns (Just "b") [ a, b ] (Logic.visibleColumns (Just "b") model [ a, b ])
                        |> List.map .id
                        |> Expect.equal [ "b", "a" ]
            ]
        ]


ariaLevel : String -> Html.Attribute msg
ariaLevel level =
    Html.Attributes.attribute "aria-level" level
