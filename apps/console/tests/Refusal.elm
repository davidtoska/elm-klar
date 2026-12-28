module Refusal exposing (answer, refusal)

{-| A refusal as the server writes it, and the problem the application makes of it.
-}

import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Remote as Remote


answer : Int -> String -> List ( String, String ) -> KlarApi.Answer
answer status code fields =
    Encode.object
        [ ( "code", Encode.string code )
        , ( "message", Encode.string "Message" )
        , ( "fields", Encode.object (List.map (Tuple.mapSecond Encode.string) fields) )
        ]
        |> Encode.encode 0
        |> KlarApi.Answered status


refusal : Int -> String -> List ( String, String ) -> Remote.Problem
refusal status code fields =
    case (KlarApi.get "/api/session" (Decode.succeed ())).read (answer status code fields) of
        Err problem ->
            problem

        Ok () ->
            Remote.problem Remote.unknown
