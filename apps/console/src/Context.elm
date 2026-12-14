module Context exposing (Context, Out(..), can, fromSession)

{-| What every page is given by Main: the settings, who is signed in, what they may do and the
seed of the Idempotency-Keys. A page never reads the session itself. `Out` is what a page asks
of Main after an update.
-}

import Api.Session
import Klar.Settings exposing (Settings)
import Klar.Theme as Theme


type alias Context =
    { settings : Settings
    , user : Api.Session.User
    , permissions : List String
    , keySeed : String
    }


{-| A toast, a new address (a push), the address the page is on written without a history
entry (a list's query), or the end of the session (a 401).
-}
type Out
    = Notify Theme.Tone String
    | Go String
    | Replace String
    | SessionEnded


can : Context -> String -> Bool
can context permission =
    List.member permission context.permissions


fromSession : Settings -> String -> Api.Session.Session -> Context
fromSession settings keySeed session =
    { settings = settings
    , user = session.user
    , permissions = session.permissions
    , keySeed = keySeed
    }
