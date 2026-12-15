module Page.NotFound exposing (view)

import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader


view : Context -> Html msg
view ctx =
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.notFoundTitle ctx.locale) ]
        , EmptyState.view [ EmptyState.title (Copy.notFoundTitle ctx.locale), EmptyState.description (Copy.notFoundBody ctx.locale), EmptyState.settings ctx.settings ]
        ]
