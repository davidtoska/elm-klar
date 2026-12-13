module TableServerScrollTest exposing (suite)

{-| `Table.serverScroll` through the public API: the first request, an answer,
skeleton rows, a failed block and Try again, and an answer for an old query.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Table as Table
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Event =
    { id : String, kind : String }


type Msg
    = TableMsg Table.Msg
    | Retry


eventsAt : Int -> Int -> List Event
eventsAt offset limit =
    List.range offset (offset + limit - 1)
        |> List.map (\i -> { id = "e" ++ String.fromInt i, kind = "login" })


start : Table.State String
start =
    Table.init "audit"


view : Table.Blocks Event -> Table.State String -> Html Msg
view rows state =
    Table.view TableMsg
        [ Table.columns
            [ Table.text (Table.columnId "id") "Event" .id []
            , Table.text (Table.columnId "kind") "Kind" .kind []
            ]
        , Table.rowId Ids.string .id
        , Table.ariaLabel "Audit events"
        , Table.serverScroll rows
        , Table.onRetry Retry
        ]
        state


suite : Test
suite =
    describe "Table.serverScroll"
        [ test "the first request asks for the first block, with the table's query" <|
            \_ ->
                Table.blockRequests start (Table.emptyBlocks { blockSize = 50 })
                    |> Tuple.second
                    |> List.map (\r -> ( r.offset, r.limit, r.query.search ))
                    |> Expect.equal [ ( 0, 50, "" ) ]
        , test "an answered block draws its rows; the total sets the row count" <|
            \_ ->
                let
                    ( asked, requests ) =
                        Table.blockRequests start (Table.emptyBlocks { blockSize = 50 })

                    rows =
                        List.foldl (\r b -> Table.gotBlock r (Ok { rows = eventsAt r.offset r.limit, total = Just 1000000 }) b) asked requests

                    html =
                        view rows start |> Query.fromHtml
                in
                Expect.all
                    [ \_ -> html |> Query.has [ S.text "e0" ]
                    , \_ -> html |> Query.has [ S.attribute (Attr.attribute "aria-rowcount" "1000001") ]
                    , \_ -> Expect.equal (Just 1000000) (Table.blocksTotal rows)
                    ]
                    ()
        , test "before an answer the rows in view are skeleton rows" <|
            \_ ->
                let
                    ( asked, _ ) =
                        Table.blockRequests start (Table.emptyBlocks { blockSize = 50 })
                in
                view asked start
                    |> Query.fromHtml
                    |> Query.has [ S.attribute (Attr.attribute "aria-busy" "true") ]
        , test "a failed block offers Try again, and retryBlocks asks it again" <|
            \_ ->
                let
                    ( asked, requests ) =
                        Table.blockRequests start (Table.emptyBlocks { blockSize = 50 })

                    failed =
                        List.foldl (\r b -> Table.gotBlock r (Err (Remote.problem Remote.network)) b) asked requests
                in
                Expect.all
                    [ \_ -> view failed start |> Query.fromHtml |> Query.has [ S.text "Try again" ]
                    , \_ ->
                        Table.blockRequests start (Table.retryBlocks failed)
                            |> Tuple.second
                            |> List.map .offset
                            |> Expect.equal [ 0 ]
                    ]
                    ()
        , test "an answer for an older query changes nothing" <|
            \_ ->
                let
                    ( asked, requests ) =
                        Table.blockRequests start (Table.emptyBlocks { blockSize = 50 })

                    searched =
                        Table.setSearch "admin" start

                    ( again, _ ) =
                        Table.blockRequests searched asked

                    late =
                        List.foldl (\r b -> Table.gotBlock r (Ok { rows = eventsAt r.offset r.limit, total = Just 10 }) b) again requests
                in
                Expect.equal Nothing (Table.blocksTotal late)
        , test "resetBlocks forgets the rows, asks again, and drops answers to the old requests" <|
            \_ ->
                let
                    ( asked, requests ) =
                        Table.blockRequests start (Table.emptyBlocks { blockSize = 50 })

                    ( again, newRequests ) =
                        Table.blockRequests start (Tuple.first (Table.resetBlocks start asked))

                    late =
                        List.foldl (\r b -> Table.gotBlock r (Ok { rows = eventsAt r.offset r.limit, total = Just 10 }) b) again requests
                in
                Expect.all
                    [ \_ -> Expect.equal [ 0 ] (List.map .offset newRequests)
                    , \_ -> Expect.equal Nothing (Table.blocksTotal late)
                    ]
                    ()
        ]
