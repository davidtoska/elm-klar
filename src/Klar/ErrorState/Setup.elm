module Klar.ErrorState.Setup exposing (Attribute(..), Config, silent)

{-| The attributes of [Klar.ErrorState](Klar-ErrorState), in a module of their own so
that `silent`, which only [Klar.RemoteView](Klar-RemoteView) needs (its body already
has a status region that says the failure), is not part of the public API.
-}

import Html exposing (Html)
import Klar.Locale exposing (Locale)


{-| A setting of an error state.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


{-| Everything the attributes set.
-}
type alias Config msg =
    { onRetry : Maybe msg
    , actions : List (Html msg)
    , compact : Bool
    , headingLevel : Maybe Int
    , polite : Bool
    , silent : Bool
    , locale : Locale
    }


{-| No live region role at all: something around the error state already says the
failure.
-}
silent : Attribute msg
silent =
    Attribute (\config -> { config | silent = True })
