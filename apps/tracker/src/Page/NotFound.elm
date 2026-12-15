module Page.NotFound exposing (view)

{-| Not found, drawn inside the shell.
-}

import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings


view : Context -> Html msg
view ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.notFound l) ]
        , EmptyState.view
            [ EmptyState.title (Copy.notFound l)
            , EmptyState.description (Copy.notFoundHint l)
            , EmptyState.settings ctx.settings
            , EmptyState.actions [ Button.view [ Button.primary, Button.href (Link.internal "/issues"), Button.settings ctx.settings ] (Copy.backlog l) ]
            ]
        ]
