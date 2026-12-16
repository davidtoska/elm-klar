module Page.ReconcileTypes exposing (Kind(..), Model, Msg(..), ids, lineOf, rowId)

{-| The state and the messages of the reconciliation workbench, shared by its update and its view.
-}

import Api
import Api.Bank
import Api.Reconcile as R exposing (Line, Suggestion)
import Context exposing (Context)
import Copy
import Copy.Bank as Bank
import Copy.Reconcile as T
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Kbd as Kbd
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay exposing (Overlay)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Splitter as Splitter
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Ledger.Suggest as Suggest
import Page.ReconcileDialog as Dialog
import Route
import Ui exposing (Effect(..))


type alias Model =
    { account : Int
    , accounts : Remote (List Api.Bank.BankAccount)
    , exact : Remote R.Exact
    , lines : Remote (List Line)
    , total : Int
    , page : Int
    , status : String
    , selected : Maybe Int
    , suggestions : Remote (List Suggestion)
    , detail : Remote R.Detail
    , split : Splitter.State
    , toasts : Toast.State Msg
    , confirm : ConfirmDialog.State
    , shortcuts : Shortcut.State
    , keys : Api.Keys
    , busy : Bool
    , failure : Maybe Api.Failure
    , lastMatched : Maybe Int
    , dialog : Dialog.Model
    }


type Kind
    = Matching
    | Ignoring
    | Restoring
    | Unmatching
    | Undoing


type Msg
    = GotAccounts (Result Api.Failure (List Api.Bank.BankAccount))
    | GotExact (Result Api.Failure R.Exact)
    | GotLines Int (Result Api.Failure ( List Line, Int ))
    | GotSuggestions Int (Result Api.Failure (List Suggestion))
    | GotDetail Int (Result Api.Failure R.Detail)
    | StatusChosen String
    | Choose Int
    | LoadMore
    | Reload
    | Move Int
    | AcceptNth Int
    | AcceptAdvance Int
    | OpenDialog Dialog.Mode
    | DialogMsg Dialog.Msg
    | IgnoreSelected
    | RestoreSelected
    | UnmatchSelected
    | UndoLast
    | UndoLine Int
    | Acted Kind Int (Result Api.Failure R.Detail)
    | AskExact
    | ConfirmExact
    | CancelExact
    | Exacted (Result Api.Failure R.Accepted)
    | UndoBatch Int
    | BatchUndone (Result Api.Failure R.Accepted)
    | SplitMsg Splitter.Msg
    | ToastMsg Toast.Msg
    | ConfirmMsg ConfirmDialog.Msg
    | ShortcutMsg Shortcut.Msg
    | Dismiss
    | NoOp


ids : Model -> List Int
ids model =
    Remote.withDefault [] model.lines |> List.map .id


lineOf : Model -> Maybe Line
lineOf model =
    model.selected
        |> Maybe.andThen (\id -> Remote.withDefault [] model.lines |> List.filter (\l -> l.id == id) |> List.head)


rowId : Int -> String
rowId id =
    "reconcile-line-" ++ String.fromInt id
