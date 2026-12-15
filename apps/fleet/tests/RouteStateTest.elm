module RouteStateTest exposing (suite)

import Expect
import Klar.Locale as Locale
import Klar.StateMachine as Machine
import RouteState
import Test exposing (Test, describe, test)


{-| What a move leads to, for a person who may make the moves `can` says.
-}
goes : String -> String -> (String -> Bool) -> Maybe String
goes from to can =
    RouteState.machine Locale.en from can
        |> Machine.transition to
        |> Maybe.map .current


everything : String -> Bool
everything _ =
    True


nothing : String -> Bool
nothing _ =
    False


{-| A driver holds `route.execute` only.
-}
driver : String -> Bool
driver to =
    RouteState.permission to == "route.execute"


suite : Test
suite =
    describe "RouteState.machine"
        [ test "a dispatcher walks a route from draft to completed" <|
            \_ ->
                [ goes "draft" "published" everything
                , goes "published" "loading" everything
                , goes "loading" "out" everything
                , goes "out" "completed" everything
                ]
                    |> Expect.equal [ Just "published", Just "loading", Just "out", Just "completed" ]
        , test "a published route may go back to draft or be cancelled, a loading one may not" <|
            \_ ->
                [ goes "published" "draft" everything, goes "published" "cancelled" everything, goes "loading" "cancelled" everything ]
                    |> Expect.equal [ Just "draft", Just "cancelled", Nothing ]
        , test "no move skips a state" <|
            \_ ->
                [ goes "draft" "loading" everything, goes "draft" "out" everything, goes "published" "completed" everything, goes "completed" "draft" everything ]
                    |> Expect.equal [ Nothing, Nothing, Nothing, Nothing ]
        , test "a person with no permission has no move at all" <|
            \_ ->
                [ "draft", "published", "loading", "out" ]
                    |> List.map (\status -> List.length (RouteState.machine Locale.en status nothing).transitions)
                    |> Expect.equal [ 0, 0, 0, 0 ]
        , test "a driver may send a route out and complete it, and do nothing else" <|
            \_ ->
                [ goes "loading" "out" driver, goes "out" "completed" driver, goes "published" "loading" driver, goes "draft" "published" driver ]
                    |> Expect.equal [ Just "out", Just "completed", Nothing, Nothing ]
        , test "starting and completing need route.execute, the rest route.dispatch" <|
            \_ ->
                List.map RouteState.permission RouteState.statuses
                    |> Expect.equal [ "route.dispatch", "route.dispatch", "route.dispatch", "route.execute", "route.execute", "route.dispatch" ]
        , test "every state is drawn and the current one is the route's status" <|
            \_ ->
                let
                    machine =
                        RouteState.machine Locale.nb "out" everything
                in
                Expect.equal ( List.length machine.states, machine.current ) ( 6, "out" )
        , test "the labels follow the language" <|
            \_ ->
                [ Locale.en, Locale.nb ]
                    |> List.map (\locale -> (RouteState.machine locale "draft" everything).transitions |> List.map .label |> List.head)
                    |> Expect.equal [ Just "Publish", Just "Publiser" ]
        ]
