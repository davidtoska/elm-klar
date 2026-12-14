module Page.NoAccess exposing (view)

{-| An address the role may not open: names the permission that is missing.
-}

import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings exposing (Settings)
import Route


view : Settings -> String -> { header : Html msg, body : Html msg }
view settings permission =
    let
        l =
            Settings.locale settings
    in
    { header = PageHeader.view [ PageHeader.title (Copy.noAccessTitle l) ]
    , body =
        EmptyState.view
            [ EmptyState.title (Copy.noAccessTitle l)
            , EmptyState.description (Copy.noAccessBody l permission)
            , EmptyState.actions [ Button.view [ Button.primary, Button.href (Link.internal (Route.href Route.Services)), Button.settings settings ] (Copy.navServices l) ]
            , EmptyState.settings settings
            ]
    }
