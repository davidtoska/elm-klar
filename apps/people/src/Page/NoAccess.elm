module Page.NoAccess exposing (view)

{-| An address the role may not open. It names the permission that opens it.
-}

import Copy.Permission as Permission
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.StatusPage as StatusPage
import Route


view : Settings -> String -> Html msg
view settings permission =
    let
        lang =
            Settings.locale settings

        pick nb en =
            Locale.pick lang { nb = nb, en = en }
    in
    StatusPage.view
        [ StatusPage.title (pick "Ingen tilgang" "No access")
        , StatusPage.description (pick "Denne siden krever tillatelsen \"" "This page needs the permission \"" ++ Permission.name lang permission ++ "\".")
        , StatusPage.id "no-access"
        , StatusPage.actions [ Button.view [ Button.primary, Button.icon Icon.home, Button.settings settings, Button.href (Link.internal (Route.href Route.Dashboard)) ] (pick "Til oversikten" "Back to home") ]
        , StatusPage.settings settings
        ]
        StatusPage.forbidden
