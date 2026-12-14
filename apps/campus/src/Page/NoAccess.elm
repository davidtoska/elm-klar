module Page.NoAccess exposing (view)

{-| An address the role may not open: drawn inside the shell, naming the permission it needs.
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


view : Context -> String -> Html msg
view context permission =
    let
        locale =
            Settings.locale context.settings
    in
    StatusPage.view
        [ StatusPage.title (Copy.noAccess locale)
        , StatusPage.description (Shell.noAccessText locale ++ " " ++ Shell.needs locale permission)
        , StatusPage.actions
            [ Button.view [ Button.primary, Button.href (Link.internal (Route.href (Route.home (Context.can context "portal.read")))), Button.settings context.settings ] (Shell.goToStart locale) ]
        , StatusPage.headingLevel 1
        , StatusPage.settings context.settings
        ]
        StatusPage.forbidden
