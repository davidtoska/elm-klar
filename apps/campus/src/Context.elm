module Context exposing (Context, can, fromSession, language, withNarrow)

{-| What every page is given by Main: the settings, who is signed in and what they may do.
A page never reads the session itself.
-}

import Api.Session
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)


type alias Context =
    { settings : Settings
    , user : Api.Session.User
    , role : String
    , permissions : List String
    , staffId : Maybe Int
    , guardianId : Maybe Int
    , homeroomGroupId : Maybe Int
    , narrow : Bool
    }


can : Context -> String -> Bool
can context permission =
    List.member permission context.permissions


{-| The language a request is sent in: the one the screen shows.
-}
language : Settings -> Locale
language =
    Settings.locale


fromSession : Settings -> Api.Session.Session -> Context
fromSession settings session =
    { settings = settings
    , user = session.user
    , role = session.role
    , permissions = session.permissions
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
