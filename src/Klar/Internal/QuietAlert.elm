module Klar.Internal.QuietAlert exposing (view)

{-| A compact alert that looks like `Klar.Alert` but has no live-region role. For a
notice that comes and goes while a separate region that is always on the page (empty
until then) says the same words, so that the screen reader hears a change of text and
not an inserted region (AGENTS.md rule 4).
-}

import Html exposing (Html)
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Theme exposing (Tone)


view : { tone : Tone, icon : Icon, title : Maybe String, actions : List (Html msg) } -> List (Html msg) -> Html msg
view config children =
    Html.div
        [ Internal.cls [ "klar-alert", "klar-alert--" ++ Internal.toneSuffix config.tone, "klar-alert--compact" ] ]
        [ Html.span [ Internal.cls [ "klar-alert__icon" ] ] [ Icon.sized Icon.Medium config.icon ]
        , Html.div [ Internal.cls [ "klar-alert__content" ] ]
            [ Internal.viewMaybe (\t -> Html.div [ Internal.cls [ "klar-alert__title" ] ] [ Html.text t ]) config.title
            , Html.div [ Internal.cls [ "klar-alert__message" ] ] children
            , Internal.viewIf (not (List.isEmpty config.actions))
                (Html.div [ Internal.cls [ "klar-alert__actions" ] ] config.actions)
            ]
        ]
