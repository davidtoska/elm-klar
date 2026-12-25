module Page.NoAccess exposing (view)

{-| An address the role may not open: the page says which right it needs, in the words
of the table of rights.
-}

import Context exposing (Context)
import Copy.Shell as Shell
import Html exposing (Html)
import Klar.Button as Button
import Klar.Link as Link
import Klar.StatusPage as StatusPage
import Route


view : Context -> String -> Html msg
view ctx permission =
    StatusPage.view
        [ StatusPage.title (Shell.noAccessTitle ctx.locale)
        , StatusPage.description (Shell.noAccessBody ctx.locale ++ " " ++ Shell.needsPermission ctx.locale permission)
        , StatusPage.headingLevel 1
        , StatusPage.id "no-access"
        , StatusPage.settings ctx.settings
        , StatusPage.actions [ Button.view [ Button.primary, Button.settings ctx.settings, Button.href (Link.internal (Route.href (Route.home ctx.user.actor.org))) ] (Shell.goHome ctx.locale) ]
        ]
        StatusPage.forbidden
