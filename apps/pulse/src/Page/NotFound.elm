module Page.NotFound exposing (view)

{-| An address that is no page: drawn inside the shell, with a way back.
-}

import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings exposing (Settings)
import Route


view : Settings -> { header : Html msg, body : Html msg }
view settings =
    let
        l =
            Settings.locale settings
    in
    { header = PageHeader.view [ PageHeader.title (Copy.notFoundTitle l) ]
    , body =
        EmptyState.view
            [ EmptyState.title (Copy.notFoundTitle l)
            , EmptyState.description (Copy.notFoundBody l)
            , EmptyState.actions [ Button.view [ Button.primary, Button.href (Link.internal (Route.href Route.Services)), Button.settings settings ] (Copy.navServices l) ]
            , EmptyState.settings settings
            ]
    }
