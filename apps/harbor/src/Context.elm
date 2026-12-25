module Context exposing (Context, init, outside)

{-| What every page gets (COMMON 1.15): the settings, the language, the signed-in person, a
`can` that answers for a permission name from the session, and the seed of the command ids.
-}

import Api exposing (User)
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)


type alias Context =
    { settings : Settings
    , locale : Locale
    , user : User
    , can : String -> Bool
    , keySeed : String
    }


{-| Whether the person is a customer or a supplier, who sees only what concerns them.
-}
outside : Context -> Bool
outside ctx =
    List.member ctx.user.actor.role [ "customer", "supplier" ]


init : Settings -> User -> String -> Context
init settings user keySeed =
    { settings = settings
    , locale = Settings.locale settings
    , user = user
    , can = \permission -> List.member permission user.permissions
    , keySeed = keySeed
    }
