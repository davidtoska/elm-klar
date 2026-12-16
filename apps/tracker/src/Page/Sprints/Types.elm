module Page.Sprints.Types exposing
    ( Event(..)
    , Fields
    , Model
    , Msg(..)
    , Values
    , fields
    , form
    )

{-| The model, messages and form of the sprint pages, shared by `Page.Sprints` (state) and
`Page.Sprints.View`.
-}

import Api exposing (Failure, Issue, Page, Sprint)
import Json.Encode as E
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Modal as Modal
import Klar.Remote exposing (Remote)
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Validate as Validate
import Page.Sprints.Report as Report
import Route exposing (SprintsTarget(..))


type Event
    = Saved Sprint
    | Expired


type alias Fields =
    { project : Form.Field (Maybe Int)
    , name : Form.Field String
    , goal : Form.Field String
    , startDate : Form.Field (Maybe Date)
    , endDate : Form.Field (Maybe Date)
    , capacity : Form.Field (Maybe Float)
    }


type alias Values =
    { project : Int
    , name : String
    , goal : Maybe String
    , startDate : Date
    , endDate : Date
    , capacity : Maybe Float
    }


form : Form.Form () Fields Values
form =
    Spec.define "sprint" Fields Values
        |> Spec.with (Spec.choice Ids.int "Project" |> Spec.required |> Spec.serverKey "projectId")
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 60 ])
        |> Spec.with (Spec.text "Goal" |> Spec.rules [ Validate.maxLength 500 ])
        |> Spec.with (Spec.date "Start date" |> Spec.required |> Spec.serverKey "startDate")
        |> Spec.with (Spec.date "End date" |> Spec.required |> Spec.serverKey "endDate")
        |> Spec.with (Spec.number "Capacity" |> Spec.whole |> Spec.range 0 1000)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { target : SprintsTarget
    , projects : Remote (List Api.Project)
    , projectFilter : Select.State String
    , list : ServerList.State Int Sprint
    , formModal : Modal.State
    , editing : Maybe Sprint
    , sprint : Remote Sprint
    , inSprint : Remote (Page Issue)
    , candidates : Remote (Page Issue)
    , sprintTable : Table.State Int
    , candidateTable : Table.State Int
    , startDialog : ConfirmDialog.State
    , closeDialog : ConfirmDialog.State
    , actionProblem : Maybe String
    , form : Form.State ()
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
    | SprintReply Int (Result Failure Sprint)
    | InSprintReply Int (Result Failure (Page Issue))
    | CandidatesReply Int (Result Failure (Page Issue))
    | SprintTableMsg Table.Msg
    | CandidateTableMsg Table.Msg
    | AddSelected
    | RemoveSelected
    | MovedReply Int (Result Failure E.Value)
    | StartDialogMsg ConfirmDialog.Msg
    | CloseDialogMsg ConfirmDialog.Msg
    | AskStart
    | AskClose
    | ConfirmStart
    | ConfirmClose
    | LifecycleReply Int (Result Failure Sprint)
    | FormMsg Form.Msg
    | Save
    | Replied Submission.Ticket (Result Failure Sprint)
    | Reload
    | ReportMsg Report.Msg
