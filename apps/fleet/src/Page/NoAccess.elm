module Page.NoAccess exposing (view)

{-| An address the role may not open: the heading of the page and the reason.
-}

import Context exposing (t)
import Copy exposing (Key(..))
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings
import Klar.Theme as Theme


view : Settings.Settings -> String -> Html msg
view settings heading =
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title heading ]
        , Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (t settings OnlyForRole)
        ]
