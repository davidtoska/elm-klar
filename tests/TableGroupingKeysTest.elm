module TableGroupingKeysTest exposing (suite)

{-| Grouped tables (`Table.groupBy`): ArrowRight into a group, Shift ranges over
collapsed groups in a table that scrolls, the aggregate of a first column with a
footer on the group rows, and a group column the table does not have.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Table.Columns as Columns
import Klar.Table.Config as Config
import Klar.Table.DomIds exposing (rowDomId)
import Klar.Table.State as State
import Klar.Table.Types exposing (Attribute, ColumnId(..), Msg, Picked(..), State(..))
import Klar.Table.Update as Update
import Klar.Table.View as View
import Set
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Order =
    { id : String, status : String }


{-| Groups by status: # Late (o4), # Open (o1, o3), # Shipped (o2).
-}
orders : List Order
orders =
    [ Order "o1" "Open", Order "o2" "Shipped", Order "o3" "Open", Order "o4" "Late" ]


viewWith : List (Attribute String Order Msg) -> State String -> Html Msg
viewWith extra state =
    View.view identity
        ([ Config.columns
            [ Columns.text (ColumnId "id") "Order" .id []
            , Columns.text (ColumnId "status") "Status" .status []
            ]
         , Config.remote (Remote.Loaded orders)
         , Config.rowId Ids.string .id
         , Config.ariaLabel "Orders"
         , Config.groupBy (ColumnId "status")
         ]
            ++ extra
        )
        state


start : State String
start =
    State.init "orders"


keyOn : Maybe String -> Bool -> String -> ( String, Encode.Value )
keyOn target shift name =
    Event.custom "keydown"
        (Encode.object
            ([ ( "key", Encode.string name )
             , ( "ctrlKey", Encode.bool False )
             , ( "metaKey", Encode.bool False )
             , ( "altKey", Encode.bool False )
             , ( "shiftKey", Encode.bool shift )
             , ( "isComposing", Encode.bool False )
             , ( "keyCode", Encode.int 0 )
             ]
                ++ (case target of
                        Just id ->
                            [ ( "target", Encode.object [ ( "id", Encode.string id ) ] ) ]

                        Nothing ->
                            []
                   )
            )
        )


apply : State String -> Result String Msg -> Result String (State String)
apply state =
    Result.map (\msg -> Tuple.first (Update.update msg state))


activeRow : State String -> Int
activeRow (State model) =
    model.activeRow


suite : Test
suite =
    describe "Table.groupBy: keys, ranges and aggregates"
        [ test "ArrowRight on an open group goes to its first row" <|
            \_ ->
                viewWith [] start
                    |> Query.fromHtml
                    |> Query.findAll [ S.class "klar-table__group-row" ]
                    |> Query.first
                    |> Event.simulate (keyOn Nothing False "ArrowRight")
                    |> Event.toResult
                    |> apply start
                    |> Result.map activeRow
                    |> Expect.equal (Ok 1)
        , test "ArrowRight on a collapsed group opens it and keeps the focus on it" <|
            \_ ->
                let
                    (State model) =
                        start

                    collapsed =
                        State { model | collapsedGroups = Set.fromList [ "Late" ] }
                in
                viewWith [] collapsed
                    |> Query.fromHtml
                    |> Query.findAll [ S.class "klar-table__group-row" ]
                    |> Query.first
                    |> Event.simulate (keyOn Nothing False "ArrowRight")
                    |> Event.toResult
                    |> apply collapsed
                    |> Result.map (\(State after) -> ( Set.member "Late" after.collapsedGroups, after.activeRow ))
                    |> Expect.equal (Ok ( False, 0 ))
        , test "in a table that scrolls, a Shift range leaves out the rows of a collapsed group" <|
            \_ ->
                let
                    (State model) =
                        start

                    -- # Late, o4, # Open (collapsed), # Shipped, o2
                    state =
                        State { model | collapsedGroups = Set.fromList [ "Open" ], anchor = Just "o4", selection = Picked (Set.fromList [ "o4" ]) }

                    target =
                        rowDomId "orders" 4
                in
                viewWith [ Config.virtual, Config.selectable ] state
                    |> Query.fromHtml
                    |> Query.find [ S.tag "tr", S.id target ]
                    |> Event.simulate (keyOn (Just target) True " ")
                    |> Event.toResult
                    |> apply state
                    |> Result.map (\(State after) -> after.selection)
                    |> Expect.equal (Ok (Picked (Set.fromList [ "o2", "o4" ])))
        , test "in a table that scrolls, a Shift range over open groups takes every row between" <|
            \_ ->
                let
                    (State model) =
                        start

                    -- # Late, o4, # Open, o1, o3, # Shipped, o2
                    state =
                        State { model | anchor = Just "o4", selection = Picked (Set.fromList [ "o4" ]) }

                    target =
                        rowDomId "orders" 6
                in
                viewWith [ Config.virtual, Config.selectable ] state
                    |> Query.fromHtml
                    |> Query.find [ S.tag "tr", S.id target ]
                    |> Event.simulate (keyOn (Just target) True " ")
                    |> Event.toResult
                    |> apply state
                    |> Result.map (\(State after) -> after.selection)
                    |> Expect.equal (Ok (Picked (Set.fromList [ "o1", "o2", "o3", "o4" ])))
        , test "a footer on the first column shows its aggregate in the group row, after the name" <|
            \_ ->
                let
                    rows =
                        View.view identity
                            [ Config.columns
                                [ Columns.int (ColumnId "items")
                                    "Items"
                                    (\order ->
                                        if order.id == "o3" then
                                            7

                                        else
                                            2
                                    )
                                    [ Columns.footerSum ]
                                , Columns.text (ColumnId "id") "Order" .id []

                                -- hidden while grouped by it
                                , Columns.text (ColumnId "status") "Status" .status []
                                ]
                            , Config.remote (Remote.Loaded orders)
                            , Config.rowId Ids.string .id
                            , Config.ariaLabel "Orders"
                            , Config.groupBy (ColumnId "status")
                            ]
                            start
                            |> Query.fromHtml
                            |> Query.findAll [ S.class "klar-table__group-row" ]

                    open =
                        rows |> Query.index 1
                in
                -- # Open: o1 (2) and o3 (7)
                Expect.all
                    [ \_ -> open |> Query.find [ S.class "klar-table__group" ] |> Query.has [ S.attribute (Attr.colspan 1), S.text "Open" ]
                    , \_ -> open |> Query.find [ S.class "klar-table__group-aggregate--inline" ] |> Query.has [ S.text "9" ]
                    , \_ -> open |> Query.findAll [ S.tag "td" ] |> Query.count (Expect.equal 2)
                    , \_ -> open |> Query.has [ S.attribute (Attr.attribute "aria-level" "1"), S.attribute (Attr.attribute "aria-expanded" "true") ]
                    ]
                    ()
        , test "a group column the table does not have leaves the rows ungrouped" <|
            \_ ->
                View.view identity
                    [ Config.columns [ Columns.text (ColumnId "id") "Order" .id [] ]
                    , Config.remote (Remote.Loaded orders)
                    , Config.rowId Ids.string .id
                    , Config.groupBy (ColumnId "nope")
                    ]
                    start
                    |> Query.fromHtml
                    |> Query.findAll [ S.class "klar-table__group-row" ]
                    |> Query.count (Expect.equal 0)
        ]
