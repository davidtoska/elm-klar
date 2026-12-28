module Klar.Tree.Types exposing (..)

{-| The types of `Klar.Tree` that do not mention its opaque types (`Node`,
`State`, `Msg`, `Attribute`): the state record, the click mode and open request
a message carries, the settings record, the texts, the places of the flat list and
the check count. It is not exposed: `Klar.Tree` imports it. The opaque types stay
in `Klar.Tree`, because only the module that defines them can show them in its docs.
-}

import Dict exposing (Dict)
import Klar.EmptyState as EmptyState
import Klar.Locale exposing (Locale)
import Klar.Settings exposing (Settings)
import Set exposing (Set)


type alias StateData =
    { id : String
    , expanded : Set String
    , selected : Set String
    , anchor : Maybe String
    , checked : Set String
    , focused : Maybe String
    , pendingFocus : Maybe String
    , query : String
    , searched : String
    , wait : Int
    , flips : Set String
    , extra : Dict String Int
    , typeahead : String
    , typeaheadSeq : Int
    , requests : List String
    , scrollTop : Float
    }


type ClickMode
    = Replace
    | ReplaceOrClear
    | Toggle
    | Range


type alias OpenRequest =
    { id : String
    , open : Bool
    , forced : Bool
    , load : Bool
    , focus : Bool
    }


type alias Config id msg =
    { label : Maybe String
    , multiSelect : Bool
    , allowEmptySelection : Bool
    , checkboxes : Bool
    , filterBox : Bool
    , filterPlaceholder : Maybe String
    , onOpen : Maybe (id -> msg)
    , onRetry : Maybe msg
    , onRetryChildren : Maybe (id -> msg)
    , compact : Bool
    , maxHeight : Maybe Int
    , maxChildren : Int
    , virtual : Maybe { rowHeight : Int, height : Int }
    , emptyState : List (EmptyState.Attribute msg)
    , locale : Locale
    , settings : Settings
    }


type alias Texts =
    { filterLabel : String
    , filterPlaceholder : String
    , loading : String
    , loadingNode : String -> String
    , load : String
    , retry : String
    , retryNode : String -> String
    , emptyBranch : String
    , noMatches : String
    , matches : Int -> String
    , showMore : Int -> String
    , noNodes : String
    }


{-| Where the node rows stand in the flat list, for `Follow`: the node ids in
order, how many places the list has, and the nodes that have status rows below
them, with how many (usually none). Made only when a key is pressed or the focus
arrives (in the decoder), never for each view; the ids are the same list a `Step`
carries. A Msg holds no function, so it is plain data.
-}
type alias Places =
    { ids : List String
    , count : Int
    , statuses : List ( String, Int )
    }


{-| The three numbers that put a node in the tree for a screen reader. `index`
counts from 0 among `total` siblings (all of them, also the ones a "Show more"
row keeps back), `depth` from 0.
-}
type alias Place =
    { level : Int
    , setsize : Int
    , posinset : Int
    }


{-| How many leaves below a node can be checked, and how many of them are.
-}
type alias CheckCount =
    { leaves : Int, checked : Int }


noChecks : CheckCount
noChecks =
    { leaves = 0, checked = 0 }
