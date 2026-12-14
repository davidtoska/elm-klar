module Klar.Transfer.Types exposing (Action(..), Both, Cache, Config, Data, Env, Move(..), RowConfig, Side(..), other, pick, put)

{-| What the parts of the transfer share: what a field keeps in its state, its settings,
the messages and the moves.

Not for application code.

-}

import Array exposing (Array)
import Dict exposing (Dict)
import Klar.Field as Field
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Picking.Texts as Texts exposing (Texts)
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Select exposing (Option)
import Klar.Settings as Settings exposing (Settings)
import Klar.Transfer.Lists as Lists exposing (Chosen, PaneRow, Source)
import Klar.VirtualList as VirtualList
import Set exposing (Set)


type Side
    = Available
    | ChosenSide


{-| One value for each list.
-}
type alias Both a =
    { available : a
    , chosen : a
    }


type alias Data id =
    { id : String
    , chosen : List (Chosen id)
    , chosenKeys : Set String
    , queries : Both String
    , searched : String
    , wait : Int
    , marks : Both (Set String)
    , cursors : Both (Maybe String)
    , anchors : Both (Maybe String)
    , ranges : Both (Set String)
    , lists : Both VirtualList.State
    , typed : { buffer : String, seq : Int }
    , announcement : Maybe { text : String, tick : Int }
    , ticks : Int
    , cache : Maybe (Cache id)
    }


type alias Cache id =
    { options : List (Option id)
    , order : Lists.Order
    , serverSearch : Bool
    , source : Source id
    , rows : Both (Array (PaneRow id))
    , positions : Both (Dict String Int)
    }


{-| What the messages from the view hand over.
-}
type alias Env id =
    { options : List (Option id)
    , source : Source id
    , order : Lists.Order
    , visibleRows : Int
    , titles : Both String
    , locale : Locale
    , serverSearch : Bool
    }


{-| What the controls send; `Klar.Transfer.Msg` wraps it.
-}
type Action id
    = Mark Side (Env id) String Bool
    | MarkAll Side (Env id) Bool
    | MoveMarked Side (Env id)
    | MoveEverything Side (Env id)
    | MoveOne Side (Env id) String
    | QueryChanged Side (Env id) String
    | Key Side (Env id) Move
    | Typed Side (Env id) String
    | ClearTyped Int
    | Settle Int
    | FocusList Side
    | FocusFilter Side
    | Rearrange Lists.Placement (Env id)
    | Warm (Env id)
    | ListMsg Side VirtualList.Msg
    | NoOp


type Move
    = Down
    | Up
    | PageDown
    | PageUp
    | First
    | Last
    | ExtendDown
    | ExtendUp
    | ToggleMark
    | MarkEverything
    | Enter
    | Transfer
    | TransferAll


type alias Config id msg =
    { field : Field.Config
    , items : Remote (List (Option id))
    , freshness : Freshness
    , settings : Settings
    , ids : Maybe (Ids id)
    , titles : Maybe (Both String)
    , order : Lists.Order
    , valueText : Maybe (id -> String)
    , disabled : Bool
    , readOnly : Bool
    , visibleRows : Int
    , locale : Locale
    , onRetry : Maybe msg
    , serverSearch : Bool
    }


type alias RowConfig id msg =
    { toMsg : Action id -> msg
    , config : Config id msg
    , t : Texts
    , env : Env id
    , data : Data id
    , side : Side
    , cursorKey : Maybe String
    , interactive : Bool
    }


pick : Side -> Both a -> a
pick side both =
    case side of
        Available ->
            both.available

        ChosenSide ->
            both.chosen


put : Side -> a -> Both a -> Both a
put side value_ both =
    case side of
        Available ->
            { both | available = value_ }

        ChosenSide ->
            { both | chosen = value_ }


other : Side -> Side
other side =
    case side of
        Available ->
            ChosenSide

        ChosenSide ->
            Available
