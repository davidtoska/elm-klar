module Api.Feeds exposing (Detail(..), Feed, Made, add, fetch, remove)

{-| The addresses other programs read a calendar by (E6): `GET`, `POST` and `DELETE
api/calendars/<id>/feeds`. The path of a new one is told once.
-}

import Api exposing (Failure)
import Api.Write exposing (Request)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Url


type Detail
    = Full
    | Busy


{-| `readMs` is 0 while no program has read it.
-}
type alias Feed =
    { id : String, name : String, detail : Detail, createdMs : Int, readMs : Int }


{-| `path` is relative to the app, and empty when the server answers a repeated request.
-}
type alias Made =
    { items : List Feed, path : String }


feed : Decoder Feed
feed =
    Decode.map5 Feed
        (Decode.field "id" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "detail"
            (Decode.map
                (\word ->
                    if word == "busy" then
                        Busy

                    else
                        Full
                )
                Decode.string
            )
        )
        (Decode.field "createdMs" Decode.int)
        (Decode.field "readMs" Decode.int)


items : Decoder (List Feed)
items =
    Decode.field "items" (Decode.list feed)


path : String -> String
path calendar =
    "api/calendars/" ++ Url.percentEncode calendar ++ "/feeds"


fetch : String -> (Result Failure (List Feed) -> msg) -> Cmd msg
fetch calendar =
    Api.call { method = "GET", path = path calendar, key = Nothing, body = Nothing } items


add : String -> { name : String, detail : Detail } -> Request Made
add calendar new =
    { method = "POST"
    , path = path calendar
    , body =
        Encode.object
            [ ( "name", Encode.string new.name )
            , ( "detail"
              , Encode.string
                    (case new.detail of
                        Full ->
                            "full"

                        Busy ->
                            "busy"
                    )
              )
            ]
    , decoder = Decode.map2 Made items (Decode.field "path" Decode.string)
    }


remove : String -> String -> Request (List Feed)
remove calendar id =
    { method = "DELETE", path = path calendar ++ "/" ++ Url.percentEncode id, body = Encode.object [], decoder = items }
