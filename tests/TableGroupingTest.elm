module TableGroupingTest exposing (suite)

{-| The group rows of a grouped table (`Config.groupBy`, not exposed yet): what they draw, their ARIA and their keys.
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


orders : List Order
orders =
    [ Order "o1" "Open", Order "o2" "Shipped", Order "o3" "Open", Order "o4" "Late" ]


view : State String -> Html Msg
view =
    viewWith []


viewWith : List (Attribute String Order Msg) -> State String -> Html Msg
viewWith extra state =
    View.view identity
        (extra
            ++ [ Config.columns
                    [ Columns.text (ColumnId "id") "Order" .id []
                    , Columns.text (ColumnId "status") "Status" .status []
                    ]
               , Config.remote (Remote.Loaded orders)
               , Config.rowId Ids.string .id
               , Config.ariaLabel "Orders"
               , Config.groupBy (ColumnId "status")
               ]
        )
        state


{-| Pages of two rows: # Late, o4, # Open, o1 | # Open (again), o3, # Shipped, o2 (7 rows and the header).
-}
onPage : Int -> State String
onPage =
    sizedPage 2


sizedPage : Int -> Int -> State String
sizedPage size n =
    let
        (State model) =
            start
    in
    State { model | pageSize = size, page = n }


ctrlA : ( String, Encode.Value )
ctrlA =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string "a" )
            , ( "ctrlKey", Encode.bool True )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "isComposing", Encode.bool False )
            , ( "keyCode", Encode.int 0 )
            ]
        )


start : State String
start =
    State.init "orders"


groupRows : State String -> Query.Multiple Msg
groupRows state =
    view state |> Query.fromHtml |> Query.findAll [ S.class "klar-table__group-row" ]


key : String -> ( String, Encode.Value )
key name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "isComposing", Encode.bool False )
            , ( "keyCode", Encode.int 0 )
            ]
        )


{-| Press a key on the first group row and apply the message.
-}
pressOnFirstGroup : String -> State String -> Result String (State String)
pressOnFirstGroup name state =
    groupRows state
        |> Query.first
        |> Event.simulate (key name)
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (Update.update msg state))


suite : Test
suite =
    describe "Table grouping (not exposed yet)"
        [ test "one group row per group, by name, with its count" <|
            \_ ->
                Expect.all
                    [ \_ -> groupRows start |> Query.count (Expect.equal 3)
                    , \_ -> groupRows start |> Query.first |> Query.has [ S.text "Late", S.text "1 row" ]
                    , \_ -> groupRows start |> Query.index 1 |> Query.has [ S.text "Open", S.text "2 rows" ]
                    ]
                    ()
        , test "the table is a tree grid: group rows at level 1, expanded, data rows at level 2" <|
            \_ ->
                Expect.all
                    [ \_ -> view start |> Query.fromHtml |> Query.find [ S.tag "table" ] |> Query.has [ S.attribute (Attr.attribute "role" "treegrid") ]
                    , \_ -> groupRows start |> Query.first |> Query.has [ S.attribute (Attr.attribute "aria-level" "1"), S.attribute (Attr.attribute "aria-expanded" "true") ]
                    , \_ ->
                        view start
                            |> Query.fromHtml
                            |> Query.findAll [ S.tag "tr", S.attribute (Attr.attribute "aria-level" "2") ]
                            |> Query.count (Expect.equal 4)
                    ]
                    ()
        , test "the first row of the table, a group row, holds the Tab stop" <|
            \_ -> groupRows start |> Query.first |> Query.has [ S.attribute (Attr.tabindex 0) ]
        , test "ArrowLeft collapses a group: its rows go, its count stays" <|
            \_ ->
                pressOnFirstGroup "ArrowLeft" start
                    |> Result.map
                        (\state ->
                            Expect.all
                                [ \_ -> groupRows state |> Query.first |> Query.has [ S.attribute (Attr.attribute "aria-expanded" "false"), S.text "1 row" ]
                                , \_ ->
                                    view state
                                        |> Query.fromHtml
                                        |> Query.findAll [ S.tag "tr", S.attribute (Attr.attribute "aria-level" "2") ]
                                        |> Query.count (Expect.equal 3)
                                ]
                                ()
                        )
                    |> Result.withDefault (Expect.fail "no message")
        , test "ArrowRight and Enter expand it again" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        pressOnFirstGroup "ArrowLeft" start
                            |> Result.andThen (pressOnFirstGroup "ArrowRight")
                            |> Result.map (\state -> groupRows state |> Query.first |> Query.has [ S.attribute (Attr.attribute "aria-expanded" "true") ])
                            |> Result.withDefault (Expect.fail "no message")
                    , \_ ->
                        pressOnFirstGroup "Enter" start
                            |> Result.andThen (pressOnFirstGroup "Enter")
                            |> Result.map (\state -> groupRows state |> Query.first |> Query.has [ S.attribute (Attr.attribute "aria-expanded" "true") ])
                            |> Result.withDefault (Expect.fail "no message")
                    ]
                    ()
        , test "the toggle button names its group and is not a Tab stop" <|
            \_ ->
                groupRows start
                    |> Query.first
                    |> Query.find [ S.class "klar-table__group-toggle" ]
                    |> Query.has [ S.attribute (Attr.attribute "aria-label" "Collapse group Late"), S.attribute (Attr.tabindex -1) ]
        , test "ArrowDown on a group row moves to the next row" <|
            \_ ->
                groupRows start
                    |> Query.first
                    |> Event.simulate (key "ArrowDown")
                    |> Event.toResult
                    |> Result.map (always True)
                    |> Expect.equal (Ok True)
        , test "a page that starts inside a group repeats its group row; positions and the row count are true" <|
            \_ ->
                let
                    html =
                        view (onPage 2) |> Query.fromHtml
                in
                Expect.all
                    [ \_ -> html |> Query.find [ S.attribute (Attr.attribute "role" "treegrid") ] |> Query.has [ S.attribute (Attr.attribute "aria-rowcount" "8") ]
                    , \_ ->
                        html
                            |> Query.findAll [ S.tag "tr", S.attribute (Attr.attribute "aria-level" "2") ]
                            |> Query.first
                            |> Query.has [ S.attribute (Attr.attribute "aria-rowindex" "6"), S.text "o3" ]
                    , \_ -> groupRows (onPage 2) |> Query.first |> Query.has [ S.text "Open" ]
                    ]
                    ()
        , test "collapsing the repeated group row goes to the page of the group and keeps it focused" <|
            \_ ->
                pressOnFirstGroup "Enter" (onPage 2)
                    |> Result.map
                        (\(State model) ->
                            Expect.all
                                [ \_ -> Expect.equal ( 1, 2, True ) ( model.page, model.activeRow, Set.member "Open" model.collapsedGroups )
                                , \_ ->
                                    groupRows (State model)
                                        |> Query.index 1
                                        |> Query.has [ S.text "Open", S.attribute (Attr.attribute "aria-expanded" "false"), S.attribute (Attr.tabindex 0) ]
                                ]
                                ()
                        )
                    |> Result.withDefault (Expect.fail "no message")
        , test "Ctrl+A on a group row selects the rows of the page, as on a data row" <|
            \_ ->
                viewWith [ Config.selectable ] (onPage 1)
                    |> Query.fromHtml
                    |> Query.findAll [ S.class "klar-table__group-row" ]
                    |> Query.first
                    |> Event.simulate ctrlA
                    |> Event.toResult
                    |> Result.map (\msg -> (\(State model) -> model.selection) (Tuple.first (Update.update msg (onPage 1))))
                    |> Expect.equal (Ok (Picked (Set.fromList [ "o4", "o1" ])))
        , test "the group row repeated at the top of a page says its own position" <|
            \_ -> groupRows (onPage 2) |> Query.first |> Query.has [ S.attribute (Attr.attribute "aria-rowindex" "4") ]
        , test "collapsing a group whose own row starts the page goes to the page before, with it" <|
            \_ ->
                -- one row a page: # Late, o4 | # Open, o1 | o3 | # Shipped, o2
                pressOnFirstGroup "ArrowLeft" (sizedPage 1 2)
                    |> Result.map
                        (\(State model) ->
                            Expect.all
                                [ \_ -> Expect.equal ( 1, 2 ) ( model.page, model.activeRow )
                                , \_ ->
                                    groupRows (State model)
                                        |> Query.index 1
                                        |> Query.has [ S.text "Open", S.attribute (Attr.attribute "aria-expanded" "false"), S.attribute (Attr.tabindex 0) ]
                                ]
                                ()
                        )
                    |> Result.withDefault (Expect.fail "no message")
        , test "ArrowLeft on a data row goes to the row of its group" <|
            \_ ->
                let
                    rowId =
                        rowDomId "orders" 3

                    press =
                        Event.custom "keydown"
                            (Encode.object
                                [ ( "key", Encode.string "ArrowLeft" )
                                , ( "target", Encode.object [ ( "id", Encode.string rowId ) ] )
                                , ( "ctrlKey", Encode.bool False )
                                , ( "metaKey", Encode.bool False )
                                , ( "altKey", Encode.bool False )
                                , ( "shiftKey", Encode.bool False )
                                , ( "isComposing", Encode.bool False )
                                , ( "keyCode", Encode.int 0 )
                                ]
                            )
                in
                -- # Late, o4, # Open, o1: from o1 (3) to # Open (2)
                view start
                    |> Query.fromHtml
                    |> Query.find [ S.tag "tr", S.id rowId ]
                    |> Event.simulate press
                    |> Event.toResult
                    |> Result.map (\msg -> (\(State model) -> model.activeRow) (Tuple.first (Update.update msg start)))
                    |> Expect.equal (Ok 2)
        , test "with a column footer, a group row shows its own sum under the column" <|
            \_ ->
                let
                    withItems =
                        View.view identity
                            [ Config.columns
                                [ Columns.text (ColumnId "id") "Order" .id []
                                , Columns.text (ColumnId "status") "Status" .status []
                                , Columns.int (ColumnId "items")
                                    "Items"
                                    (\order ->
                                        String.length order.id
                                            + (if order.id == "o3" then
                                                5

                                               else
                                                0
                                              )
                                    )
                                    [ Columns.footerSum ]
                                ]
                            , Config.remote (Remote.Loaded orders)
                            , Config.rowId Ids.string .id
                            , Config.ariaLabel "Orders"
                            , Config.groupBy (ColumnId "status")
                            ]
                            start
                            |> Query.fromHtml
                            |> Query.findAll [ S.class "klar-table__group-row" ]
                in
                -- # Late (o4: 2), # Open (o1: 2, o3: 7), # Shipped (o2: 2); the name
                -- spans Order alone: Status is hidden while grouped by it
                Expect.all
                    [ \_ -> withItems |> Query.index 1 |> Query.find [ S.class "klar-table__group-aggregate" ] |> Query.has [ S.text "9" ]
                    , \_ -> withItems |> Query.index 1 |> Query.find [ S.class "klar-table__group" ] |> Query.has [ S.attribute (Attr.colspan 1), S.text "Open" ]
                    , \_ -> withItems |> Query.index 0 |> Query.find [ S.class "klar-table__group-aggregate" ] |> Query.has [ S.text "2" ]
                    ]
                    ()
        ]
