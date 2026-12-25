module Page.NoAccess exposing (recordOr, view)

{-| An address the role may not open: drawn inside the shell, naming the permission it needs.
-}

import Context exposing (Context)
import Copy
import Copy.Shell as Shell
import Html exposing (Html)
import Klar.Button as Button
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.StatusPage as StatusPage
import Route


view : Context -> String -> Html msg
view context permission =
    let
        locale =
            Settings.locale context.settings
    in
    viewReason context (Shell.noAccessText locale ++ " " ++ Shell.needs locale permission)


{-| The page of a record, or the server's reason when the role may open such pages but not this record. Then
there is no heading, tab or button above it that has nothing to work on.
-}
recordOr : Context -> Remote record -> (Context -> model -> Html msg) -> model -> Html msg
recordOr context record page model =
    case record of
        Remote.Failed problem ->
            if Remote.kind problem == Remote.forbidden then
                viewReason context (Remote.detail (Settings.locale context.settings) problem |> Maybe.withDefault "")

            else
                page context model

        _ ->
            page context model


viewReason : Context -> String -> Html msg
viewReason context reason =
    let
        locale =
            Settings.locale context.settings
    in
    StatusPage.view
        [ StatusPage.title (Copy.noAccess locale)
        , StatusPage.description reason
        , StatusPage.actions
            [ Button.view [ Button.primary, Button.href (Link.internal (Route.href (Route.home (Context.can context "portal.read")))), Button.settings context.settings ] (Shell.goToStart locale) ]
        , StatusPage.headingLevel 1
        , StatusPage.settings context.settings
        ]
        StatusPage.forbidden
