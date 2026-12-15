module Api.Session exposing (DemoUser, Session, User, demoUsersDecoder, sessionDecoder)

{-| Who is signed in and what they may do (`GET /api/session`), and the demo users the sign-in
page offers (`GET /api/demo-users`, only with `--demo`).
-}

import Json.Decode as Decode exposing (Decoder)


type alias User =
    { id : Int
    , name : String
    , email : String
    , kind : String
    , staffRole : Maybe String
    , roleName : String
    , roleId : Maybe Int
    }


type alias Session =
    { user : User
    , tenantId : Maybe Int
    , permissions : List String
    , preferences : Decode.Value
    , pollMs : Int
    , demo : Bool
    }


type alias DemoUser =
    { name : String
    , email : String
    , scope : String
    , role : String
    , roleName : String
    , tenantName : String
    }


sessionDecoder : Decoder Session
sessionDecoder =
    Decode.map6 Session
        (Decode.field "user" userDecoder)
        (Decode.field "tenantId" (Decode.nullable Decode.int))
        (Decode.field "permissions" (Decode.list Decode.string))
        (Decode.field "preferences" Decode.value)
        (Decode.field "pollMs" Decode.int)
        (Decode.field "demo" Decode.bool)


userDecoder : Decoder User
userDecoder =
    Decode.map7 User
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "email" Decode.string)
        (Decode.field "kind" Decode.string)
        (Decode.field "staffRole" (Decode.nullable Decode.string))
        (Decode.field "roleName" Decode.string)
        (Decode.field "roleId" (Decode.nullable Decode.int))


demoUsersDecoder : Decoder (List DemoUser)
demoUsersDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.map6 DemoUser
                (Decode.field "name" Decode.string)
                (Decode.field "email" Decode.string)
                (Decode.field "scope" Decode.string)
                (Decode.field "role" Decode.string)
                (Decode.field "roleName" Decode.string)
                (Decode.field "tenantName" Decode.string)
            )
        )
