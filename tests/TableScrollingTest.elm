module TableScrollingTest exposing (suite)

{-| The state side of a server table that scrolls over blocks (`Klar.Table.Scrolling`,
`Config.serverScroll`, T416 S2): which blocks it asks for where scrolling rests, the
rest timer, and the data `process` gives the view.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Table.Blocks as Blocks exposing (Blocks, Slot(..))
import Klar.Table.Columns as Columns
import Klar.Table.Config as Config
import Klar.Table.Processing as Processing
import Klar.Table.Scrolling as Scrolling
import Klar.Table.State as State
import Klar.Table.Types exposing (Attribute, Column(..), ColumnId(..), Msg(..), State(..))
import Klar.Table.Update as Update
import Klar.Table.View as View
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type Out
    = Inner Msg
    | Retry


viewBlocks : Blocks Int -> Html Out
viewBlocks =
    viewBlocksWith []


viewBlocksWith : List (Attribute String Int Out) -> Blocks Int -> Html Out
viewBlocksWith extra blocks =
    View.view Inner
        (extra
            ++ [ Config.columns [ Columns.int (ColumnId "n") "N" identity [] ]
               , Config.serverScroll blocks
               , Config.rowId Ids.string String.fromInt
               , Config.ariaLabel "Events"
               , Config.onRetry Retry
               ]
        )
        table


keyEvent : String -> String -> Bool -> Encode.Value
keyEvent target name ctrl =
    Encode.object
        [ ( "key", Encode.string name )
        , ( "ctrlKey", Encode.bool ctrl )
        , ( "metaKey", Encode.bool False )
        , ( "altKey", Encode.bool False )
        , ( "shiftKey", Encode.bool False )
        , ( "isComposing", Encode.bool False )
        , ( "keyCode", Encode.int 0 )
        , ( "target", Encode.object [ ( "id", Encode.string target ) ] )
        ]


{-| The first block asked and answered with these rows, the total known or not.
-}
firstBlock : Result Remote.Problem { rows : List Int, total : Maybe Int } -> Blocks Int
firstBlock result =
    let
        ( asked, requests ) =
            Scrolling.blockRequests table start
    in
    List.foldl (\r -> Scrolling.gotBlock r result) asked requests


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
        , test "a block's query says the block as a page, for a backend that pages" <|
            \_ ->
                let
                    ( first, requests ) =
                        Scrolling.blockRequests table start

                    known =
                        List.foldl (answer 100 (Just 100000)) first requests
                in
                Scrolling.blockRequests (restingAt (5000 * 36) 400 table) known
                    |> Tuple.second
                    |> List.map (\r -> ( r.offset, r.query.page, r.query.pageSize ))
                    |> Expect.equal [ ( 4900, 50, 100 ), ( 5000, 51, 100 ) ]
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
        , describe "starting over from the top (a rule from outside the table, M1)"
            (let
                far =
                    restingAt (5000 * 36) 400 table

                loadedFar =
                    let
                        ( first, requests ) =
                            Scrolling.blockRequests far start
                    in
                    List.foldl (answer 100 (Just 100000)) first requests

                offsets ( _, requests ) =
                    List.map .offset requests

                restarted =
                    Scrolling.blockRequests far (Blocks.resetToTop loadedFar)
             in
             [ test "a plain reset asks again where scrolling rests, once the total is back" <|
                \_ ->
                    let
                        ( asked, requests ) =
                            Scrolling.blockRequests far (Blocks.reset loadedFar)
                    in
                    Scrolling.blockRequests far (List.foldl (answer 100 (Just 90000)) asked requests)
                        |> offsets
                        |> Expect.equal [ 4900, 5000 ]
             , test "a reset to the top asks for the first rows" <|
                \_ -> restarted |> offsets |> Expect.equal [ 0 ]
             , test "while the table still rests where it was, nothing is asked there when the total is back" <|
                \_ ->
                    let
                        ( asked, requests ) =
                            restarted
                    in
                    Scrolling.blockRequests far (List.foldl (answer 100 (Just 90000)) asked requests)
                        |> offsets
                        |> Expect.equal []
             , test "the table at the top (its scroll event came) asks nothing more" <|
                \_ ->
                    let
                        ( asked, requests ) =
                            restarted

                        top =
                            apply (ScrollSettled 1) (apply (BlockScrolled 0 400) far)
                    in
                    Scrolling.blockRequests top (List.foldl (answer 100 (Just 90000)) asked requests)
                        |> offsets
                        |> Expect.equal []
             , test "once scrolling rests somewhere else, the blocks there are asked" <|
                \_ ->
                    let
                        ( asked, requests ) =
                            restarted
                    in
                    Scrolling.blockRequests (restingAt (300 * 36) 400 table) (List.foldl (answer 100 (Just 90000)) asked requests)
                        |> offsets
                        |> Expect.equal [ 200, 300 ]
             , test "a reset to the top of a table at the top asks the first rows" <|
                \_ ->
                    Scrolling.blockRequests table (Blocks.resetToTop loadedFar)
                        |> offsets
                        |> Expect.equal [ 0 ]
             ]
            )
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
        , describe "drawing"
            [ test "while the first block is on its way the rows are skeletons, and the row count is not known" <|
                \_ ->
                    let
                        html =
                            viewBlocks (Tuple.first (Scrolling.blockRequests table start)) |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> html |> Query.findAll [ S.class "klar-table__row--skeleton" ] |> Query.count (Expect.greaterThan 5)
                        , \_ -> html |> Query.find [ S.tag "table" ] |> Query.has [ S.attribute (Attr.attribute "aria-rowcount" "-1") ]
                        ]
                        ()
            , test "loaded rows are drawn, and the count is said once the total is known" <|
                \_ ->
                    let
                        html =
                            viewBlocks (firstBlock (Ok { rows = List.range 0 99, total = Just 5000 })) |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> html |> Query.has [ S.text "10" ]
                        , \_ -> html |> Query.find [ S.tag "table" ] |> Query.has [ S.attribute (Attr.attribute "aria-rowcount" "5001") ]
                        ]
                        ()
            , test "without a total the range says at least" <|
                \_ ->
                    viewBlocks (firstBlock (Ok { rows = List.range 0 99, total = Nothing }))
                        |> Query.fromHtml
                        |> Query.find [ S.class "klar-table__footer-range" ]
                        |> Query.has [ S.text "of at least 200 rows" ]
            , test "a refresh keeps the rows drawn, the table refreshing" <|
                \_ ->
                    let
                        loaded =
                            firstBlock (Ok { rows = List.range 0 99, total = Just 5000 })

                        html =
                            viewBlocks (Tuple.first (Scrolling.blockRequests table (Blocks.refresh loaded))) |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> html |> Query.has [ S.text "10" ]
                        , \_ -> html |> Query.has [ S.class "klar-table--refreshing" ]
                        , \_ -> html |> Query.findAll [ S.class "klar-table__row--skeleton" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "a failed refresh keeps the rows, marked old, with Try again" <|
                \_ ->
                    let
                        loaded =
                            firstBlock (Ok { rows = List.range 0 99, total = Just 5000 })

                        ( again, requests ) =
                            Scrolling.blockRequests table (Blocks.refresh loaded)

                        failed =
                            List.foldl (\r -> Scrolling.gotBlock r (Err (Remote.problem Remote.server))) again requests

                        html =
                            viewBlocks failed |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> html |> Query.has [ S.text "10" ]
                        , \_ -> html |> Query.has [ S.class "klar-stale" ]
                        , \_ -> html |> Query.hasNot [ S.class "klar-table--refreshing" ]
                        , \_ -> html |> Query.findAll [ S.class "klar-table__failed-text" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "a failed block says which rows, once, with Try again" <|
                \_ ->
                    let
                        html =
                            viewBlocks (firstBlock (Err (Remote.problem Remote.server))) |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> html |> Query.findAll [ S.class "klar-table__failed-text" ] |> Query.count (Expect.equal 1)
                        , \_ -> html |> Query.find [ S.class "klar-table__failed-text" ] |> Query.has [ S.text "Rows 1–100 could not be loaded." ]
                        , \_ ->
                            html
                                |> Query.find [ S.class "klar-table__row--failed", S.containing [ S.tag "button" ] ]
                                |> Query.find [ S.tag "button" ]
                                |> Event.simulate Event.click
                                |> Event.expect Retry
                        ]
                        ()
            , test "a row still to come can hold the focus and the keys move from it" <|
                \_ ->
                    viewBlocks (Tuple.first (Scrolling.blockRequests table start))
                        |> Query.fromHtml
                        |> Query.find [ S.id "events-row-0" ]
                        |> Event.simulate (Event.custom "keydown" (keyEvent "events-row-0" "ArrowDown" False))
                        |> Event.toResult
                        |> Result.map (always True)
                        |> Expect.equal (Ok True)
            , test "the header checkbox and Ctrl+A select every matching row, loaded or not" <|
                \_ ->
                    let
                        html =
                            viewBlocksWith [ Config.selectable ] (firstBlock (Ok { rows = List.range 0 99, total = Nothing })) |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ ->
                            html
                                |> Query.find [ S.id "events-select-page" ]
                                |> Event.simulate (Event.check True)
                                |> Event.expect (Inner AllMatchingPicked)
                        , \_ ->
                            html
                                |> Query.find [ S.id "events-row-1" ]
                                |> Event.simulate (Event.custom "keydown" (keyEvent "events-row-1" "a" True))
                                |> Event.expect (Inner AllMatchingPicked)
                        ]
                        ()
            ]
        ]
