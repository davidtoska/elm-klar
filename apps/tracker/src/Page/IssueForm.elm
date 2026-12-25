module Page.IssueForm exposing
    ( Event(..)
    , Model
    , Msg
    , Target(..)
    , init
    , isDirty
    , isMissing
    , update
    , view
    )

{-| Create and edit an issue (screens 6 and 8): a declared Klar form in two columns, server field
errors on the fields, one Idempotency-Key per distinct write, the version check with a
`ConflictResolver` over base, yours and theirs (the 409 carries the current issue), "Create and add
another", and a draft that a lost session gives back.
-}

import Api exposing (Failure, IssueDetail)
import Api.Releases exposing (Release)
import Context exposing (Context)
import Copy
import Copy.IssueForm as CopyForm
import Copy.IssuePage as IP
import Copy.Releases as CopyReleases
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConflictResolver as ConflictResolver
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.MarkdownEditor as MarkdownEditor
import Klar.MultiSelect as MultiSelect
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Page.IssueForm.Conflict as Conflict
import Page.IssueForm.Spec as Spec exposing (fields, form)


type Target
    = Create
    | Edit String


{-| `Expired` carries the draft: Main keeps it across the sign-in.
-}
type Event
    = Saved Target IssueDetail
    | SavedAnother IssueDetail
    | Expired E.Value


type alias Model =
    { target : Target
    , form : Form.State ()
    , record : Remote IssueDetail
    , projects : Remote (List Api.Project)
    , users : Remote (List Api.User)
    , statuses : List Api.Status
    , sprints : Remote (List Api.Sprint)
    , releases : Remote (List Release)
    , epics : Remote (List Api.Issue)
    , labels : Remote (List Api.Label)
    , scopeFor : Maybe Int
    , keys : Api.KeyBook
    , generation : Int
    , conflict : Maybe IssueDetail
    , resolver : ConflictResolver.State
    , another : Bool
    , restored : Bool
    , draft : Maybe E.Value
    }


type Msg
    = FormMsg Form.Msg
    | Save Bool
    | Replied Submission.Ticket Bool (Result Failure IssueDetail)
    | GotRecord Int (Result Failure IssueDetail)
    | GotProjects (Result Failure (List Api.Project))
    | GotUsers (Result Failure (List Api.User))
    | GotProject Int (Result Failure Api.ProjectDetail)
    | GotSprints Int (Result Failure (Api.Page Api.Sprint))
    | GotReleases Int (Result Failure (List Release))
    | GotEpics Int (Result Failure (Api.Page Api.Issue))
    | Reload
    | ResolverMsg ConflictResolver.Msg
    | Merged (List ( Conflict.FieldId, Maybe String ))
    | TakeCurrent


{-| What the form starts as: a new issue is a task of medium priority.
-}
fresh : Form.State ()
fresh =
    Form.init form
        |> Form.set fields.issueType (Just "task")
        |> Form.set fields.priority (Just "medium")
        |> Form.markClean


init : Context -> Target -> Maybe E.Value -> ( Model, Cmd Msg )
init ctx target draft =
    let
        base =
            case ( target, draft ) of
                ( Create, Just saved ) ->
                    Spec.decodeDraft saved fresh

                _ ->
                    fresh

        model =
            { target = target
            , form = base
            , record =
                case target of
                    Create ->
                        Remote.NotAsked

                    Edit _ ->
                        Remote.Loading
            , projects = Remote.Loading
            , users =
                if ctx.can "issue.edit" then
                    Remote.Loading

                else
                    Remote.NotAsked
            , statuses = []
            , sprints = Remote.NotAsked
            , releases = Remote.NotAsked
            , epics = Remote.NotAsked
            , labels = Remote.NotAsked
            , scopeFor = Nothing
            , keys = Api.newKeyBook ctx.keySeed
            , generation = 0
            , conflict = Nothing
            , resolver = ConflictResolver.init "issue-conflict"
            , another = False
            , restored = target == Create && Maybe.withDefault False (Maybe.map (not << Spec.isQuick) draft)
            , draft = draft
            }
    in
    ( model
    , Cmd.batch
        [ Api.get "projects" Api.projectsDecoder GotProjects
        , if ctx.can "issue.edit" then
            Api.get "users" Api.usersDecoder GotUsers

          else
            Cmd.none
        , loadRecord model
        ]
    )


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| The issue to edit does not exist, or the person may not know of it.
-}
isMissing : Model -> Bool
isMissing model =
    Api.isMissing model.record


loadRecord : Model -> Cmd Msg
loadRecord model =
    case model.target of
        Edit issueKey ->
            Api.get ("issue-keys/" ++ issueKey) Api.issueDetailDecoder (GotRecord model.generation)

        Create ->
            Cmd.none


{-| The options of the chosen project, once, when the project is known and the list of projects
has arrived. A guest has no planning fields and loads nothing.
-}
ensureProject : Context -> Model -> ( Model, Cmd Msg )
ensureProject ctx model =
    case ( Form.get fields.project model.form, Remote.toMaybe model.projects ) of
        ( Just projectId, Just projects ) ->
            if model.scopeFor == Just projectId || not (ctx.can "issue.edit") then
                ( model, Cmd.none )

            else
                case List.filter (\p -> p.id == projectId) projects of
                    project :: _ ->
                        ( { model
                            | scopeFor = Just projectId
                            , sprints = Remote.refresh model.sprints
                            , releases = Remote.refresh model.releases
                            , epics = Remote.refresh model.epics
                            , labels = Remote.refresh model.labels
                          }
                        , Cmd.batch
                            [ Api.get ("projects/" ++ String.fromInt projectId) Api.projectDetailDecoder (GotProject projectId)
                            , Api.get ("sprints?project=" ++ project.key ++ "&state=planned,active&pageSize=50") Api.sprintPageDecoder (GotSprints projectId)
                            , Api.get ("releases?project=" ++ project.key) Api.Releases.listDecoder (GotReleases projectId)
                            , Api.get ("issues?project=" ++ project.key ++ "&type=epic&pageSize=200&sort=key&dir=asc") Api.issuePageDecoder (GotEpics projectId)
                            ]
                        )

                    [] ->
                        ( model, Cmd.none )

        _ ->
            ( model, Cmd.none )


names : Model -> Conflict.Names
names model =
    { users = Remote.toMaybe model.users |> Maybe.withDefault [] |> List.map (\u -> ( u.id, u.name )) |> Dict.fromList
    , sprints = Remote.toMaybe model.sprints |> Maybe.withDefault [] |> List.map (\s -> ( s.id, s.name )) |> Dict.fromList
    , releases = Remote.toMaybe model.releases |> Maybe.withDefault [] |> List.map (\x -> ( x.id, x.name )) |> Dict.fromList
    , epics = Remote.toMaybe model.epics |> Maybe.withDefault [] |> List.map (\e -> ( e.id, e.key ++ " " ++ e.title )) |> Dict.fromList
    , statuses = model.statuses |> List.map (\s -> ( s.key, s.name )) |> Dict.fromList
    }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    let
        locale =
            Settings.locale ctx.settings

        version =
            Remote.toMaybe model.record |> Maybe.map (.issue >> .version)
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                ( next, projectCmd ) =
                    if Form.get fields.project state /= Form.get fields.project model.form then
                        ensureProject ctx
                            { model
                                | form = state |> Form.set fields.sprint Nothing |> Form.set fields.release Nothing |> Form.set fields.parent Nothing |> Form.set fields.labels []
                                , scopeFor = Nothing
                                , statuses = []
                            }

                    else
                        ( { model | form = state }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map FormMsg cmd, projectCmd ], Nothing )

        Save again ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                -- Two fast presses make one write.
                ( model, Cmd.none, Nothing )

            else
                let
                    attempt =
                        Form.submit locale form model.form
                in
                case attempt.request of
                    Nothing ->
                        ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

                    Just request ->
                        let
                            body =
                                Spec.encode
                                    { full = ctx.can "issue.edit"
                                    , version =
                                        case model.target of
                                            Create ->
                                                Nothing

                                            Edit _ ->
                                                Just (Maybe.withDefault 0 version)
                                    }
                                    request.values

                            ( key, keys ) =
                                Api.keyFor body model.keys

                            ( method, path ) =
                                case model.target of
                                    Create ->
                                        ( "POST", "issues" )

                                    Edit _ ->
                                        ( "PUT", "issues/" ++ String.fromInt (Remote.toMaybe model.record |> Maybe.map (.issue >> .id) |> Maybe.withDefault 0) )
                        in
                        ( { model | form = attempt.state, keys = keys, another = again, restored = False }
                        , Cmd.batch
                            [ Cmd.map FormMsg attempt.cmd
                            , Api.send { method = method, path = path, body = Just body, key = Just key } Api.issueDetailDecoder (Replied request.ticket again)
                            ]
                        , Nothing
                        )

        Replied ticket again (Ok detail) ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok "saved") form model.form
            in
            if again && model.target == Create then
                let
                    project =
                        Form.get fields.project state

                    next =
                        fresh |> Form.set fields.project project |> Form.markClean
                in
                ( { model | form = next, keys = Api.keyDone model.keys }
                , Cmd.map FormMsg (Cmd.batch [ cmd, Form.focus fields.title ])
                , Just (SavedAnother detail)
                )

            else
                ( { model | form = Form.markClean state, keys = Api.keyDone model.keys }
                , Cmd.map FormMsg cmd
                , Just (Saved model.target detail)
                )

        Replied ticket _ (Err failure) ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Err (Api.toSubmission failure)) form model.form

                current =
                    if failure.status == 409 && model.target /= Create then
                        Remote.extension "current" Api.issueDetailDecoder (Api.toProblem failure)

                    else
                        Nothing
            in
            ( { model
                | form = state
                , conflict = current
                , resolver =
                    if current == Nothing then
                        model.resolver

                    else
                        ConflictResolver.reset model.resolver
              }
            , Cmd.map FormMsg cmd
            , if failure.status == 401 then
                Just (Expired (Spec.draftOf state))

              else
                Nothing
            )

        Reload ->
            ( { model | record = Remote.refresh model.record, conflict = Nothing, generation = model.generation + 1 }
            , loadRecord { model | generation = model.generation + 1 }
            , Nothing
            )

        ResolverMsg inner ->
            let
                ( resolver, cmd ) =
                    ConflictResolver.update inner model.resolver
            in
            ( { model | resolver = resolver }, Cmd.map ResolverMsg cmd, Nothing )

        Merged _ ->
            case ( model.conflict, Remote.toMaybe model.record ) of
                ( Just theirs, Just base ) ->
                    let
                        merged =
                            Conflict.apply locale (names model) base theirs model.resolver model.form
                    in
                    -- The version is now the server's: the merged values are saved on top of it.
                    update ctx
                        (Save False)
                        { model
                            | form = merged
                            , record = Remote.Loaded theirs
                            , conflict = Nothing
                            , resolver = ConflictResolver.reset model.resolver
                        }

                _ ->
                    ( model, Cmd.none, Nothing )

        TakeCurrent ->
            case model.conflict of
                Just theirs ->
                    ( { model
                        | form = Spec.fill theirs model.form |> Spec.withRecordOptions theirs
                        , record = Remote.Loaded theirs
                        , conflict = Nothing
                        , resolver = ConflictResolver.reset model.resolver
                      }
                    , Cmd.none
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        GotRecord generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok detail ->
                        let
                            loaded =
                                Spec.fill detail model.form |> Spec.withRecordOptions detail

                            restored =
                                case model.draft of
                                    Just saved ->
                                        Spec.decodeDraft saved loaded

                                    Nothing ->
                                        loaded

                            ( next, cmd ) =
                                ensureProject ctx
                                    { model
                                        | record = Remote.settle model.record (Ok detail)
                                        , form = restored
                                        , restored = model.draft /= Nothing
                                        , draft = Nothing
                                    }
                        in
                        ( next, cmd, Nothing )

                    Err failure ->
                        ( { model | record = Remote.settle model.record (Err (Api.failureProblem failure)) }
                        , Cmd.none
                        , expiredEvent model failure
                        )

        GotProjects result ->
            case result of
                Ok projects ->
                    let
                        open =
                            List.filter (not << .archived) projects

                        chosen =
                            case ( model.target, Form.get fields.project model.form ) of
                                ( Create, Nothing ) ->
                                    case List.filter (\p -> Just p.key == ctx.currentProject) open of
                                        p :: _ ->
                                            Just p.id

                                        [] ->
                                            case open of
                                                [ only ] ->
                                                    Just only.id

                                                _ ->
                                                    Nothing

                                _ ->
                                    Nothing

                        form1 =
                            case chosen of
                                Just id ->
                                    -- The form chooses the only project; that is no change of the person's.
                                    if Form.isDirty model.form then
                                        Form.set fields.project (Just id) model.form

                                    else
                                        Form.set fields.project (Just id) model.form |> Form.markClean

                                Nothing ->
                                    model.form

                        ( next, cmd ) =
                            ensureProject ctx { model | projects = Remote.settle model.projects (Ok open), form = form1 }
                    in
                    ( next, cmd, Nothing )

                Err failure ->
                    ( { model | projects = Remote.settle model.projects (Err (Api.failureProblem failure)) }, Cmd.none, expiredEvent model failure )

        GotUsers result ->
            ( { model | users = Remote.settle model.users (result |> Result.mapError Api.failureProblem) }
            , Cmd.none
            , Nothing
            )

        GotProject projectId result ->
            if Form.get fields.project model.form /= Just projectId then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok detail ->
                        ( { model
                            | statuses = detail.workflow
                            , labels = Remote.settle model.labels (Ok detail.labels)
                          }
                        , Cmd.none
                        , Nothing
                        )

                    Err failure ->
                        ( { model | labels = Remote.settle model.labels (Err (Api.failureProblem failure)) }, Cmd.none, Nothing )

        GotSprints projectId result ->
            if Form.get fields.project model.form /= Just projectId then
                ( model, Cmd.none, Nothing )

            else
                ( { model | sprints = Remote.settle model.sprints (result |> Result.map .items |> Result.mapError Api.failureProblem) }
                , Cmd.none
                , Nothing
                )

        GotReleases projectId result ->
            if Form.get fields.project model.form /= Just projectId then
                ( model, Cmd.none, Nothing )

            else
                ( { model | releases = Remote.settle model.releases (Result.mapError Api.failureProblem result) }, Cmd.none, Nothing )

        GotEpics projectId result ->
            if Form.get fields.project model.form /= Just projectId then
                ( model, Cmd.none, Nothing )

            else
                ( { model | epics = Remote.settle model.epics (result |> Result.map .items |> Result.mapError Api.failureProblem) }
                , Cmd.none
                , Nothing
                )


expiredEvent : Model -> Failure -> Maybe Event
expiredEvent model failure =
    if failure.status == 401 then
        Just (Expired (Spec.draftOf model.form))

    else
        Nothing



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        guest =
            not (ctx.can "issue.edit")

        heading =
            case model.target of
                Create ->
                    if guest then
                        CopyForm.newRequest l

                    else
                        Copy.newIssue l

                Edit issueKey ->
                    Copy.editIssue l ++ " " ++ issueKey

        header =
            PageHeader.view
                [ PageHeader.title heading
                , PageHeader.backLink
                    { href =
                        case model.target of
                            Create ->
                                "/issues"

                            Edit issueKey ->
                                "/issues/" ++ issueKey
                    , label = Copy.cancel l
                    }
                ]
    in
    Layout.stack [ Layout.gap 4 ]
        (header
            :: (case model.target of
                    Create ->
                        [ formView ctx model ]

                    Edit _ ->
                        if guest then
                            [ Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (Copy.forbiddenEdit l) ]

                        else
                            RemoteView.view
                                [ RemoteView.id "issue-form-record", RemoteView.onRetry Reload, RemoteView.settings settings ]
                                model.record
                                (\record ->
                                    if record.archived then
                                        [ Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (IP.archivedBanner l) ]

                                    else
                                        [ formView ctx model ]
                                )
               )
        )


formView : Context -> Model -> Html Msg
formView ctx model =
    case model.conflict of
        Just theirs ->
            conflictView ctx model theirs

        Nothing ->
            editorView ctx model


conflictView : Context -> Model -> IssueDetail -> Html Msg
conflictView ctx model theirs =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting
    in
    case Remote.toMaybe model.record of
        Just base ->
            Layout.stack [ Layout.gap 4, Layout.id "issue-conflict-view" ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.settings settings, Alert.title (CopyForm.conflictTitle l) ] (CopyForm.conflictBody l)
                , ConflictResolver.view ResolverMsg
                    [ ConflictResolver.onApply Merged
                    , ConflictResolver.saving saving
                    , ConflictResolver.settings settings
                    ]
                    { label = CopyForm.resolverLabel l
                    , ids = Conflict.ids
                    , fields = Remote.Loaded (Conflict.fieldList l (names model) base model.form theirs)
                    }
                    model.resolver
                , Layout.row [ Layout.gap 2 ]
                    [ Button.view [ Button.id "issue-take-current", Button.onClick TakeCurrent, Button.settings settings ] (CopyForm.reloadForm l) ]
                ]

        Nothing ->
            Html.text ""


editorView : Context -> Model -> Html Msg
editorView ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        creating =
            model.target == Create

        guest =
            not (ctx.can "issue.edit")

        projects =
            Remote.map (List.map (\p -> Select.option p.id (p.key ++ " · " ++ p.name))) model.projects

        users =
            Remote.map (List.map (\u -> Select.option u.id u.name)) model.users

        sprints =
            Remote.map (List.map (\s -> Select.option s.id (s.name ++ " (" ++ s.state ++ ")"))) model.sprints

        -- A release that is out takes no issues; the record's own stays as its option.
        releases =
            Remote.map (List.filter Api.Releases.planned >> List.map (\x -> Select.option x.id x.name)) model.releases

        epics =
            Remote.map (List.map (\e -> Select.option e.id (e.key ++ " " ++ e.title))) model.epics

        labels =
            Remote.map (List.map (\label -> Select.option label.name label.name)) model.labels

        statusOptions =
            if List.isEmpty model.statuses then
                Remote.NotAsked

            else
                Remote.Loaded (List.map (\s -> Select.option s.key s.name) model.statuses)

        picker attrs =
            DatePicker.settings settings :: attrs

        main_ =
            Layout.stack [ Layout.gap 4 ]
                [ FormLayout.section (Copy.issueSection l)
                    (if guest then
                        CopyForm.guestHint l

                     else
                        Copy.issueSectionHint l
                    )
                    [ Layout.stack [ Layout.gap 4 ]
                        [ Form.select v fields.project projects [ Select.disabled (not creating), Select.settings settings ]
                        , Form.segmented v fields.issueType (List.map (\t -> Select.option t (Copy.issueType l t)) [ "epic", "story", "task", "bug" ]) []
                        , Form.textInput v fields.title []
                        , Form.markdownEditor v fields.description [ MarkdownEditor.settings settings ]
                        ]
                    ]
                ]

        side =
            Layout.stack [ Layout.gap 4 ]
                [ FormLayout.section (Copy.planning l)
                    (Copy.planningHint l)
                    [ Layout.stack [ Layout.gap 4 ]
                        [ Form.select v fields.status statusOptions [ Select.clearable, Select.placeholder (Copy.firstStatus l), Select.settings settings ]
                        , Form.select v fields.priority (Remote.Loaded (List.map (\p -> Select.option p (Copy.priorityName l p)) [ "urgent", "high", "medium", "low" ])) [ Select.settings settings ]
                        , Form.numberInput v fields.estimate [ NumberInput.settings settings ]
                        , Form.select v fields.assignee users [ Select.clearable, Select.placeholder (Copy.unassigned l), Select.settings settings ]
                        , Form.select v fields.sprint sprints [ Select.clearable, Select.placeholder (Copy.noSprint l), Select.settings settings ]
                        , Form.select v fields.release releases [ Select.clearable, Select.placeholder (CopyReleases.noRelease l), Select.settings settings ]
                        , Form.select v fields.parent epics [ Select.clearable, Select.placeholder (Copy.noParent l), Select.settings settings ]
                        , Form.datePicker v fields.startDate (picker [])
                        , Form.datePicker v fields.dueDate (picker [])
                        , Form.multiSelect v fields.labels labels [ MultiSelect.settings settings ]
                        ]
                    ]
                ]
    in
    FormLayout.view [ FormLayout.id "issue-form", FormLayout.stacked, FormLayout.onSubmit (Save False), FormLayout.saving saving ]
        [ if model.restored then
            Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings settings ] (CopyForm.draftBack l)

          else
            Html.text ""
        , Form.summary v
        , if guest then
            main_

          else
            Layout.grid [ Layout.gap 6, Layout.columns 2, Layout.minColumn 400, Layout.alignStart ] [ main_, side ]
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry (Save False) ] (Form.submission model.form)
            , Layout.spacer
            , Button.view
                [ Button.id "issue-cancel"
                , Button.href
                    (Link.internal
                        (case model.target of
                            Create ->
                                "/issues"

                            Edit issueKey ->
                                "/issues/" ++ issueKey
                        )
                    )
                , Button.settings settings
                ]
                (Copy.cancel l)
            , if creating && not guest then
                Button.view [ Button.id "issue-save-another", Button.onClick (Save True), Button.disabled saving, Button.settings settings ] (CopyForm.addAnother l)

              else
                Html.text ""
            , Button.view [ Button.id "issue-save", Button.primary, Button.submit, Button.loading saving, Button.settings settings ] (Copy.save l)
            ]
        ]
