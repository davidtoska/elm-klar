module Page.NotFound exposing (view)

{-| An address that is no route: Not found, inside the shell.
-}

import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings exposing (Settings)
import Route


view : Settings -> Html msg
view settings =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view [ PageHeader.title (Route.title l Route.NotFound) ]
        , EmptyState.view [ EmptyState.title (Route.title l Route.NotFound), EmptyState.settings settings ]
        ]
