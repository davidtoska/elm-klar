module Api.Views exposing (bulk, bulkCount, countDecoder, revertExcuse)

{-| The bulk actions of the students list, and the Undo of a bulk excuse.
-}

import Api
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote


countDecoder : Decoder Int
countDecoder =
    Decode.field "count" Decode.int


{-| Take a bulk excuse back; the answer is how many marks are what they were. The server does it once, so a retry
after a lost answer is the same write.
-}
revertExcuse : Locale -> Int -> (KlarApi.Reply Int -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
revertExcuse language batch toMsg =
    Api.write
        { language = language
        , method = "POST"
        , path = "/api/attendance/batches/" ++ String.fromInt batch ++ "/revert"
        , body = Just (Encode.object [])
        , decoder = countDecoder
        , toMsg = toMsg
        }


{-| How many students a selection holds, asked of the server (`body` is the selection).
-}
bulkCount : Locale -> Encode.Value -> (Result Remote.Problem Int -> msg) -> Cmd msg
bulkCount language body toMsg =
    Api.query { language = language, path = "/api/students/bulk/count", body = body, decoder = countDecoder, toMsg = toMsg }


{-| It says which group or status the students shall have, so every press is a new write.
-}
bulk : Locale -> Encode.Value -> (KlarApi.Reply Int -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
bulk language body toMsg =
    Api.writeAnew
        { language = language
        , method = "POST"
        , path = "/api/students/bulk"
        , body = Just body
        , decoder = countDecoder
        , toMsg = toMsg
        }
