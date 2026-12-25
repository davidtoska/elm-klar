module Page.NotFound exposing (view)

{-| Not found, drawn inside the shell: an address the application does not have, and a project, an
issue or a sprint that does not exist or that the person may not know of.
-}

import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Link as Link
import Klar.Settings as Settings
import Klar.StatusPage as StatusPage


view : Context -> Html msg
view ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    StatusPage.view
        [ StatusPage.title (Copy.notFound l)
        , StatusPage.description (Copy.notFoundHint l)
        , StatusPage.settings ctx.settings
        , StatusPage.actions [ Button.view [ Button.primary, Button.href (Link.internal "/issues"), Button.settings ctx.settings ] (Context.issuesTitle ctx) ]
        ]
        StatusPage.pageNotFound
