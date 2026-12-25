module Api.Admin exposing (Grant, Grants, UserRow, grantsDecoder, userDecoder, usersDecoder)

{-| What the administration screens read: the users and the role matrix (S22).
-}

import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)


type alias UserRow =
    { id : Int
    , email : String
    , name : String
    , role : String
    , active : Bool
    , lastLogin : String
    , version : String
    }


type alias Grant =
    { permission : String, roles : List String }


type alias Grants =
    { roles : List String, permissions : List Grant, version : String }


userDecoder : Decoder UserRow
userDecoder =
    Decode.succeed UserRow
        |> req "id" Decode.int
        |> req "email" Decode.string
        |> req "name" Decode.string
        |> req "role" Decode.string
        |> req "active" Decode.bool
        |> req "lastLoginAt" Decode.string
        |> req "version" Decode.string


usersDecoder : Decoder (List UserRow)
usersDecoder =
    Decode.field "items" (Decode.list userDecoder)


grantsDecoder : Decoder Grants
grantsDecoder =
    Decode.succeed Grants
        |> req "roles" (Decode.list Decode.string)
        |> req "permissions"
            (Decode.list
                (Decode.map2 Grant
                    (Decode.field "permission" Decode.string)
                    (Decode.field "roles" (Decode.list Decode.string))
                )
            )
        |> req "version" Decode.string
