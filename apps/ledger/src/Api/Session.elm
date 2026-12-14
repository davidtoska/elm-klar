module Api.Session exposing (Session, User, sessionDecoder, userDecoder)

{-| Who is signed in and what they may do (`GET /api/me`, until S4 moves it to `/api/session`).
-}

import Json.Decode as Decode exposing (Decoder)


type alias User =
    { id : Int, email : String, name : String, role : String }


type alias Session =
    { user : User, permissions : List String }


userDecoder : Decoder User
userDecoder =
    Decode.map4 User
        (Decode.field "id" Decode.int)
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "role" Decode.string)


sessionDecoder : Decoder Session
sessionDecoder =
    Decode.map2 Session
        (Decode.field "user" userDecoder)
        (Decode.field "permissions" (Decode.list Decode.string))
