module Page.NotFound exposing (view)

{-| An address that is no screen of Harbor, inside the shell.
-}

import Context exposing (Context)
import Copy.Shell as Shell
import Html exposing (Html)
import Klar.Button as Button
import Klar.Link as Link
import Klar.StatusPage as StatusPage
import Route


view : Context -> String -> String -> Html msg
view ctx org path =
    StatusPage.view
        [ StatusPage.title (Shell.notFoundTitle ctx.locale)
        , StatusPage.description (Shell.notFoundBody ctx.locale path)
        , StatusPage.headingLevel 1
        , StatusPage.id "not-found"
        , StatusPage.settings ctx.settings
        , StatusPage.actions [ Button.view [ Button.primary, Button.settings ctx.settings, Button.href (Link.internal (Route.href (Route.work org))) ] (Shell.goHome ctx.locale) ]
        ]
        StatusPage.pageNotFound
