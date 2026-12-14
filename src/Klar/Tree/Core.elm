module Klar.Tree.Core exposing (..)

{-| The node, its children and the message of `Klar.Tree`, without the wrappers that make `Node` and `Msg` opaque. Not exposed.
-}

import Klar.Icon as Icon exposing (Icon)
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Remote as Remote exposing (Remote)
import Klar.Search as Search
import Klar.Theme as Theme exposing (Tone)
import Klar.Tree.Types exposing (..)


type Node id
    = Node (NodeData id)


type alias NodeData id =
    { id : String
    , value : id
    , label : String
    , icon : Maybe Icon
    , description : Maybe String
    , keywords : List String
    , count : Maybe Int
    , badge : Maybe ( Tone, String )
    , amount : Maybe String
    , disabled : Bool
    , children : Children id

    -- The label, description and keywords normalized for the filter, made
    -- when the node is built: a tree kept in the model normalizes each node
    -- once, not once per keystroke.
    , haystack : String
    }


haystackOf : NodeData id -> String
haystackOf n =
    Search.normalize (String.join " " (n.label :: Maybe.withDefault "" n.description :: n.keywords))


type Children id
    = Leaf
    | Branch (List (Node id))
    | Lazy (Remote (List (Node id)))
    | LazyKept Freshness (List (Node id))


make : Ids id -> id -> String -> Children id -> Node id
make ids id label children =
    Node
        { id = Ids.toKey ids id
        , value = id
        , label = label
        , icon = Nothing
        , description = Nothing
        , keywords = []
        , count = Nothing
        , badge = Nothing
        , amount = Nothing
        , disabled = False
        , children = children
        , haystack = Search.normalize label
        }


childNodes : Children id -> List (Node id)
childNodes children =
    case children of
        Branch nodes ->
            nodes

        Lazy (Remote.Loaded nodes) ->
            nodes

        LazyKept _ nodes ->
            nodes

        _ ->
            []


isExpandable : Children id -> Bool
isExpandable children =
    case children of
        Leaf ->
            False

        Branch nodes ->
            not (List.isEmpty nodes)

        Lazy _ ->
            True

        LazyKept _ _ ->
            True


{-| A lazy node whose children are being loaded or not asked for yet. A pattern,
not `==`, which would compare the children deeply on every drawn row.
-}
lazyLoading : Children id -> Bool
lazyLoading children =
    case children of
        Lazy Remote.Loading ->
            True

        Lazy Remote.NotAsked ->
            True

        _ ->
            False


lazyBusy : Children id -> Bool
lazyBusy children =
    case children of
        LazyKept freshness _ ->
            Freshness.busy freshness

        _ ->
            False


isUnloaded : Children id -> Bool
isUnloaded children =
    -- A pattern, not `==`: this runs for every row on screen.
    case children of
        Lazy Remote.NotAsked ->
            True

        _ ->
            False


expandableIds : List (Node id) -> List String
expandableIds nodes =
    List.concatMap
        (\(Node n) ->
            if isExpandable n.children then
                n.id :: expandableIds (childNodes n.children)

            else
                []
        )
        nodes


type Action
    = SetOpen OpenRequest
    | OpenMany (List OpenRequest)
    | Click String ClickMode (List String)
    | ToggleCheck (List String) Bool String
    | Focused String
    | FocusDone String
    | MoveFocus String
    | Refocus String
    | Step Int (List String)
    | StepRange Int (List String) (List String)
    | Guard String Action
    | QueryChanged String
    | SettleQuery Int
    | ClearQuery
    | ShowMore String Int String
    | TypeAhead String (List ( String, String ))
    | ClearTypeahead Int
    | RequestChildren String
    | SelectAll (List String)
    | Scrolled Float
    | Follow Int Int Places Action
    | Noop
