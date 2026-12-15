module Api.Session exposing (Session, User, sessionDecoder, userDecoder)

{-| Who is signed in and what they may do (`GET /api/session`). `demo` is true when the server
runs with `--demo`.
-}

import Json.Decode as Decode exposing (Decoder)


type alias User =
    { id : Int, email : String, name : String, role : String }


{-| `preferences` is the object `Settings.encodePreferences` wrote, as the server keeps it
for this user (COMMON 1.14); `Nothing` when the person has saved none yet.
-}
type alias Session =
    { user : User, permissions : List String, demo : Bool, preferences : Maybe Decode.Value }


userDecoder : Decoder User
userDecoder =
    Decode.map4 User
        (Decode.field "id" Decode.int)
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "role" Decode.string)


sessionDecoder : Decoder Session
sessionDecoder =
    Decode.map4 Session
        (Decode.field "user" userDecoder)
        (Decode.field "permissions" (Decode.list Decode.string))
        (Decode.oneOf [ Decode.field "demo" Decode.bool, Decode.succeed False ])
        (Decode.oneOf [ Decode.field "preferences" (Decode.nullable Decode.value), Decode.succeed Nothing ])
