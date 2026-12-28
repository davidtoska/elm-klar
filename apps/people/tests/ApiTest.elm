module ApiTest exposing (suite)

import Api
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Test exposing (Test, describe, test)


{-| The key a write would be sent with, and the keys after it.
-}
keyOf : (KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request a )) -> KlarApi.Keys -> ( String, KlarApi.Keys )
keyOf how keys =
    let
        ( next, request ) =
            how keys
    in
    ( request.headers |> List.filter (\( name, _ ) -> name == "Idempotency-Key") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault "", next )


add : KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply ()) )
add =
    KlarApi.write { method = "POST", url = "/api/goals", body = Just (E.object [ ( "title", E.string "a" ) ]) } (D.succeed ())


opened : Int -> KlarApi.Keys -> ( List KlarApi.Keys, KlarApi.Keys )
opened times from =
    List.foldl
        (\_ ( dialogs, keys ) ->
            let
                ( next, dialog ) =
                    KlarApi.newKeys keys
            in
            ( dialog :: dialogs, next )
        )
        ( [], from )
        (List.range 1 times)


suite : Test
suite =
    describe "Api"
        [ describe "newKeys"
            [ test "the same thing saved in a dialog that is opened again is a new write" <|
                \_ ->
                    case opened 2 (KlarApi.keys "seed") |> Tuple.first |> List.map (keyOf add >> Tuple.first) of
                        [ second, first ] ->
                            Expect.notEqual first second

                        _ ->
                            Expect.fail "expected two dialogs"
            , test "within one opening the same body keeps its key until the server has answered" <|
                \_ ->
                    let
                        ( first, keys ) =
                            opened 1 (KlarApi.keys "seed") |> Tuple.first |> List.head |> Maybe.withDefault (KlarApi.keys "") |> keyOf add
                    in
                    Expect.equal first (keyOf add keys |> Tuple.first)
            , test "the key does not grow with the openings, so it stays under what the server takes" <|
                \_ ->
                    opened 500 (KlarApi.keys "0123456789abcdef0123456789abcdef-leave-balances")
                        |> Tuple.first
                        |> List.head
                        |> Maybe.map (keyOf add >> Tuple.first >> String.length)
                        |> Maybe.withDefault 999
                        |> Expect.atMost 80
            , test "without a seed there is still no key, which the server refuses out loud" <|
                \_ ->
                    opened 1 (KlarApi.keys "")
                        |> Tuple.first
                        |> List.map (keyOf add >> Tuple.first)
                        |> Expect.equal [ "" ]
            ]
        ]
