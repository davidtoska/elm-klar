module SettingsStylesheet exposing (view)

import Klar
import Klar.Settings as Settings


view model =
    [ Klar.stylesheetFor model.settings
    ]
