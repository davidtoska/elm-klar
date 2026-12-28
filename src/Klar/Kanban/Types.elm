module Klar.Kanban.Types exposing (Action(..), CardSave(..), ColumnData, Config, Content, Data, Env, Note(..), Readiness(..), Reason(..), Session, Snapshot, Stage, Verdict)

{-| What the parts of the board share: the state it keeps, its settings, the
messages and the stages and moves it reasons about.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings exposing (Settings)
import Set


type alias ColumnData columnId card =
    { id : columnId, title : String, cards : Remote (List card), limit : Maybe Int, soft : Bool, cut : Int }


{-| Whether a stage can take part in a move now: `Ready` is loaded and fresh. The others
keep cards out (and in), each with its own reason. `Waiting` and `Broken` have no cards.
-}
type Readiness
    = Ready
    | Waiting
    | Broken
    | Busy
    | Old


{-| `unloaded` counts the cards the server has in the stage beyond those given
(`withTotalCount`); they count against its limit but take no place in a move.
-}
type alias Stage =
    { key : String, cards : List String, unloaded : Int, limit : Maybe Int, soft : Bool, ready : Readiness }


type alias Snapshot =
    List Stage


type alias Session =
    { card : String, source : String, target : String, position : Int, origin : Int, title : String, snapshot : Snapshot }


{-| What the polite status region says after the last interaction. Every note names the
stage and the place in words, so a screen reader user hears the same as a sighted one
sees (the dnd-kit announcement model: picked up, over, dropped, cancelled).
-}
type Note
    = Quiet
    | Picked Session
    | Placed { target : String, at : Int, total : Int, skipped : List String, unready : List String, over : Maybe Int }
    | Submitted String String Int
    | Returned String
    | Cancelled Session
    | Full String
    | Unavailable String Readiness
    | EndOfStages (List String) (List String)
    | Changed
    | Revealed String Int
    | Refused String Bool


type alias Data =
    { id : String
    , session : Maybe Session
    , serial : Int
    , last : Maybe Session
    , note : Note
    , collapsed : Set.Set String
    , shown : Dict String Int
    , away : Bool
    }


{-| The place a confirmation was drawn for and the application's rule's verdict on it
(`validateMove`). They travel together: a handler from an older view (two keys in one
frame) names its own place, and `update` does not confirm another place with its verdict.
-}
type alias Verdict =
    { target : String, position : Int, refusal : Maybe String }


type Action
    = Begin Session
    | SelectColumn String Snapshot
    | SelectPosition Int
    | StepColumn Int Snapshot
    | StepPosition Int
    | First
    | Last
    | Commit Snapshot Verdict
    | FocusAway Bool
    | Cancel
    | Leave
    | Toggle String
    | ShowMore String Int String
    | Retried String
    | RetriedSave String
    | SourceLost String
    | NoOp


{-| Why a request or a view of the board is refused.
-}
type Reason
    = InvalidBoard
    | BoardChanged
    | ColumnFull
    | InvalidMove


type alias Config cardId msg =
    { onOpen : Maybe (cardId -> msg), disabled : Bool, headingLevel : Int, onRetry : Maybe msg, onRetryColumn : Maybe (String -> Maybe msg), saves : Maybe (cardId -> Remote ()), onRetrySave : Maybe (cardId -> msg), validateMove : Maybe (cardId -> Session -> Maybe String), overLimit : Bool, locale : Locale, settings : Settings }


{-| Where a card's save stands, read from its `Remote ()` (see `saves`).
-}
type CardSave
    = Saving
    | Saved
    | NotSaved { problem : Remote.Problem, retrying : Bool }


{-| What the card and column views need to know about the application's data.
-}
type alias Content cardId columnId card msg =
    { cardIds : Ids cardId
    , columnIds : Ids columnId
    , cardId : card -> cardId
    , title : card -> String
    , content : card -> Html msg
    }


{-| Everything one drawing of the board shares between its columns and cards.
-}
type alias Env cardId columnId card msg =
    { toMsg : Action -> msg
    , c : Config cardId msg
    , data : Content cardId columnId card msg
    , state : Data
    , current : Snapshot
    , good : Bool
    , available : Bool
    , sessionIntact : Bool
    , refusal : Maybe String
    }
