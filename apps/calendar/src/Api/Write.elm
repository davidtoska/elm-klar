module Api.Write exposing (Request, send)

{-| One write to a new route with its `Idempotency-Key`: the same request sent again after a lost
answer carries the key it had.
-}

import Api exposing (Failure)
import Json.Decode exposing (Decoder)
import Json.Encode as Encode
import Time
import WriteKey


type alias Request a =
    { method : String, path : String, body : Encode.Value, decoder : Decoder a }


send : Time.Posix -> (Result Failure a -> msg) -> Request a -> WriteKey.State -> ( WriteKey.State, Cmd msg )
send now toMsg request state =
    let
        ( keys, key ) =
            WriteKey.for (request.method ++ " " ++ request.path) request.body (WriteKey.start (Time.posixToMillis now) state)
    in
    ( keys
    , Api.call { method = request.method, path = request.path, key = Just key, body = Just request.body } request.decoder toMsg
    )
