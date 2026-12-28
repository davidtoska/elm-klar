module Klar.Internal.RequiredWord exposing (hidden)

{-| The word "required" for screen readers, which the group controls
(`CheckboxGroup`, `ToggleGroup`) and the `Slider` need because ARIA has no
required state for their roles. The `*` after the label is hidden from screen
readers, so this text carries the meaning.
-}

import Html exposing (Html)
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)


{-| A visually hidden " (required)" (" (må fylles ut)" in Norwegian) to put at
the end of a label or legend.
-}
hidden : Locale -> Html msg
hidden locale =
    Html.span [ Internal.cls [ "klar-sr-only" ] ]
        [ Html.text (Locale.pick locale { nb = " (må fylles ut)", en = " (required)" }) ]
