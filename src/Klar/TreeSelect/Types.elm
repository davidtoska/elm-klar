module Klar.TreeSelect.Types exposing (Action(..), Cache, Chosen, Data, Env, Move(..), Pick, Pos(..), popupId, rowDomId, searchId, treeId)

{-| What the parts of the tree select share: what a field keeps in its state, the
messages, and the ids of the elements of the popup.
-}

import Dict exposing (Dict)
import Klar.Picking exposing (Node)
import Klar.Picking.Cover as Cover
import Klar.Picking.Index as Index exposing (Index)
import Klar.VirtualList as VirtualList
import Set exposing (Set)


{-| Everything one field keeps track of, which `Klar.TreeSelect.State` wraps.
-}
type alias Data id =
    { id : String
    , multiple : Bool
    , open : Bool
    , query : String
    , highlighted : Maybe Pos
    , revealed : Bool
    , expanded : Set String
    , flips : Set String
    , chosen : Dict String (Chosen id)
    , cover : Set String
    , next : Int
    , list : VirtualList.State
    , cache : Maybe (Cache id)
    , requested : List id

    -- a copy of `TreeSelect.leavesOnly` (view config, not state): every message
    -- from the view brings it again, and `setValues` and the chips, which have
    -- no message of the view, use the last one
    , leavesOnly : Bool
    }


{-| A node the user chose: the id as the application gave it, the place in the
order of choosing, and the label when the component has seen the node.
-}
type alias Chosen id =
    { id : id
    , order : Int
    , label : Maybe String
    }


{-| A row that can be highlighted: a node, or the failure under a node.
-}
type Pos
    = AtNode String
    | AtRetry String


{-| What the component works out from the nodes, so that it happens once per
change (a key press, a keystroke) and not on every draw.
-}
type alias Cache id =
    { nodes : List (Node id)
    , index : Index id
    , filterOf : String
    , filter : Maybe Index.Filter
    , derivedFor : Set String
    , derived : Cover.Derived
    , rows : Index.Rows id

    -- what the rows were worked out for (with the same index and filter);
    -- Nothing when they must be worked out again
    , rowsFor : Maybe { expanded : Set String, flips : Set String }
    }


type alias Pick id =
    { id : id
    , key : String
    , label : Maybe String
    }


{-| What the component needs to know about the nodes in one place, so that
messages from the view hand it over.
-}
type alias Env id =
    { nodes : List (Node id)
    , visibleRows : Int
    , canRetry : Bool
    , leavesOnly : Bool
    }


{-| The messages of a field, which `Klar.TreeSelect.Msg` wraps.
-}
type Action id
    = Open (Env id) String
    | Close
    | Dismiss
    | QueryChanged (Env id) String
    | Backspace (Env id)
    | Key (Env id) Move
    | Hover (Env id) Pos
    | Choose (Env id) String
    | ToggleOpen (Env id) String
    | Remove String
    | RemoveLast
    | Clear
    | FocusSearch
    | SearchFocused (Env id)
    | ListMsg VirtualList.Msg
    | NoOp


{-| A key that moves through the rows.
-}
type Move
    = Down
    | Up
    | PageDown
    | PageUp
    | First
    | Last
    | Enter
    | Space
    | Right
    | Left
    | Star


treeId : String -> String
treeId domId =
    domId ++ "-tree"


searchId : String -> String
searchId domId =
    domId ++ "-search"


popupId : String -> String
popupId domId =
    domId ++ "-popup"


rowDomId : String -> Int -> String
rowDomId domId index =
    domId ++ "-row-" ++ String.fromInt index
