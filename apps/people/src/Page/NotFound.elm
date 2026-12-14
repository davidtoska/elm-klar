module Page.NotFound exposing (view)

{-| An address that is no screen of the application. It shows inside the shell, so
the person can go on from the navigation.
-}

import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Link as Link
import Klar.Settings as Settings exposing (Settings)
import Klar.StatusPage as StatusPage
import Route


view : Settings -> Html msg
view settings =
    let
        lang =
            Settings.locale settings
    in
    StatusPage.view
        [ StatusPage.title (Copy.notFoundTitle lang)
        , StatusPage.description (Copy.notFoundHint lang)
        , StatusPage.id "not-found"
        , StatusPage.actions [ Button.view [ Button.primary, Button.icon Icon.home, Button.settings settings, Button.href (Link.internal (Route.href Route.Dashboard)) ] (Copy.navDashboard lang) ]
        , StatusPage.settings settings
        ]
        StatusPage.pageNotFound
