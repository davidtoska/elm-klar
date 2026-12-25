module NoSites exposing (alert, view)

{-| A company without demo data starts without a site, and a room needs one: what the room pages say then,
with the way to the page that adds it for those who may.
-}

import Context exposing (Context)
import Copy.Rooms as Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Link as Link
import Klar.Theme as Theme
import Route


{-| In place of the rooms.
-}
view : Context -> Html msg
view ctx =
    EmptyState.view
        [ EmptyState.settings ctx.settings
        , EmptyState.icon Icon.building
        , EmptyState.title (Copy.noSites (Context.locale ctx))
        , EmptyState.description (help ctx)
        , EmptyState.actions (way ctx)
        ]


{-| Above a form that asks for a site.
-}
alert : Context -> Html msg
alert ctx =
    Alert.view
        [ Alert.tone Theme.Info, Alert.id "no-sites", Alert.title (Copy.noSites (Context.locale ctx)), Alert.actions (way ctx), Alert.settings ctx.settings ]
        (help ctx)


mayAdd : Context -> Bool
mayAdd ctx =
    List.member "org.manage" ctx.permissions


help : Context -> String
help ctx =
    if mayAdd ctx then
        Copy.noSitesHelp (Context.locale ctx)

    else
        Copy.noSitesAsk (Context.locale ctx)


way : Context -> List (Html msg)
way ctx =
    if mayAdd ctx then
        [ Button.view [ Button.id "no-sites-add", Button.href (Link.internal (Route.href Route.Organization)), Button.settings ctx.settings ] (Copy.toSites (Context.locale ctx)) ]

    else
        []
