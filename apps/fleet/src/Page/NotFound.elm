module Page.NotFound exposing (view)

import Context exposing (t)
import Copy exposing (Key(..))
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings


view : Settings.Settings -> Html msg
view settings =
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (t settings NotFoundTitle) ]
        , EmptyState.view [ EmptyState.title (t settings NotFoundTitle), EmptyState.description (t settings NotFoundBody), EmptyState.settings settings ]
        ]
