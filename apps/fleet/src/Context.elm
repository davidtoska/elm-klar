module Context exposing (Context, make)

{-| What every page needs to write its texts and times: the settings Klar's components take
(language, theme, density, zone), the language alone for `Copy`, and the clock. Main builds one
per view; pages never keep it.
-}

import Klar.Locale exposing (Locale)
import Klar.Settings as Settings
import Time


type alias Context =
    { settings : Settings.Settings
    , locale : Locale
    , now : Time.Posix
    }


make : Settings.Settings -> Time.Posix -> Context
make settings now =
    { settings = settings, locale = Settings.locale settings, now = now }
