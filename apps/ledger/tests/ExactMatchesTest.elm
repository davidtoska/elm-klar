module ExactMatchesTest exposing (suite)

{-| Accepting all the exact matches when the answer to the first press is lost: "Try again" is the same write, so the
server gives the batch of the first press again, and a run that finds nothing left offers no Undo of a batch that is not.
-}

import Api.Reconcile as R
import Expect
import Klar.Api as KlarApi
import Klar.Settings as Settings
import Page.Reconcile as Reconcile
import Page.ReconcileTypes exposing (Done(..), Msg(..))
import Test exposing (Test, describe, test)


start : Reconcile.Model
start =
    Reconcile.enter "seed" "" 1 Nothing |> Tuple.first


step : Msg -> Reconcile.Model -> Reconcile.Model
step msg model =
    case Reconcile.update Settings.default msg model of
        ( stepped, _, _ ) ->
            stepped


{-| The write that is on its way, by its key and its answer.
-}
sent : Reconcile.Model -> { key : String, answered : KlarApi.Answer -> Msg }
sent model =
    KlarApi.write { method = "POST", url = "/api/bank/transactions/accept-exact", body = Just (R.encodeAccept 1) } R.acceptedDecoder model.exactKeys
        |> Tuple.second
        |> (\request -> { key = request.headers |> List.map Tuple.second |> String.concat, answered = request.read >> Exacted })


answered : KlarApi.Answer -> Reconcile.Model -> Reconcile.Model
answered what model =
    step ((sent model).answered what) model


suite : Test
suite =
    describe "all the exact matches"
        [ test "Try again after a lost answer is the same write; the question asked again is another" <|
            \_ ->
                let
                    first =
                        start |> step AskExact |> step ConfirmExact

                    again =
                        first |> answered KlarApi.NoAnswer |> step ConfirmExact

                    later =
                        again |> answered KlarApi.NoAnswer |> step CancelExact |> step AskExact |> step ConfirmExact
                in
                ( (sent first).key == (sent again).key, (sent first).key == (sent later).key )
                    |> Expect.equal ( True, False )
        , test "a batch can be taken back with u" <|
            \_ ->
                start
                    |> step AskExact
                    |> step ConfirmExact
                    |> answered (KlarApi.Answered 201 """{"batchId":4,"count":9,"sum":17668553}""")
                    |> .last
                    |> Expect.equal (Just (DidBatch 4))
        , test "a run that finds none leaves what u takes back as it was" <|
            \_ ->
                { start | last = Just (DidIgnore { id = 3, version = 2 }) }
                    |> step AskExact
                    |> step ConfirmExact
                    |> answered (KlarApi.Answered 201 """{"batchId":0,"count":0,"sum":0}""")
                    |> .last
                    |> Expect.equal (Just (DidIgnore { id = 3, version = 2 }))
        ]
