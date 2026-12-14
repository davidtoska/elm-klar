module Page.IssueForm exposing
    ( Event(..)
    , Model
    , Msg
    , Target(..)
    , init
    , update
    , view
    )

{-| Create and edit an issue: a declared Klar form, server field errors on the fields, the
version check (409) and one Idempotency-Key per distinct write.
-}

import Api exposing (Failure, IssueDetail)
import Copy
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.MarkdownEditor as MarkdownEditor
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TagInput as TagInput
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate


type Target
    = Create
    | Edit String


type Event
    = Saved IssueDetail
    | Expired


type alias Fields =
    { project : Form.Field (Maybe Int)
    , issueType : Form.Field (Maybe String)
    , title : Form.Field String
    , description : Form.Field String
    , status : Form.Field (Maybe String)
    , priority : Form.Field (Maybe String)
    , estimate : Form.Field (Maybe Float)
    , assignee : Form.Field (Maybe Int)
    , sprint : Form.Field (Maybe Int)
    , parent : Form.Field (Maybe Int)
    , startDate : Form.Field (Maybe Date)
    , dueDate : Form.Field (Maybe Date)
    , labels : Form.Field (List String)
    }


type alias Values =
    { project : Int
    , issueType : String
    , title : String
    , description : Maybe String
    , status : Maybe String
    , priority : String
    , estimate : Maybe Float
    , assignee : Maybe Int
    , sprint : Maybe Int
    , parent : Maybe Int
    , startDate : Maybe Date
    , dueDate : Maybe Date
    , labels : List String
    }


form : Form.Form () Fields Values
form =
    Spec.define "issue" Fields Values
        |> Spec.with (Spec.choice Ids.int "Project" |> Spec.required |> Spec.serverKey "projectId")
        |> Spec.with (Spec.choice Ids.string "Type" |> Spec.required)
        |> Spec.with (Spec.text "Title" |> Spec.required |> Spec.rules [ Validate.maxLength 200 ])
        |> Spec.with (Spec.text "Description" |> Spec.rules [ Validate.maxLength 20000 ])
        |> Spec.with (Spec.choice Ids.string "Status")
        |> Spec.with (Spec.choice Ids.string "Priority" |> Spec.required)
        |> Spec.with (Spec.number "Estimate" |> Spec.whole |> Spec.range 0 100)
        |> Spec.with (Spec.choice Ids.int "Assignee" |> Spec.serverKey "assigneeId")
        |> Spec.with (Spec.choice Ids.int "Sprint" |> Spec.serverKey "sprintId")
        |> Spec.with (Spec.choice Ids.int "Parent epic" |> Spec.serverKey "parentId")
        |> Spec.with (Spec.date "Start date" |> Spec.serverKey "startDate")
        |> Spec.with (Spec.date "Due date" |> Spec.serverKey "dueDate")
        |> Spec.with (Spec.tags "Labels")
        |> Spec.checkFields
            (\locale f state ->
                case ( Form.get f.startDate state, Form.get f.dueDate state ) of
                    ( Just start, Just due ) ->
                        if Date.compare due start == LT then
                            [ Form.problem f.dueDate (Copy.dueBeforeStart locale) ]

                        else
                            []

                    _ ->
                        []
            )
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { target : Target
    , form : Form.State ()
    , record : Remote IssueDetail
    , projects : Remote (List (Select.Option Int))
    , users : Remote (List (Select.Option Int))
    , statuses : List (Select.Option String)
    , sprints : Remote (List (Select.Option Int))
    , epics : Remote (List (Select.Option Int))
    , labelNames : List String
    , keys : Api.KeyBook
    , generation : Int
    , conflict : Bool
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Replied Submission.Ticket (Result Failure IssueDetail)
    | GotRecord Int (Result Failure IssueDetail)
    | GotProjects (Result Failure (List Api.Project))
    | GotUsers (Result Failure (List Api.User))
    | GotProject Int (Result Failure Api.ProjectDetail)
    | GotSprints Int (Result Failure (Api.Page Api.Sprint))
    | GotEpics Int (Result Failure (Api.Page Api.Issue))
    | Reload


init : String -> Target -> ( Model, Cmd Msg )
init prefix target =
    let
        base =
            Form.init form
                |> Form.set fields.issueType (Just "task")
                |> Form.set fields.priority (Just "medium")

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
            , users = Remote.Loading
            , statuses = []
            , sprints = Remote.NotAsked
            , epics = Remote.NotAsked
            , labelNames = []
            , keys = Api.newKeyBook prefix
            , generation = 0
            , conflict = False
            }
    in
    ( model
    , Cmd.batch
        [ Api.get "projects" Api.projectsDecoder GotProjects
        , Api.get "users" Api.usersDecoder GotUsers
        , loadRecord model
        ]
    )


loadRecord : Model -> Cmd Msg
loadRecord model =
    case model.target of
        Edit issueKey ->
            Api.get ("issue-keys/" ++ issueKey) Api.issueDetailDecoder (GotRecord model.generation)

        Create ->
            Cmd.none


{-| Options and workflow of the chosen project.
-}
loadProject : Int -> Model -> ( Model, Cmd Msg )
loadProject projectId model =
    ( { model | sprints = Remote.refresh model.sprints, epics = Remote.refresh model.epics }
    , Cmd.batch
        [ Api.get ("projects/" ++ String.fromInt projectId) Api.projectDetailDecoder (GotProject projectId)
        , Api.get ("sprints?project=" ++ String.fromInt projectId ++ "&state=planned,active&pageSize=50") Api.sprintPageDecoder (GotSprints projectId)
        , Api.get ("issues?project=" ++ String.fromInt projectId ++ "&type=epic&pageSize=200&sort=key&dir=asc") Api.issuePageDecoder (GotEpics projectId)
        ]
    )


fill : IssueDetail -> Form.State () -> Form.State ()
fill detail state =
    let
        issue =
            detail.issue
    in
    state
        |> Form.set fields.project (Just issue.projectId)
        |> Form.set fields.issueType (Just issue.issueType)
        |> Form.set fields.title issue.title
        |> Form.set fields.description detail.description
        |> Form.set fields.status (Just issue.status)
        |> Form.set fields.priority (Just issue.priority)
        |> Form.set fields.estimate (Just (toFloat issue.estimate))
        |> Form.set fields.assignee issue.assigneeId
        |> Form.set fields.sprint issue.sprintId
        |> Form.set fields.parent issue.parentId
        |> Form.set fields.startDate (Date.fromIso detail.startDate)
        |> Form.set fields.dueDate (Date.fromIso issue.dueDate)
        |> Form.set fields.labels issue.labels
        |> Form.markClean


optionsOf : (a -> Int) -> (a -> String) -> List a -> List (Select.Option Int)
optionsOf toId toLabel =
    List.map (\item -> Select.option (toId item) (toLabel item))


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update settings msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                moved =
                    { model | form = state }

                before =
                    Form.get fields.project model.form

                after =
                    Form.get fields.project state
            in
            case ( before /= after, after ) of
                ( True, Just projectId ) ->
                    let
                        ( withProject, projectCmd ) =
                            loadProject projectId moved
                    in
                    ( { withProject | form = Form.set fields.sprint Nothing (Form.set fields.parent Nothing withProject.form) }
                    , Cmd.batch [ Cmd.map FormMsg cmd, projectCmd ]
                    , Nothing
                    )

                _ ->
                    ( moved, Cmd.map FormMsg cmd, Nothing )

        Save ->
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
                            encode model request.values

                        ( key, keys ) =
                            Api.keyFor body model.keys

                        ( method, path ) =
                            case model.target of
                                Create ->
                                    ( "POST", "issues" )

                                Edit _ ->
                                    ( "PUT", "issues/" ++ String.fromInt (Remote.toMaybe model.record |> Maybe.map (.issue >> .id) |> Maybe.withDefault 0) )
                    in
                    ( { model | form = attempt.state, keys = keys, conflict = False }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.send { method = method, path = path, body = Just body, key = Just key } Api.issueDetailDecoder (Replied request.ticket)
                        ]
                    , Nothing
                    )

        Replied ticket (Ok detail) ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok "saved") form model.form
            in
            ( { model | form = state, keys = Api.keyDone model.keys }, Cmd.map FormMsg cmd, Just (Saved detail) )

        Replied ticket (Err failure) ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Err (submissionError failure)) form model.form
            in
            ( { model | form = state, conflict = failure.status == 409 }
            , Cmd.map FormMsg cmd
            , if failure.status == 401 then
                Just Expired

              else
                Nothing
            )

        Reload ->
            ( { model | record = Remote.refresh model.record, conflict = False, generation = model.generation + 1 }
            , loadRecord { model | generation = model.generation + 1 }
            , Nothing
            )

        GotRecord generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok detail ->
                        let
                            filled =
                                { model | record = Remote.settle model.record (Ok detail), form = fill detail model.form }

                            ( next, cmd ) =
                                loadProject detail.issue.projectId filled
                        in
                        ( next, cmd, Nothing )

                    Err failure ->
                        ( { model | record = Remote.settle model.record (Err (Api.failureProblem failure)) }
                        , Cmd.none
                        , expiredEvent failure
                        )

        GotProjects result ->
            ( { model
                | projects =
                    Remote.settle model.projects
                        (result
                            |> Result.map (List.filter (not << .archived) >> optionsOf .id (\p -> p.key ++ " · " ++ p.name))
                            |> Result.mapError Api.failureProblem
                        )
              }
            , Cmd.none
            , Nothing
            )

        GotUsers result ->
            ( { model
                | users =
                    Remote.settle model.users
                        (result |> Result.map (optionsOf .id .name) |> Result.mapError Api.failureProblem)
              }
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
                            | statuses = List.map (\s -> Select.option s.key s.name) detail.workflow
                            , labelNames = List.map .name detail.labels
                          }
                        , Cmd.none
                        , Nothing
                        )

                    Err _ ->
                        ( model, Cmd.none, Nothing )

        GotSprints projectId result ->
            if Form.get fields.project model.form /= Just projectId then
                ( model, Cmd.none, Nothing )

            else
                ( { model
                    | sprints =
                        Remote.settle model.sprints
                            (result
                                |> Result.map (.items >> optionsOf .id (\s -> s.name ++ " (" ++ s.state ++ ")"))
                                |> Result.mapError Api.failureProblem
                            )
                  }
                , Cmd.none
                , Nothing
                )

        GotEpics projectId result ->
            if Form.get fields.project model.form /= Just projectId then
                ( model, Cmd.none, Nothing )

            else
                ( { model
                    | epics =
                        Remote.settle model.epics
                            (result
                                |> Result.map (.items >> optionsOf .id (\e -> e.key ++ " " ++ e.title))
                                |> Result.mapError Api.failureProblem
                            )
                  }
                , Cmd.none
                , Nothing
                )


expiredEvent : Failure -> Maybe Event
expiredEvent failure =
    if failure.status == 401 then
        Just Expired

    else
        Nothing


{-| A 422 puts its messages on the fields; everything else is a problem of the save.
-}
submissionError : Failure -> Submission.Error
submissionError failure =
    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
        Submission.Rejected (List.map (\( field, message ) -> { field = field, message = message }) (Dict.toList failure.fields))

    else
        Submission.Failed (Api.failureProblem failure)


encode : Model -> Values -> E.Value
encode model v =
    let
        nullable encoder value =
            Maybe.map encoder value |> Maybe.withDefault E.null

        day value =
            Maybe.map Date.toIso value |> Maybe.withDefault ""

        common =
            [ ( "type", E.string v.issueType )
            , ( "title", E.string v.title )
            , ( "description", E.string (Maybe.withDefault "" v.description) )
            , ( "priority", E.string v.priority )
            , ( "estimate", E.int (Maybe.map round v.estimate |> Maybe.withDefault 0) )
            , ( "assigneeId", nullable E.int v.assignee )
            , ( "sprintId", nullable E.int v.sprint )
            , ( "parentId", nullable E.int v.parent )
            , ( "startDate", E.string (day v.startDate) )
            , ( "dueDate", E.string (day v.dueDate) )
            , ( "labels", E.list E.string v.labels )
            ]

        status =
            case v.status of
                Just s ->
                    [ ( "status", E.string s ) ]

                Nothing ->
                    []
    in
    E.object
        (case model.target of
            Create ->
                ( "projectId", E.int v.project ) :: status ++ common

            Edit _ ->
                ( "version", E.int (Remote.toMaybe model.record |> Maybe.map (.issue >> .version) |> Maybe.withDefault 0) ) :: status ++ common
        )



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    let
        l =
            Settings.locale settings

        heading =
            case model.target of
                Create ->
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
                        [ formView settings model ]

                    Edit _ ->
                        RemoteView.view
                            [ RemoteView.id "issue-form-record", RemoteView.onRetry Reload, RemoteView.settings settings ]
                            model.record
                            (\_ -> [ formView settings model ])
               )
        )


formView : Settings -> Model -> Html Msg
formView settings model =
    let
        l =
            Settings.locale settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        editing =
            model.target /= Create

        picker attrs =
            DatePicker.settings settings :: attrs

        statusOptions =
            if List.isEmpty model.statuses then
                Remote.NotAsked

            else
                Remote.Loaded model.statuses
    in
    FormLayout.view [ FormLayout.id "issue-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ if model.conflict then
            Alert.view
                [ Alert.tone Theme.Warning, Alert.settings settings, Alert.title (Copy.conflictTitle l) ]
                (Copy.conflictBody l)

          else
            Html.text ""
        , Form.summary v
        , FormLayout.section (Copy.issueSection l)
            (Copy.issueSectionHint l)
            [ FormLayout.grid 2
                [ Form.select v fields.project model.projects [ Select.label (Copy.project l), Select.disabled editing, Select.settings settings ]
                , Form.segmented v fields.issueType (List.map (\t -> Select.option t (Copy.issueType l t)) [ "epic", "story", "task", "bug" ]) []
                , FormLayout.fullRow (Form.textInput v fields.title [ TextInput.label (Copy.title l), TextInput.autofocus ])
                , FormLayout.fullRow (Form.markdownEditor v fields.description [ MarkdownEditor.label (Copy.description l), MarkdownEditor.settings settings ])
                ]
            ]
        , FormLayout.section (Copy.planning l)
            (Copy.planningHint l)
            [ FormLayout.grid 2
                [ Form.select v fields.status statusOptions [ Select.label (Copy.status l), Select.clearable, Select.placeholder (Copy.firstStatus l), Select.settings settings ]
                , Form.select v fields.priority (Remote.Loaded (List.map (\p -> Select.option p (Copy.priorityName l p)) [ "urgent", "high", "medium", "low" ])) [ Select.label (Copy.priority l), Select.settings settings ]
                , Form.numberInput v fields.estimate [ NumberInput.label (Copy.estimate l), NumberInput.settings settings ]
                , Form.select v fields.assignee model.users [ Select.label (Copy.assignee l), Select.clearable, Select.placeholder (Copy.unassigned l), Select.settings settings ]
                , Form.select v fields.sprint model.sprints [ Select.label (Copy.sprint l), Select.clearable, Select.placeholder (Copy.noSprint l), Select.settings settings ]
                , Form.select v fields.parent model.epics [ Select.label (Copy.parent l), Select.clearable, Select.placeholder (Copy.noParent l), Select.settings settings ]
                , Form.datePicker v fields.startDate (picker [ DatePicker.label (Copy.startDate l) ])
                , Form.datePicker v fields.dueDate (picker [ DatePicker.label (Copy.dueDate l) ])
                , FormLayout.fullRow
                    (Form.tagInput v
                        fields.labels
                        [ TagInput.label (Copy.labelsLabel l)
                        , TagInput.hint
                            (if List.isEmpty model.labelNames then
                                Copy.labelsHint l

                             else
                                Copy.labelsHint l ++ " " ++ String.join ", " (List.take 12 model.labelNames)
                            )
                        , TagInput.settings settings
                        ]
                    )
                ]
            ]
        , FormLayout.unsavedFlag [] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save ] (Form.submission model.form)
            , Layout.spacer
            , if model.conflict then
                Button.view [ Button.id "issue-reload", Button.onClick Reload, Button.settings settings ] (Copy.reloadCurrent l)

              else
                Html.text ""
            , Button.view [ Button.id "issue-save", Button.primary, Button.submit, Button.loading saving, Button.settings settings ] (Copy.save l)
            ]
        ]
