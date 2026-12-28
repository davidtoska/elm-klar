module Klar.Cascader.Types exposing (Action(..), Cache, Config, Data, Env, Move(..), Pos(..), Step)

{-| What the parts of the cascader share: what a field keeps in its state, its
settings, the messages and the moves.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Klar.Cascader.Columns as Columns exposing (Column)
import Klar.Field as Field
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Picking as Picking exposing (Node)
import Klar.Picking.Index as Index exposing (Index)
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Size(..))
import Klar.VirtualList as VirtualList


type alias Data id =
    { id : String
    , open : Bool
    , query : String
    , path : List (Step id)
    , trail : List String
    , cursor : Maybe Pos
    , revealed : Bool
    , found : Maybe Int
    , lists : Dict Int VirtualList.State
    , results : VirtualList.State
    , cache : Maybe (Cache id)
    , requested : List id
    }


{-| One node of the chosen path: the id as the application gave it, its key, and
its label when the component has seen the node.
-}
type alias Step id =
    { id : id
    , key : String
    , label : Maybe String
    }


{-| A row that can be highlighted: a node, or the failure under a branch.
-}
type Pos
    = AtNode String
    | AtRetry String


type alias Cache id =
    { nodes : List (Node id)
    , anyNode : Bool
    , separator : String
    , index : Index id
    , searchables : Maybe (Array Columns.Searchable)
    , resultsFor : String
    , results : Array Columns.Result
    , columns : List Column
    }


{-| What the messages from the view hand over: the nodes and the settings that the
rules for choosing depend on.
-}
type alias Env id =
    { nodes : List (Node id)
    , anyNode : Bool
    , separator : String
    , visibleRows : Int
    , canRetry : Bool
    }


type Move
    = Down
    | Up
    | PageDown
    | PageUp
    | First
    | Last
    | Enter
    | Right
    | Left


type alias Config id msg =
    { field : Field.Config
    , nodes : Remote (List (Node id))
    , freshness : Freshness
    , settings : Settings
    , anyNode : Bool
    , separator : String
    , placeholder : Maybe String
    , searchPlaceholder : Maybe String
    , clearable : Bool
    , valueText : Maybe (id -> String)
    , disabled : Bool
    , readOnly : Bool
    , size : Size
    , visibleRows : Int
    , locale : Locale
    , onRetry : Maybe msg
    , onRetryChildren : Maybe (id -> msg)
    }


{-| The messages of the cascader: what its `Msg` wraps.
-}
type Action id
    = Open (Env id) String
    | Close
    | Dismiss
    | QueryChanged (Env id) String
    | Backspace (Env id)
    | Key (Env id) Move
    | Pick (Env id) String
    | Choose (Env id) String
    | Clear
    | FocusSearch
    | SearchFocused (Env id)
    | ColumnList Int VirtualList.Msg
    | ResultsList VirtualList.Msg
    | NoOp
