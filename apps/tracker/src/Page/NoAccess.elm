module Page.NoAccess exposing (view)

{-| The page of an address the person's role may not open: it names the permission, and it is the
same for every screen. `Navigation.refused` decides, before the page is entered, so nothing is asked
of the server.
-}

import Context exposing (Context)
import Copy.Admin as Text
import Html exposing (Html)
import Klar.Settings as Settings
import Klar.StatusPage as StatusPage


view : Context -> String -> Html msg
view ctx permission =
    let
        l =
            Settings.locale ctx.settings
    in
    StatusPage.view
        [ StatusPage.title (Text.noAccessTitle l)
        , StatusPage.description (Text.needs l permission)
        , StatusPage.reference permission
        , StatusPage.settings ctx.settings
        ]
        StatusPage.forbidden
