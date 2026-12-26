module Page.Issue.Types exposing
    ( Change
    , Model
    , Msg(..)
    , Save(..)
    , canEdit
    , canEditText
    , commentChanged
    , descriptionChanged
    , isDirty
    , pageShortcuts
    , statusNameOf
    , theirsText
    )

{-| The model, the messages and the pure helpers of the issue page, shared by `Page.Issue` (state)
and `Page.Issue.View` (screen).
-}

import Api exposing (Activity, Comment, Failure, Issue, IssueDetail, Label, Page, ProjectDetail, Sprint, User)
import Api.Releases exposing (Release)
import Context exposing (Context)
import Copy
import Dict exposing (Dict)
import Json.Encode as E
import Klar.CommentThread as Thread
import Klar.ConfirmDialog as ConfirmDialog
import Klar.InlineEdit as InlineEdit
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Table as Table
import Klar.Toast as Toast
import Page.Issue.Files as Files
import Workflow


type Save
    = Saving
    | Failed String


{-| One field change: the server's JSON name, the value to send, and the same as text for the diff.
-}
type alias Change =
    { field : String, value : E.Value, text : String }


type alias Model =
    { issueKey : String
    , generation : Int
    , sequence : Int
    , detail : Remote IssueDetail
    , comments : Remote (Page Comment)
    , activity : Remote (Page Activity)
    , thread : Thread.State
    , commentKey : Maybe ( String, String )
    , commentProblem : Maybe String
    , commentBusy : Bool
    , commentsMore : Bool
    , editing : Maybe { id : Int, version : Int, text : String, busy : Bool, problem : Maybe String }
    , removing : Maybe { id : Int, version : Int }
    , removeDialog : ConfirmDialog.State
    , linkKind : Select.State String
    , linkTarget : Select.State String
    , linkHits : Remote (List Issue)
    , linkBusy : Bool
    , linkProblem : Maybe String
    , triaging : Maybe { action : String, text : String, busy : Bool, problem : Maybe String }
    , triageModal : Modal.State
    , wipAsk : Maybe { change : Change, question : String, text : String, problem : Maybe String }
    , wipModal : Modal.State
    , childTable : Table.State Int
    , title : InlineEdit.State
    , due : InlineEdit.State
    , status : Select.State String
    , priority : Select.State String
    , assignee : Select.State Int
    , estimate : Select.State Int
    , sprint : Select.State Int
    , release : Select.State Int
    , releases : List Release
    , parent : Select.State Int
    , labels : MultiSelect.State String
    , scopeFor : Maybe Int
    , sprints : List Sprint
    , epics : List Issue
    , projectLabels : List Label
    , people : List User
    , saves : Dict String Save
    , changes : Dict String Change
    , descEditor : Maybe MarkdownEditor.State
    , descVersion : Int
    , conflict : Maybe { change : Change, theirs : String }
    , conflictModal : Modal.State
    , toasts : Toast.State Msg
    , files : Files.Model
    }


type Msg
    = Refresh
    | DetailReply Int (Result Failure IssueDetail)
    | CommentsReply Int (Result Failure (Page Comment))
    | MoreComments
    | MoreCommentsReply Int (Result Failure (Page Comment))
    | ActivityReply Int (Result Failure (Page Activity))
    | ThreadMsg Thread.Msg
    | PostComment (Thread.Submission Int)
    | CommentPosted Int (Thread.Submission Int) (Result Failure Comment)
    | StartEdit Int
    | EditInput String
    | CancelEdit
    | SaveEdit Int Int String
    | EditSaved Int Int (Result Failure Comment)
    | AskRemove Int
    | RemoveDialogMsg ConfirmDialog.Msg
    | ConfirmRemove
    | Removed Int (Result Failure Comment)
    | LinkKindMsg (Select.Msg String)
    | LinkTargetMsg (Select.Msg String)
    | LinkHitsReply String (Result Failure (Page Issue))
    | AddLink
    | LinkAdded Int (Result Failure IssueDetail)
    | RemoveLink Int
    | LinkRemoved Int Int (Result Failure IssueDetail)
    | TriageAccept
    | TriageAsk String
    | TriageInput String
    | TriageModalMsg Modal.Msg
    | TriageSubmit
    | WipInput String
    | WipModalMsg Modal.Msg
    | WipSubmit
    | TriageDone Int (Result Failure IssueDetail)
    | RestoreIssue
    | Restored Int (Result Failure IssueDetail)
    | ChildTableMsg Table.Msg
    | PeopleReply (Result Failure (List User))
    | TitleMsg InlineEdit.Msg
    | DueMsg InlineEdit.Msg
    | StatusMsg (Select.Msg String)
    | PriorityMsg (Select.Msg String)
    | AssigneeMsg (Select.Msg Int)
    | EstimateMsg (Select.Msg Int)
    | SprintMsg (Select.Msg Int)
    | ReleaseMsg (Select.Msg Int)
    | ReleasesReply Int (Result Failure (List Release))
    | ParentMsg (Select.Msg Int)
    | LabelsMsg (MultiSelect.Msg String)
    | SprintsReply Int (Result Failure (Page Sprint))
    | EpicsReply Int (Result Failure (Page Issue))
    | LabelsReply Int (Result Failure ProjectDetail)
    | MoveTo Workflow.Event
    | AssignTo Int
    | Saved Int Change (Result Failure ( IssueDetail, List String ))
    | Conflicted Int Change IssueDetail
    | Retry String
    | EditDescription
    | DescriptionMsg MarkdownEditor.Msg
    | SaveDescription
    | CancelDescription
    | ConflictModalMsg Modal.Msg
    | KeepMine
    | TakeTheirs
    | WatchToggle
    | Watched Int (Result Failure ( IssueDetail, List String ))
    | UndoLast
    | Undone Int (Result Failure ( IssueDetail, List String ))
    | ToastMsg Toast.Msg
    | FilesMsg Files.Msg
    | OpenStatus
    | OpenAssignee
    | OpenPriority
    | FocusComment
    | NoFocus
    | GoList
    | PrevIssue
    | NextIssue


{-| The keys of the page. Those that change something are there when the person may change it.
-}
pageShortcuts : Context -> Model -> List (Shortcut.Shortcut Msg)
pageShortcuts ctx model =
    let
        l =
            Settings.locale ctx.settings

        may rule keys =
            if Maybe.map rule (Remote.toMaybe model.detail) |> Maybe.withDefault False then
                keys

            else
                []

        key char en nb msg =
            Shortcut.shortcut (Shortcut.char char) (Copy.pick l "Issue" "Sak") (Copy.pick l en nb) msg
    in
    may (canEdit ctx)
        [ key 's' "Change status" "Endre status" OpenStatus
        , key 'a' "Change assignee" "Endre ansvarlig" OpenAssignee
        , key 'p' "Change priority" "Endre prioritet" OpenPriority
        ]
        ++ may (canEditText ctx) [ key 'e' "Edit the description" "Rediger beskrivelsen" EditDescription ]
        ++ [ key 'w' "Watch or stop watching" "Følg eller slutt å følge" WatchToggle ]
        ++ may (\d -> ctx.can "issue.comment" && not d.archived) [ key 'm' "Write a comment" "Skriv en kommentar" FocusComment ]
        ++ [ key 'u' "Back to the list" "Tilbake til listen" GoList
           , key '[' "Previous issue of the list" "Forrige sak i listen" PrevIssue
           , key ']' "Next issue of the list" "Neste sak i listen" NextIssue
           ]


{-| Unsaved work: a description that is not what the server holds, a comment that is being written,
or a posted one that is being changed.
-}
isDirty : Model -> Bool
isDirty model =
    descriptionChanged model
        || (String.trim (Thread.draft model.thread) /= "")
        || commentChanged model


commentChanged : Model -> Bool
commentChanged model =
    case model.editing of
        Just e ->
            Remote.withDefault { items = [], page = 1, pageSize = 0, total = 0 } model.comments
                |> .items
                |> List.any (\c -> c.id == e.id && c.body /= e.text)

        Nothing ->
            False


descriptionChanged : Model -> Bool
descriptionChanged model =
    case ( model.descEditor, Remote.toMaybe model.detail ) of
        ( Just editor, Just d ) ->
            MarkdownEditor.value editor /= d.description

        ( Just _, Nothing ) ->
            True

        _ ->
            False


canEdit : Context -> IssueDetail -> Bool
canEdit ctx d =
    ctx.can "issue.edit" && not d.archived


canEditText : Context -> IssueDetail -> Bool
canEditText ctx d =
    not d.archived && (ctx.can "issue.edit" || (ctx.can "issue.editOwn" && d.reporterId == ctx.me))


statusNameOf : IssueDetail -> String -> String
statusNameOf d key =
    List.filter (\s -> s.key == key) d.workflow |> List.head |> Maybe.map .name |> Maybe.withDefault key


theirsText : IssueDetail -> String -> String
theirsText d field =
    case field of
        "description" ->
            d.description

        "title" ->
            d.issue.title

        "dueDate" ->
            d.issue.dueDate

        "priority" ->
            d.issue.priority

        "status" ->
            statusNameOf d d.issue.status

        "assigneeId" ->
            d.issue.assigneeName

        "sprintId" ->
            d.issue.sprintName

        "releaseId" ->
            d.releaseName

        "parentId" ->
            d.issue.parentKey

        "labels" ->
            String.join ", " d.issue.labels

        _ ->
            Api.pointsOf d.issue |> Maybe.map String.fromInt |> Maybe.withDefault ""
