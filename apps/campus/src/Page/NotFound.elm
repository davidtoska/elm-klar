module Page.NotFound exposing (view)

{-| An address that is no screen: drawn inside the shell, with a way back to the start page.
-}

import Context exposing (Context)
import Copy
import Copy.Shell as Shell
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
        , StatusPage.description (Shell.notFoundText locale)
        , StatusPage.actions
            [ Button.view [ Button.primary, Button.href (Link.internal (Route.href (Route.home (Context.can context "portal.read")))), Button.settings context.settings ] (Shell.goToStart locale) ]
        , StatusPage.headingLevel 1
        , StatusPage.settings context.settings
        ]
        StatusPage.pageNotFound
