module TableRankTest exposing (suite)

{-| Prepared rows keep the order of every sortable column (`Klar.Table.Index`
ranks). A column the table was not sorted by at first must still sort exactly
as plain rows do when the user clicks its header, in both directions.
-}

import Array
import Expect
import Klar.Locale as Locale
import Klar.Remote exposing (Remote(..))
import Klar.Table as Table exposing (Direction(..))
import Support.Orders as Orders exposing (Msg, Order, columns, curated, generated)
import Test exposing (Test, describe, test)


rowsUnderTest : List Order
rowsUnderTest =
    curated ++ generated 30


plain : List (Table.Attribute String Order Msg)
plain =
    [ Table.remote (Loaded rowsUnderTest), Table.pageSizes [ 50 ] ]


prepared : List (Table.Attribute String Order Msg)
prepared =
    [ Table.remotePrepared (Loaded (Table.prepareRows Locale.default columns (Array.fromList rowsUnderTest)))
    , Table.pageSizes [ 50 ]
    ]


{-| The rows shown after clicking the header with this title `clicks` times,
starting sorted by City.
-}
shownAfter : List (Table.Attribute String Order Msg) -> String -> Int -> Result String (List String)
shownAfter attributes title clicks =
    List.foldl
        (\_ state -> Result.andThen (Orders.press attributes (Orders.sortButton title) (Orders.sortClick False)) state)
        (Ok (Table.init "orders" |> Table.setPageSize 50 |> Table.setSort [ ( Table.columnId "city", Ascending ) ]))
        (List.range 1 clicks)
        |> Result.map (\state -> Orders.shownNumbers (Orders.render attributes state))


sameAsPlain : String -> Int -> Test
sameAsPlain title clicks =
    test (title ++ ", " ++ String.fromInt clicks ++ " click(s)") <|
        \_ ->
            let
                expected =
                    shownAfter plain title clicks
            in
            Expect.all
                [ \_ -> shownAfter prepared title clicks |> Expect.equal expected
                , \_ -> expected |> Result.map List.length |> Expect.equal (Ok (List.length rowsUnderTest))
                ]
                ()


suite : Test
suite =
    describe "Klar.Table prepared rows, sorting by a column not sorted at first"
        (List.concatMap (\title -> [ sameAsPlain title 1, sameAsPlain title 2 ])
            [ "Order", "Customer", "Items", "Total", "Status", "Shipped" ]
        )
