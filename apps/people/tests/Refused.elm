module Refused exposing (problem)

{-| A refusal of the server as `Klar.Api` reads it, for the tests of what the pages do with one.
-}

import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Remote as Remote


{-| `current` is JSON text, or "" when the answer has none.
-}
problem : { status : Int, code : String, fields : List ( String, String ), current : String } -> Remote.Problem
problem said =
    let
        body =
            [ ( "code", E.string said.code )
            , ( "message", E.string "Message" )
            , ( "fields", E.object (List.map (Tuple.mapSecond E.string) said.fields) )
            ]
                ++ (D.decodeString D.value said.current |> Result.map (\now -> [ ( "current", now ) ]) |> Result.withDefault [])
    in
    case (KlarApi.get "/api" (D.succeed ())).read (KlarApi.Answered said.status (E.encode 0 (E.object body))) of
        Err refused ->
            refused

        Ok () ->
            Remote.problem Remote.unknown
