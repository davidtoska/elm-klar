module TableScrollingTest exposing (suite)

{-| The state side of a server table that scrolls over blocks (`Klar.Table.Scrolling`,
`Config.serverScroll`, T416 S2): which blocks it asks for where scrolling rests, the
rest timer, and the data `process` gives the view.
-}

import Expect
import Klar.Remote as Remote
import Klar.Table.Blocks as Blocks exposing (Blocks, Slot(..))
import Klar.Table.Columns as Columns
import Klar.Table.Config as Config
import Klar.Table.Processing as Processing
import Klar.Table.Scrolling as Scrolling
import Klar.Table.State as State
import Klar.Table.Types exposing (Column(..), ColumnId(..), Msg(..), State(..))
import Klar.Table.Update as Update
import Test exposing (Test, describe, test)


start : Blocks Int
start =
    Blocks.empty { blockSize = 100 }


table : State String
table =
    State.init "events"


{-| Answer a request with as many rows as asked (their positions), or fewer.
-}
answer : Int -> Maybe Int -> Scrolling.BlockRequest -> Blocks Int -> Blocks Int
answer count totalRows request =
    Scrolling.gotBlock request (Ok { rows = List.range request.offset (request.offset + count - 1), total = totalRows })


apply : Msg -> State String -> State String
apply msg state =
    Tuple.first (Update.update msg state)


restingAt : Float -> Int -> State String -> State String
restingAt top height (State model) =
    State { model | scroll = top, settled = top, viewport = height }


suite : Test
suite =
    describe "Table over server blocks (not exposed yet)"
        [ test "at the start it asks for the first block, with the table's query" <|
            \_ ->
                Scrolling.blockRequests table start
                    |> Tuple.second
                    |> List.map (\r -> ( r.offset, r.limit, r.query.page ))
                    |> Expect.equal [ ( 0, 100, 1 ) ]
        , test "a block already asked is not asked again, nor one that is loaded" <|
            \_ ->
                let
                    ( asked, requests ) =
                        Scrolling.blockRequests table start

                    loaded =
                        List.foldl (answer 100 Nothing) asked requests
                in
                Expect.equal ( [], [] )
                    ( Tuple.second (Scrolling.blockRequests table asked)
                    , Tuple.second (Scrolling.blockRequests table loaded)
                    )
        , test "resting far down asks for the blocks there, nearest first" <|
            \_ ->
                let
                    ( first, requests ) =
                        Scrolling.blockRequests table (Blocks.empty { blockSize = 100 })

                    known =
                        List.foldl (answer 100 (Just 100000)) first requests
                in
                -- row 5 000 at 36 px a row, 400 px high: rows 4 996 to 5 015 or so, all in block 49 and 50
                Scrolling.blockRequests (restingAt (5000 * 36) 400 table) known
                    |> Tuple.second
                    |> List.map .offset
                    |> Expect.equal [ 4900, 5000 ]
        , test "a sort drops the blocks and asks for the first block again, sorted" <|
            \_ ->
                let
                    ( asked, requests ) =
                        Scrolling.blockRequests table start

                    loaded =
                        List.foldl (answer 100 Nothing) asked requests

                    sorted =
                        apply (SortClicked "time" False) table
                in
                Scrolling.blockRequests sorted loaded
                    |> Tuple.second
                    |> List.map (\r -> ( r.offset, List.map (\( ColumnId id, _ ) -> id) r.query.sort ))
                    |> Expect.equal [ ( 0, [ "time" ] ) ]
        , test "an answer to a request of an older query changes nothing" <|
            \_ ->
                let
                    ( asked, requests ) =
                        Scrolling.blockRequests table start

                    sorted =
                        apply (SortClicked "time" False) table

                    ( again, _ ) =
                        Scrolling.blockRequests sorted asked

                    late =
                        List.foldl (answer 100 Nothing) again requests
                in
                Expect.equal Missing (Blocks.slotAt 0 late)
        , test "a short block ends the rows: the total is known" <|
            \_ ->
                let
                    ( asked, requests ) =
                        Scrolling.blockRequests table start
                in
                List.foldl (answer 42 Nothing) asked requests
                    |> Blocks.total
                    |> Expect.equal (Just 42)
        , test "scrolling rests 120 ms after the last scroll event; an older timer is dropped" <|
            \_ ->
                let
                    once =
                        apply (BlockScrolled 900 400) table

                    twice =
                        apply (BlockScrolled 1800 400) once

                    settledBy msg state =
                        (\(State model) -> ( model.scroll, model.settled, model.viewport )) (apply msg state)
                in
                Expect.equal
                    ( ( 1800, 0, 400 ), ( 1800, 1800, 400 ) )
                    ( settledBy (ScrollSettled 1) twice, settledBy (ScrollSettled 2) twice )
        , test "a sort scrolls back to the top, at rest" <|
            \_ ->
                apply (SortClicked "time" False) (restingAt 3600 400 table)
                    |> (\(State model) -> ( model.scroll, model.settled ))
                    |> Expect.equal ( 0, 0 )
        , test "the table makes room for the rows the blocks know of and draws the loaded ones in view" <|
            \_ ->
                let
                    ( asked, requests ) =
                        Scrolling.blockRequests table start

                    blocks =
                        List.foldl (answer 100 (Just 5000)) asked requests

                    (Column col) =
                        Columns.int (ColumnId "n") "N" identity []

                    config =
                        Config.configure [ Config.columns [ Column col ], Config.serverScroll blocks ]

                    data =
                        Processing.process config ((\(State model) -> model) table) [ col ] [ col ]
                in
                Expect.equal
                    ( ( 5000, 5000, 0 ), True, Just (Present 3) )
                    ( ( data.rowCount, data.total, data.first )
                    , List.take 3 data.pageRows == [ 0, 1, 2 ]
                    , Maybe.map (\slot -> slot 3) data.blockSlot
                    )
        ]
