module DynamicKey exposing (save)

import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as Api


save client idemp =
    let
        ( key, next ) =
            Api.nextKey idemp
    in
    ( next, Api.post client key "/orders" Encode.null (Decode.succeed ()) Saved )
