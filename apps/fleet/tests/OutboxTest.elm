module OutboxTest exposing (suite)

import Api.Problem exposing (Change)
import Copy.Problem as Words
import Expect
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Outbox
import Test exposing (Test, describe, test)


item : Int -> String -> Outbox.Item
item id action =
    { stopId = id, orderNumber = "NF-" ++ String.fromInt id, action = action, key = action ++ String.fromInt id, payload = E.null }


suite : Test
suite =
    describe "The recordings that wait for the network"
        [ test "an arrival holds its stop, and only an outcome counts as recorded" <|
            \_ ->
                let
                    model =
                        Outbox.init |> Outbox.add (item 1 "arrive") |> Outbox.add (item 2 "arrive") |> Outbox.add (item 2 "complete")
                in
                Expect.equal ( [ True, True, False ], [ 2 ] )
                    ( List.map (Outbox.holds model) [ 1, 2, 3 ], List.map .stopId (Outbox.waiting model) )
        , test "one recording is on its way at a time" <|
            \_ ->
                Outbox.init
                    |> Outbox.add (item 1 "arrive")
                    |> Outbox.flush
                    |> Tuple.first
                    |> Outbox.flush
                    |> Tuple.second
                    |> Expect.equal Cmd.none
        , test "a recording is sent with the key it was made with, each time" <|
            \_ ->
                let
                    sent =
                        Outbox.request (item 7 "complete")
                in
                ( sent.method ++ " " ++ sent.url, sent.headers )
                    |> Expect.equal ( "POST /api/stops/7/complete", [ ( "Idempotency-Key", "complete7" ) ] )
        , test "it waits for the next time without a network, and without a session, and is told when it is refused" <|
            \_ ->
                let
                    answered answer =
                        Outbox.init
                            |> Outbox.add (item 7 "complete")
                            |> Outbox.flush
                            |> Tuple.first
                            |> Outbox.update (Outbox.Sent (item 7 "complete") ((Outbox.request (item 7 "complete")).read answer))
                            |> (\( model, _, _ ) -> ( List.length model.items, List.length model.refused ))
                in
                List.map answered
                    [ KlarApi.NoAnswer
                    , KlarApi.TimedOut
                    , KlarApi.Answered 503 ""
                    , KlarApi.Answered 401 """{"code":"unauthorized"}"""
                    , KlarApi.Answered 409 """{"code":"conflict","message":"The stop is done."}"""
                    ]
                    |> Expect.equal [ ( 1, 0 ), ( 1, 0 ), ( 1, 0 ), ( 1, 0 ), ( 0, 1 ) ]
        , test "nothing to send sends nothing" <|
            \_ -> Expect.equal ( Outbox.init, Cmd.none ) (Outbox.flush Outbox.init)
        , test "each kind of change reads in both languages" <|
            \_ ->
                List.map (\kind -> Change kind "NF-1" "Ola" 3 5) [ "moved", "added", "removed", "vehicle" ]
                    |> List.concatMap (\c -> [ Words.change Locale.default c, Words.change Locale.nb c ])
                    |> Expect.equal
                        [ "NF-1, Ola is now stop 3, it was stop 5."
                        , "NF-1, Ola er nå stopp 3, den var stopp 5."
                        , "New stop: NF-1, Ola, as stop 3."
                        , "Nytt stopp: NF-1, Ola, som stopp 3."
                        , "Taken off the route: NF-1, Ola."
                        , "Tatt av ruten: NF-1, Ola."
                        , "You now drive Ola."
                        , "Du kjører nå Ola."
                        ]
        ]
