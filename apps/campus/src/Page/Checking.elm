module Page.Checking exposing (view)

{-| What shows while the first session check is on its way.
-}

import Copy
import Copy.Shell as Shell
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme


view : Settings -> Locale -> Html msg
view settings locale =
    Layout.container [ Layout.maxWidth 420, Layout.padding 6 ]
        [ Text.title (Copy.appName locale)
        , Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings settings ] (Shell.checkingSession locale)
        ]
