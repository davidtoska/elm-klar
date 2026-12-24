module Api.Session exposing (Actor, DemoUser, Impersonation, Session, User, demoUsersDecoder, sessionDecoder)

{-| Who is signed in and what they may do (`GET /api/session`), and the demo users the sign-in
page offers (`GET /api/demo-users`, only with `--demo`). While a staff member views the product
as a member, `user` is the member and `actor` and `impersonation` say who really acts and until
when.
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


type alias Actor =
    { id : Int
    , name : String
    }


{-| A running "view as" session: its mode (`read` or `write`), the reason, the tenant and the end.
-}
type alias Impersonation =
    { id : Int
    , mode : String
    , reason : String
    , leftMs : Int
    , tenantId : Int
    , tenantName : String
    }


type alias Session =
    { user : User
    , tenantId : Maybe Int
    , permissions : List String
    , preferences : Decode.Value
    , pollMs : Int
    , demo : Bool
    , actor : Maybe Actor
    , impersonation : Maybe Impersonation
    , tenantClosed : Bool
    , secondFactor : String
    , tenantPermissions : List String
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
    Decode.map8 Session
        (Decode.field "user" userDecoder)
        (Decode.field "tenantId" (Decode.nullable Decode.int))
        (Decode.field "permissions" (Decode.list Decode.string))
        (Decode.field "preferences" Decode.value)
        (Decode.field "pollMs" Decode.int)
        (Decode.field "demo" Decode.bool)
        (Decode.maybe (Decode.field "actor" actorDecoder))
        (Decode.maybe (Decode.field "impersonation" impersonationDecoder))
        |> Decode.andThen (\make -> Decode.map make (Decode.oneOf [ Decode.field "tenantClosed" Decode.bool, Decode.succeed False ]))
        |> Decode.andThen (\make -> Decode.map make (Decode.oneOf [ Decode.at [ "secondFactor", "state" ] Decode.string, Decode.succeed "none" ]))
        |> Decode.andThen (\make -> Decode.map make (Decode.field "tenantPermissions" (Decode.list Decode.string)))


actorDecoder : Decoder Actor
actorDecoder =
    Decode.map2 Actor
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)


impersonationDecoder : Decoder Impersonation
impersonationDecoder =
    Decode.map6 Impersonation
        (Decode.field "id" Decode.int)
        (Decode.field "mode" Decode.string)
        (Decode.field "reason" Decode.string)
        (Decode.field "leftMs" Decode.int)
        (Decode.field "tenantId" Decode.int)
        (Decode.field "tenantName" Decode.string)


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
