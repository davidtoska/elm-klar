module HardcodedKey exposing (save)

import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as Api


save client =
    Api.post client (Api.keyFromString "create-order") "/orders" Encode.null (Decode.succeed ()) Saved
