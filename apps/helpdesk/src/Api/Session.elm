module Api.Session exposing (DemoUser, User, demoUsers, session, user, users)

{-| The people of the API: the signed-in user with permissions and preferences
(`GET /api/session`), the staff list and the demo users.
-}

import Json.Decode as D exposing (Decoder)


type alias User =
    { id : Int
    , email : String
    , name : String
    , role : String
    , language : String
    , theme : String
    , demo : Bool
    , permissions : List String
    }


{-| A user of the demo (`GET /api/demo-users`), for the sign-in buttons and the switch.
-}
type alias DemoUser =
    { name : String, email : String, role : String }


{-| A user as the staff list shows one: no session facts.
-}
user : Decoder User
user =
    D.map4 (\id email name role -> { id = id, email = email, name = name, role = role, language = "en", theme = "system", demo = False, permissions = [] })
        (D.field "id" D.int)
        (D.field "email" D.string)
        (D.field "name" D.string)
        (D.field "role" D.string)


demoUsers : Decoder (List DemoUser)
demoUsers =
    D.field "items" (D.list (D.map3 DemoUser (D.field "name" D.string) (D.field "email" D.string) (D.field "role" D.string)))


users : Decoder (List User)
users =
    D.field "items" (D.list user)


{-| The answer of `GET /api/session` (and sign-in): the user, the permissions, the
preferences (`locale`, `mode`; null before the first save) and `demo`.
-}
session : Decoder User
session =
    D.map4
        (\u permissions preferences demo ->
            { u
                | permissions = permissions
                , demo = demo
                , language = Maybe.withDefault u.language (Maybe.map .locale preferences)
                , theme = Maybe.withDefault u.theme (Maybe.map .mode preferences)
            }
        )
        (D.field "user" user)
        (D.field "permissions" (D.list D.string))
        (D.field "preferences" (D.nullable (D.map2 (\a b -> { locale = a, mode = b }) (D.field "locale" D.string) (D.field "mode" D.string))))
        (D.field "demo" D.bool)
