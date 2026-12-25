module Page.NotFound exposing (view)

{-| An address that is no route: Not found, inside the shell.
-}

import Copy
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings exposing (Settings)
import Route


view : Settings -> Html msg
view settings =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Route.title l Route.NotFound) ]
        , EmptyState.view
            [ EmptyState.title (Copy.p l "Adressen finnes ikke her" "There is nothing at this address")
            , EmptyState.description (Copy.p l "Sjekk adressen, eller velg en side i menyen." "Check the address, or choose a page in the menu.")
            , EmptyState.settings settings
            ]
        ]
