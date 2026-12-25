module Api.Session exposing (DemoUser, Member, User, demoUsers, session, user, users)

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
    , queues : List Member
    , singleKeys : Bool
    , workQueues : List Int
    , active : Bool
    , signature : String
    , availability : String
    , notificationsOff : List String
    , servedAt : Int
    }


{-| A queue the person is a member of (the session's `queues`): changing a ticket needs
membership of its queue unless the role may assign anyone.
-}
type alias Member =
    { id : Int, name : String }


{-| A user of the demo (`GET /api/demo-users`), for the sign-in buttons and the switch.
The password is the synthetic one of the demo seed (the route exists only with `--demo`).
-}
type alias DemoUser =
    { id : Int, name : String, email : String, role : String, password : String }


{-| A user as the staff list shows one: no session facts.
-}
user : Decoder User
user =
    D.map4 (\id email name role -> { id = id, email = email, name = name, role = role, language = "en", theme = "system", demo = False, permissions = [], preferences = Nothing, zone = Time.utc, queues = [], singleKeys = True, workQueues = [], active = True, signature = "", availability = "online", notificationsOff = [], servedAt = 0 })
        (D.field "id" D.int)
        (D.field "email" D.string)
        (D.field "name" D.string)
        (D.field "role" D.string)


demoUsers : Decoder (List DemoUser)
demoUsers =
    D.field "items" (D.list (D.map5 DemoUser (D.field "id" D.int) (D.field "name" D.string) (D.field "email" D.string) (D.field "role" D.string) (D.field "password" D.string)))


{-| The colleagues, the deactivated ones too: an old ticket names them. `workQueues` are the queues a person can have a ticket in; an
observer has none.
-}
users : Decoder (List User)
users =
    D.field "items" (D.list (D.map3 (\queues active u -> { u | workQueues = queues, active = active }) (D.field "workQueues" (D.list D.int)) (D.field "active" D.bool) user))


{-| The answer of `GET /api/session` (and sign-in): the user, the permissions, the
preferences (the object `Settings.encodePreferences` writes, kept as it came and read by
`Settings.preferencesDecoder`; null before the first save), `demo`, and `servedAt`, the
server's own time in milliseconds.
-}
session : Decoder User
session =
    D.map2 (\servedAt u -> { u | servedAt = servedAt }) (D.field "servedAt" D.int) signedInUser


signedInUser : Decoder User
signedInUser =
    D.map7
        (\u permissions preferences demo zone queues profile ->
            { u | permissions = permissions, demo = demo, preferences = preferences, zone = zone, queues = queues, singleKeys = profile.singleKeys, signature = profile.signature, availability = profile.availability, notificationsOff = profile.notificationsOff }
        )
        (D.field "user" user)
        (D.field "permissions" (D.list D.string))
        (D.field "preferences" (D.nullable D.value))
        (D.field "demo" D.bool)
        (D.field "zone" Zone.decoder)
        (D.field "queues" (D.list (D.map2 Member (D.field "id" D.int) (D.field "name" D.string))))
        (D.oneOf
            [ D.field "profile"
                (D.map4 (\singleKeys signature availability off -> { singleKeys = singleKeys, signature = signature, availability = availability, notificationsOff = off })
                    (D.field "singleKeyShortcuts" D.bool)
                    (D.oneOf [ D.field "signature" D.string, D.succeed "" ])
                    (D.oneOf [ D.field "availability" D.string, D.succeed "online" ])
                    (D.oneOf [ D.field "notificationsOff" (D.list D.string), D.succeed [] ])
                )
            , D.succeed { singleKeys = True, signature = "", availability = "online", notificationsOff = [] }
            ]
        )
