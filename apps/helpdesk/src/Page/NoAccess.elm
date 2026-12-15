module Page.NoAccess exposing (view)

{-| An address the role may not open: No access, inside the shell, naming the permission.
-}

import Copy.Session as Copy
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings exposing (Settings)


view : Settings -> String -> Html msg
view settings permission =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view [ PageHeader.title (Copy.noAccessTitle l) ]
        , EmptyState.view
            [ EmptyState.title (Copy.noAccessTitle l)
            , EmptyState.description (Copy.noAccessText l permission)
            , EmptyState.settings settings
            ]
        ]
