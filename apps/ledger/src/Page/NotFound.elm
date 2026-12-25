module Page.NotFound exposing (record, view)

{-| An address that is no screen, or a record that does not exist: drawn inside the shell, with a
way back to the start page or to the list.
-}

import Context exposing (Context)
import Copy
import Copy.Shell as Shell
import Html exposing (Html)
import Klar.Button as Button
import Klar.Link as Link
import Klar.Settings as Settings
import Klar.StatusPage as StatusPage
import Route exposing (Route)


view : Context -> Html msg
view context =
    let
        locale =
            Settings.locale context.settings
    in
    page context { title = Copy.notFound locale, text = Shell.notFoundText locale, target = Route.Dashboard, label = Shell.goToStart locale }


{-| The record of an address is not there; `back` is the list it would be in.
-}
record : Context -> Route -> Html msg
record context back =
    let
        locale =
            Settings.locale context.settings
    in
    page context { title = Shell.recordNotFound locale, text = Shell.recordNotFoundText locale, target = back, label = Shell.backTo locale (Route.title locale back) }


page : Context -> { title : String, text : String, target : Route, label : String } -> Html msg
page context config =
    StatusPage.view
        [ StatusPage.title config.title
        , StatusPage.description config.text
        , StatusPage.actions
            [ Button.view [ Button.primary, Button.href (Link.internal (Route.href config.target)), Button.settings context.settings ] config.label ]
        , StatusPage.headingLevel 1
        , StatusPage.settings context.settings
        ]
        StatusPage.pageNotFound
