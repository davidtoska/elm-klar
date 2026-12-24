module Klar.EmptyState.Setup exposing (Attribute(..), Config, configure, titleText)

{-| The attributes of [Klar.EmptyState](Klar-EmptyState), in a module of their own so that
a component that announces its empty state (`Klar.Internal.Collection`) can read the title
the attributes give, without making that part of the public API.
-}

import Html exposing (Html)
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)


{-| A setting of an empty state.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


{-| Everything the attributes set.
-}
type alias Config msg =
    { icon : Icon
    , title : Maybe String
    , description : Maybe String
    , actions : List (Html msg)
    , compact : Bool
    , headingLevel : Maybe Int
    , locale : Locale
    }


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { icon = Icon.inbox
        , title = Nothing
        , description = Nothing
        , actions = []
        , compact = False
        , headingLevel = Nothing
        , locale = Locale.default
        }
        attributes


{-| The title as it is drawn: the default without one, and `Nothing` for a blank one.
-}
titleText : Config msg -> Maybe String
titleText config =
    case config.title of
        Just text ->
            Internal.nonEmpty text

        Nothing ->
            Just (Locale.pick config.locale { nb = "Ingenting å vise", en = "Nothing to show" })
