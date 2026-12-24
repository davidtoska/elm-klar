module Api.Notes exposing (Note, decoder)

{-| The internal notes of an order or an exception (`GET /api/notes`, D6), the oldest first.
-}

import Json.Decode as D exposing (Decoder)
import Time


type alias Note =
    { id : Int, replyTo : Maybe Int, author : String, body : String, at : Time.Posix }


decoder : Decoder (List Note)
decoder =
    D.field "items"
        (D.list
            (D.map5 Note
                (D.field "id" D.int)
                (D.field "replyTo" (D.nullable D.int))
                (D.field "author" D.string)
                (D.field "body" D.string)
                (D.field "at" (D.map Time.millisToPosix D.int))
            )
        )
