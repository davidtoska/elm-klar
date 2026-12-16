module Page.Issue.Types exposing
    ( Change
    , Model
    , Msg(..)
    , Save(..)
    , canEdit
    , canEditText
    , isDirty
    , pageShortcuts
    , statusNameOf
    , theirsText
    )

{-| The model, the messages and the pure helpers of the issue page, shared by `Page.Issue` (state)
and `Page.Issue.View` (screen).
-}

import Api exposing (Activity, Comment, Failure, Issue, IssueDetail, Label, Page, ProjectDetail, Sprint, User)
import Context exposing (Context)
import Dict exposing (Dict)
import Json.Encode as E
import Klar.InlineEdit as InlineEdit
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Shortcut as Shortcut
import Klar.Toast as Toast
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
    , commentDraft : String
    , commentKey : Maybe String
    , commentProblem : Maybe String
    , commentBusy : Bool
    , title : InlineEdit.State
    , due : InlineEdit.State
    , status : Select.State String
    , priority : Select.State String
    , assignee : Select.State Int
    , estimate : Select.State Int
    , sprint : Select.State Int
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
    , conflict : Maybe { change : Change, theirs : String }
    , conflictModal : Modal.State
    , toasts : Toast.State Msg
    , shortcuts : Shortcut.State
    }


type Msg
    = Refresh
    | DetailReply Int (Result Failure IssueDetail)
    | CommentsReply Int (Result Failure (Page Comment))
    | ActivityReply Int (Result Failure (Page Activity))
    | CommentInput String
    | SubmitComment
    | CommentReply Int (Result Failure Comment)
    | PeopleReply (Result Failure (List User))
    | TitleMsg InlineEdit.Msg
    | DueMsg InlineEdit.Msg
    | StatusMsg (Select.Msg String)
    | PriorityMsg (Select.Msg String)
    | AssigneeMsg (Select.Msg Int)
    | EstimateMsg (Select.Msg Int)
    | SprintMsg (Select.Msg Int)
    | ParentMsg (Select.Msg Int)
    | LabelsMsg (MultiSelect.Msg String)
    | SprintsReply Int (Result Failure (Page Sprint))
    | EpicsReply Int (Result Failure (Page Issue))
    | LabelsReply Int (Result Failure ProjectDetail)
    | MoveTo Workflow.Event
    | Saved Int Change (Result Failure ( IssueDetail, List String ))
    | Conflicted Int Change (Result Failure IssueDetail)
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
    | ShortcutMsg Shortcut.Msg
    | OpenStatus
    | OpenAssignee
    | OpenPriority
    | FocusComment
    | NoFocus
    | GoList
    | PrevIssue
    | NextIssue


pageShortcuts : List (Shortcut.Shortcut Msg)
pageShortcuts =
    [ Shortcut.shortcut (Shortcut.char 's') "Issue" "Change status" OpenStatus
    , Shortcut.shortcut (Shortcut.char 'a') "Issue" "Change assignee" OpenAssignee
    , Shortcut.shortcut (Shortcut.char 'p') "Issue" "Change priority" OpenPriority
    , Shortcut.shortcut (Shortcut.char 'e') "Issue" "Edit the description" EditDescription
    , Shortcut.shortcut (Shortcut.char 'w') "Issue" "Watch or stop watching" WatchToggle
    , Shortcut.shortcut (Shortcut.char 'm') "Issue" "Write a comment" FocusComment
    , Shortcut.shortcut (Shortcut.char 'u') "Issue" "Back to the list" GoList
    , Shortcut.shortcut (Shortcut.char '[') "Issue" "Previous issue of the list" PrevIssue
    , Shortcut.shortcut (Shortcut.char ']') "Issue" "Next issue of the list" NextIssue
    , Shortcut.shortcut (Shortcut.mod (Shortcut.char 'z')) "Issue" "Undo the last change" UndoLast
    ]


{-| Unsaved work: the description editor is open with text that is not what the server holds.
-}
isDirty : Model -> Bool
isDirty model =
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

        "parentId" ->
            d.issue.parentKey

        "labels" ->
            String.join ", " d.issue.labels

        _ ->
            String.fromInt d.issue.estimate
