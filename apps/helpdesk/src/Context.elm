module Context exposing (Context, Out(..), fromUser, locale)

{-| What every page gets from Main: the settings, the signed-in user, the permission
check and the seed of the idempotency keys. `Out` is what a page asks Main to do.
-}

import Api.Session as Api
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Route exposing (Route)


type alias Context =
    { settings : Settings
    , user : Api.User
    , can : String -> Bool
    , keySeed : String
    }


{-| `Go` pushes an address, `Address` replaces the current one (a list's query),
`WriteReply` puts the focus in the reply box of the open ticket (as an internal note when
`True`) and `SessionEnded` sends the person to the sign-in screen.
-}
type Out
    = Notify Theme.Tone String
    | Go Route
    | Address Route
    | WriteReply Bool
    | SessionEnded


fromUser : Settings -> String -> Api.User -> Context
fromUser settings keySeed user =
    { settings = settings
    , user = user
    , can = \permission -> List.member permission user.permissions
    , keySeed = keySeed
    }


locale : Context -> Locale
locale context =
    Settings.locale context.settings
