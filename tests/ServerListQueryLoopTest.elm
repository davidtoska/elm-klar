module ServerListQueryLoopTest exposing (suite)

{-| The list in the address without a loop: an application writes `toQueryString` after
every step that asks, and the address comes back (`Browser.application`, `AppShell`) into
`fromQueryString`. The address of the last step of `fromQueryString` asks for nothing,
before the first answer too, while an address that says something else still asks, and
the comparison is of what the address means (order, encoding, defaults), not its text.
-}

import Expect
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList exposing (Step)
import Klar.Table as Table
import Test exposing (Test, describe, test)


type alias Order =
    { id : String }


type alias State =
    ServerList.State String Order


{-| Answer every request of a step and give back the state.
-}
answered : Step String Order -> State
answered step =
    List.foldl
        (\request state ->
            (ServerList.update (ServerList.got request (Ok { rows = [ { id = "a" } ], total = Just 100 })) state).state
        )
        step.state
        step.requests


fresh : State
fresh =
    (ServerList.init "orders" []).state


{-| The page size of a new list, as an address writes it.
-}
size : String
size =
    "size=" ++ String.fromInt (ServerList.query fresh).pageSize


{-| What an application does with a step, as the module docs wire it: write its address
when it asked (and only then), and give the address that comes back to
`fromQueryString`. A step that asked for nothing is kept as it is.
-}
echo : Step String Order -> Step String Order
echo step =
    if List.isEmpty step.requests then
        { step | cmd = Cmd.none }

    else
        ServerList.fromQueryString (ServerList.toQueryString step.state) step.state


views : List SavedView
views =
    [ SavedViews.savedView "Open" (Rule.is "status" "open") |> SavedViews.asDefault
    , SavedViews.savedView "Paid" (Rule.is "status" "paid")
    ]


activeName : State -> Maybe String
activeName state =
    ServerList.activeView state |> Maybe.map .name


requestCount : Step String Order -> Int
requestCount step =
    List.length step.requests


suite : Test
suite =
    describe "ServerList.fromQueryString and the address it wrote"
        [ test "init, then the address of the list, asks once" <|
            \_ ->
                requestCount (ServerList.fromQueryString (ServerList.toQueryString fresh) fresh)
                    |> Expect.equal 1
        , test "the address written after that step asks for nothing before the answer" <|
            \_ ->
                ServerList.fromQueryString size fresh
                    |> echo
                    |> .requests
                    |> Expect.equal []
        , test "the address written after that step asks for nothing after the answer" <|
            \_ ->
                let
                    first =
                        ServerList.fromQueryString size fresh

                    shown =
                        answered first
                in
                ServerList.fromQueryString (ServerList.toQueryString first.state) shown
                    |> .requests
                    |> Expect.equal []
        , test "writing and reading the address again and again asks once in all" <|
            \_ ->
                let
                    first =
                        ServerList.fromQueryString size fresh

                    steps =
                        List.foldl (\_ chain -> echo (Maybe.withDefault first (List.head chain)) :: chain) [ first ] (List.range 1 5)
                in
                List.sum (List.map requestCount steps)
                    |> Expect.equal 1
        , test "the step of init followed, its address asks once more, then the loop ends" <|
            \_ ->
                let
                    again =
                        echo (ServerList.init "orders" [])
                in
                ( requestCount again, requestCount (echo again) )
                    |> Expect.equal ( 1, 0 )
        , test "a different address still asks, before the answer" <|
            \_ ->
                case (ServerList.fromQueryString ("search=fjord&" ++ size) (ServerList.fromQueryString size fresh).state).requests of
                    [ request ] ->
                        Expect.equal request.query.search "fjord"

                    other ->
                        Expect.fail ("expected one request, got " ++ String.fromInt (List.length other))
        , test "a different address still asks, after the answer" <|
            \_ ->
                ServerList.fromQueryString "page=3" (answered (ServerList.fromQueryString size fresh))
                    |> .requests
                    |> List.map (.query >> .page)
                    |> Expect.equal [ 3 ]
        , test "parameter order, percent-encoding and default values do not count" <|
            \_ ->
                let
                    first =
                        ServerList.fromQueryString ("search=fjord%20foods&page=1&" ++ size) fresh
                in
                [ size ++ "&search=fjord+foods"
                , "search=fjord%20foods"
                , "page=1&search=%66jord%20foods&" ++ size
                ]
                    |> List.map (\address -> requestCount (ServerList.fromQueryString address first.state))
                    |> Expect.equal [ 0, 0, 0 ]
        , test "another step asked since: its address asks once, then nothing" <|
            \_ ->
                let
                    ruled =
                        ServerList.setRule (Rule.allOf [ Rule.is "status" "open" ])
                            (ServerList.fromQueryString size fresh).state

                    again =
                        echo ruled
                in
                ( requestCount ruled, requestCount again, requestCount (echo again) )
                    |> Expect.equal ( 1, 1, 0 )
        , test "setRule before the first answer still always asks" <|
            \_ ->
                let
                    first =
                        ServerList.fromQueryString size fresh
                in
                ServerList.setRule (ServerList.rule first.state) first.state
                    |> requestCount
                    |> Expect.equal 1
        , test "a rule in the address: written, read back, asks for nothing" <|
            \_ ->
                let
                    ruled =
                        answered (ServerList.setRule (Rule.allOf [ Rule.is "status" "open" ]) (answered (ServerList.init "orders" [])))

                    first =
                        ServerList.fromQueryString (ServerList.toQueryString ruled) fresh
                in
                ( requestCount first, requestCount (echo first) )
                    |> Expect.equal ( 1, 0 )
        , test "an empty rule that is not the empty group: its address asks for nothing" <|
            \_ ->
                let
                    emptied =
                        answered (ServerList.setRule (Rule.anyOf []) (answered (ServerList.init "orders" [])))
                in
                ServerList.fromQueryString (ServerList.toQueryString emptied) emptied
                    |> requestCount
                    |> Expect.equal 0
        , pageSizeTests
        , paramTests
        , viewTests
        , droppedTests
        , otherStepTests
        , test "a list that scrolls: the written address asks for nothing" <|
            \_ ->
                let
                    first =
                        ServerList.fromQueryString "search=fjord" (ServerList.initScrolling "events" []).state
                in
                ( List.isEmpty first.requests, requestCount (echo first) )
                    |> Expect.equal ( False, 0 )
        , test "an address that asked nothing keeps the rows loading, as before" <|
            \_ ->
                ServerList.fromQueryString size fresh
                    |> echo
                    |> .state
                    |> ServerList.rows
                    |> Remote.toMaybe
                    |> Expect.equal Nothing
        ]


pageSizeTests : Test
pageSizeTests =
    describe "the page size"
        [ test "a new size asks with it, and its address asks for nothing" <|
            \_ ->
                let
                    first =
                        ServerList.fromQueryString "size=50" fresh
                in
                ( List.map (.query >> .pageSize) first.requests, requestCount (echo first) )
                    |> Expect.equal ( [ 50 ], 0 )
        , test "an address without a size keeps the size the list has and asks for nothing" <|
            \_ ->
                ServerList.fromQueryString "page=1" (ServerList.fromQueryString "size=50" fresh).state
                    |> .requests
                    |> Expect.equal []
        , test "another size still asks" <|
            \_ ->
                ServerList.fromQueryString "size=10" (ServerList.fromQueryString "size=50" fresh).state
                    |> .requests
                    |> List.map (.query >> .pageSize)
                    |> Expect.equal [ 10 ]
        , test "a size set with mapTable, then its address, asks once more and then nothing" <|
            \_ ->
                let
                    sized =
                        ServerList.mapTable (Table.setPageSize 50) (ServerList.fromQueryString size fresh).state

                    again =
                        echo sized
                in
                ( requestCount sized, requestCount again, requestCount (echo again) )
                    |> Expect.equal ( 1, 1, 0 )
        ]


paramTests : Test
paramTests =
    let
        declared =
            ServerList.setParamNames [ "status", "tab" ] fresh

        first =
            ServerList.fromQueryString ("status=open&tab=mine&" ++ size) declared
    in
    describe "the page's own parameters"
        [ test "an address with them asks once, carrying them" <|
            \_ ->
                List.map .params first.requests
                    |> Expect.equal [ [ ( "status", "open" ), ( "tab", "mine" ) ] ]
        , test "their written address asks for nothing" <|
            \_ ->
                requestCount (echo first)
                    |> Expect.equal 0
        , test "in another order, or with names that are not declared, they ask for nothing" <|
            \_ ->
                [ "tab=mine&" ++ size ++ "&status=open"
                , size ++ "&status=open&utm_source=x&tab=mine&order=42"
                ]
                    |> List.map (\address -> requestCount (ServerList.fromQueryString address first.state))
                    |> Expect.equal [ 0, 0 ]
        , test "another value still asks" <|
            \_ ->
                ServerList.fromQueryString ("status=paid&tab=mine&" ++ size) first.state
                    |> .requests
                    |> List.map .params
                    |> Expect.equal [ [ ( "status", "paid" ), ( "tab", "mine" ) ] ]
        , test "a parameter taken away still asks" <|
            \_ ->
                ServerList.fromQueryString ("tab=mine&" ++ size) first.state
                    |> .requests
                    |> List.map .params
                    |> Expect.equal [ [ ( "tab", "mine" ) ] ]
        ]


{-| Saved views that come from the backend after the list was made, while the address
goes back and forth.
-}
viewTests : Test
viewTests =
    describe "saved views that come later"
        [ test "init, its address read back, then the default view is applied when the views come" <|
            \_ ->
                let
                    settled =
                        echo (echo (ServerList.init "orders" []))

                    arrived =
                        ServerList.setViews views settled.state
                in
                ( activeName arrived.state, requestCount arrived )
                    |> Expect.equal ( Just "Open", 1 )
        , test "a view=Paid link before the views came is written back with its name" <|
            \_ ->
                ServerList.toQueryString (ServerList.fromQueryString "view=Paid" fresh).state
                    |> String.startsWith "view=Paid&"
                    |> Expect.equal True
        , test "a view=Paid link before the views came, its address read back, is applied when they come" <|
            \_ ->
                let
                    first =
                        ServerList.fromQueryString "view=Paid" fresh

                    settled =
                        echo first

                    arrived =
                        ServerList.setViews views settled.state
                in
                ( ( requestCount first, requestCount settled )
                , ( activeName arrived.state, requestCount arrived, ServerList.rule arrived.state |> Rule.isEmpty )
                )
                    |> Expect.equal ( ( 1, 0 ), ( Just "Paid", 1, False ) )
        , test "a view with filters of its own before the views came stays marked, with its filters" <|
            \_ ->
                let
                    arrived =
                        ServerList.fromQueryString ("view=Paid&search=fjord&" ++ size) fresh
                            |> echo
                            |> .state
                            |> ServerList.setViews views
                in
                ( activeName arrived.state, (ServerList.query arrived.state).search, Rule.isEmpty (ServerList.rule arrived.state) )
                    |> Expect.equal ( Just "Paid", "fjord", True )
        , test "an address without the waiting view replaces it, and no default view is applied" <|
            \_ ->
                let
                    arrived =
                        (ServerList.fromQueryString "view=Paid" fresh).state
                            |> ServerList.fromQueryString ("search=fjord&" ++ size)
                            |> .state
                            |> ServerList.setViews views
                in
                ( activeName arrived.state, (ServerList.query arrived.state).search, Rule.isEmpty (ServerList.rule arrived.state) )
                    |> Expect.equal ( Nothing, "fjord", True )
        , test "views that came with init: the address of the default view asks once more, then nothing" <|
            \_ ->
                let
                    again =
                        echo (ServerList.init "orders" views)
                in
                ( ( activeName again.state, requestCount again ), requestCount (echo again) )
                    |> Expect.equal ( ( Just "Open", 1 ), 0 )
        ]


{-| A step of `fromQueryString` whose requests were dropped (a list that may not ask yet).
-}
droppedTests : Test
droppedTests =
    let
        address =
            "search=fjord&" ++ size

        dropped =
            (ServerList.fromQueryString address fresh).state
    in
    describe "a step that was not followed"
        [ test "the same address asks for nothing once, then asks" <|
            \_ ->
                let
                    skipped =
                        ServerList.fromQueryString address dropped
                in
                ( requestCount skipped, requestCount (ServerList.fromQueryString address skipped.state) )
                    |> Expect.equal ( 0, 1 )
        , test "refresh asks" <|
            \_ ->
                ServerList.refresh dropped
                    |> .requests
                    |> List.map (.query >> .search)
                    |> Expect.equal [ "fjord" ]
        , test "another address asks" <|
            \_ ->
                ServerList.fromQueryString ("search=fjord&page=2&" ++ size) dropped
                    |> requestCount
                    |> Expect.equal 1
        ]


{-| The other changes before the list has run a message keep asking every time.
-}
otherStepTests : Test
otherStepTests =
    let
        made =
            ServerList.init "orders" views
    in
    describe "other changes before the first answer"
        [ test "applyView always asks, and its address asks once more, then nothing" <|
            \_ ->
                let
                    applied =
                        ServerList.applyView "Paid" made.state

                    again =
                        echo applied
                in
                ( requestCount applied, requestCount again, requestCount (echo again) )
                    |> Expect.equal ( 1, 1, 0 )
        , test "applyView of the view that is already active still asks" <|
            \_ ->
                ServerList.applyView "Open" made.state
                    |> requestCount
                    |> Expect.equal 1
        , test "applyView after the address of fromQueryString still asks" <|
            \_ ->
                let
                    read =
                        ServerList.fromQueryString (ServerList.toQueryString made.state) made.state
                in
                ServerList.applyView "Open" read.state
                    |> requestCount
                    |> Expect.equal 1
        , test "setParams always asks, the same parameters too, and its address asks once more, then nothing" <|
            \_ ->
                let
                    set =
                        ServerList.setParams [ ( "status", "open" ) ] (ServerList.setParamNames [ "status" ] fresh)

                    again =
                        echo set
                in
                ( ( requestCount set, requestCount (ServerList.setParams [ ( "status", "open" ) ] set.state) )
                , ( requestCount again, requestCount (echo again) )
                )
                    |> Expect.equal ( ( 1, 1 ), ( 1, 0 ) )
        ]
