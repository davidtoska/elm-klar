module Ledger.Content exposing (Mappers, isPrint, view)

{-| The content area of the shell: the screen of the route, the No access page when the role may
not open it, and the few screens that belong to the frame itself (settings, notifications, not
found). `Main` decides the shell; this module decides what is inside.
-}

import Api.Session
import Context
import Frame
import Html exposing (Html)
import Klar.Settings exposing (Settings)
import Navigation
import Page.NoAccess
import Page.NotFound
import Page.Settings
import Pages
import Route exposing (Route)


type alias Mappers msg =
    { settings : Page.Settings.Msg -> msg
    , pages : Pages.Msg -> msg
    , frame : Frame.Msg -> msg
    }


{-| A document to print has no navigation and is always light (COMMON 1.19).
-}
isPrint : Route -> Bool
isPrint route =
    case route of
        Route.PrintInvoice _ ->
            True

        Route.PrintReminder _ ->
            True

        Route.PrintStatement _ ->
            True

        Route.PrintTrialBalance ->
            True

        Route.PrintVat _ ->
            True

        _ ->
            False


view : Mappers msg -> Settings -> String -> Api.Session.Session -> Route -> Pages.Model -> Frame.Model -> Html msg
view map settings seed session route pages frame =
    let
        context =
            Context.fromSession settings seed session
    in
    case Navigation.requires route |> Maybe.andThen (\permission -> missing permission session.permissions) of
        Just needed ->
            Page.NoAccess.view context needed

        Nothing ->
            case route of
                Route.Settings ->
                    Html.map map.settings (Page.Settings.view context)

                Route.NotFound ->
                    Page.NotFound.view context

                Route.Notifications ->
                    Html.map map.frame (Frame.viewNotifications settings frame)

                _ ->
                    Html.map map.pages (Pages.view context session.permissions session.user.name route pages)


missing : String -> List String -> Maybe String
missing permission held =
    if List.member permission held then
        Nothing

    else
        Just permission
