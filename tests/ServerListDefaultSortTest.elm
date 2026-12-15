module ServerListDefaultSortTest exposing (suite)

{-| `ServerList.setDefaultSort`: the sort the list starts with is shown and sent, the
address leaves it out, an address without `sort` (also "Reset" and `view=Name`) means
it, a view's own sorted query wins, and no sort against a default is written as an
empty `sort=`.
-}

import Expect
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList exposing (Step)
import Klar.Table as Table
import Test exposing (Test, describe, test)


type alias Order =
    { id : String }


type alias State =
    ServerList.State String Order


answered : Step String Order -> State
answered step =
    List.foldl
        (\request state -> (ServerList.update (ServerList.got request (Ok { rows = [ { id = "a" } ], total = Just 100 })) state).state)
        step.state
        step.requests


newest : List ( Table.ColumnId, Table.Direction )
newest =
    [ ( Table.columnId "updated", Table.Descending ) ]


byCustomer : List ( Table.ColumnId, Table.Direction )
byCustomer =
    [ ( Table.columnId "customer", Table.Ascending ) ]


started : Step String Order
started =
    ServerList.setDefaultSort newest (ServerList.init "orders" []).state


loaded : State
loaded =
    answered started


sortOf : State -> List ( Table.ColumnId, Table.Direction )
sortOf state =
    (ServerList.query state).sort


{-| Two saved views: "Open" without a query, "By customer" with one sorted by customer.
-}
views : List SavedViews.SavedView
views =
    [ SavedViews.savedView "Open" (Rule.allOf [ Rule.is "status" "open" ])
    , SavedViews.savedView "By customer" Rule.emptyGroup
        |> SavedViews.withQuery { search = "", sort = byCustomer, filters = [], page = 1, pageSize = 25 }
    ]


{-| The list with the views and the default sort, answered, then sorted by the user.
-}
withViewsSortedByUser : List ( Table.ColumnId, Table.Direction ) -> State
withViewsSortedByUser sort =
    let
        made =
            (ServerList.init "orders" views).state
                |> ServerList.setDefaultSort newest
    in
    answered (ServerList.mapTable (Table.setSort sort) (answered made))


hasSortParam : String -> Bool
hasSortParam address =
    List.any (String.startsWith "sort=") (String.split "&" address)


suite : Test
suite =
    describe "ServerList.setDefaultSort"
        [ test "the list starts with the default sort and asks with it" <|
            \_ ->
                Expect.equal (List.map (.query >> .sort) started.requests) [ newest ]
        , test "the table shows it" <|
            \_ ->
                Expect.equal (sortOf loaded) newest
        , test "the address leaves the default sort out" <|
            \_ ->
                Expect.equal (hasSortParam (ServerList.toQueryString loaded)) False
        , test "an address without sort means the default sort" <|
            \_ ->
                let
                    sorted =
                        answered (ServerList.mapTable (Table.setSort byCustomer) loaded)
                in
                Expect.equal (sortOf (ServerList.fromQueryString "size=25" sorted).state) newest
        , test "the plain address keeps the default sort and asks for nothing" <|
            \_ ->
                let
                    step =
                        ServerList.fromQueryString "" loaded
                in
                Expect.equal ( sortOf step.state, List.length step.requests ) ( newest, 0 )
        , test "Reset (the plain address) after the user sorted gives the default sort back" <|
            \_ ->
                let
                    sorted =
                        answered (ServerList.mapTable (Table.setSort byCustomer) loaded)

                    step =
                        ServerList.fromQueryString "" sorted
                in
                Expect.equal
                    ( sortOf step.state, List.length step.requests, hasSortParam (ServerList.toQueryString step.state) )
                    ( newest, 1, False )
        , test "Reset without a default sort keeps the sort on the screen" <|
            \_ ->
                let
                    plain =
                        answered (ServerList.refresh (ServerList.init "orders" []).state)

                    sorted =
                        answered (ServerList.mapTable (Table.setSort byCustomer) plain)
                in
                Expect.equal (sortOf (ServerList.fromQueryString "" sorted).state) byCustomer
        , test "an address naming a view without a query sorts by the default sort" <|
            \_ ->
                Expect.equal (sortOf (ServerList.fromQueryString "view=Open" (withViewsSortedByUser byCustomer)).state) newest
        , test "an address naming a view with a sorted query sorts by the view" <|
            \_ ->
                Expect.equal (sortOf (ServerList.fromQueryString "view=By%20customer" (withViewsSortedByUser [])).state) byCustomer
        , test "a view picked in the list without a query keeps the sort on the screen" <|
            \_ ->
                Expect.equal (sortOf (ServerList.applyView "Open" (withViewsSortedByUser byCustomer)).state) byCustomer
        , test "a view picked in the list with a sorted query sorts by the view" <|
            \_ ->
                Expect.equal (sortOf (ServerList.applyView "By customer" (withViewsSortedByUser [])).state) byCustomer
        , test "the address the list writes asks for nothing" <|
            \_ ->
                Expect.equal (ServerList.fromQueryString (ServerList.toQueryString loaded) loaded).requests []
        , test "another sort is written and read back" <|
            \_ ->
                let
                    sorted =
                        answered (ServerList.mapTable (Table.setSort byCustomer) loaded)

                    address =
                        ServerList.toQueryString sorted
                in
                Expect.equal
                    ( List.member "sort=customer" (String.split "&" address)
                    , sortOf (ServerList.fromQueryString address loaded).state
                    )
                    ( True, byCustomer )
        , test "no sort against a default is an empty sort= and reads back as no sort" <|
            \_ ->
                let
                    unsorted =
                        answered (ServerList.mapTable (Table.setSort []) loaded)

                    address =
                        ServerList.toQueryString unsorted

                    back =
                        ServerList.fromQueryString address loaded
                in
                Expect.equal
                    ( List.member "sort=" (String.split "&" address), sortOf back.state, List.length back.requests )
                    ( True, [], 1 )
        , test "a sort the user chose stays when the default changes" <|
            \_ ->
                let
                    sorted =
                        answered (ServerList.mapTable (Table.setSort byCustomer) loaded)
                in
                Expect.equal (sortOf (ServerList.setDefaultSort [] sorted).state) byCustomer
        , test "a sort that is the old default follows the new one" <|
            \_ ->
                Expect.equal (sortOf (ServerList.setDefaultSort byCustomer loaded).state) byCustomer
        , test "without a default, no sort writes no sort parameter" <|
            \_ ->
                let
                    plain =
                        answered (ServerList.refresh (ServerList.init "orders" []).state)
                in
                Expect.equal (hasSortParam (ServerList.toQueryString plain)) False
        , test "the rows of the first answer are shown" <|
            \_ ->
                Expect.equal (Remote.toMaybe (ServerList.rows loaded) |> Maybe.map List.length) (Just 1)
        ]
