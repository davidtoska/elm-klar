module Klar.MultiSelect.Types exposing
    ( Config
    , Inner
    , Said(..)
    , append
    , chipId
    , defaultConfig
    , fresh
    , listboxId
    , popupId
    , removeValue
    , searchId
    )

{-| The plain data of `Klar.MultiSelect`: the record inside its `State`, what the
field last said to a screen reader, the settings, the ids of the parts, and the pure
changes of the chosen values. Unexposed; the types `State`, `Msg` and `Attribute`
stay in `Klar.MultiSelect`, so that they stay opaque.
-}

import Klar.Field as Field
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.MultiSelect.Chosen exposing (AllChosen, Selected, dedupeBy)
import Klar.Remote exposing (Remote(..))
import Klar.Select exposing (Option)
import Klar.Select.Option as Option
import Klar.Select.Popup as Popup
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Size(..))
import Klar.VirtualList as VirtualList


{-| Everything the state keeps track of.
-}
type alias Inner id =
    { id : String
    , open : Bool
    , query : String
    , searched : String
    , wait : Int
    , highlighted : Maybe Int
    , selected : List (Selected id)
    , list : VirtualList.State
    , cache : Maybe (Popup.Cache id)
    , said : Maybe Said
    , saidTicket : Int
    , fromCode : Bool
    , allChosen : Maybe (AllChosen id)

    -- the field was disabled while its list was open and holds the focus the list had:
    -- a button with the real `disabled` would drop it
    , held : Bool
    }


{-| What the field last told a screen reader about a change made from the closed
field (in the open list, the status line under the list says it).
-}
type Said
    = RemovedValue (Maybe String)
    | RemovedAll


{-| A closed multi select with nothing chosen.
-}
fresh : String -> Inner id
fresh id =
    { id = id
    , open = False
    , query = ""
    , searched = ""
    , wait = 0
    , highlighted = Nothing
    , selected = []
    , list = VirtualList.init (listboxId id)
    , cache = Nothing
    , said = Nothing
    , saidTicket = 0
    , fromCode = False
    , allChosen = Nothing
    , held = False
    }


listboxId : String -> String
listboxId id =
    id ++ "-listbox"


chipId : String -> Int -> String
chipId id index =
    id ++ "-chip-" ++ String.fromInt index


searchId : String -> String
searchId id =
    id ++ "-search"


popupId : String -> String
popupId id =
    id ++ "-popup"


{-| Adds options that are not chosen yet, in their order.
-}
append : List (Option id) -> Inner id -> Inner id
append options state =
    { state
        | selected = state.selected ++ List.map (\opt -> { value = Option.value opt, option = Just opt }) (dedupeBy Option.value options)
    }


removeValue : id -> Inner id -> Inner id
removeValue v state =
    { state
        | selected = List.filter (\sel -> sel.value /= v) state.selected
        , allChosen = Nothing
    }


type alias Config id msg =
    { field : Field.Config
    , options : Remote (List (Option id))
    , freshness : Freshness
    , serverSearch : Bool
    , placeholder : Maybe String
    , searchPlaceholder : Maybe String
    , clearable : Bool
    , creatable : Maybe (String -> id)
    , valueText : Maybe (id -> String)
    , disabled : Bool
    , readOnly : Bool
    , size : Size
    , visibleRows : Int
    , locale : Locale
    , settings : Settings
    , onRetry : Maybe msg
    , maxSelected : Maybe Int
    , maxVisibleChips : Maybe Int
    }


defaultConfig : Config id msg
defaultConfig =
    { field = Field.empty
    , options = Loaded []
    , freshness = Freshness.Fresh
    , serverSearch = False
    , placeholder = Nothing
    , searchPlaceholder = Nothing
    , clearable = False
    , creatable = Nothing
    , valueText = Nothing
    , disabled = False
    , readOnly = False
    , size = Medium
    , visibleRows = 8
    , locale = Locale.default
    , settings = Settings.default
    , onRetry = Nothing
    , maxSelected = Nothing
    , maxVisibleChips = Nothing
    }
