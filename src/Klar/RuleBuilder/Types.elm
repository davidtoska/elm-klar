module Klar.RuleBuilder.Types exposing (Action(..), Config, Ctx, ImportProblem(..), Inner, Panel(..), Position, Undo, UndoReason(..))

{-| What the parts of the rule builder share: its state, its settings and its messages.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Field as Field
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Remote exposing (Remote(..))
import Klar.Rule as Rule exposing (Combinator(..), Field, Rule(..))
import Klar.RuleBuilder.Editor as Editor
import Klar.RuleBuilder.Support as Support
import Klar.RuleBuilder.Texts exposing (Texts, texts)
import Klar.Settings as Settings exposing (Settings)
import Set exposing (Set)


type alias Inner =
    { id : String
    , rule : Rule
    , collapsed : Set Int
    , touched : Set Int
    , revealed : Bool
    , menus : Dict Int Menu.State
    , panel : Panel
    , importText : String
    , importProblem : Maybe ImportProblem
    , undo : Maybe Undo
    , controls : Editor.Controls
    }


type Panel
    = NoPanel
    | JsonPanel
    | ImportPanel


type ImportProblem
    = NotJson
    | NotARule
    | TooDeep Int Int
    | Negated


type alias Undo =
    { reason : UndoReason
    , rule : Rule
    , focus : String
    }


type UndoReason
    = RemovedCondition
    | RemovedGroup
    | ClearedAll
    | ImportedRule


type Action
    = EditorMsg Editor.Msg
    | CombinatorPicked Int Combinator
    | NegationToggled Int (Maybe String) -- the id to focus when the box goes away (`noNegation`)
    | CollapseToggled Int
    | ConditionAdded Int (Maybe ( String, Support.Info ))
    | GroupAdded Int (Maybe ( String, Support.Info ))
    | Removed Int
    | Duplicated Int
    | Moved Int Int
    | MenuMsg Int Menu.Msg
    | ClearClicked
    | UndoClicked
    | PanelToggled Panel
    | ImportTyped String
    | ImportApplied { maxDepth : Int, negation : Bool }
    | DownloadClicked String
    | NoOp


type alias Config row msg =
    { fields : List (Field row)
    , locale : Locale
    , matchCount : Remote Int
    , totalCount : Maybe Int
    , onRetry : Maybe msg
    , settings : Settings
    , json : Bool
    , importJson : Bool
    , maxDepth : Int
    , ariaLabel : Maybe String
    , field : Field.Config
    , actions : List (Html msg)
    , emptyText : Maybe String
    , negation : Bool
    }


type alias Ctx row msg =
    { toMsg : Action -> msg
    , config : Config row msg
    , state : Inner
    , issues : Dict Int String
    , texts : Texts
    }


type alias Position =
    { index : Int
    , count : Int
    }
