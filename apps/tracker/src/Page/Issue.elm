module Page.Issue exposing
    ( Model
    , Msg
    , assignMsg
    , commands
    , init
    , isDirty
    , isMissing
    , moveMsg
    , overlays
    , pageKeys
    , refreshMsg
    , subscriptions
    , undoMsg
    , update
    , view
    )

{-| One issue (screen 7, without comment editing, relations and triage). Every field saves at once:
the control shows the new value and a small "Saving", a failure puts the old value back and says
why under the control with Retry. The server merges two people's changes to different fields and
answers 409 for the same field; a changed description opens the conflict view with a diff.

This module holds the state and the updates; the model and messages are in `Page.Issue.Types`
and the screen is in `Page.Issue.View`.

-}

import Api exposing (Failure, IssueDetail)
import Api.Issues
import Browser.Dom as Dom
import Context exposing (Context, Out(..))
import Copy.IssuePage as IP
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.CommentThread as Thread
import Klar.ConfirmDialog as ConfirmDialog
import Klar.InlineEdit as InlineEdit
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Toast as Toast
import ListContext
import Page.Issue.Discuss as Discuss
import Page.Issue.Files as Files
import Page.Issue.Override as Override
import Page.Issue.Relations as Relations
import Page.Issue.Scope as Scope
import Page.Issue.Send exposing (addCmd, loadActivity, nextKey, selectStep, send, withDetail)
import Page.Issue.Settle as Settle
import Page.Issue.Sync exposing (endedBy, problem, statusChange, syncControls)
import Page.Issue.Types as Types exposing (Change, Msg(..), Save(..), canEditText, pageShortcuts, theirsText)
import Page.Issue.View as View
import Route
import Task
import Workflow


type alias Model =
    Types.Model


type alias Msg =
    Types.Msg


init : Context -> String -> ( Model, Cmd Msg )
init _ issueKey =
    ( { issueKey = issueKey
      , generation = 1
      , sequence = 0
      , detail = Remote.Loading
      , comments = Remote.NotAsked
      , activity = Remote.NotAsked
      , thread = Thread.init "issue-thread"
      , commentKey = Nothing
      , commentProblem = Nothing
      , commentBusy = False
      , commentsMore = False
      , editing = Nothing
      , removing = Nothing
      , removeDialog = ConfirmDialog.init "issue-remove-comment"
      , linkKind = Select.init "issue-link-kind" |> Select.setValue (Just "blockedBy")
      , linkTarget = Select.init "issue-link-target"
      , linkHits = Remote.NotAsked
      , linkBusy = False
      , linkProblem = Nothing
      , triaging = Nothing
      , triageModal = Modal.init "issue-triage"
      , wipAsk = Nothing
      , wipModal = Modal.init "issue-wip"
      , childTable = Table.init "issue-children"
      , title = InlineEdit.init "issue-title" ""
      , due = InlineEdit.init "issue-due" ""
      , status = Select.init "issue-status"
      , priority = Select.init "issue-priority"
      , assignee = Select.init "issue-assignee"
      , estimate = Select.init "issue-estimate"
      , sprint = Select.init "issue-sprint"
      , release = Select.init "issue-release"
      , releases = []
      , parent = Select.init "issue-parent"
      , labels = MultiSelect.init "issue-labels"
      , scopeFor = Nothing
      , sprints = []
      , epics = []
      , projectLabels = []
      , people = []
      , saves = Dict.empty
      , changes = Dict.empty
      , descEditor = Nothing
      , descVersion = 0
      , conflict = Nothing
      , conflictModal = Modal.init "issue-conflict"
      , toasts = Toast.init "issue-toasts"
      , files = Files.init
      }
    , Cmd.batch
        [ Api.Issues.detailByKey issueKey (DetailReply 1)
        , Api.get "users" Api.usersDecoder PeopleReply
        ]
    )


{-| What the command palette offers on this issue: its key, the people to assign it to and the
statuses it may move to.
-}
commands : Model -> Maybe { key : String, people : List Api.User, moves : List { key : String, name : String } }
commands model =
    Remote.toMaybe model.detail
        |> Maybe.map
            (\d ->
                { key = model.issueKey
                , people = model.people
                , moves =
                    d.transitions
                        |> List.filter (\tr -> tr.from == d.issue.status)
                        |> List.map (\tr -> { key = tr.to, name = Types.statusNameOf d tr.to })
                }
            )


{-| The keys of this page the person has use for: they join the root's one list while the page is shown.
-}
pageKeys : Context -> Model -> List (Shortcut.Shortcut Msg)
pageKeys =
    pageShortcuts


{-| The newest change of this issue, undone (the root's Ctrl+Z).
-}
undoMsg : Msg
undoMsg =
    Types.UndoLast


assignMsg : Int -> Msg
assignMsg =
    Types.AssignTo


moveMsg : String -> Msg
moveMsg key =
    Types.MoveTo (Workflow.MoveTo key)


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.map FilesMsg (Files.subscriptions model.files)


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts
    , View.conflictOverlay ctx model
    , Discuss.removeOverlay ctx model
    , Override.overlay ctx model
    , Overlay.map FilesMsg (Files.overlay ctx model.files)
    ]
        ++ Relations.overlays ctx model


view : Context -> Model -> Html Msg
view =
    View.view


{-| Unsaved work on the page (an edited description, a comment that is being written), for Main's `LeaveGuard`.
-}
isDirty : Model -> Bool
isDirty =
    Types.isDirty


{-| The issue does not exist, or the person may not know of it.
-}
isMissing : Model -> Bool
isMissing model =
    Api.isMissing model.detail


{-| Read everything again and keep what is typed: the comment being written, and the description, which is
still saved from the version it was opened on, so a change by someone else is a conflict and not lost.
Nothing while a posted comment has been changed: its box goes with the list, so Main asks first.
-}
refreshMsg : Model -> Maybe Msg
refreshMsg model =
    if Types.commentChanged model then
        Nothing

    else
        Just Refresh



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

        -- The answer of a write under way belongs to the generation before and is not waited for.
        , commentBusy = False
        , linkBusy = False
        , saves = Dict.filter (\_ save -> save /= Saving) model.saves
      }
    , Api.Issues.detailByKey model.issueKey (DetailReply generation)
    )


loadDiscussion : Int -> Model -> ( Model, Cmd Msg )
loadDiscussion issueId model =
    let
        ( files, filesCmd ) =
            Files.load issueId model.files
    in
    ( { model | comments = Remote.refresh model.comments, activity = Remote.refresh model.activity, files = files }
    , Cmd.batch
        [ Cmd.map FilesMsg filesCmd
        , Api.get (Api.Issues.commentsPath issueId 1) Api.commentPageDecoder (CommentsReply model.generation)
        , Api.get (Api.Issues.activityPath issueId) Api.activityPageDecoder (ActivityReply model.generation)
        ]
    )


withNone : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
withNone ( model, cmd ) =
    ( model, cmd, [] )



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
                        let
                            ( scoped, scopeCmd ) =
                                Scope.load ctx detail (syncControls detail { model | detail = Remote.settle model.detail (Ok detail) })
                        in
                        loadDiscussion detail.issue.id scoped
                            |> addCmd scopeCmd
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

        FilesMsg inner ->
            let
                ( files, cmd, outs ) =
                    Files.update ctx inner model.files
            in
            ( { model | files = files }, Cmd.map FilesMsg cmd, outs )

        MoreComments ->
            Discuss.update ctx msg model

        MoreCommentsReply _ _ ->
            Discuss.update ctx msg model

        ThreadMsg _ ->
            Discuss.update ctx msg model

        PostComment _ ->
            Discuss.update ctx msg model

        CommentPosted _ _ _ ->
            Discuss.update ctx msg model

        StartEdit _ ->
            Discuss.update ctx msg model

        EditInput _ ->
            Discuss.update ctx msg model

        CancelEdit ->
            Discuss.update ctx msg model

        SaveEdit _ _ _ ->
            Discuss.update ctx msg model

        EditSaved _ _ _ ->
            Discuss.update ctx msg model

        AskRemove _ ->
            Discuss.update ctx msg model

        RemoveDialogMsg _ ->
            Discuss.update ctx msg model

        ConfirmRemove ->
            Discuss.update ctx msg model

        Removed _ _ ->
            Discuss.update ctx msg model

        LinkKindMsg _ ->
            Relations.update ctx msg model

        LinkTargetMsg _ ->
            Relations.update ctx msg model

        LinkHitsReply _ _ ->
            Relations.update ctx msg model

        AddLink ->
            Relations.update ctx msg model

        LinkAdded _ _ ->
            Relations.update ctx msg model

        RemoveLink _ ->
            Relations.update ctx msg model

        LinkRemoved _ _ _ ->
            Relations.update ctx msg model

        TriageAccept ->
            Relations.update ctx msg model

        TriageAsk _ ->
            Relations.update ctx msg model

        TriageInput _ ->
            Relations.update ctx msg model

        TriageModalMsg _ ->
            Relations.update ctx msg model

        TriageSubmit ->
            Relations.update ctx msg model

        WipInput _ ->
            Override.update ctx msg model |> withNone

        WipModalMsg _ ->
            Override.update ctx msg model |> withNone

        WipSubmit ->
            Override.update ctx msg model |> withNone

        TriageDone _ _ ->
            Relations.update ctx msg model

        RestoreIssue ->
            Relations.update ctx msg model

        Restored _ _ ->
            Relations.update ctx msg model

        ChildTableMsg _ ->
            Relations.update ctx msg model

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

        AssignTo id ->
            withDetail model
                (\d ->
                    if Just id == d.issue.assigneeId then
                        ( model, Cmd.none )

                    else
                        send ctx
                            { field = "assigneeId"
                            , value = E.int id
                            , text = List.filter (\u -> u.id == id) model.people |> List.head |> Maybe.map .name |> Maybe.withDefault ""
                            }
                            { model | assignee = Select.setValue (Just id) model.assignee }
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
                        (\chosen ->
                            if chosen == Api.pointsOf d.issue then
                                Nothing

                            else
                                Just
                                    { field = "estimate"
                                    , value = Maybe.map E.int chosen |> Maybe.withDefault E.null
                                    , text = Maybe.map String.fromInt chosen |> Maybe.withDefault ""
                                    }
                        )
                        ctx
                        model
                )
                |> withNone

        ReleaseMsg _ ->
            Scope.update ctx msg model |> withNone

        ReleasesReply _ _ ->
            Scope.update ctx msg model |> withNone

        SprintMsg _ ->
            Scope.update ctx msg model |> withNone

        ParentMsg _ ->
            Scope.update ctx msg model |> withNone

        LabelsMsg _ ->
            Scope.update ctx msg model |> withNone

        SprintsReply _ _ ->
            Scope.update ctx msg model |> withNone

        EpicsReply _ _ ->
            Scope.update ctx msg model |> withNone

        LabelsReply _ _ ->
            Scope.update ctx msg model |> withNone

        Saved generation change (Ok ( detail, _ )) ->
            Settle.saved ctx generation change detail model

        Saved generation change (Err failure) ->
            Settle.failed ctx generation change failure model

        Conflicted generation change current ->
            Settle.conflicted ctx generation change current model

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
                        ( { model | descEditor = Just editor, descVersion = d.issue.version }, Cmd.map DescriptionMsg (MarkdownEditor.focus editor), [] )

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
            ( { model | descEditor = Nothing, saves = Dict.remove "description" model.saves }, Klar.focus "edit-description" NoFocus, [] )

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
            ( model, Task.attempt (\_ -> NoFocus) (Dom.focus Discuss.composerId), [] )

        NoFocus ->
            ( model, Cmd.none, [] )

        GoList ->
            ( model
            , Cmd.none
            , if ctx.listReturn == "" then
                [ Go Route.BacklogRoute ]

              else
                [ PushAddress ctx.listReturn ]
            )

        PrevIssue ->
            ( model, Cmd.none, neighbourOut (ListContext.previous model.issueKey ctx.listKeys) )

        NextIssue ->
            ( model, Cmd.none, neighbourOut (ListContext.next model.issueKey ctx.listKeys) )


neighbourOut : Maybe String -> List Out
neighbourOut found =
    case found of
        Just key ->
            [ Go (Route.IssueRoute key) ]

        Nothing ->
            []
