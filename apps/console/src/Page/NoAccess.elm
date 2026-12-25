module Page.NoAccess exposing (view)

{-| An address the role may not open: drawn inside the shell, naming the permission it needs.
-}

import Context exposing (Context)
import Copy
import Copy.Roles as Roles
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
        , StatusPage.description (Copy.noAccessText locale ++ " " ++ Copy.needs locale (Roles.permissionLabel locale permission))
        , StatusPage.actions
            [ Button.view [ Button.primary, Button.href (Link.internal (Route.href Route.Home)), Button.settings context.settings ] (Copy.goToStart locale) ]
        , StatusPage.headingLevel 1
        , StatusPage.settings context.settings
        ]
        StatusPage.forbidden
