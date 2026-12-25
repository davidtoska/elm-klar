module Page.Sprints.Types exposing
    ( Event(..)
    , Model
    , Msg(..)
    )

{-| The model, and messages of the sprint pages, shared by `Page.Sprints` (state) and
`Page.Sprints.View`.
-}

import Api exposing (Failure, Page, Sprint)
import Discard
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Form as Form
import Klar.Form.Submission as Submission
import Klar.Modal as Modal
import Klar.Remote exposing (Remote)
import Klar.Select as Select
import Klar.ServerList as ServerList
import Page.Sprints.Plan as Plan
import Page.Sprints.Report as Report
import Page.Sprints.Suggestion exposing (Suggestion)
import Route exposing (SprintsTarget(..))


type Event
    = Saved Sprint
    | Expired


type alias Model =
    { target : SprintsTarget
    , projects : Remote (List Api.Project)
    , projectFilter : Select.State String
    , list : ServerList.State Int Sprint
    , modal : Modal.State
    , discard : Discard.State
    , editing : Maybe Sprint
    , sprint : Remote Sprint
    , plan : Plan.Model
    , startDialog : ConfirmDialog.State
    , closeDialog : ConfirmDialog.State
    , actionProblem : Maybe String
    , form : Form.State ()
    , suggestion : Maybe Suggestion
    , keys : Api.KeyBook
    , generation : Int
    , report : Report.Model
    }


type Msg
    = ProjectsReply (Result Failure (List Api.Project))
    | FilterMsg (Select.Msg String)
    | ListMsg (ServerList.Msg Sprint)
    | ListGot ServerList.Request (Result Failure (Page Sprint))
    | OpenForm (Maybe Sprint)
    | FormModalMsg Modal.Msg
    | CloseForm
    | DiscardMsg Discard.Msg
    | DropForm
    | SprintReply Int (Result Failure Sprint)
    | PlanMsg Plan.Msg
    | StartDialogMsg ConfirmDialog.Msg
    | CloseDialogMsg ConfirmDialog.Msg
    | AskStart
    | AskClose
    | ConfirmStart
    | ConfirmClose
    | LifecycleReply Int (Result Failure Sprint)
    | FormMsg Form.Msg
    | Suggested (Result Failure Suggestion)
    | Save
    | Replied Submission.Ticket (Result Failure Sprint)
    | Reload
    | ReportMsg Report.Msg
