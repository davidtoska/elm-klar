module TableBlocksCoreTest exposing (suite)

{-| The pure bookkeeping of a server table that scrolls (`Klar.Table.Blocks`, T416 S1).
-}

import Expect
import Klar.Internal.Freshness as Freshness
import Klar.Remote as Remote
import Klar.Table.Blocks as Blocks exposing (Blocks, Slot(..))
import Test exposing (Test, describe, test)


start : Blocks Int
start =
    Blocks.empty { blockSize = 100 }


ask : String -> Int -> Int -> Blocks Int -> ( Blocks Int, List Blocks.Request )
ask key first end =
    Blocks.requests { queryKey = key, first = first, end = end }


rowsOf : Blocks.Request -> Int -> List Int
rowsOf request count =
    List.range request.offset (request.offset + count - 1)


answer : Blocks.Request -> Int -> Maybe Int -> Blocks Int -> Blocks Int
answer request count totalRows =
    Blocks.received request (Ok { rows = rowsOf request count, total = totalRows })


offsets : List Blocks.Request -> List Int
offsets =
    List.map .offset


problem : Remote.Problem
problem =
    Remote.problem Remote.server


suite : Test
suite =
    describe "Klar.Table.Blocks"
        [ test "nothing drawn yet: block 0 is asked, and only once" <|
            \_ ->
                let
                    ( once, first ) =
                        ask "q" 0 0 start

                    ( _, second ) =
                        ask "q" 0 0 once
                in
                Expect.equal ( List.map (\r -> ( r.offset, r.limit )) first, second ) ( [ ( 0, 100 ) ], [] )
        , test "the blocks of the drawn rows are asked, nearest first, at most three at a time" <|
            \_ ->
                let
                    ( asked, made ) =
                        ask "q" 5050 5550 start
                in
                Expect.all
                    [ \_ -> offsets made |> Expect.equal [ 5000, 5100, 5200 ]
                    , \_ ->
                        -- one answer frees a place for the fourth block
                        case made of
                            r :: _ ->
                                ask "q" 5050 5550 (answer r 100 Nothing asked) |> Tuple.second |> offsets |> Expect.equal [ 5300 ]

                            [] ->
                                Expect.fail "no request"
                    ]
                    ()
        , test "an answer is shown at its rows" <|
            \_ ->
                case ask "q" 0 50 start of
                    ( asked, [ r ] ) ->
                        let
                            filled =
                                answer r 100 Nothing asked
                        in
                        Expect.equal ( Blocks.slotAt 7 filled, Blocks.slotAt 150 filled ) ( Present 7, Missing )

                    _ ->
                        Expect.fail "expected one request"
        , test "an answer to a request from before a reset is dropped" <|
            \_ ->
                case ask "q" 0 50 start of
                    ( asked, [ r ] ) ->
                        let
                            after =
                                answer r 100 Nothing (Blocks.reset asked)
                        in
                        Expect.equal ( Blocks.slotAt 7 after, Blocks.total after ) ( Missing, Nothing )

                    _ ->
                        Expect.fail "expected one request"
        , test "a second answer with the same ticket changes nothing" <|
            \_ ->
                case ask "q" 0 50 start of
                    ( asked, [ r ] ) ->
                        let
                            once =
                                answer r 100 Nothing asked

                            twice =
                                Blocks.received r (Ok { rows = List.repeat 100 -1, total = Just 5 }) once
                        in
                        Expect.equal ( Blocks.slotAt 7 twice, Blocks.total twice ) ( Present 7, Nothing )

                    _ ->
                        Expect.fail "expected one request"
        , test "a new query key drops the old blocks and asks block 0 again; the old answer is dropped" <|
            \_ ->
                case ask "q" 0 50 start of
                    ( asked, [ r ] ) ->
                        let
                            ( changed, made ) =
                                ask "other" 0 50 (answer r 100 (Just 1000) asked)

                            late =
                                answer r 100 Nothing changed
                        in
                        Expect.all
                            [ \_ -> offsets made |> Expect.equal [ 0 ]
                            , \_ -> Blocks.total changed |> Expect.equal Nothing
                            , \_ -> Blocks.slotAt 7 changed |> Expect.equal Missing
                            , \_ -> Blocks.slotAt 7 late |> Expect.equal Missing
                            ]
                            ()

                    _ ->
                        Expect.fail "expected one request"
        , test "the total: from the server, from a short block, zero for an empty first block" <|
            \_ ->
                let
                    first blocks =
                        case ask "q" 0 50 blocks of
                            ( asked, [ r ] ) ->
                                Just ( asked, r )

                            _ ->
                                Nothing

                    totalAfter count totalRows =
                        first start |> Maybe.andThen (\( asked, r ) -> Blocks.total (answer r count totalRows asked))
                in
                Expect.equal
                    [ totalAfter 100 (Just 1000000), totalAfter 37 Nothing, totalAfter 0 Nothing, totalAfter 100 Nothing ]
                    [ Just 1000000, Just 37, Just 0, Nothing ]
        , test "the estimate leaves one block of room below the highest block" <|
            \_ ->
                let
                    ( asked, _ ) =
                        ask "q" 300 350 start
                in
                Expect.equal ( Blocks.estimateCount start, Blocks.estimateCount asked ) ( 100, 500 )
        , test "no block past a known total is asked" <|
            \_ ->
                case ask "q" 0 50 start of
                    ( asked, [ r ] ) ->
                        ask "q" 50 250 (answer r 100 (Just 150) asked) |> Tuple.second |> offsets |> Expect.equal [ 100 ]

                    _ ->
                        Expect.fail "expected one request"
        , test "a total that shrinks drops the blocks beyond it" <|
            \_ ->
                let
                    ( asked, made ) =
                        ask "q" 0 300 start
                in
                case made of
                    [ a, b, c ] ->
                        let
                            filled =
                                asked |> answer b 100 Nothing |> answer c 30 Nothing
                        in
                        -- block c says the rows end at 230; then block a says there are 120
                        Expect.equal
                            ( Blocks.total filled, Blocks.slotAt 210 (answer a 100 (Just 120) filled) )
                            ( Just 230, Missing )

                    _ ->
                        Expect.fail "expected three requests"
        , test "a failed block shows as failing, and retry asks it again" <|
            \_ ->
                case ask "q" 0 50 start of
                    ( asked, [ r ] ) ->
                        let
                            failed =
                                Blocks.received r (Err problem) asked

                            ( _, again ) =
                                ask "q" 0 50 (Blocks.retry failed)
                        in
                        Expect.all
                            [ \_ -> Blocks.slotAt 3 failed |> Expect.equal (Failing { problem = problem, first = 0, last = 99 })
                            , \_ -> ask "q" 0 50 failed |> Tuple.second |> Expect.equal []
                            , \_ -> offsets again |> Expect.equal [ 0 ]
                            , \_ -> List.map .ticket again |> Expect.notEqual [ r.ticket ]
                            ]
                            ()

                    _ ->
                        Expect.fail "expected one request"
        , test "at most thirty blocks are kept, the ones nearest the rows in view" <|
            \_ ->
                let
                    -- load blocks 0..39, three at a time, moving down
                    loadAt index blocks =
                        let
                            ( asked, made ) =
                                ask "q" (index * 100) (index * 100 + 50) blocks
                        in
                        List.foldl (\r acc -> answer r 100 Nothing acc) asked made

                    loaded =
                        List.foldl loadAt start (List.range 0 39)
                in
                Expect.equal ( Blocks.slotAt 3950 loaded, Blocks.slotAt 50 loaded ) ( Present 3950, Missing )
        , describe "refresh"
            [ test "a refresh keeps the rows shown, asks the block in view again with a new ticket, and is refreshing" <|
                \_ ->
                    case ask "q" 0 50 start of
                        ( asked, [ r ] ) ->
                            let
                                loaded =
                                    answer r 100 (Just 1000) asked

                                ( again, made ) =
                                    ask "q" 0 50 (Blocks.refresh loaded)
                            in
                            Expect.all
                                [ \_ -> Blocks.slotAt 3 again |> Expect.equal (Present 3)
                                , \_ -> offsets made |> Expect.equal [ 0 ]
                                , \_ -> List.map .ticket made |> Expect.notEqual [ r.ticket ]
                                , \_ -> Blocks.freshness again |> Expect.equal Freshness.Refreshing
                                , \_ -> Blocks.total again |> Expect.equal (Just 1000)
                                , \_ -> Blocks.awaits r again |> Expect.equal False
                                , \_ -> Blocks.received r (Ok { rows = [ 7 ], total = Just 1 }) again |> Blocks.slotAt 3 |> Expect.equal (Present 3)
                                ]
                                ()

                        _ ->
                            Expect.fail "expected one request"
            , test "the answer to a refresh shows the new rows, fresh" <|
                \_ ->
                    case ask "q" 0 50 start of
                        ( asked, [ r ] ) ->
                            case ask "q" 0 50 (Blocks.refresh (answer r 100 Nothing asked)) of
                                ( again, [ r2 ] ) ->
                                    let
                                        done =
                                            Blocks.received r2 (Ok { rows = List.map (\i -> i + 1000) (rowsOf r2 100), total = Nothing }) again
                                    in
                                    Expect.equal ( Blocks.slotAt 3 done, Blocks.freshness done ) ( Present 1003, Freshness.Fresh )

                                _ ->
                                    Expect.fail "expected the block to be asked again"

                        _ ->
                            Expect.fail "expected one request"
            , test "a failed refresh keeps the rows as old data, and retry asks again with the rows shown" <|
                \_ ->
                    case ask "q" 0 50 start of
                        ( asked, [ r ] ) ->
                            case ask "q" 0 50 (Blocks.refresh (answer r 100 Nothing asked)) of
                                ( again, [ r2 ] ) ->
                                    let
                                        failed =
                                            Blocks.received r2 (Err problem) again

                                        ( retried, made ) =
                                            ask "q" 0 50 (Blocks.retry failed)
                                    in
                                    Expect.all
                                        [ \_ -> Blocks.slotAt 3 failed |> Expect.equal (Present 3)
                                        , \_ -> Blocks.freshness failed |> Expect.equal (Freshness.Stale { problem = problem, at = Nothing, refreshing = False })
                                        , \_ -> offsets made |> Expect.equal [ 0 ]
                                        , \_ -> Blocks.slotAt 3 retried |> Expect.equal (Present 3)
                                        , \_ -> Blocks.freshness retried |> Expect.equal Freshness.Refreshing
                                        ]
                                        ()

                                _ ->
                                    Expect.fail "expected the block to be asked again"

                        _ ->
                            Expect.fail "expected one request"
            , test "a refreshed block out of view is forgotten, not left refreshing" <|
                \_ ->
                    case ask "q" 0 50 start of
                        ( asked, [ r ] ) ->
                            let
                                ( far, _ ) =
                                    ask "q" 5000 5050 (Blocks.refresh (answer r 100 (Just 10000) asked))
                            in
                            Expect.equal ( Blocks.slotAt 3 far, Blocks.freshness far ) ( Missing, Freshness.Fresh )

                        _ ->
                            Expect.fail "expected one request"
            , test "a block asked before a refresh is asked again, and its old answer is dropped" <|
                \_ ->
                    case ask "q" 0 50 start of
                        ( asked, [ r ] ) ->
                            let
                                ( again, made ) =
                                    ask "q" 0 50 (Blocks.refresh asked)
                            in
                            Expect.equal
                                ( offsets made, answer r 100 Nothing again |> Blocks.slotAt 3 )
                                ( [ 0 ], Missing )

                        _ ->
                            Expect.fail "expected one request"
            ]
        , test "blocksTouching" <|
            \_ ->
                Expect.equal
                    [ Blocks.blocksTouching 100 0 100, Blocks.blocksTouching 100 99 101, Blocks.blocksTouching 100 5 5 ]
                    [ [ 0 ], [ 0, 1 ], [] ]
        ]
