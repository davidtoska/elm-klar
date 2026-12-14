module Context exposing (Context, Out(..), fromUser)

{-| What every page gets from Main: the settings, the signed-in user, the permission
check and the seed of the idempotency keys. `Out` is what a page asks Main to do.
-}

import Api
import Klar.Settings exposing (Settings)
import Klar.Theme as Theme
import Route exposing (Route)


type alias Context =
    { settings : Settings
    , user : Api.User
    , can : String -> Bool
    , keySeed : String
    }


type Out
    = Notify Theme.Tone String
    | Go Route
    | SessionEnded


fromUser : Settings -> String -> Api.User -> Context
fromUser settings keySeed user =
    { settings = settings
    , user = user
    , can = \permission -> List.member permission user.permissions
    , keySeed = keySeed
    }
