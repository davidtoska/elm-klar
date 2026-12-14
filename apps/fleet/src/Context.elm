module Context exposing (t)

{-| What every page needs to write its texts: the settings (language, theme, density, zone
and clock) that Main keeps. Pages take `Settings.Settings` and say `t settings Key`.
-}

import Copy exposing (Key)
import Klar.Settings as Settings


t : Settings.Settings -> Key -> String
t settings =
    Copy.text (Settings.locale settings)
