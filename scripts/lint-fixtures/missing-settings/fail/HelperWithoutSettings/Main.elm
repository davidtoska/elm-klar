module Main exposing (view)

import Klar.Settings as Settings
import Ui


view : Settings.Settings -> Html msg
view settings =
    Ui.notice (Settings.locale settings) "Saved"
