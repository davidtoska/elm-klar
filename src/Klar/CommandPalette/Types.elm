module Klar.CommandPalette.Types exposing (..)

{-| The private types of `Klar.CommandPalette`. Not exposed.

The public `Item` and `Section` wrap `ItemData` and `SectionData`, so that the
helpers can work on the data without importing the module that exposes them.

-}

import Klar.Icon exposing (Icon)
import Klar.Locale exposing (Locale)
import Klar.Remote exposing (Problem, Remote)
import Klar.Settings exposing (Settings)
import Klar.Shortcut as Shortcut


{-| The highlighted entry and the part of the list that must be visible.
-}
type alias Reveal =
    { key : String
    , top : Int
    , bottom : Int
    }


type alias ItemData msg =
    { id : Maybe String
    , label : String
    , description : Maybe String
    , icon : Maybe Icon
    , shortcut : Maybe Shortcut.Keys
    , keywords : List String
    , commands : List String
    , disabled : Maybe String
    , onSelect : msg
    }


type SectionData msg
    = StaticSection String (List (ItemData msg))
    | RemoteSection
        { title : String
        , remote : Remote (List (ItemData msg))
        , onRetry : Maybe msg
        , emptyText : Maybe String
        }


type alias Config msg =
    { sections : List (SectionData msg)
    , recent : List (ItemData msg)
    , placeholder : Maybe String
    , label : Maybe String
    , emptyText : Maybe String
    , locale : Locale
    , settings : Settings
    }


{-| A section as it is drawn: `busy` while its items are being refreshed (or the
query has not settled yet), `old` with "Old data from 14:05" when the last
refresh failed.
-}
type alias Block msg =
    { key : String
    , title : String
    , busy : Bool
    , old : Maybe String
    , body : List (Body msg)
    }


type Body msg
    = EntryBody (ItemData msg) String
    | LoadingBody
    | FailureBody Problem String (Maybe msg)
    | EmptyBody String


type alias PlacedBlock msg =
    { id : String
    , title : String
    , busy : Bool
    , old : Maybe String
    , rows : List (PlacedRow msg)
    }


type PlacedRow msg
    = EntryRow (Placed msg)
    | LoadingRow
    | FailureRow Problem String (Maybe msg)
    | EmptyRow String


type alias Placed msg =
    { key : String
    , index : Int
    , item : ItemData msg
    , top : Int
    , revealTop : Int
    }
