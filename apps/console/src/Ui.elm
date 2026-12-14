module Ui exposing (frame, pageHeader, statusTone)

{-| Small helpers the page modules share: the page frame and the status tones. Nothing here
knows a screen.
-}

import Html exposing (Html)
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Theme as Theme


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "trial" ->
            Theme.Info

        "active" ->
            Theme.Success

        "suspended" ->
            Theme.Warning

        "pendingDeletion" ->
            Theme.Danger

        _ ->
            Theme.Neutral


pageHeader : { title : String, subtitle : String, actions : List (Html msg) } -> Html msg
pageHeader config =
    PageHeader.view
        ([ PageHeader.title config.title ]
            ++ (if String.isEmpty config.subtitle then
                    []

                else
                    [ PageHeader.subtitle config.subtitle ]
               )
            ++ (if List.isEmpty config.actions then
                    []

                else
                    [ PageHeader.actions config.actions ]
               )
        )


{-| The frame of a page: the header, then the body.
-}
frame : { title : String, subtitle : String, actions : List (Html msg) } -> Html msg -> Html msg
frame config body =
    Layout.stack [ Layout.gap 4 ] [ pageHeader config, body ]
