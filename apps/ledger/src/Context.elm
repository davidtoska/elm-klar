module Context exposing (Context, Meta, Out, can, fromSession, noMeta)

{-| What every page is given by Main: the settings, who is signed in, what they may do and the
seed of the Idempotency-Keys. A page never reads the session itself. `Out` is what a page asks
of Main after an update (an address, the end of the session).
-}

import Api
import Api.Session
import Klar.Settings exposing (Settings)
import Ui


{-| The answer of `GET /api/meta`, kept by Main for the pages that need currencies and VAT rates.
It stays empty until S8 gives the server the chart and the VAT codes.
-}
type alias Meta =
    { baseCurrency : String
    , currencies : List String
    }


noMeta : Meta
noMeta =
    { baseCurrency = "NOK", currencies = Api.currencies }


type alias Context =
    { settings : Settings
    , user : Api.Session.User
    , permissions : List String
    , keySeed : String
    , meta : Meta
    }


{-| What a page asked of Main: nothing, the session is over, go to an address (a push),
or replace the address without a new history entry (a list that writes its query).
-}
type alias Out =
    Ui.Effect


can : Context -> String -> Bool
can context permission =
    List.member permission context.permissions


fromSession : Settings -> String -> Api.Session.Session -> Context
fromSession settings keySeed session =
    { settings = settings
    , user = session.user
    , permissions = session.permissions
    , keySeed = keySeed
    , meta = noMeta
    }
