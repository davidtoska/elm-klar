module TableNoMatchTest exposing (suite)

{-| `Table.noMatchState` words the state for a search or filter that hides every
row; `Table.emptyState` words the state for no rows with nothing filtered. Each
changes only its own state, in client and server mode, and the "Clear search and
filters" button always stays.
-}

import Expect
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Remote exposing (Remote(..))
import Klar.Table as Table
import Support.Orders as Orders exposing (Msg(..), Order)
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


draw : List Order -> List (Table.Attribute String Order Msg) -> Table.State String -> Html Msg
draw rows attributes tableState =
    Table.view TableMsg
        ([ Table.columns Orders.columns
         , Table.remote (Loaded rows)
         , Table.rowId Ids.string .number
         , Table.ariaLabel "Orders"
         , Table.searchable
         ]
            ++ attributes
        )
        tableState


{-| A search that no order matches.
-}
searched : Table.State String
searched =
    Table.init "orders" |> Table.setSearch "no such order"


shown : List Order -> List (Table.Attribute String Order Msg) -> Table.State String -> Query.Single Msg
shown rows attributes tableState =
    draw rows attributes tableState
        |> Query.fromHtml
        |> Query.find [ Selector.class "klar-table__state" ]


worded : List (EmptyState.Attribute Msg)
worded =
    [ EmptyState.title "No orders match"
    , EmptyState.description "Try another customer name."
    ]


suite : Test
suite =
    describe "Table.noMatchState"
        [ test "without it the built-in No matches state is drawn" <|
            \_ ->
                shown Orders.curated [] searched
                    |> Query.has [ Selector.text "No matches", Selector.text "Clear search and filters" ]
        , test "its title and description replace the built-in ones" <|
            \_ ->
                shown Orders.curated [ Table.noMatchState worded ] searched
                    |> Query.has [ Selector.text "No orders match", Selector.text "Try another customer name." ]
        , test "the built-in title is gone when it is worded" <|
            \_ ->
                shown Orders.curated [ Table.noMatchState worded ] searched
                    |> Query.hasNot [ Selector.text "No matches" ]
        , test "Clear search and filters stays, and actions given to it are not drawn" <|
            \_ ->
                shown Orders.curated
                    [ Table.noMatchState (worded ++ [ EmptyState.actions [ Button.view [] "Create order" ] ]) ]
                    searched
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "button" ] >> Query.count (Expect.equal 1)
                        , Query.has [ Selector.text "Clear search and filters" ]
                        ]
        , test "emptyState does not word the no-match state" <|
            \_ ->
                shown Orders.curated [ Table.emptyState [ EmptyState.title "No orders yet" ] ] searched
                    |> Expect.all
                        [ Query.hasNot [ Selector.text "No orders yet" ]
                        , Query.has [ Selector.text "No matches", Selector.text "Clear search and filters" ]
                        ]
        , test "in server mode a search with no rows draws No matches, not emptyState" <|
            \_ ->
                draw []
                    [ Table.server { total = Just 0 }
                    , Table.emptyState [ EmptyState.title "No issues" ]
                    ]
                    searched
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-table__state" ]
                    |> Expect.all
                        [ Query.has [ Selector.text "No matches", Selector.text "Clear search and filters" ]
                        , Query.hasNot [ Selector.text "No issues" ]
                        ]
        , test "in server mode noMatchState words it" <|
            \_ ->
                draw []
                    [ Table.server { total = Just 0 }
                    , Table.emptyState [ EmptyState.title "No issues" ]
                    , Table.noMatchState worded
                    ]
                    searched
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-table__state" ]
                    |> Query.has [ Selector.text "No orders match" ]
        , test "in server mode emptyState is drawn when nothing is filtered" <|
            \_ ->
                draw []
                    [ Table.server { total = Just 0 }
                    , Table.emptyState [ EmptyState.title "No issues" ]
                    , Table.noMatchState worded
                    ]
                    (Table.init "orders")
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-table__state" ]
                    |> Query.has [ Selector.text "No issues" ]
        , test "noMatchState does not word the state for no rows at all" <|
            \_ ->
                shown []
                    [ Table.noMatchState worded, Table.emptyState [ EmptyState.title "No orders yet" ] ]
                    (Table.init "orders")
                    |> Query.has [ Selector.text "No orders yet" ]
        , test "noMatchState is not drawn when there are no rows at all" <|
            \_ ->
                shown [] [ Table.noMatchState worded ] (Table.init "orders")
                    |> Query.hasNot [ Selector.text "No orders match" ]
        ]
