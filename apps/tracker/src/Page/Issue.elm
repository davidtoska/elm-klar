module Page.Issue exposing
    ( Model
    , Msg
    , assignMsg
    , commands
    , init
    , isDirty
    , moveMsg
    , overlays
    , shortcutHints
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
import Copy
import Copy.IssuePage as IP
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.CommentThread as Thread
import Klar.ConfirmDialog as ConfirmDialog
import Klar.InlineEdit as InlineEdit
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Toast as Toast
import ListContext
import Page.Issue.Discuss as Discuss
import Page.Issue.Relations as Relations
import Page.Issue.Scope as Scope
import Page.Issue.Send exposing (addCmd, loadActivity, nextKey, selectStep, send, withDetail)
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
      , childTable = Table.init "issue-children"
      , title = InlineEdit.init "issue-title" ""
      , due = InlineEdit.init "issue-due" ""
      , status = Select.init "issue-status"
      , priority = Select.init "issue-priority"
      , assignee = Select.init "issue-assignee"
      , estimate = Select.init "issue-estimate"
      , sprint = Select.init "issue-sprint"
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
      , conflict = Nothing
      , conflictModal = Modal.init "issue-conflict"
      , toasts = Toast.init "issue-toasts"
      , shortcuts = Shortcut.init
      }
    , Cmd.batch
        [ Api.Issues.detailByKey issueKey (DetailReply 1)
        , Api.get "users" Api.usersDecoder PeopleReply
        , Task.attempt (\_ -> NoFocus) (Dom.focus "issue-page")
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


{-| The keys of this page for the help sheet.
-}
shortcutHints : List { group : String, label : String, keys : Shortcut.Keys }
shortcutHints =
    List.map (\s -> { group = Shortcut.groupOf s, label = Shortcut.labelOf s, keys = Shortcut.keysOf s }) pageShortcuts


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
    Shortcut.subscription ShortcutMsg pageShortcuts model.shortcuts


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts
    , View.conflictOverlay ctx model
    , Discuss.removeOverlay ctx model
    ]
        ++ Relations.overlays ctx model


view : Context -> Model -> Html Msg
view =
    View.view


{-| Unsaved work on the page (an edited description), for Main's `LeaveGuard`.
-}
isDirty : Model -> Bool
isDirty =
    Types.isDirty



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


loadDiscussion : Int -> Model -> ( Model, Cmd Msg )
loadDiscussion issueId model =
    ( { model | comments = Remote.refresh model.comments, activity = Remote.refresh model.activity }
    , Cmd.batch
        [ Api.get (Api.Issues.commentsPath issueId 1) Api.commentPageDecoder (CommentsReply model.generation)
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
                                Scope.load detail (syncControls detail { model | detail = Remote.settle model.detail (Ok detail) })
                        in
                        loadDiscussion detail.issue.id scoped
                            |> addCmd (Task.attempt (\_ -> NoFocus) (Dom.focus "issue-page"))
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

        LinkRemoved _ _ ->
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
                -- The 409 carries the issue as it is now (Remote.extension "current"): no second GET.
                case Remote.extension "current" Api.issueDetailDecoder (Api.toProblem failure) of
                    Just current ->
                        update ctx (Conflicted generation change current) model

                    Nothing ->
                        ( { model | saves = Dict.insert change.field (Failed failure.message) model.saves }, Cmd.none, [] )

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

        Conflicted generation change current ->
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
            ( model, Task.attempt (\_ -> NoFocus) (Dom.focus Discuss.composerId), [] )

        NoFocus ->
            ( model, Cmd.none, [] )

        GoList ->
            ( model, Cmd.none, [ Go Route.BacklogRoute ] )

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
