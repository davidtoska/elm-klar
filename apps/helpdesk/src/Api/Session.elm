module Api.Session exposing (DemoUser, User, demoUsers, session, user, users)

{-| The people of the API: the signed-in user with permissions and preferences
(`GET /api/session`), the staff list and the demo users.
-}

import Json.Decode as D exposing (Decoder)
import Time
import Zone


type alias User =
    { id : Int
    , email : String
    , name : String
    , role : String
    , language : String
    , theme : String
    , demo : Bool
    , permissions : List String
    , preferences : Maybe D.Value
    , zone : Time.Zone
    }


{-| A user of the demo (`GET /api/demo-users`), for the sign-in buttons and the switch.
The password is the synthetic one of the demo seed (the route exists only with `--demo`).
-}
type alias DemoUser =
    { name : String, email : String, role : String, password : String }


{-| A user as the staff list shows one: no session facts.
-}
user : Decoder User
user =
    D.map4 (\id email name role -> { id = id, email = email, name = name, role = role, language = "en", theme = "system", demo = False, permissions = [], preferences = Nothing, zone = Time.utc })
        (D.field "id" D.int)
        (D.field "email" D.string)
        (D.field "name" D.string)
        (D.field "role" D.string)


demoUsers : Decoder (List DemoUser)
demoUsers =
    D.field "items" (D.list (D.map4 DemoUser (D.field "name" D.string) (D.field "email" D.string) (D.field "role" D.string) (D.field "password" D.string)))


users : Decoder (List User)
users =
    D.field "items" (D.list user)


{-| The answer of `GET /api/session` (and sign-in): the user, the permissions, the
preferences (the object `Settings.encodePreferences` writes, kept as it came and read by
`Settings.preferencesDecoder`; null before the first save) and `demo`.
-}
session : Decoder User
session =
    D.map5
        (\u permissions preferences demo zone ->
            { u | permissions = permissions, demo = demo, preferences = preferences, zone = zone }
        )
        (D.field "user" user)
        (D.field "permissions" (D.list D.string))
        (D.field "preferences" (D.nullable D.value))
        (D.field "demo" D.bool)
        (D.field "zone" Zone.decoder)
