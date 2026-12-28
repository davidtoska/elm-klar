module DataGridChunksTest exposing (suite)

{-| The keyed chunks of a DataGrid's body: the rows that stay drawn when the window
moves keep their chunk and their place, so the focused cell is never taken out of the page.
-}

import Expect
import Fuzz
import Klar.DataGrid.Chunks as Chunks exposing (Layout)
import Test exposing (Test, describe, fuzz, test)


lay : { first : Int, end : Int, stop : Maybe Int } -> Layout
lay { first, end, stop } =
    Chunks.layout { chunk = 16, count = 1000, first = first, end = end, stop = stop }


numbers : List Chunks.Chunk -> List Int
numbers =
    List.map .number


{-| Every row is in exactly one place: the rooms and the chunks add up to all of them,
in order.
-}
rowsOf : Layout -> List Int
rowsOf l =
    let
        rows chunks =
            List.concatMap (.rows >> List.map Tuple.first) chunks
    in
    rows l.above ++ (Maybe.map (\c -> rows [ c ]) l.stop |> Maybe.withDefault []) ++ rows l.below


roomOf : Layout -> Int
roomOf l =
    l.top + l.gapAbove + l.gapBelow + l.end


drawnOf : Layout -> List Int
drawnOf l =
    (l.above ++ (Maybe.map List.singleton l.stop |> Maybe.withDefault []) ++ l.below)
        |> List.concatMap .rows
        |> List.filter Tuple.second
        |> List.map Tuple.first


suite : Test
suite =
    describe "Klar.DataGrid.Chunks"
        [ test "the focused row's chunk has its own place, between the chunks above and below it" <|
            \_ ->
                let
                    l =
                        lay { first = 16, end = 64, stop = Just 40 }
                in
                Expect.equal
                    ( ( numbers l.above, Maybe.map .number l.stop, numbers l.below ), ( l.top, l.end ), ( l.gapAbove, l.gapBelow ) )
                    ( ( [ 1 ], Just 2, [ 3 ] ), ( 16, 1000 - 64 ), ( 0, 0 ) )
        , test "a window moved by more than one chunk keeps the focused row's chunk in the same place" <|
            \_ ->
                -- Elm's keyed diff keeps a child when one child is added or removed beside
                -- it, not two: the stop's chunk never moves among keyed siblings
                let
                    before =
                        lay { first = 0, end = 48, stop = Just 40 }

                    after =
                        lay { first = 32, end = 80, stop = Just 40 }
                in
                Expect.equal
                    ( Maybe.map .number before.stop, Maybe.map .number after.stop, ( numbers before.above, numbers after.above ) )
                    ( Just 2, Just 2, ( [ 0, 1 ], [] ) )
        , test "a stop scrolled out of the window is drawn alone in its chunk, with the room of the others" <|
            \_ ->
                let
                    l =
                        lay { first = 320, end = 368, stop = Just 5 }
                in
                Expect.all
                    [ \_ -> Expect.equal (Maybe.map .number l.stop) (Just 0)
                    , \_ -> Expect.equal (Maybe.map (.rows >> List.filter Tuple.second) l.stop) (Just [ ( 5, True ) ])
                    , \_ -> Expect.equal (Maybe.map (.rows >> List.length) l.stop) (Just 16)
                    , \_ -> Expect.equal ( l.top, l.gapAbove, l.gapBelow ) ( 0, 0, 320 - 16 )
                    , \_ -> Expect.equal (numbers l.below) [ 20, 21, 22 ]
                    ]
                    ()
        , test "the window reaching the stop's chunk again fills it in place: same chunk, same rows" <|
            \_ ->
                let
                    away =
                        lay { first = 320, end = 368, stop = Just 5 }

                    back =
                        lay { first = 0, end = 48, stop = Just 5 }
                in
                Expect.equal
                    ( Maybe.map (.rows >> List.map Tuple.first) away.stop, Maybe.map (.rows >> List.all Tuple.second) back.stop )
                    ( Just (List.range 0 15), Just True )
        , test "a stop below the window, after the gap" <|
            \_ ->
                let
                    l =
                        lay { first = 0, end = 48, stop = Just 999 }
                in
                Expect.equal
                    ( ( numbers l.above, Maybe.map .number l.stop, numbers l.below ), ( l.gapAbove, l.end ), Maybe.map (.rows >> List.length) l.stop )
                    ( ( [ 0, 1, 2 ], Just 62, [] ), ( 992 - 48, 0 ), Just 8 )
        , test "the last chunk of the window is drawn up to its end, the rest is room" <|
            \_ ->
                let
                    l =
                        lay { first = 0, end = 40, stop = Nothing }
                in
                Expect.equal ( numbers l.below, List.length (drawnOf l), l.end ) ( [ 0, 1, 2 ], 40, 1000 - 48 )
        , test "no rows: nothing drawn, no room" <|
            \_ ->
                Chunks.layout { chunk = 16, count = 0, first = 0, end = 0, stop = Nothing }
                    |> Expect.equal { top = 0, above = [], gapAbove = 0, stop = Nothing, gapBelow = 0, below = [], end = 0 }
        , test "a grid that is not virtual draws every row, in chunks" <|
            \_ ->
                let
                    l =
                        Chunks.layout { chunk = 16, count = 40, first = 0, end = 40, stop = Just 20 }
                in
                Expect.equal ( drawnOf l, roomOf l ) ( List.range 0 15 ++ List.range 16 31 ++ List.range 32 39, 0 )
        , fuzz (Fuzz.triple (Fuzz.intRange 0 1000) (Fuzz.intRange 0 80) (Fuzz.maybe (Fuzz.intRange 0 999))) "every row is a row or room, once, in order" <|
            \( from, size, stop ) ->
                let
                    first =
                        from // 16 * 16

                    l =
                        lay { first = first, end = min 1000 (first + size), stop = stop }

                    rows =
                        rowsOf l
                in
                Expect.all
                    [ \_ -> Expect.equal (List.length rows + roomOf l) 1000
                    , \_ -> Expect.equal rows (List.sort rows)
                    , \_ -> Expect.equal (drawnOf l) (List.filter (\i -> (i >= first && i < first + size) || stop == Just i) (List.range 0 999))
                    ]
                    ()
        ]
