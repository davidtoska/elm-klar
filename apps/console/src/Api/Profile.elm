module Api.Profile exposing (OwnSession, sessionsDecoder)

{-| The signed-in person's own sessions (`GET /api/profile/sessions`).
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Time


type alias OwnSession =
    { id : String
    , current : Bool
    , createdAt : Time.Posix
    , lastSeenAt : Time.Posix
    , ip : String
    , userAgent : String
    }


sessionsDecoder : Decoder (List OwnSession)
sessionsDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.map6 OwnSession
                (Decode.field "id" Decode.string)
                (Decode.field "current" Decode.bool)
                (Decode.field "createdAt" Json.momentOr)
                (Decode.field "lastSeenAt" Json.momentOr)
                (Decode.field "ip" Decode.string)
                (Decode.field "userAgent" Decode.string)
            )
        )
