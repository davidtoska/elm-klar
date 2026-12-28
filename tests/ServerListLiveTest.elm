module ServerListLiveTest exposing (suite)

{-| `Klar.ServerList` beyond one answer: rows added at the top (`rowsAdded`,
`showNewRows`, `newRowCount`, `viewNewRows`), the server's totals over all matching rows
(`setTotals`, `totals`), a page parameter that starts a list that scrolls over at the
top, and page parameters that are the page's scope rather than filters (not counted by
the table, not taken away by its reset).
-}

import Dict
import Expect
import Html exposing (Html)
import Html.Attributes
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.ServerList as ServerList exposing (Request, Step)
import Klar.Settings as Settings
import Klar.Table as Table
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Line =
    { id : String }


type alias State =
    ServerList.State String Line


type alias Msg =
    ServerList.Msg Line


{-| A full answer for a request, numbered from its offset.
-}
full : Request -> Result Remote.Problem (ServerList.Answer Line)
full request =
    Ok
        { rows = List.range request.offset (request.offset + request.limit - 1) |> List.map (\i -> { id = "l" ++ String.fromInt i })
        , total = Just 1000000
        }


answered : Step String Line -> State
answered step =
    List.foldl (\request state -> (ServerList.update (ServerList.got request (full request)) state).state)
        step.state
        step.requests


paged : State
paged =
    answered (ServerList.init "lines" [])


onPage2 : State
onPage2 =
    answered (ServerList.mapTable (Table.setPage 2) paged)


scrolling : State
scrolling =
    answered (ServerList.initScrolling "lines" [])


newRows : List ServerList.Attribute -> State -> Html Msg
newRows attributes state =
    ServerList.viewNewRows identity attributes state


norwegian : List ServerList.Attribute
norwegian =
    [ ServerList.settings (Settings.withLocale Locale.nb Settings.default) ]


table : State -> Html Msg
table state =
    ServerList.viewTable identity
        [ Table.columns [ Table.text (Table.columnId "id") "Id" .id [] ]
        , Table.rowId Ids.string .id
        ]
        state


offsets : Step String Line -> List Int
offsets step =
    List.map .offset step.requests


suite : Test
suite =
    describe "ServerList beyond one answer"
        [ describe "rowsAdded in a list with pages"
            [ test "on page 1 it asks for page 1 again" <|
                \_ ->
                    let
                        step =
                            ServerList.rowsAdded 3 paged
                    in
                    ( offsets step, ServerList.newRowCount step.state )
                        |> Expect.equal ( [ 0 ], 0 )
            , test "rows shown in place on page 1 are not announced" <|
                \_ ->
                    newRows [] (ServerList.rowsAdded 3 paged).state
                        |> Query.fromHtml
                        |> Query.find [ Selector.attribute (Html.Attributes.attribute "aria-live" "polite") ]
                        |> Query.hasNot [ Selector.text "new row" ]
            , test "waiting rows are not announced on arrival (a timer says them together)" <|
                \_ ->
                    newRows [] (ServerList.rowsAdded 3 onPage2).state
                        |> Query.fromHtml
                        |> Query.find [ Selector.attribute (Html.Attributes.attribute "aria-live" "polite") ]
                        |> Query.hasNot [ Selector.text "new row" ]
            , test "a fast tail at the top asks once per answer, not once per arrival" <|
                \_ ->
                    let
                        first =
                            ServerList.rowsAdded 1 paged

                        second =
                            ServerList.rowsAdded 1 first.state

                        taken =
                            List.foldl (\request state -> ServerList.update (ServerList.got request (Ok { rows = [ { id = "newest" } ], total = Just 101 })) state.state)
                                second
                                first.requests
                    in
                    ( List.length second.requests
                    , Remote.toMaybe (ServerList.rows taken.state) |> Maybe.map (List.map .id)
                    , List.length taken.requests
                    )
                        |> Expect.equal ( 0, Just [ "newest" ], 1 )
            , test "rows added while the first answer is on its way are asked for after it" <|
                \_ ->
                    let
                        started =
                            ServerList.init "lines" []

                        meanwhile =
                            ServerList.rowsAdded 2 started.state

                        taken =
                            List.foldl (\request state -> ServerList.update (ServerList.got request (full request)) state.state)
                                meanwhile
                                started.requests
                    in
                    ( List.length meanwhile.requests, offsets taken )
                        |> Expect.equal ( 0, [ 0 ] )
            , test "on a later page the next page skips the rows that wait, and the total leaves them out" <|
                \_ ->
                    let
                        size =
                            (ServerList.query onPage2).pageSize

                        next =
                            ServerList.mapTable (Table.setPage 3) (ServerList.rowsAdded 3 onPage2).state
                    in
                    ( offsets next, ServerList.total (answered next) )
                        |> Expect.equal ( [ 2 * size + 3 ], Just 999997 )
            , test "a refresh while rows wait keeps skipping them" <|
                \_ ->
                    let
                        size =
                            (ServerList.query onPage2).pageSize
                    in
                    offsets (ServerList.refresh (ServerList.rowsAdded 3 onPage2).state)
                        |> Expect.equal [ size + 3 ]
            , test "a page asked before more rows came is asked again with them skipped" <|
                \_ ->
                    let
                        size =
                            (ServerList.query onPage2).pageSize

                        asked =
                            ServerList.refresh onPage2

                        arrived =
                            ServerList.rowsAdded 3 asked.state

                        late =
                            List.foldl (\request state -> ServerList.update (ServerList.got request (full request)) state.state)
                                arrived
                                asked.requests
                    in
                    ( offsets late, Remote.isRefreshing (ServerList.rows late.state) )
                        |> Expect.equal ( [ size + 3 ], True )
            , test "on a later page it only counts them, with a button" <|
                \_ ->
                    let
                        step =
                            ServerList.rowsAdded 3 onPage2
                    in
                    ( step.requests, ServerList.newRowCount step.state )
                        |> Expect.equal ( [], 3 )
            , test "the counts add up" <|
                \_ ->
                    ServerList.newRowCount (ServerList.rowsAdded 2 (ServerList.rowsAdded 3 onPage2).state).state
                        |> Expect.equal 5
            , test "the button shows them: page 1 is asked and the count goes" <|
                \_ ->
                    let
                        waiting =
                            (ServerList.rowsAdded 3 onPage2).state
                    in
                    newRows [] waiting
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "button" ]
                        |> Event.simulate Event.click
                        |> Event.toResult
                        |> Result.map (\msg -> ServerList.update msg waiting)
                        |> Result.map (\step -> ( offsets step, ServerList.newRowCount step.state, (ServerList.query step.state).page ))
                        |> Expect.equal (Ok ( [ 0 ], 0, 1 ))
            , test "the button speaks Norwegian" <|
                \_ ->
                    newRows norwegian (ServerList.rowsAdded 3 onPage2).state
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "button" ]
                        |> Query.has [ Selector.text "Vis 3 nye rader" ]
            , test "one row is a row" <|
                \_ ->
                    newRows [] (ServerList.rowsAdded 1 onPage2).state
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "button" ]
                        |> Query.has [ Selector.text "Show 1 new row" ]
            , test "no button while nothing waits" <|
                \_ ->
                    newRows [] paged
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.tag "button" ]
                        |> Query.count (Expect.equal 0)
            , test "a list with no rows yet asks for nothing now and counts nothing" <|
                \_ ->
                    let
                        step =
                            ServerList.rowsAdded 3 (ServerList.init "lines" []).state
                    in
                    ( step.requests, ServerList.newRowCount step.state )
                        |> Expect.equal ( [], 0 )
            , test "a count below 1 changes nothing" <|
                \_ ->
                    ServerList.newRowCount (ServerList.rowsAdded 0 onPage2).state
                        |> Expect.equal 0
            , test "a new query forgets the count" <|
                \_ ->
                    ServerList.newRowCount (ServerList.mapTable (Table.setPage 1) (ServerList.rowsAdded 3 onPage2).state).state
                        |> Expect.equal 0
            ]
        , describe "rowsAdded in a list that scrolls"
            [ test "it counts them and asks for nothing yet (it looks where the scroll area is)" <|
                \_ ->
                    let
                        step =
                            ServerList.rowsAdded 3 scrolling
                    in
                    ( step.requests, ServerList.newRowCount step.state )
                        |> Expect.equal ( [], 3 )
            , test "while they wait, the blocks asked skip them" <|
                \_ ->
                    ServerList.refresh (ServerList.rowsAdded 3 scrolling).state
                        |> offsets
                        |> List.member 3
                        |> Expect.equal True
            , test "an answer to a skipping request is taken, and the count leaves the skipped rows out" <|
                \_ ->
                    let
                        refreshed =
                            ServerList.refresh (ServerList.rowsAdded 3 scrolling).state

                        after =
                            answered refreshed
                    in
                    ( Remote.isRefreshing (ServerList.rows after), ServerList.total after )
                        |> Expect.equal ( False, Just 999997 )
            , test "a block asked before more rows came is asked again with them skipped" <|
                \_ ->
                    let
                        asked =
                            ServerList.refresh scrolling

                        arrived =
                            ServerList.rowsAdded 3 asked.state

                        late =
                            List.foldl (\request state -> ServerList.update (ServerList.got request (full request)) state.state)
                                arrived
                                asked.requests
                    in
                    ( List.map (\request -> request.offset + 3) asked.requests, offsets late, ServerList.total late.state )
                        |> (\( wanted, got, count ) -> ( List.all (\offset -> List.member offset got) wanted, count ))
                        |> Expect.equal ( True, ServerList.total scrolling )
            , test "rows added while the first blocks are on their way are asked for after them" <|
                \_ ->
                    let
                        started =
                            ServerList.initScrolling "lines" []

                        meanwhile =
                            ServerList.rowsAdded 2 started.state

                        taken =
                            List.foldl (\request state -> ServerList.update (ServerList.got request (full request)) state.state)
                                meanwhile
                                started.requests
                    in
                    ( List.length meanwhile.requests, List.member 0 (offsets taken) )
                        |> Expect.equal ( 0, True )
            , test "showNewRows starts over at the top without skipping" <|
                \_ ->
                    let
                        step =
                            ServerList.showNewRows (ServerList.rowsAdded 3 scrolling).state
                    in
                    ( List.member 0 (offsets step), List.member 3 (offsets step), ServerList.newRowCount step.state )
                        |> Expect.equal ( True, False, 0 )
            ]
        , describe "a page parameter in a list that scrolls"
            [ test "a new time range starts over from the first rows, with the range" <|
                \_ ->
                    let
                        step =
                            ServerList.setParams [ ( "range", "1h" ) ] (ServerList.setParamNames [ "range" ] scrolling)
                    in
                    ( List.member 0 (offsets step), List.map .params step.requests |> List.all ((==) [ ( "range", "1h" ) ]) )
                        |> Expect.equal ( True, True )
            , test "an answer for the range before is dropped" <|
                \_ ->
                    let
                        ranged =
                            ServerList.setParamNames [ "range" ] scrolling

                        first =
                            ServerList.setParams [ ( "range", "1h" ) ] ranged

                        second =
                            ServerList.setParams [ ( "range", "24h" ) ] first.state

                        late =
                            List.foldl (\request state -> (ServerList.update (ServerList.got request (full request)) state).state)
                                second.state
                                first.requests
                    in
                    Remote.isRefreshing (ServerList.rows late)
                        |> Expect.equal True
            ]
        , describe "totals"
            [ test "empty before any" <|
                \_ ->
                    ServerList.totals paged |> Expect.equal Dict.empty
            , test "the totals of the latest request are kept" <|
                \_ ->
                    let
                        step =
                            ServerList.mapTable (Table.setPage 2) paged
                    in
                    case step.requests of
                        [ request ] ->
                            ServerList.totals (ServerList.setTotals request (Dict.fromList [ ( "amount", "12.50" ) ]) step.state)
                                |> Expect.equal (Dict.fromList [ ( "amount", "12.50" ) ])

                        _ ->
                            Expect.fail "expected one request"
            , test "the totals of an older request are ignored" <|
                \_ ->
                    let
                        first =
                            ServerList.mapTable (Table.setPage 2) paged

                        second =
                            ServerList.mapTable (Table.setPage 3) first.state
                    in
                    List.foldl (\request state -> ServerList.setTotals request (Dict.fromList [ ( "amount", "1" ) ]) state) second.state first.requests
                        |> ServerList.totals
                        |> Expect.equal Dict.empty
            , test "they stay while a later query is asked, and a page answer does not take them" <|
                \_ ->
                    let
                        step =
                            ServerList.mapTable (Table.setPage 2) paged

                        withTotals =
                            List.foldl (\request state -> ServerList.setTotals request (Dict.fromList [ ( "amount", "9" ) ]) state) step.state step.requests
                    in
                    ServerList.totals (answered (ServerList.mapTable (Table.setPage 3) (answered { step | state = withTotals })))
                        |> Expect.equal (Dict.fromList [ ( "amount", "9" ) ])
            , test "a list that scrolls takes them from a block" <|
                \_ ->
                    let
                        step =
                            ServerList.refresh scrolling
                    in
                    List.foldl (\request state -> ServerList.setTotals request (Dict.fromList [ ( "bytes", "4 GB" ) ]) state) step.state step.requests
                        |> ServerList.totals
                        |> Expect.equal (Dict.fromList [ ( "bytes", "4 GB" ) ])
            , test "a footer shows them" <|
                \_ ->
                    let
                        step =
                            ServerList.refresh paged

                        withTotals =
                            List.foldl (\request state -> ServerList.setTotals request (Dict.fromList [ ( "id", "1 000 lines" ) ]) state) step.state step.requests
                                |> (\state -> answered { step | state = state })
                    in
                    ServerList.viewTable identity
                        [ Table.columns
                            [ Table.text (Table.columnId "id") "Id" .id [ Table.footer (\_ -> Dict.get "id" (ServerList.totals withTotals) |> Maybe.withDefault "") ] ]
                        , Table.rowId Ids.string .id
                        ]
                        withTotals
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "tfoot" ]
                        |> Query.has [ Selector.text "1 000 lines" ]
            ]
        , describe "page parameters are the page's scope, not filters"
            [ test "an empty tab is not \"no matches\", and offers no reset" <|
                \_ ->
                    let
                        tabbed =
                            ServerList.setParams [ ( "tab", "archived" ) ] (ServerList.setParamNames [ "tab" ] paged)

                        empty =
                            List.foldl (\request state -> (ServerList.update (ServerList.got request (Ok { rows = [], total = Just 0 })) state).state)
                                tabbed.state
                                tabbed.requests
                    in
                    table empty
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.hasNot [ Selector.text "No matches" ]
                            , Query.hasNot [ Selector.text "Reset filters" ]
                            ]
            ]
        ]
