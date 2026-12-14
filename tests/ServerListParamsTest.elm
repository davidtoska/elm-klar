module ServerListParamsTest exposing (suite)

{-| The page's own filters as plain parameters (`ServerList.setParamNames` and
`setParams`): they ride in the request and the address, a change asks once from page 1
and drops the answer to the request before it, the same parameters ask for nothing, and
a parameter that the page did not declare is ignored.
-}

import Expect
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList exposing (Step)
import Klar.Table as Table
import Test exposing (Test, describe, test)


type alias Invoice =
    { id : String }


type alias State =
    ServerList.State String Invoice


answer : String -> Result Remote.Problem (ServerList.Answer Invoice)
answer id =
    Ok { rows = [ { id = id } ], total = Just 100 }


{-| Answer every request of a step and give back the state.
-}
answered : Step String Invoice -> State
answered step =
    answeredWith (answer "a") step


answeredWith : Result Remote.Problem (ServerList.Answer Invoice) -> Step String Invoice -> State
answeredWith result step =
    List.foldl
        (\request state -> (ServerList.update (ServerList.got request result) state).state)
        step.state
        step.requests


names : List String
names =
    [ "status", "overdue", "kind", "a", "b", "level", "customer", "tab" ]


declared : State -> State
declared =
    ServerList.setParamNames names


loaded : State
loaded =
    answered (ServerList.refresh (declared (ServerList.init "invoices" []).state))


onPage3 : State
onPage3 =
    answered (ServerList.mapTable (Table.setPage 3) loaded)


withStatus : State
withStatus =
    answered (ServerList.setParams [ ( "status", "issued" ) ] onPage3)


rowIds : State -> List String
rowIds state =
    Remote.toMaybe (ServerList.rows state) |> Maybe.withDefault [] |> List.map .id


suite : Test
suite =
    describe "ServerList.setParams"
        [ test "new parameters ask once, from page 1, and the request carries them" <|
            \_ ->
                case (ServerList.setParams [ ( "status", "issued" ), ( "overdue", "true" ) ] onPage3).requests of
                    [ request ] ->
                        Expect.equal ( request.query.page, request.params )
                            ( 1, [ ( "overdue", "true" ), ( "status", "issued" ) ] )

                    other ->
                        Expect.fail ("expected one request, got " ++ String.fromInt (List.length other))
        , test "the same parameters ask for nothing" <|
            \_ ->
                (ServerList.setParams [ ( "status", "issued" ) ] withStatus).requests
                    |> Expect.equal []
        , test "empty values and names that were not declared are left out" <|
            \_ ->
                ServerList.params (ServerList.setParams [ ( "status", "" ), ( "page", "4" ), ( "kind", "credit" ), ( "utm_source", "x" ) ] loaded).state
                    |> Expect.equal [ ( "kind", "credit" ) ]
        , test "the list's own names cannot be declared" <|
            \_ ->
                ServerList.params (ServerList.setParams [ ( "page", "4" ) ] (ServerList.setParamNames [ "page" ] loaded)).state
                    |> Expect.equal []
        , test "without declared names setParams keeps nothing" <|
            \_ ->
                (ServerList.setParams [ ( "status", "issued" ) ] (answered (ServerList.init "invoices" []))).requests
                    |> Expect.equal []
        , test "the pairs are sorted, several values of a name kept, each pair once" <|
            \_ ->
                ServerList.params (ServerList.setParams [ ( "b", "1" ), ( "a", "2" ), ( "a", "2" ), ( "a", "1" ) ] loaded).state
                    |> Expect.equal [ ( "a", "1" ), ( "a", "2" ), ( "b", "1" ) ]
        , test "taking them away asks again" <|
            \_ ->
                (ServerList.setParams [] withStatus).requests
                    |> List.map .params
                    |> Expect.equal [ [] ]
        , test "the answer to the request before a change is dropped" <|
            \_ ->
                let
                    first =
                        ServerList.setParams [ ( "status", "draft" ) ] loaded

                    second =
                        ServerList.setParams [ ( "status", "paid" ) ] first.state

                    late =
                        List.foldl
                            (\request state -> (ServerList.update (ServerList.got request (answer "late")) state).state)
                            second.state
                            first.requests
                in
                rowIds late |> Expect.equal [ "a" ]
        , test "a list made with init asks with them" <|
            \_ ->
                (ServerList.setParams [ ( "status", "issued" ) ] (declared (ServerList.init "invoices" []).state)).requests
                    |> List.map .params
                    |> Expect.equal [ [ ( "status", "issued" ) ] ]
        , test "clearFilters leaves them: they are the page's scope, not filters" <|
            \_ ->
                ServerList.params (ServerList.clearFilters withStatus).state
                    |> Expect.equal [ ( "status", "issued" ) ]
        , test "clearFilters with a rule asks with them" <|
            \_ ->
                (ServerList.clearFilters (answered (ServerList.setRule (Rule.allOf [ Rule.is "customer" "c1" ]) withStatus))).requests
                    |> List.map .params
                    |> Expect.equal [ [ ( "status", "issued" ) ] ]
        , test "setParams [] takes them away and asks" <|
            \_ ->
                (ServerList.setParams [] withStatus).requests
                    |> List.map .params
                    |> Expect.equal [ [] ]
        , test "a list that scrolls sends them with every block" <|
            \_ ->
                (ServerList.setParams [ ( "level", "error" ) ] (declared (ServerList.initScrolling "events" []).state)).requests
                    |> List.map .params
                    |> (\sent -> not (List.isEmpty sent) && List.all (\given -> given == [ ( "level", "error" ) ]) sent)
                    |> Expect.equal True
        , test "an end learned for other parameters is not kept" <|
            \_ ->
                let
                    -- page 3 of pages of 2, a short last page: 5 rows in all
                    ended =
                        answeredWith (Ok { rows = [ { id = "e" } ], total = Nothing })
                            (ServerList.mapTable (Table.setPageSize 2 >> Table.setPage 3) loaded)

                    full =
                        Ok { rows = [ { id = "x" }, { id = "y" } ], total = Nothing }
                in
                ( ServerList.total (answeredWith full (ServerList.mapTable (Table.setPage 1) ended))
                , ServerList.total (answeredWith full (ServerList.setParams [ ( "status", "paid" ) ] ended))
                )
                    |> Expect.equal ( Just 5, Nothing )
        , describe "in the address"
            [ test "toQueryString writes them last, percent-encoded" <|
                \_ ->
                    ServerList.toQueryString (answered (ServerList.setParams [ ( "customer", "Fjord & Co" ) ] loaded))
                        |> Expect.equal (ServerList.toQueryString loaded ++ "&customer=Fjord%20%26%20Co")
            , test "fromQueryString reads them back" <|
                \_ ->
                    ServerList.params (ServerList.fromQueryString (ServerList.toQueryString withStatus) loaded).state
                        |> Expect.equal [ ( "status", "issued" ) ]
            , test "an address with other parameters asks once with them" <|
                \_ ->
                    (ServerList.fromQueryString (ServerList.toQueryString withStatus) loaded).requests
                        |> List.map .params
                        |> Expect.equal [ [ ( "status", "issued" ) ] ]
            , test "the address the list wrote asks for nothing" <|
                \_ ->
                    (ServerList.fromQueryString (ServerList.toQueryString withStatus) withStatus).requests
                        |> Expect.equal []
            , test "a parameter that was not declared is ignored" <|
                \_ ->
                    let
                        step =
                            ServerList.fromQueryString (ServerList.toQueryString loaded ++ "&utm_source=x&order=42") loaded
                    in
                    ( ServerList.params step.state, step.requests )
                        |> Expect.equal ( [], [] )
            , test "a list that declared nothing ignores the page's parameters and does not write them" <|
                \_ ->
                    let
                        plain =
                            answered (ServerList.init "invoices" [])

                        step =
                            ServerList.fromQueryString (ServerList.toQueryString plain ++ "&status=issued") plain
                    in
                    ( step.requests, ServerList.toQueryString step.state )
                        |> Expect.equal ( [], ServerList.toQueryString plain )
            , test "several values of one name are read" <|
                \_ ->
                    ServerList.params (ServerList.fromQueryString "size=25&status=paid&status=draft" loaded).state
                        |> Expect.equal [ ( "status", "draft" ), ( "status", "paid" ) ]
            , test "a + in a value is a space" <|
                \_ ->
                    ServerList.params (ServerList.fromQueryString "size=25&customer=Fjord+Foods" loaded).state
                        |> Expect.equal [ ( "customer", "Fjord Foods" ) ]
            , test "an address with only the page's parameters sets them and asks" <|
                \_ ->
                    (ServerList.fromQueryString "status=paid" loaded).requests
                        |> List.map .params
                        |> Expect.equal [ [ ( "status", "paid" ) ] ]
            , test "an address with a view and parameters applies the view and sets them" <|
                \_ ->
                    let
                        withViews =
                            answered (ServerList.refresh (declared (ServerList.init "invoices" [ SavedViews.savedView "Open" (Rule.is "status" "open") ]).state))

                        step =
                            ServerList.fromQueryString "view=Open&tab=mine" withViews
                    in
                    ( ServerList.params step.state, Maybe.map .name (ServerList.activeView step.state), List.length step.requests )
                        |> Expect.equal ( [ ( "tab", "mine" ) ], Just "Open", 1 )
            , test "an address without them takes them away" <|
                \_ ->
                    ServerList.params (ServerList.fromQueryString "size=25" withStatus).state
                        |> Expect.equal []
            ]
        ]
