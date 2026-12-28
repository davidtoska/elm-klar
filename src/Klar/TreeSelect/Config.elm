module Klar.TreeSelect.Config exposing (Config, defaults)

{-| The settings of a field, which the attributes of `Klar.TreeSelect` change.
-}

import Klar.Field as Field
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Picking exposing (Node)
import Klar.Remote exposing (Remote(..))
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Size(..))


type alias Config id msg =
    { field : Field.Config
    , nodes : Remote (List (Node id))
    , freshness : Freshness
    , settings : Settings
    , placeholder : Maybe String
    , searchPlaceholder : Maybe String
    , clearable : Bool
    , valueText : Maybe (id -> String)
    , disabled : Bool
    , readOnly : Bool
    , size : Size
    , visibleRows : Int
    , maxVisibleChips : Int
    , locale : Locale
    , onRetry : Maybe msg
    , onRetryChildren : Maybe (id -> msg)
    , leavesOnly : Bool

    -- set by `view`: the cache is for these nodes (one comparison per draw)
    , sameNodes : Bool
    }


{-| The settings of a field without attributes.
-}
defaults : Config id msg
defaults =
    { field = Field.empty
    , nodes = Loaded []
    , freshness = Freshness.Fresh
    , settings = Settings.default
    , placeholder = Nothing
    , searchPlaceholder = Nothing
    , clearable = False
    , valueText = Nothing
    , disabled = False
    , readOnly = False
    , size = Medium
    , visibleRows = 8
    , maxVisibleChips = 3
    , locale = Locale.default
    , onRetry = Nothing
    , onRetryChildren = Nothing
    , leavesOnly = False
    , sameNodes = False
    }
