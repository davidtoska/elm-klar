module Api.Changes exposing (Changes, since)

{-| `GET api/changes`: which kinds of records changed after a point in the audit log, and the person's
own number of unread notifications. Without a point the answer only says where the present is.
-}

import Api exposing (Failure)
import Json.Decode as Decode
import Url.Builder as Builder


type alias Changes =
    { latest : Int, entities : List String, unread : Int }


since : Maybe Int -> (Result Failure Changes -> msg) -> Cmd msg
since point =
    Api.call
        { method = "GET"
        , path = Builder.relative [ "api", "changes" ] (point |> Maybe.map (\n -> [ Builder.int "since" n ]) |> Maybe.withDefault [])
        , key = Nothing
        , body = Nothing
        }
        (Decode.map3 Changes
            (Decode.field "latest" Decode.int)
            (Decode.field "entities" (Decode.list Decode.string))
            (Decode.field "unread" Decode.int)
        )
