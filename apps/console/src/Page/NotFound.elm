module Page.NotFound exposing (view)

{-| An address that is no screen (or another tenant's): drawn inside the shell, with a way back.
-}

import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Link as Link
import Klar.Settings as Settings
import Klar.StatusPage as StatusPage
import Route


view : Context -> Html msg
view context =
    let
        locale =
            Settings.locale context.settings
    in
    StatusPage.view
        [ StatusPage.title (Copy.notFound locale)
        , StatusPage.description (Copy.notFoundText locale)
        , StatusPage.actions
            [ Button.view [ Button.primary, Button.href (Link.internal (Route.href Route.Home)), Button.settings context.settings ] (Copy.goToStart locale) ]
        , StatusPage.headingLevel 1
        , StatusPage.settings context.settings
        ]
        StatusPage.pageNotFound
