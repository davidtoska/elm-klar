module KeysTest exposing (suite)

{-| Which writes are the same write to the server. A body without a version can be the same twice and mean
two things, so a dialog that is opened again takes keys that no write has had.
-}

import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Settings as Settings
import Page.InvoiceMoney as InvoiceMoney
import Test exposing (Test, describe, test)
import Ui


{-| The key that one and the same write gets from these keys.
-}
keyOf : KlarApi.Keys -> String
keyOf keys =
    KlarApi.write { method = "POST", url = "/api/bills/1/payments", body = Just (Encode.object []) } (Decode.succeed ()) keys
        |> Tuple.second
        |> .headers
        |> List.filter (\( name, _ ) -> name == "Idempotency-Key")
        |> List.map Tuple.second
        |> String.concat


{-| Two times the same step: the same write after each of them has a key, and not the same one.
-}
isNewEachTime : (model -> model) -> (model -> KlarApi.Keys) -> model -> Expect.Expectation
isNewEachTime step keys model =
    let
        first =
            step model

        both =
            [ keyOf (keys first), keyOf (keys (step first)) ]
    in
    Expect.all
        [ \_ -> List.member "" both |> Expect.equal False
        , \_ -> List.head both |> Expect.notEqual (List.head (List.reverse both))
        ]
        ()


suite : Test
suite =
    describe "the keys of the writes"
        [ test "what is written off in a dialog that is opened again is a new one" <|
            \_ ->
                InvoiceMoney.init "seed"
                    |> isNewEachTime (InvoiceMoney.update Settings.default 1 InvoiceMoney.openWriteOff >> (\( model, _, _ ) -> model)) .keys
        , test "two openings, two keys, and no key when there is no seed" <|
            \_ ->
                Expect.all
                    [ \_ -> isNewEachTime (Tuple.first >> KlarApi.newKeys) Tuple.second (KlarApi.newKeys (KlarApi.keys "seed"))
                    , \_ -> KlarApi.newKeys (KlarApi.keys "") |> Tuple.second |> keyOf |> Expect.equal ""
                    ]
                    ()
        , test "many openings do not make the key longer than the server takes" <|
            \_ ->
                List.foldl (\_ ( openings, _ ) -> KlarApi.newKeys openings) (KlarApi.newKeys (KlarApi.keys "0b0c1f0e-3a77-4b3e-9d57-3c4a5a1f7d11-12-billpay")) (List.range 1 200)
                    |> Tuple.second
                    |> keyOf
                    |> String.length
                    |> Expect.atMost 80
        ]
