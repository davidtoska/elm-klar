module OutboxTest exposing (suite)

import Api.Problem exposing (Change)
import Copy.Problem as Words
import Expect
import Json.Encode as E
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
