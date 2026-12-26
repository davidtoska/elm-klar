module Page.ProjectSettings.Types exposing (Model, Msg(..))

{-| The state and the messages of a project's settings.
-}

import Api exposing (Failure, Label, ProjectDetail)
import Json.Encode as E
import Klar.ConfirmDialog as ConfirmDialog
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Submission as Submission
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Page.ProjectSettings.General as General exposing (encode, fields, fill, form)
import Route exposing (ProjectTab(..), ProjectsTarget(..))


type alias Model =
    { key : String
    , tab : ProjectTab
    , detail : Remote ProjectDetail
    , form : Form.State ()
    , base : Maybe General.Base
    , conflict : Maybe ProjectDetail
    , resolver : ConflictResolver.State
    , keys : Api.KeyBook
    , archiveDialog : ConfirmDialog.State
    , unassignDialog : ConfirmDialog.State
    , pendingMembers : List Int
    , addMember : Select.State Int
    , users : Remote (List Api.User)
    , newLabel : String
    , newColor : Select.State String
    , renaming : Maybe ( Int, String )
    , deleteDialog : ConfirmDialog.State
    , deleting : Maybe Label
    , problem : Maybe String
    , draft : Maybe E.Value
    }


type Msg
    = GotDetail (Result Failure ProjectDetail)
    | GotUsers (Result Failure (List Api.User))
    | FormMsg Form.Msg
    | Save
    | Replied Submission.Ticket (Result Failure ProjectDetail)
    | ResolverMsg ConflictResolver.Msg
    | Merged
    | TakeCurrent
    | AskArchive
    | ArchiveDialogMsg ConfirmDialog.Msg
    | ConfirmArchive
    | Archived (Result Failure ProjectDetail)
    | Unarchive
    | AddMemberMsg (Select.Msg Int)
    | AddMember
    | RemoveMember Int
    | MembersReplied (Result Failure ProjectDetail)
    | UnassignDialogMsg ConfirmDialog.Msg
    | ConfirmUnassign
    | NewLabelInput String
    | ColorMsg (Select.Msg String)
    | AddLabel
    | RenameStart Label
    | RenameInput String
    | RenameCancel
    | RenameSave
    | AskDelete Label
    | DeleteDialogMsg ConfirmDialog.Msg
    | ConfirmDelete
    | LabelChanged String (Result Failure ())
    | Reload
    | NoOp
