module Page.Issue exposing
    ( Model
    , Msg
    , init
    , overlays
    , subscriptions
    , update
    , view
    )

{-| One issue (screen 7, without comment editing, relations and triage). Every field saves at once:
the control shows the new value and a small "Saving", a failure puts the old value back and says
why under the control with Retry. The server merges two people's changes to different fields and
answers 409 for the same field; a changed description opens the conflict view with a diff.
-}

import Api exposing (Activity, Comment, Failure, IssueDetail, Page, User)
import Api.Issues
import Browser.Dom as Dom
import Context exposing (Context, Out(..))
import Copy
import Copy.Activity
import Copy.IssuePage as IP
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.InlineEdit as InlineEdit
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Markdown as Markdown
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Klar.StateMachine as Machine
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Klar.Toast as Toast
import Route
import Task
import Ui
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


init : Context -> String -> ( Model, Cmd Msg )
init _ issueKey =
    ( { issueKey = issueKey
      , generation = 1
      , sequence = 0
      , detail = Remote.Loading
      , comments = Remote.NotAsked
      , activity = Remote.NotAsked
      , commentDraft = ""
      , commentKey = Nothing
      , commentProblem = Nothing
      , commentBusy = False
      , title = InlineEdit.init "issue-title" ""
      , due = InlineEdit.init "issue-due" ""
      , status = Select.init "issue-status"
      , priority = Select.init "issue-priority"
      , assignee = Select.init "issue-assignee"
      , estimate = Select.init "issue-estimate"
      , people = []
      , saves = Dict.empty
      , changes = Dict.empty
      , descEditor = Nothing
      , conflict = Nothing
      , conflictModal = Modal.init "issue-conflict"
      , toasts = Toast.init "issue-toasts"
      , shortcuts = Shortcut.init
      }
    , Cmd.batch
        [ Api.Issues.detailByKey issueKey (DetailReply 1)
        , Api.get "users" Api.usersDecoder PeopleReply
        ]
    )


subscriptions : Model -> Sub Msg
subscriptions model =
    Shortcut.subscription ShortcutMsg pageShortcuts model.shortcuts


pageShortcuts : List (Shortcut Msg)
pageShortcuts =
    [ Shortcut.shortcut (Shortcut.char 's') "Issue" "Change status" OpenStatus
    , Shortcut.shortcut (Shortcut.char 'a') "Issue" "Change assignee" OpenAssignee
    , Shortcut.shortcut (Shortcut.char 'p') "Issue" "Change priority" OpenPriority
    , Shortcut.shortcut (Shortcut.char 'e') "Issue" "Edit the description" EditDescription
    , Shortcut.shortcut (Shortcut.char 'w') "Issue" "Watch or stop watching" WatchToggle
    , Shortcut.shortcut (Shortcut.char 'm') "Issue" "Write a comment" FocusComment
    , Shortcut.shortcut (Shortcut.char 'u') "Issue" "Back to the list" GoList
    , Shortcut.shortcut (Shortcut.mod (Shortcut.char 'z')) "Issue" "Undo the last change" UndoLast
    ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts
    , conflictOverlay ctx model
    ]



-- HELPERS


reload : Model -> ( Model, Cmd Msg )
reload model =
    let
        generation =
            model.generation + 1
    in
    ( { model
        | generation = generation
        , detail = Remote.refresh model.detail
        , comments = Remote.NotAsked
        , activity = Remote.NotAsked
        , commentProblem = Nothing
      }
    , Api.Issues.detailByKey model.issueKey (DetailReply generation)
    )


loadActivity : Model -> ( Model, Cmd Msg )
loadActivity model =
    case Remote.toMaybe model.detail of
        Just d ->
            ( { model | activity = Remote.refresh model.activity }
            , Api.get (Api.Issues.activityPath d.issue.id) Api.activityPageDecoder (ActivityReply model.generation)
            )

        Nothing ->
            ( model, Cmd.none )


loadDiscussion : Int -> Model -> ( Model, Cmd Msg )
loadDiscussion issueId model =
    ( { model | comments = Remote.refresh model.comments, activity = Remote.refresh model.activity }
    , Cmd.batch
        [ Api.get (Api.Issues.commentsPath issueId) Api.commentPageDecoder (CommentsReply model.generation)
        , Api.get (Api.Issues.activityPath issueId) Api.activityPageDecoder (ActivityReply model.generation)
        ]
    )


nextKey : Context -> Model -> ( String, Model )
nextKey ctx model =
    ( ctx.keySeed ++ "i" ++ String.fromInt model.sequence, { model | sequence = model.sequence + 1 } )


problem : Result Failure a -> Result Remote.Problem a
problem =
    Result.mapError Api.toProblem


endedBy : Failure -> List Out
endedBy failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []


withNone : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
withNone ( model, cmd ) =
    ( model, cmd, [] )


addCmd : Cmd Msg -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
addCmd extra ( model, cmd ) =
    ( model, Cmd.batch [ cmd, extra ] )


{-| Put the controls back in step with what the server holds, except those with a save in flight
or a failure the person has not dealt with.
-}
syncControls : IssueDetail -> Model -> Model
syncControls d model =
    let
        free field =
            not (Dict.member field model.saves)

        issue =
            d.issue
    in
    { model
        | title = InlineEdit.setValue issue.title model.title
        , due = InlineEdit.setValue issue.dueDate model.due
        , status =
            if free "status" then
                Select.setValue (Just issue.status) model.status

            else
                model.status
        , priority =
            if free "priority" then
                Select.setValue (Just issue.priority) model.priority

            else
                model.priority
        , assignee =
            if free "assigneeId" then
                Select.setValue issue.assigneeId model.assignee

            else
                model.assignee
        , estimate =
            if free "estimate" then
                Select.setValue (Just issue.estimate) model.estimate

            else
                model.estimate
    }


{-| Send one field change from the version this page last read.
-}
send : Context -> Change -> Model -> ( Model, Cmd Msg )
send ctx change model =
    case Remote.toMaybe model.detail of
        Just d ->
            let
                ( key, keyed ) =
                    nextKey ctx model
            in
            ( { keyed | saves = Dict.insert change.field Saving keyed.saves, changes = Dict.insert change.field change keyed.changes }
            , Api.Issues.patch d.issue.id d.issue.version ( change.field, change.value ) key (Saved model.generation change)
            )

        Nothing ->
            ( model, Cmd.none )


canEdit : Context -> IssueDetail -> Bool
canEdit ctx d =
    ctx.can "issue.edit" && not d.archived


canEditText : Context -> IssueDetail -> Bool
canEditText ctx d =
    not d.archived && (ctx.can "issue.edit" || (ctx.can "issue.editOwn" && d.reporterId == ctx.me))


statusNameOf : IssueDetail -> String -> String
statusNameOf d key =
    List.filter (\s -> s.key == key) d.workflow |> List.head |> Maybe.map .name |> Maybe.withDefault key


{-| Shared handling of a `Select` that saves on change.
-}
selectStep :
    (Select.Msg a -> Msg)
    -> Select.Msg a
    -> Select.State a
    -> (Select.State a -> Model)
    -> (Maybe a -> Maybe Change)
    -> Context
    -> Model
    -> ( Model, Cmd Msg )
selectStep toMsg inner state set toChange ctx model =
    let
        ( next, cmd ) =
            Select.update inner state

        moved =
            set next
    in
    if Select.value next /= Select.value state then
        case toChange (Select.value next) of
            Just change ->
                send ctx change moved |> addCmd (Cmd.map toMsg cmd)

            Nothing ->
                ( moved, Cmd.map toMsg cmd )

    else
        ( moved, Cmd.map toMsg cmd )


statusChange : IssueDetail -> String -> Maybe Change
statusChange d key =
    if key == d.issue.status then
        Nothing

    else
        Just { field = "status", value = E.string key, text = statusNameOf d key }


withDetail : Model -> (IssueDetail -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withDetail model run =
    case Remote.toMaybe model.detail of
        Just d ->
            run d

        Nothing ->
            ( model, Cmd.none )



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Refresh ->
            withNone (reload model)

        DetailReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        loadDiscussion detail.issue.id
                            (syncControls detail { model | detail = Remote.settle model.detail (Ok detail) })
                            |> withNone

                    Err failure ->
                        ( { model | detail = Remote.settle model.detail (problem result) }, Cmd.none, endedBy failure )

        PeopleReply (Ok people) ->
            ( { model | people = people }, Cmd.none, [] )

        PeopleReply (Err _) ->
            ( model, Cmd.none, [] )

        CommentsReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                ( { model | comments = Remote.settle model.comments (problem result) }, Cmd.none, [] )

        ActivityReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                ( { model | activity = Remote.settle model.activity (problem result) }, Cmd.none, [] )

        CommentInput value ->
            -- A changed text is another comment, so it gets another Idempotency-Key.
            ( { model | commentDraft = value, commentKey = Nothing, commentProblem = Nothing }, Cmd.none, [] )

        SubmitComment ->
            case Remote.toMaybe model.detail of
                Nothing ->
                    ( model, Cmd.none, [] )

                Just detail ->
                    let
                        ( key, withKey ) =
                            case model.commentKey of
                                Just existing ->
                                    ( existing, model )

                                Nothing ->
                                    nextKey ctx model
                    in
                    ( { withKey | commentKey = Just key, commentBusy = True, commentProblem = Nothing }
                    , Api.Issues.postComment detail.issue.id key model.commentDraft (CommentReply model.generation)
                    , []
                    )

        CommentReply generation (Ok _) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                case Remote.toMaybe model.detail of
                    Just detail ->
                        loadDiscussion detail.issue.id { model | commentDraft = "", commentKey = Nothing, commentProblem = Nothing, commentBusy = False }
                            |> withNone

                    Nothing ->
                        ( model, Cmd.none, [] )

        CommentReply _ (Err failure) ->
            ( { model | commentBusy = False, commentProblem = Just (Dict.get "body" failure.fields |> Maybe.withDefault failure.message) }
            , Cmd.none
            , endedBy failure
            )

        TitleMsg inner ->
            let
                ( next, cmd ) =
                    InlineEdit.update inner model.title

                starts =
                    InlineEdit.isSaving next && not (InlineEdit.isSaving model.title)

                moved =
                    { model | title = next }
            in
            case ( starts, InlineEdit.pending next ) of
                ( True, Just text ) ->
                    send ctx { field = "title", value = E.string text, text = text } moved
                        |> addCmd (Cmd.map TitleMsg cmd)
                        |> withNone

                _ ->
                    ( moved, Cmd.map TitleMsg cmd, [] )

        DueMsg inner ->
            let
                ( next, cmd ) =
                    InlineEdit.update inner model.due

                starts =
                    InlineEdit.isSaving next && not (InlineEdit.isSaving model.due)

                moved =
                    { model | due = next }
            in
            case ( starts, InlineEdit.pending next ) of
                ( True, Just text ) ->
                    send ctx { field = "dueDate", value = E.string text, text = text } moved
                        |> addCmd (Cmd.map DueMsg cmd)
                        |> withNone

                _ ->
                    ( moved, Cmd.map DueMsg cmd, [] )

        StatusMsg inner ->
            withDetail model
                (\d ->
                    selectStep StatusMsg inner model.status (\s -> { model | status = s }) (Maybe.andThen (statusChange d)) ctx model
                )
                |> withNone

        MoveTo (Workflow.MoveTo key) ->
            withDetail model
                (\d ->
                    case statusChange d key of
                        Just change ->
                            send ctx change { model | status = Select.setValue (Just key) model.status }

                        Nothing ->
                            ( model, Cmd.none )
                )
                |> withNone

        PriorityMsg inner ->
            withDetail model
                (\d ->
                    selectStep PriorityMsg
                        inner
                        model.priority
                        (\s -> { model | priority = s })
                        (Maybe.andThen
                            (\p ->
                                if p == d.issue.priority then
                                    Nothing

                                else
                                    Just { field = "priority", value = E.string p, text = p }
                            )
                        )
                        ctx
                        model
                )
                |> withNone

        AssigneeMsg inner ->
            withDetail model
                (\d ->
                    selectStep AssigneeMsg
                        inner
                        model.assignee
                        (\s -> { model | assignee = s })
                        (\chosen ->
                            if chosen == d.issue.assigneeId then
                                Nothing

                            else
                                Just
                                    { field = "assigneeId"
                                    , value = Maybe.map E.int chosen |> Maybe.withDefault E.null
                                    , text = chosen |> Maybe.andThen (\id -> List.filter (\u -> u.id == id) model.people |> List.head) |> Maybe.map .name |> Maybe.withDefault ""
                                    }
                        )
                        ctx
                        model
                )
                |> withNone

        EstimateMsg inner ->
            withDetail model
                (\d ->
                    selectStep EstimateMsg
                        inner
                        model.estimate
                        (\s -> { model | estimate = s })
                        (Maybe.andThen
                            (\n ->
                                if n == d.issue.estimate then
                                    Nothing

                                else
                                    Just { field = "estimate", value = E.int n, text = String.fromInt n }
                            )
                        )
                        ctx
                        model
                )
                |> withNone

        Saved generation change (Ok ( detail, _ )) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                let
                    cleared =
                        { model
                            | detail = Remote.settle model.detail (Ok detail)
                            , saves = Dict.remove change.field model.saves
                            , changes = Dict.remove change.field model.changes
                            , title =
                                if change.field == "title" then
                                    InlineEdit.saved model.title

                                else
                                    model.title
                            , due =
                                if change.field == "dueDate" then
                                    InlineEdit.saved model.due

                                else
                                    model.due
                            , descEditor =
                                if change.field == "description" then
                                    Nothing

                                else
                                    model.descEditor
                            , conflict = Nothing
                        }
                            |> syncControls detail

                    ( afterToast, toastCmd ) =
                        if change.field == "status" then
                            Toast.push
                                [ Toast.tone Theme.Success
                                , Toast.message (IP.moved (Settings.locale ctx.settings) change.text)
                                , Toast.action (IP.undo (Settings.locale ctx.settings)) UndoLast
                                , Toast.key "undo-status"
                                , Toast.settings ctx.settings
                                ]
                                cleared.toasts

                        else
                            ( cleared.toasts, Cmd.none )
                in
                loadActivity { cleared | toasts = afterToast }
                    |> addCmd (Cmd.map ToastMsg toastCmd)
                    |> withNone

        Saved generation change (Err failure) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else if failure.code == "conflict" then
                ( model
                , Api.Issues.detailByKey model.issueKey (Conflicted generation change)
                , []
                )

            else
                let
                    message =
                        Dict.get change.field failure.fields |> Maybe.withDefault failure.message

                    failed =
                        { model
                            | saves = Dict.insert change.field (Failed message) model.saves
                            , title =
                                if change.field == "title" then
                                    InlineEdit.failed (Api.toProblem failure) model.title

                                else
                                    model.title
                            , due =
                                if change.field == "dueDate" then
                                    InlineEdit.failed (Api.toProblem failure) model.due

                                else
                                    model.due
                        }
                in
                ( failed, Cmd.none, endedBy failure )

        Conflicted generation change (Ok current) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                let
                    theirs =
                        theirsText current change.field

                    moved =
                        { model | detail = Remote.settle model.detail (Ok current) }
                in
                if change.field == "description" then
                    let
                        ( modal, cmd ) =
                            Modal.open "issue-detail" model.conflictModal
                    in
                    ( { moved | conflict = Just { change = change, theirs = theirs }, conflictModal = modal }
                    , Cmd.map ConflictModalMsg cmd
                    , []
                    )

                else
                    ( { moved
                        | saves = Dict.insert change.field (Failed (IP.conflictTitle (Settings.locale ctx.settings) (Copy.fieldName (Settings.locale ctx.settings) change.field))) moved.saves
                        , title =
                            if change.field == "title" then
                                InlineEdit.failed (Remote.problem Remote.network |> Remote.withDetail (IP.conflictBody (Settings.locale ctx.settings))) model.title

                            else
                                model.title
                        , due =
                            if change.field == "dueDate" then
                                InlineEdit.failed (Remote.problem Remote.network |> Remote.withDetail (IP.conflictBody (Settings.locale ctx.settings))) model.due

                            else
                                model.due
                      }
                    , Cmd.none
                    , []
                    )

        Conflicted _ _ (Err failure) ->
            ( model, Cmd.none, endedBy failure )

        Retry field ->
            case Dict.get field model.changes of
                Just change ->
                    send ctx change model |> withNone

                Nothing ->
                    ( model, Cmd.none, [] )

        EditDescription ->
            case Remote.toMaybe model.detail of
                Just d ->
                    if canEditText ctx d && model.descEditor == Nothing then
                        let
                            editor =
                                MarkdownEditor.init "issue-description-editor" |> MarkdownEditor.setValue d.description
                        in
                        ( { model | descEditor = Just editor }, Cmd.map DescriptionMsg (MarkdownEditor.focus editor), [] )

                    else
                        ( model, Cmd.none, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        DescriptionMsg inner ->
            case model.descEditor of
                Just editor ->
                    let
                        ( next, cmd ) =
                            MarkdownEditor.update inner editor
                    in
                    ( { model | descEditor = Just next }, Cmd.map DescriptionMsg cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        SaveDescription ->
            case model.descEditor of
                Just editor ->
                    let
                        text =
                            MarkdownEditor.value editor
                    in
                    send ctx { field = "description", value = E.string text, text = text } model |> withNone

                Nothing ->
                    ( model, Cmd.none, [] )

        CancelDescription ->
            ( { model | descEditor = Nothing, saves = Dict.remove "description" model.saves }, Cmd.none, [] )

        ConflictModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.conflictModal
            in
            ( { model | conflictModal = modal }, Cmd.map ConflictModalMsg cmd, [] )

        KeepMine ->
            case model.conflict of
                Just { change } ->
                    let
                        ( modal, cmd ) =
                            Modal.close model.conflictModal
                    in
                    send ctx change { model | conflict = Nothing, conflictModal = modal }
                        |> addCmd (Cmd.map ConflictModalMsg cmd)
                        |> withNone

                Nothing ->
                    ( model, Cmd.none, [] )

        TakeTheirs ->
            let
                ( modal, cmd ) =
                    Modal.close model.conflictModal
            in
            ( { model
                | conflict = Nothing
                , conflictModal = modal
                , descEditor = Nothing
                , saves = Dict.remove "description" model.saves
                , changes = Dict.remove "description" model.changes
              }
            , Cmd.map ConflictModalMsg cmd
            , []
            )

        WatchToggle ->
            withDetail model
                (\d ->
                    let
                        watching =
                            List.any (\p -> p.id == ctx.me) d.watchers

                        ( key, keyed ) =
                            nextKey ctx model
                    in
                    ( keyed, Api.Issues.watch d.issue.id (not watching) key (Watched model.generation) )
                )
                |> withNone

        Watched generation (Ok ( detail, _ )) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                ( { model | detail = Remote.settle model.detail (Ok detail) }, Cmd.none, [] )

        Watched _ (Err failure) ->
            ( model, Cmd.none, endedBy failure )

        UndoLast ->
            case ( Remote.toMaybe model.detail, Remote.toMaybe model.activity |> Maybe.andThen (\p -> List.filter (\a -> a.kind == "changed") p.items |> List.head) ) of
                ( Just d, Just row ) ->
                    let
                        ( key, keyed ) =
                            nextKey ctx model
                    in
                    ( keyed, Api.Issues.undo d.issue.id row.id key (Undone model.generation), [] )

                _ ->
                    ( model, Cmd.none, [] )

        Undone generation (Ok ( detail, _ )) ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                loadActivity (syncControls detail { model | detail = Remote.settle model.detail (Ok detail) }) |> withNone

        Undone _ (Err failure) ->
            let
                ( toasts, cmd ) =
                    Toast.push [ Toast.tone Theme.Warning, Toast.message (IP.undoFailed (Settings.locale ctx.settings)), Toast.settings ctx.settings ] model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd, endedBy failure )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd, [] )

        ShortcutMsg inner ->
            let
                ( shortcuts, fired ) =
                    Shortcut.update pageShortcuts inner model.shortcuts

                moved =
                    { model | shortcuts = shortcuts }
            in
            case fired of
                Just next ->
                    update ctx next moved

                Nothing ->
                    ( moved, Cmd.none, [] )

        OpenStatus ->
            let
                ( s, cmd ) =
                    Select.open model.status
            in
            ( { model | status = s }, Cmd.map StatusMsg cmd, [] )

        OpenAssignee ->
            let
                ( s, cmd ) =
                    Select.open model.assignee
            in
            ( { model | assignee = s }, Cmd.map AssigneeMsg cmd, [] )

        OpenPriority ->
            let
                ( s, cmd ) =
                    Select.open model.priority
            in
            ( { model | priority = s }, Cmd.map PriorityMsg cmd, [] )

        FocusComment ->
            ( model, Task.attempt (\_ -> NoFocus) (Dom.focus "comment-body"), [] )

        NoFocus ->
            ( model, Cmd.none, [] )

        GoList ->
            ( model, Cmd.none, [ Go Route.BacklogRoute ] )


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

        _ ->
            String.fromInt d.issue.estimate



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Html.div [ Shortcut.listen ShortcutMsg pageShortcuts model.shortcuts ]
        [ Layout.stack [ Layout.gap 4 ]
            (PageHeader.view
                [ PageHeader.title model.issueKey
                , PageHeader.backLink { href = "/issues", label = Copy.backlog l }
                , PageHeader.actions (headerActions ctx model)
                ]
                :: RemoteView.view [ RemoteView.id "issue-detail", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ] model.detail (detailBody ctx model)
            )
        ]


headerActions : Context -> Model -> List (Html Msg)
headerActions ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    case Remote.toMaybe model.detail of
        Just d ->
            [ Button.view
                [ Button.id "watch-issue"
                , Button.onClick WatchToggle
                , Button.settings ctx.settings
                ]
                (if List.any (\p -> p.id == ctx.me) d.watchers then
                    IP.stopWatching l

                 else
                    IP.watch l
                )
            , if ctx.can "issue.edit" then
                Button.view [ Button.id "edit-issue", Button.href (Link.internal ("/issues/" ++ model.issueKey ++ "/edit")), Button.settings ctx.settings ] (Copy.edit l)

              else
                Html.text ""
            ]

        Nothing ->
            []


saveNote : Context -> Model -> String -> Html Msg
saveNote ctx model field =
    let
        l =
            Settings.locale ctx.settings
    in
    case Dict.get field model.saves of
        Just Saving ->
            Text.caption (Copy.loading l)

        Just (Failed message) ->
            Layout.row [ Layout.gap 2, Layout.alignCenter ]
                [ Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] (IP.notSaved l message)
                , Button.view [ Button.small, Button.onClick (Retry field), Button.settings ctx.settings ] (Copy.retry l)
                ]

        Nothing ->
            Html.text ""


detailBody : Context -> Model -> IssueDetail -> List (Html Msg)
detailBody ctx model detail =
    let
        l =
            Settings.locale ctx.settings

        issue =
            detail.issue

        editable =
            canEdit ctx detail

        hint =
            if editable then
                Nothing

            else if detail.archived then
                Just (IP.archivedBanner l)

            else
                Just (IP.needs l "issue.edit")

        controlHint attrs =
            case hint of
                Just text ->
                    Select.hint text :: attrs

                Nothing ->
                    attrs

        machine =
            Workflow.toMachine l { mode = detail.workflowMode, statuses = detail.workflow, transitions = detail.transitions, current = issue.status }

        statusOptions =
            if detail.workflowMode == "strict" then
                List.filter (\s -> s.key == issue.status || List.any (\t -> t.from == issue.status && t.to == s.key) detail.transitions) detail.workflow

            else
                detail.workflow
    in
    [ InlineEdit.view TitleMsg
        [ InlineEdit.ariaLabel (IP.titleLabel l)
        , InlineEdit.required
        , InlineEdit.maxLength 200
        , InlineEdit.disabled (not (canEditText ctx detail))
        , InlineEdit.settings ctx.settings
        ]
        model.title
    , if detail.archived then
        Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (IP.archivedBanner l)

      else
        Html.text ""
    , if detail.blocked then
        Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (IP.blockedAlert l)

      else
        Html.text ""
    , Layout.grid [ Layout.columns 2, Layout.gap 4, Layout.minColumn 420 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ descriptionCard ctx model detail
            , Card.view [ Card.title (Copy.status l) ]
                [ Machine.view
                    ([ Machine.settings ctx.settings, Machine.id "issue-machine" ]
                        ++ (if editable then
                                [ Machine.onTransition MoveTo ]

                            else
                                []
                           )
                    )
                    machine
                ]
            ]
        , Card.view [ Card.title (IP.details l) ]
            [ Layout.stack [ Layout.gap 4 ]
                [ Select.view StatusMsg
                    (controlHint
                        [ Select.label (Copy.status l)
                        , Select.options (List.map (\s -> Select.option s.key s.name) statusOptions)
                        , Select.disabled (not editable)
                        , Select.settings ctx.settings
                        ]
                    )
                    model.status
                , saveNote ctx model "status"
                , Select.view PriorityMsg
                    (controlHint
                        [ Select.label (Copy.priority l)
                        , Select.options (List.map (\p -> Select.option p (Copy.priorityName l p)) [ "low", "medium", "high", "urgent" ])
                        , Select.disabled (not editable)
                        , Select.settings ctx.settings
                        ]
                    )
                    model.priority
                , saveNote ctx model "priority"
                , Select.view AssigneeMsg
                    (controlHint
                        [ Select.label (Copy.assignee l)
                        , Select.options (List.map (\u -> Select.option u.id u.name) model.people)
                        , Select.clearable
                        , Select.placeholder (Copy.unassigned l)
                        , Select.disabled (not editable)
                        , Select.settings ctx.settings
                        ]
                    )
                    model.assignee
                , saveNote ctx model "assigneeId"
                , Select.view EstimateMsg
                    (controlHint
                        [ Select.label (Copy.estimate l)
                        , Select.options (List.map (\n -> Select.option n (String.fromInt n)) (estimateChoices issue.estimate))
                        , Select.disabled (not editable)
                        , Select.settings ctx.settings
                        ]
                    )
                    model.estimate
                , saveNote ctx model "estimate"
                , Layout.stack [ Layout.gap 1 ]
                    [ Text.strong (Copy.dueDate l)
                    , InlineEdit.view DueMsg
                        [ InlineEdit.date
                        , InlineEdit.ariaLabel (Copy.dueDate l)
                        , InlineEdit.emptyText "-"
                        , InlineEdit.disabled (not editable)
                        , InlineEdit.settings ctx.settings
                        ]
                        model.due
                    , saveNote ctx model "dueDate"
                    ]
                , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                    [ DescriptionList.text "Type" (Copy.issueType l issue.issueType)
                    , DescriptionList.text (Copy.reporter l) detail.reporterName
                    , DescriptionList.maybe (Copy.sprint l) (Ui.nonEmpty issue.sprintName)
                    , DescriptionList.maybe (Copy.parent l) (Ui.nonEmpty issue.parentKey)
                    , DescriptionList.maybe (Copy.labelsLabel l) (Ui.nonEmpty (String.join ", " issue.labels))
                    , DescriptionList.maybe (IP.watchers l) (Ui.nonEmpty (String.join ", " (List.map .name detail.watchers)))
                    , DescriptionList.text (Copy.updated l) (Ui.timeText ctx.settings issue.updatedAt)
                    ]
                ]
            ]
        ]
    , childrenCard ctx detail
    , commentsCard ctx model detail
    , Card.view [ Card.title (Copy.history l) ]
        (RemoteView.view [ RemoteView.id "issue-history", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ]
            model.activity
            (\page ->
                if List.isEmpty page.items then
                    [ Text.muted (Copy.noActivity l) ]

                else
                    [ historyView ctx detail page.items ]
            )
        )
    ]


estimateChoices : Int -> List Int
estimateChoices current =
    let
        base =
            [ 0, 1, 2, 3, 5, 8, 13, 21 ]
    in
    if List.member current base then
        base

    else
        List.sort (current :: base)


descriptionCard : Context -> Model -> IssueDetail -> Html Msg
descriptionCard ctx model detail =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view
        [ Card.title (Copy.description l)
        , Card.actions
            (if model.descEditor == Nothing && canEditText ctx detail then
                [ Button.view [ Button.id "edit-description", Button.small, Button.onClick EditDescription, Button.settings ctx.settings ] (IP.descriptionEdit l) ]

             else
                []
            )
        ]
        [ case model.descEditor of
            Just editor ->
                Layout.stack [ Layout.gap 3 ]
                    [ MarkdownEditor.view DescriptionMsg
                        [ MarkdownEditor.label (Copy.description l)
                        , MarkdownEditor.labelHidden
                        , MarkdownEditor.rows 8
                        , MarkdownEditor.maxLength 20000
                        , MarkdownEditor.settings ctx.settings
                        ]
                        editor
                    , saveNote ctx model "description"
                    , Layout.row [ Layout.gap 2 ]
                        [ Button.view
                            [ Button.id "save-description"
                            , Button.primary
                            , Button.onClick SaveDescription
                            , Button.loading (Dict.get "description" model.saves == Just Saving)
                            , Button.settings ctx.settings
                            ]
                            (Copy.save l)
                        , Button.view [ Button.onClick CancelDescription, Button.settings ctx.settings ] (Copy.cancel l)
                        ]
                    ]

            Nothing ->
                if detail.description == "" then
                    Text.muted "-"

                else
                    Markdown.view [ Markdown.headingOffset 2, Markdown.settings ctx.settings ] detail.descriptionLinked
        ]


childrenCard : Context -> IssueDetail -> Html Msg
childrenCard ctx detail =
    let
        l =
            Settings.locale ctx.settings
    in
    if detail.issue.issueType == "epic" then
        Card.view [ Card.title (Copy.children l) ]
            [ if List.isEmpty detail.children then
                Text.muted (Copy.noChildren l)

              else
                Layout.stack [ Layout.gap 2 ]
                    (List.map
                        (\child ->
                            Layout.row [ Layout.gap 3, Layout.alignCenter ]
                                [ Link.view [ Link.settings ctx.settings ] (Link.internal ("/issues/" ++ child.key)) child.key
                                , Text.text child.title
                                , Ui.statusBadge child
                                ]
                        )
                        detail.children
                    )
            ]

    else
        Html.text ""


commentsCard : Context -> Model -> IssueDetail -> Html Msg
commentsCard ctx model detail =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view [ Card.title (Copy.comments l ++ " (" ++ String.fromInt detail.commentCount ++ ")") ]
        [ Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "issue-comments", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ]
                model.comments
                (\page ->
                    if List.isEmpty page.items then
                        [ Text.muted (Copy.noComments l) ]

                    else
                        List.map (commentView ctx.settings) page.items
                )
                ++ [ TextArea.view
                        [ TextArea.id "comment-body"
                        , TextArea.label (Copy.comment l)
                        , TextArea.placeholder (Copy.commentPlaceholder l)
                        , TextArea.hint (Copy.commentMarkdown l)
                        , TextArea.value model.commentDraft
                        , TextArea.onInput CommentInput
                        , TextArea.onCtrlEnter SubmitComment
                        , TextArea.errorMaybe model.commentProblem
                        , TextArea.rows 3
                        , TextArea.settings ctx.settings
                        ]
                   , Layout.row [] [ Button.view [ Button.primary, Button.onClick SubmitComment, Button.disabled (String.trim model.commentDraft == ""), Button.loading model.commentBusy, Button.settings ctx.settings ] (Copy.saveComment l) ]
                   ]
            )
        ]


commentView : Settings -> Comment -> Html Msg
commentView settings c =
    Layout.stack [ Layout.gap 1 ]
        [ Layout.row [ Layout.gap 2, Layout.alignBaseline ]
            [ Text.strong c.authorName
            , Text.caption (Ui.timeText settings c.createdAt)
            ]
        , Markdown.view [ Markdown.headingOffset 3, Markdown.settings settings ] c.body
        ]


{-| The history, newest first, grouped by day; a changed description carries the diff of old and new.
-}
historyView : Context -> IssueDetail -> List Activity -> Html Msg
historyView ctx detail items =
    let
        l =
            Settings.locale ctx.settings

        eventOf a =
            Timeline.event ("activity-" ++ String.fromInt a.id)
                a.at
                (Copy.Activity.line l (statusNameOf detail) { actor = a.actorName, kind = a.kind, field = a.field, old = a.oldValue, new = a.newValue })
                |> (if a.field == "description" && (a.kind == "changed" || a.kind == "undone") then
                        Timeline.withDetails (Diff.viewStatic [ Diff.settings ctx.settings, Diff.ariaLabel (Copy.description l), Diff.maxHeight 240 ] (Diff.lines [] a.oldValue a.newValue))

                    else
                        identity
                   )
    in
    Timeline.view [ Timeline.settings ctx.settings, Timeline.ariaLabel (IP.historyLabel l), Timeline.id "issue-timeline" ] (List.map eventOf items)


conflictOverlay : Context -> Model -> Overlay Msg
conflictOverlay ctx model =
    let
        l =
            Settings.locale ctx.settings

        ( mine, theirs ) =
            case model.conflict of
                Just c ->
                    ( c.change.text, c.theirs )

                Nothing ->
                    ( "", "" )
    in
    Modal.view ConflictModalMsg
        [ Modal.settings ctx.settings
        , Modal.large
        , Modal.static
        , Modal.footer
            [ Button.view [ Button.id "take-theirs", Button.onClick TakeTheirs, Button.settings ctx.settings ] (IP.takeTheirs l)
            , Button.view [ Button.id "keep-mine", Button.primary, Button.onClick KeepMine, Button.settings ctx.settings ] (IP.keepMine l)
            ]
        ]
        model.conflictModal
        (IP.conflictTitle l (Copy.fieldName l "description"))
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.text (IP.conflictBody l)
            , Text.caption (IP.theirs l ++ " -> " ++ IP.mine l)
            , Diff.viewStatic [ Diff.settings ctx.settings, Diff.ariaLabel (Copy.description l), Diff.maxHeight 320 ] (Diff.lines [] theirs mine)
            ]
        ]
