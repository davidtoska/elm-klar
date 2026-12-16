module Context exposing (Context, can, fromSession, language, withNarrow)

{-| What every page is given by Main: the settings, who is signed in, what they may do and the
seed of the Idempotency-Keys. A page never reads the session itself.
-}

import Api.Session
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)


type alias Context =
    { settings : Settings
    , user : Api.Session.User
    , role : String
    , permissions : List String
    , keySeed : String
    , staffId : Maybe Int
    , guardianId : Maybe Int
    , homeroomGroupId : Maybe Int
    , narrow : Bool
    }


can : Context -> String -> Bool
can context permission =
    List.member permission context.permissions


{-| The locale code of the settings, for `Accept-Language`.
-}
language : Settings -> String
language settings =
    Locale.toCode (Settings.locale settings)


fromSession : Settings -> String -> Api.Session.Session -> Context
fromSession settings keySeed session =
    { settings = settings
    , user = session.user
    , role = session.role
    , permissions = session.permissions
    , keySeed = keySeed
    , staffId = session.staffId
    , guardianId = session.guardianId
    , homeroomGroupId = session.homeroomGroupId
    , narrow = False
    }


{-| A phone-sized window (under 700 px): a page may choose a one-column layout.
-}
withNarrow : Bool -> Context -> Context
withNarrow narrow context =
    { context | narrow = narrow }
