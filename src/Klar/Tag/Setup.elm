module Klar.Tag.Setup exposing (Attribute(..), Config, configure, removeAttrs)

{-| The attributes of [Klar.Tag](Klar-Tag), in a module of their own so that
`removeAttrs`, which only [Klar.MultiSelect](Klar-MultiSelect) needs (it moves
the focus between its chips with the keyboard), is not part of the public API.

Not for application code.

-}

import Html
import Klar.Color exposing (Color)
import Klar.Icon exposing (Icon)
import Klar.Locale as Locale exposing (Locale)
import Klar.Theme exposing (Size(..), Tone(..))


{-| A setting of a tag.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


{-| Everything the attributes set.
-}
type alias Config msg =
    { tone : Tone
    , icon : Maybe Icon
    , color : Maybe Color
    , onRemove : Maybe msg
    , removeId : Maybe String
    , removeLabel : Maybe String
    , removeAttrs : List (Html.Attribute msg)
    , outline : Bool
    , size : Size
    , locale : Locale
    }


{-| The settings the attributes make, later ones winning.
-}
configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { tone = Neutral
        , icon = Nothing
        , color = Nothing
        , onRemove = Nothing
        , removeId = Nothing
        , removeLabel = Nothing
        , removeAttrs = []
        , outline = False
        , size = Medium
        , locale = Locale.default
        }
        attributes


{-| Extra attributes for the remove button (a `tabindex`, an id, the handlers of a
roving focus). When the list is not empty, the button's own click and key handlers
are left out: these attributes handle both.
-}
removeAttrs : List (Html.Attribute msg) -> Attribute msg
removeAttrs attrs =
    Attribute (\config -> { config | removeAttrs = attrs })
