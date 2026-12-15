module Page.NoAccess exposing (view)

{-| An address the role may not open: the heading of the page and the reason.
-}

import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Theme as Theme


view : Context -> String -> Html msg
view ctx heading =
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title heading ]
        , Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (Copy.onlyForRole ctx.locale)
        ]
