module ServerListDeferredTest exposing (suite)

{-| A `Klar.ServerList` made before it may ask (before sign-in): the state of `init` is
kept, its requests are dropped, and `refresh` makes the first request later. And a 401
that reaches `got` is a failure like any other: the application looks at it first.
-}

import Expect exposing (Expectation)
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList exposing (Request, Step)
import Test exposing (Test, describe, test)


type alias Order =
    { id : String
    , status : String
    }


type alias State =
    ServerList.State String Order


open : Rule.Rule
open =
    Rule.allOf [ Rule.is "status" "open" ]


views : List SavedViews.SavedView
views =
    [ SavedViews.savedView "Open" open |> SavedViews.asDefault ]


rows : List Order
rows =
    [ { id = "a", status = "open" } ]


{-| The state of `init`, its requests dropped.
-}
waiting : State
waiting =
    (ServerList.init "orders" views).state


asked : (Request -> Expectation) -> Step String Order -> Expectation
asked check step =
    case step.requests of
        [ request ] ->
            check request

        _ ->
            Expect.fail ("one request was expected, the step has " ++ String.fromInt (List.length step.requests))


answer : Request -> Result Remote.Problem (ServerList.Answer Order) -> State -> State
answer request result state =
    (ServerList.update (ServerList.got request result) state).state


suite : Test
suite =
    describe "Klar.ServerList before it may ask"
        [ test "the state of init is loading and shows no rows" <|
            \_ ->
                Expect.equal (ServerList.rows waiting) Loading
        , test "refresh makes the first request, with the default view and page 1" <|
            \_ ->
                ServerList.refresh waiting
                    |> asked
                        (\request ->
                            Expect.equal ( request.rule, request.query.page, request.offset ) ( open, 1, 0 )
                        )
        , test "the answer to that request is shown" <|
            \_ ->
                let
                    step =
                        ServerList.refresh waiting
                in
                step
                    |> asked
                        (\request ->
                            answer request (Ok { rows = rows, total = Just 1 }) step.state
                                |> ServerList.rows
                                |> Remote.toMaybe
                                |> Expect.equal (Just rows)
                        )
        , test "an answer to the dropped request of init is dropped" <|
            \_ ->
                let
                    made =
                        ServerList.init "orders" views

                    step =
                        ServerList.refresh made.state
                in
                made
                    |> asked
                        (\dropped ->
                            answer dropped (Ok { rows = rows, total = Just 1 }) step.state
                                |> ServerList.rows
                                |> Expect.equal Loading
                        )
        , test "fromQueryString on the waiting state asks too" <|
            \_ ->
                ServerList.fromQueryString "search=fjord" waiting
                    |> asked (\request -> Expect.equal request.query.search "fjord")
        , test "a list that scrolls asks for its first block on refresh" <|
            \_ ->
                let
                    scrolling : State
                    scrolling =
                        (ServerList.initScrolling "events" []).state

                    step =
                        ServerList.refresh scrolling
                in
                step
                    |> asked
                        (\request ->
                            Expect.all
                                [ \_ -> Expect.equal ( request.offset, request.limit ) ( 0, 100 )
                                , \_ ->
                                    answer request (Ok { rows = rows, total = Just 1 }) step.state
                                        |> ServerList.rows
                                        |> Remote.toMaybe
                                        |> Expect.equal (Just rows)
                                ]
                                ()
                        )
        , test "in a list that scrolls, an answer to the dropped block of initScrolling is dropped after refresh" <|
            \_ ->
                let
                    made =
                        ServerList.initScrolling "events" []

                    step =
                        ServerList.refresh made.state
                in
                made
                    |> asked
                        (\dropped ->
                            answer dropped (Ok { rows = rows, total = Just 1 }) step.state
                                |> ServerList.rows
                                |> Expect.equal Loading
                        )
        , test "after refresh, setRule with the rule the list has asks for nothing more" <|
            \_ ->
                let
                    step =
                        ServerList.refresh waiting
                in
                ServerList.setRule open step.state
                    |> .requests
                    |> Expect.equal []
        , test "a 401 given to got is shown as a failure: the application checks the kind before" <|
            \_ ->
                let
                    step =
                        ServerList.refresh waiting

                    problem =
                        Remote.problem Remote.unauthorized
                in
                step
                    |> asked
                        (\request ->
                            Expect.all
                                [ \_ -> Expect.equal (Remote.kind problem) Remote.unauthorized
                                , \_ ->
                                    answer request (Err problem) step.state
                                        |> ServerList.rows
                                        |> Remote.isFailed
                                        |> Expect.equal True
                                ]
                                ()
                        )
        ]
