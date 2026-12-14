module Navigation exposing (entries)

{-| The side navigation: only screens that are built, and only those the person may open.
-}

import Api.Session exposing (Session)
import Copy
import Klar.Icon as Icon
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Route exposing (Route)


entries : Settings -> Maybe Session -> List (SideNav.Entry Route msg)
entries settings maybeSession =
    let
        locale =
            Settings.locale settings

        item route icon =
            SideNav.item Route.ids { key = route, label = Route.title locale route, href = Route.href route }
                |> SideNav.withIcon icon

        allowed permission =
            case maybeSession of
                Just session ->
                    session.user.kind == "staff" && List.member permission session.permissions

                Nothing ->
                    False

        platform =
            if allowed "tenant.read" then
                [ item Route.Tenants Icon.building ]

            else
                []
    in
    if List.isEmpty platform then
        []

    else
        [ SideNav.section (Copy.navPlatform locale) platform ]
