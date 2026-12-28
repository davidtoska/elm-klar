module ServerListScrollTest exposing (suite)

{-| `Klar.ServerList` in a list that scrolls (`initScrolling`): the requests carry an
offset and a limit, a block answers with `got` (as a page does), an answer to an older
query or one asked before a refresh is dropped, a refresh keeps the rows (old data when
it fails), a new rule or sort starts over from the first block, a failed block is asked
again from its Try again (the table's and the filter bar's), the filter bar shows no
count for a server that does not count, and "select all" is a `Matching` target. The
page mode's `offset` and `limit` are here too.
-}

import Expect exposing (Expectation)
import Html exposing (Html)
import Html.Attributes
import Json.Encode as Json
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList exposing (Request, Step)
import Klar.Table as Table
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type alias Event =
    { id : String
    , kind : String
    }


type alias State =
    ServerList.State String Event


type alias Msg =
    ServerList.Msg Event


type alias Block =
    Result Remote.Problem (ServerList.Answer Event)


failing : Rule.Rule
failing =
    Rule.allOf [ Rule.is "kind" "failed" ]


fields : List (Rule.Field Event)
fields =
    [ Rule.textField "kind" "Kind" .kind ]


started : Step String Event
started =
    ServerList.initScrolling "events" []


{-| A full block of rows for a request, numbered from its offset.
-}
rowsFor : Request -> List Event
rowsFor request =
    List.range request.offset (request.offset + request.limit - 1)
        |> List.map (\i -> { id = "e" ++ String.fromInt i, kind = "created" })


full : Request -> Block
full request =
    Ok { rows = rowsFor request, total = Just 1000000 }


first : (Request -> Expectation) -> Step String Event -> Expectation
first check step =
    case step.requests of
        request :: _ ->
            check request

        [] ->
            Expect.fail "the step asked for nothing, and a request was expected"


answer : Request -> Block -> State -> Step String Event
answer request result state =
    ServerList.update (ServerList.got request result) state


loaded : State
loaded =
    case started.requests of
        request :: _ ->
            (answer request (full request) started.state).state

        [] ->
            started.state


everything : State -> Html Msg
everything state =
    Html.div []
        [ ServerList.viewFilterBar identity [ FilterBar.fields fields ] state
        , ServerList.viewTable identity
            [ Table.columns
                [ Table.text (Table.columnId "id") "Id" .id []
                , Table.text (Table.columnId "kind") "Kind" .kind []
                ]
            , Table.rowId Ids.string .id
            , Table.selectable
            ]
            state
        ]


{-| The message that a control sends, found the way a user finds it.
-}
sent : ( String, Encode ) -> List Selector -> State -> Result String Msg
sent ( name, event ) selectors state =
    everything state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate
            (case event of
                Click ->
                    Event.click

                Check on ->
                    Event.check on
            )
        |> Event.toResult
        |> Result.mapError (\problem -> name ++ ": " ++ problem)


{-| The message of the Try again in the table's notice of old data.
-}
noticeRetry : State -> Result String Msg
noticeRetry state =
    everything state
        |> Query.fromHtml
        |> Query.find [ Selector.class "klar-table__notice" ]
        |> Query.find [ Selector.tag "button" ]
        |> Event.simulate Event.click
        |> Event.toResult
        |> Result.mapError (\problem -> "Try again of the notice: " ++ problem)


{-| The message of a scroll event of the table's scroll area at this offset.
-}
scrolledTo : Float -> State -> Result String Msg
scrolledTo top state =
    everything state
        |> Query.fromHtml
        |> Query.find [ Selector.id "events-scroll" ]
        |> Event.simulate
            (Event.custom "scroll"
                (Json.object
                    [ ( "target", Json.object [ ( "scrollTop", Json.float top ), ( "clientHeight", Json.int 400 ) ] ) ]
                )
            )
        |> Event.toResult
        |> Result.mapError (\problem -> "scroll: " ++ problem)


type Encode
    = Click
    | Check Bool


suite : Test
suite =
    describe "Klar.ServerList in a list that scrolls"
        [ describe "the requests"
            [ test "the first step asks for the first block: offset 0, a block of 100, the empty rule" <|
                \_ ->
                    started
                        |> first
                            (\request ->
                                Expect.equal ( ( request.offset, request.limit ), Rule.isEmpty request.rule )
                                    ( ( 0, 100 ), True )
                            )
            , test "the first step asks for one block only" <|
                \_ -> Expect.equal (List.length started.requests) 1
            , test "a list with pages says its page as offset and limit" <|
                \_ ->
                    let
                        paged =
                            ServerList.init "orders" []
                    in
                    ServerList.mapTable (Table.setPage 3) paged.state
                        |> first (\request -> Expect.equal ( request.offset, request.limit ) ( 50, 25 ))
            , test "a message that changes nothing asks for nothing" <|
                \_ -> Expect.equal (ServerList.mapTable Table.clearSelection loaded).requests []
            ]
        , describe "the answers"
            [ test "a block that came gives the rows and the total" <|
                \_ ->
                    Expect.equal ( ServerList.total loaded, Maybe.map List.length (Remote.toMaybe (ServerList.rows loaded)) )
                        ( Just 1000000, Just 100 )
            , test "a short block from a server that does not count says the total" <|
                \_ ->
                    started
                        |> first
                            (\request ->
                                (answer request (Ok { rows = List.take 37 (rowsFor request), total = Nothing }) started.state).state
                                    |> ServerList.total
                                    |> Expect.equal (Just 37)
                            )
            , test "a full block from a server that does not count leaves the total unknown" <|
                \_ ->
                    started
                        |> first
                            (\request ->
                                (answer request (Ok { rows = rowsFor request, total = Nothing }) started.state).state
                                    |> ServerList.total
                                    |> Expect.equal Nothing
                            )
            , test "an answer asked before a refresh is dropped" <|
                \_ ->
                    started
                        |> first
                            (\old ->
                                let
                                    again =
                                        ServerList.refresh started.state

                                    late =
                                        answer old (full old) again.state
                                in
                                Expect.all
                                    [ \_ -> Expect.equal (ServerList.total late.state) Nothing
                                    , \_ -> Expect.equal (Remote.toMaybe (ServerList.rows late.state)) Nothing
                                    , \_ -> Expect.equal late.requests []
                                    , \_ -> Expect.notEqual again.requests []
                                    ]
                                    ()
                            )
            , test "the answer to the request after the refresh is taken" <|
                \_ ->
                    ServerList.refresh started.state
                        |> first
                            (\request ->
                                (answer request (full request) (ServerList.refresh started.state).state).state
                                    |> ServerList.total
                                    |> Expect.equal (Just 1000000)
                            )
            , test "every request has a ticket of its own" <|
                \_ ->
                    Maybe.map2 (\a b -> a.ticket /= b.ticket)
                        (List.head started.requests)
                        (List.head (ServerList.refresh started.state).requests)
                        |> Expect.equal (Just True)
            , test "an answer with a total to a list that scrolls gives the list that total" <|
                \_ ->
                    started
                        |> first
                            (\request ->
                                (answer request (Ok { rows = rowsFor request, total = Just 5000 }) started.state).state
                                    |> (\state -> ( ServerList.total state, Maybe.map List.length (Remote.toMaybe (ServerList.rows state)) ))
                                    |> Expect.equal ( Just 5000, Just 100 )
                            )
            , test "the same answer to a list with pages is its page" <|
                \_ ->
                    let
                        paged =
                            ServerList.init "orders" []
                    in
                    paged
                        |> first
                            (\request ->
                                (answer request (full request) paged.state).state
                                    |> ServerList.total
                                    |> Expect.equal (Just 1000000)
                            )
            , test "a full page without a total in a list with pages makes up no count, and the next page can be reached" <|
                \_ ->
                    let
                        paged =
                            ServerList.init "orders" []
                    in
                    paged
                        |> first
                            (\request ->
                                let
                                    state =
                                        (answer request (Ok { rows = rowsFor request, total = Nothing }) paged.state).state

                                    bar =
                                        ServerList.viewFilterBar identity [ FilterBar.fields fields ] state |> Query.fromHtml

                                    html =
                                        everything state |> Query.fromHtml
                                in
                                Expect.all
                                    [ \_ -> ServerList.total state |> Expect.equal Nothing
                                    , \_ -> html |> Query.has [ Selector.text "1–25 of more than 25" ]
                                    , \_ -> html |> Query.hasNot [ Selector.text "of 26" ]
                                    , \_ -> bar |> Query.hasNot [ Selector.text "26" ]
                                    , \_ -> bar |> Query.hasNot [ Selector.text "Counting" ]
                                    , \_ -> html |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-label" "Page 2") ]
                                    ]
                                    ()
                            )
            , test "a short page without a total in a list with pages is the last one, and its count is known" <|
                \_ ->
                    let
                        paged =
                            ServerList.init "orders" []

                        onPage3 =
                            ServerList.mapTable (Table.setPage 3) paged.state
                    in
                    onPage3
                        |> first
                            (\request ->
                                let
                                    state =
                                        (answer request (Ok { rows = List.take 7 (rowsFor request), total = Nothing }) onPage3.state).state
                                in
                                Expect.all
                                    [ \_ -> ServerList.total state |> Expect.equal (Just (request.offset + 7))
                                    , \_ -> ServerList.total state |> Expect.equal (Just 57)
                                    , \_ -> ServerList.viewFilterBar identity [ FilterBar.fields fields ] state |> Query.fromHtml |> Query.has [ Selector.text "57" ]
                                    , \_ -> everything state |> Query.fromHtml |> Query.hasNot [ Selector.text "more than" ]
                                    ]
                                    ()
                            )
            , test "without a total, a page past the end (rows ending at a full page) asks for the page before it" <|
                \_ ->
                    let
                        paged =
                            ServerList.init "orders" []

                        onPage3 =
                            ServerList.mapTable (Table.setPage 3) paged.state
                    in
                    onPage3
                        |> first
                            (\request ->
                                let
                                    bounced =
                                        answer request (Ok { rows = [], total = Nothing }) onPage3.state
                                in
                                Expect.all
                                    [ \_ -> List.map (\r -> ( r.offset, r.limit )) bounced.requests |> Expect.equal [ ( 25, 25 ) ]
                                    , \_ -> ServerList.query bounced.state |> .page |> Expect.equal 2
                                    , \_ -> ServerList.total bounced.state |> Expect.equal (Just 50)
                                    ]
                                    ()
                            )
            , test "without a total, the end learned from a page past it is kept when the page before it comes back full" <|
                \_ ->
                    let
                        onPage3 =
                            ServerList.mapTable (Table.setPage 3) (ServerList.init "orders" []).state
                    in
                    onPage3
                        |> first
                            (\request ->
                                let
                                    bounced =
                                        answer request (Ok { rows = [], total = Nothing }) onPage3.state
                                in
                                bounced
                                    |> first
                                        (\again ->
                                            let
                                                state =
                                                    (answer again (Ok { rows = rowsFor again, total = Nothing }) bounced.state).state

                                                html =
                                                    everything state |> Query.fromHtml
                                            in
                                            Expect.all
                                                [ \_ -> ServerList.query state |> .page |> Expect.equal 2
                                                , \_ -> ServerList.total state |> Expect.equal (Just 50)
                                                , \_ -> html |> Query.hasNot [ Selector.text "more than" ]
                                                , \_ -> html |> Query.has [ Selector.text "26–50 of 50" ]
                                                , \_ ->
                                                    html
                                                        |> Query.find [ Selector.attribute (Html.Attributes.attribute "aria-label" "Next page") ]
                                                        |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-disabled" "true") ]
                                                ]
                                                ()
                                        )
                            )
            , test "without a total, a learned end is kept on the way back from a short last page" <|
                \_ ->
                    let
                        onPage3 =
                            ServerList.mapTable (Table.setPage 3) (ServerList.init "orders" []).state
                    in
                    onPage3
                        |> first
                            (\request ->
                                let
                                    short =
                                        answer request (Ok { rows = List.take 7 (rowsFor request), total = Nothing }) onPage3.state

                                    back =
                                        ServerList.mapTable (Table.setPage 2) short.state
                                in
                                back
                                    |> first
                                        (\again ->
                                            (answer again (Ok { rows = rowsFor again, total = Nothing }) back.state).state
                                                |> ServerList.total
                                                |> Expect.equal (Just 57)
                                        )
                            )
            , test "without a total, a full page that goes past the learned end drops it" <|
                \_ ->
                    let
                        onPage2 =
                            ServerList.mapTable (Table.setPage 2) (ServerList.init "orders" []).state
                    in
                    onPage2
                        |> first
                            (\request ->
                                let
                                    -- page 2 is short: the end is 32
                                    short =
                                        answer request (Ok { rows = List.take 7 (rowsFor request), total = Nothing }) onPage2.state

                                    -- rows were added: page 2 is now full, and goes past 32
                                    reloaded =
                                        ServerList.refresh short.state
                                in
                                reloaded
                                    |> first
                                        (\again ->
                                            (answer again (Ok { rows = rowsFor again, total = Nothing }) reloaded.state).state
                                                |> ServerList.total
                                                |> Expect.equal Nothing
                                        )
                            )
            , test "without a total, another search does not keep the end learned for the one before" <|
                \_ ->
                    let
                        onPage3 =
                            ServerList.mapTable (Table.setPage 3) (ServerList.init "orders" []).state
                    in
                    onPage3
                        |> first
                            (\request ->
                                let
                                    short =
                                        answer request (Ok { rows = List.take 7 (rowsFor request), total = Nothing }) onPage3.state

                                    searched =
                                        ServerList.mapTable (Table.setSearch "created" >> Table.setPage 1) short.state
                                in
                                searched
                                    |> first
                                        (\again ->
                                            (answer again (Ok { rows = rowsFor again, total = Nothing }) searched.state).state
                                                |> ServerList.total
                                                |> Expect.equal Nothing
                                        )
                            )
            , test "a block's query says the block as a page, for a backend that pages" <|
                \_ ->
                    started
                        |> first (\request -> Expect.equal ( request.query.page, request.query.pageSize ) ( 1, 100 ))
            , test "a failed first block makes the list failed" <|
                \_ ->
                    started
                        |> first
                            (\request ->
                                (answer request (Err (Remote.problem Remote.server)) started.state).state
                                    |> ServerList.rows
                                    |> Remote.isFailed
                                    |> Expect.equal True
                            )
            , test "the Try again of a failed block asks for that block again" <|
                \_ ->
                    started
                        |> first
                            (\request ->
                                let
                                    failed =
                                        (answer request (Err (Remote.problem Remote.server)) started.state).state
                                in
                                case sent ( "Try again", Click ) [ Selector.class "klar-table__failed-cell", Selector.tag "button" ] failed of
                                    Ok msg ->
                                        ServerList.update msg failed
                                            |> first
                                                (\again ->
                                                    Expect.equal ( again.offset, again.ticket /= request.ticket ) ( 0, True )
                                                )

                                    Err problem ->
                                        Expect.fail problem
                            )
            ]
        , describe "refresh"
            [ test "a refresh keeps the rows on the screen, refreshing, and asks for the block in view again" <|
                \_ ->
                    let
                        again =
                            ServerList.refresh loaded

                        html =
                            everything again.state |> Query.fromHtml
                    in
                    Expect.all
                        [ \_ -> List.map .offset again.requests |> Expect.equal [ 0 ]
                        , \_ -> ServerList.rows again.state |> Remote.isRefreshing |> Expect.equal True
                        , \_ -> ServerList.total again.state |> Expect.equal (Just 1000000)
                        , \_ -> html |> Query.has [ Selector.text "e5" ]
                        , \_ -> html |> Query.has [ Selector.class "klar-table--refreshing" ]
                        , \_ -> html |> Query.findAll [ Selector.class "klar-table__row--skeleton" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "the answer to a refresh makes the rows fresh" <|
                \_ ->
                    let
                        again =
                            ServerList.refresh loaded
                    in
                    again
                        |> first
                            (\request ->
                                (answer request (full request) again.state).state
                                    |> ServerList.rows
                                    |> (\rows -> ( Remote.isRefreshing rows, Remote.staleProblem rows ))
                                    |> Expect.equal ( False, Nothing )
                            )
            , test "a failed refresh keeps the rows as old data, with the notice" <|
                \_ ->
                    let
                        again =
                            ServerList.refresh loaded
                    in
                    again
                        |> first
                            (\request ->
                                let
                                    failed =
                                        (answer request (Err (Remote.problem Remote.server)) again.state).state

                                    html =
                                        everything failed |> Query.fromHtml
                                in
                                Expect.all
                                    [ \_ -> ServerList.rows failed |> Remote.staleProblem |> Expect.notEqual Nothing
                                    , \_ -> ServerList.rows failed |> Remote.toMaybe |> Maybe.map List.length |> Expect.equal (Just 100)
                                    , \_ -> html |> Query.find [ Selector.class "klar-table__notice" ] |> Query.has [ Selector.class "klar-stale" ]
                                    , \_ -> html |> Query.has [ Selector.text "e5" ]
                                    , \_ -> html |> Query.findAll [ Selector.class "klar-table__failed-text" ] |> Query.count (Expect.equal 0)
                                    ]
                                    ()
                            )
            , test "the Try again of a failed refresh asks the block again, keeping the rows" <|
                \_ ->
                    let
                        again =
                            ServerList.refresh loaded
                    in
                    again
                        |> first
                            (\request ->
                                let
                                    failed =
                                        (answer request (Err (Remote.problem Remote.server)) again.state).state
                                in
                                case noticeRetry failed of
                                    Ok msg ->
                                        let
                                            retried =
                                                ServerList.update msg failed
                                        in
                                        Expect.all
                                            [ \_ -> List.map .offset retried.requests |> Expect.equal [ 0 ]
                                            , \_ -> ServerList.rows retried.state |> Remote.toMaybe |> Maybe.map List.length |> Expect.equal (Just 100)
                                            ]
                                            ()

                                    Err problem ->
                                        Expect.fail problem
                            )
            ]
        , describe "the filter bar"
            [ test "with a server that does not count, rows that came show no count, not counting" <|
                \_ ->
                    started
                        |> first
                            (\request ->
                                (answer request (Ok { rows = rowsFor request, total = Nothing }) started.state).state
                                    |> ServerList.viewFilterBar identity [ FilterBar.fields fields ]
                                    |> Query.fromHtml
                                    |> Query.hasNot [ Selector.containing [ Selector.text "Counting" ] ]
                            )
            , test "while the first block comes it is counting" <|
                \_ ->
                    started.state
                        |> ServerList.viewFilterBar identity [ FilterBar.fields fields ]
                        |> Query.fromHtml
                        |> Query.has [ Selector.containing [ Selector.text "Counting" ] ]
            , test "its Try again asks for the failed block again" <|
                \_ ->
                    started
                        |> first
                            (\request ->
                                let
                                    failed =
                                        (answer request (Err (Remote.problem Remote.server)) started.state).state
                                in
                                case sent ( "Try again", Click ) [ Selector.id "events-filters-count-retry" ] failed of
                                    Ok msg ->
                                        let
                                            retried =
                                                ServerList.update msg failed
                                        in
                                        Expect.all
                                            [ \_ -> List.map .offset retried.requests |> Expect.equal [ 0 ]
                                            , \_ -> ServerList.rows retried.state |> Remote.isRefreshing |> Expect.equal True
                                            ]
                                            ()

                                    Err problem ->
                                        Expect.fail problem
                            )
            ]
        , describe "a new query"
            [ test "a new rule starts over from the first block, with the rule" <|
                \_ ->
                    ServerList.setRule failing loaded
                        |> first (\request -> Expect.equal ( request.offset, request.rule ) ( 0, failing ))
            , test "a new rule after scrolling far down asks only for the first rows" <|
                \_ ->
                    case scrolledTo 180000 loaded of
                        Ok msg ->
                            let
                                down =
                                    (ServerList.update msg loaded).state

                                ruled =
                                    ServerList.setRule failing down
                            in
                            case ruled.requests of
                                [ request ] ->
                                    Expect.equal ( request.offset, (answer request (full request) ruled.state).requests )
                                        ( 0, [] )

                                other ->
                                    Expect.fail ("one request for the first rows was expected, not " ++ String.fromInt (List.length other))

                        Err problem ->
                            Expect.fail problem
            , test "an answer for the rule before is dropped" <|
                \_ ->
                    started
                        |> first
                            (\old ->
                                let
                                    ruled =
                                        ServerList.setRule failing started.state
                                in
                                (answer old (full old) ruled.state).state
                                    |> ServerList.total
                                    |> Expect.equal Nothing
                            )
            , test "a new sort starts over from the first block, with the sort" <|
                \_ ->
                    let
                        sorted =
                            [ ( Table.columnId "kind", Table.Descending ) ]
                    in
                    ServerList.mapTable (Table.setSort sorted) loaded
                        |> first (\request -> Expect.equal ( request.offset, request.query.sort ) ( 0, sorted ))
            , test "after a new rule the filter bar is counting again, with the count before dimmed" <|
                \_ ->
                    (ServerList.setRule failing loaded).state
                        |> ServerList.rows
                        |> Remote.isRefreshing
                        |> Expect.equal True
            ]
        , describe "selection"
            [ test "select all is every matching row, with the query and the rule" <|
                \_ ->
                    let
                        ruled =
                            ServerList.setRule failing loaded

                        withRows =
                            case ruled.requests of
                                request :: _ ->
                                    (answer request (full request) ruled.state).state

                                [] ->
                                    ruled.state
                    in
                    case sent ( "select all", Check True ) [ Selector.id "events-select-page" ] withRows of
                        Ok msg ->
                            ServerList.target Ids.string (ServerList.update msg withRows).state
                                |> Expect.equal
                                    (Just
                                        (ServerList.Matching
                                            { query = ServerList.query withRows, rule = failing, except = [] }
                                        )
                                    )

                        Err problem ->
                            Expect.fail problem
            ]
        ]
