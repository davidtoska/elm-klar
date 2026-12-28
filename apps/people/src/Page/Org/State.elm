module Page.Org.State exposing (Mode(..), Model, Msg(..))

{-| The model and messages of the organisation page, apart so the view and the
update can each live in their own module.
-}

import Api.Employee exposing (EmployeeOption, Report)
import Api.Org as Org exposing (Dept, DeptDetail, Member, Planned)
import Dict exposing (Dict)
import Klar.Api as KlarApi
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Submission as Submission
import Klar.Modal as Modal
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Splitter as Splitter
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Tree as Tree
import Klar.TreeSelect as TreeSelect
import Page.Org.Form exposing (FormMode, Which)
import Page.Org.Nodes exposing (NodeId)
import Ui.Conflict as Conflict
import Ui.Discard as Discard


type Mode
    = ByDepartment
    | ByReporting


type alias Model =
    { mode : Mode
    , tree : Tree.State NodeId
    , split : Splitter.State
    , picker : DatePicker.State
    , asOf : Maybe Date.Date
    , depts : Remote Org.Tree
    , planned : Remote (List Planned)
    , reports : Dict Int (Remote (List Report))
    , wanted : Maybe Int
    , shown : Maybe Int
    , detail : Remote DeptDetail
    , members : Remote (List Member)
    , memberTable : Table.State Int
    , notice : Maybe ( Theme.Tone, String )
    , formModal : Modal.State
    , formDiscard : Discard.State
    , formMode : FormMode
    , form : Form.State ()
    , formConflict : Maybe (List Conflict.Change)
    , headOptions : Remote (List (Select.Option String))
    , partnerOptions : Remote (List (Select.Option String))
    , moveModal : Modal.State
    , moveSelect : TreeSelect.State TreeSelect.Single Int
    , moving : Bool
    , confirm : ConfirmDialog.State
    , keys : KlarApi.Keys
    , formKeys : KlarApi.Keys
    }


type Msg
    = GotTree (Result Remote.Problem Org.Tree)
    | GotPlanned (Result Remote.Problem (List Planned))
    | GotReports Int (Result Remote.Problem (List Report))
    | GotDetail Int (Result Remote.Problem DeptDetail)
    | GotMembers Int (Result Remote.Problem (List Member))
    | TreeMsg Tree.Msg
    | RetryChildren NodeId
    | SplitMsg Splitter.Msg
    | ModeChanged Mode
    | PickerMsg DatePicker.Msg
    | ClearAsOf
    | Refresh
    | MemberTable Table.Msg
    | OpenMember Member
    | DismissNotice
    | OpenNew
    | OpenEdit
    | FormModalMsg Modal.Msg
    | FormMsg Form.Msg
    | GotOptions Which String (Result Remote.Problem (List EmployeeOption))
    | Save
    | Replied Submission.Ticket (KlarApi.Reply Dept)
    | FormDiscardMsg Discard.Msg
    | OpenMove
    | MoveModalMsg Modal.Msg
    | MoveSelectMsg (TreeSelect.Msg Int)
    | DoMove
    | Moved (KlarApi.Reply Dept)
    | CancelMove
    | AskClose
    | ConfirmMsg ConfirmDialog.Msg
    | CancelClose
    | DoClose
    | Closed (KlarApi.Reply ())
    | NoOp
