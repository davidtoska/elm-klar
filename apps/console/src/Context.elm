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
    , zoneKey : String
    , tenantId : Maybe Int
    }


{-| A toast, a new address (a push), the address the page is on written without a history
entry (a list's query), the end of the session (a 401), a preference the person chose (key and value, as the server
names them) and the new name of the person after a save on the Profile page.
-}
type Out
    = Notify Theme.Tone String
    | Go String
    | Replace String
    | SessionEnded
    | SetPreference String String
    | SetName String


can : Context -> String -> Bool
can context permission =
    List.member permission context.permissions


fromSession : Settings -> String -> String -> Api.Session.Session -> Context
fromSession settings keySeed zoneKey session =
    { settings = settings
    , zoneKey = zoneKey
    , tenantId = session.tenantId
    , user = session.user
    , permissions = session.permissions
    , keySeed = keySeed
    }
