module Page.Sprints exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , overlays
    , update
    , view
    )

{-| Sprints: the list per project, the plan of one sprint (issues in the sprint and the
backlog to pick from, start and close) and the create and edit form.
-}

import Api exposing (Failure, Issue, Page, Sprint)
import Api.Bulk as Bulk
import Context exposing (Context)
import Copy
import Copy.Bulk as TextBulk
import Copy.Project as Copy
import Copy.Sprint as Copy
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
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
    , projectFilter : Select.State Int
    , list : Remote (Page Sprint)
    , listTable : Table.State Int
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
    }


type Msg
    = ProjectsReply (Result Failure (List Api.Project))
    | FilterMsg (Select.Msg Int)
    | ListTableMsg Table.Msg
    | ListReply Int (Result Failure (Page Sprint))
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


init : Context -> SprintsTarget -> ( Model, Cmd Msg )
init ctx target =
    let
        prefix =
            ctx.keySeed

        model =
            { target = target
            , projects = Remote.Loading
            , projectFilter = Select.init "sprint-project-filter"
            , list = Remote.NotAsked
            , listTable = Table.init "sprints"
            , sprint = Remote.NotAsked
            , inSprint = Remote.NotAsked
            , candidates = Remote.NotAsked
            , sprintTable = Table.init "sprint-issues"
            , candidateTable = Table.init "sprint-candidates"
            , startDialog = ConfirmDialog.init "sprint-start-dialog"
            , closeDialog = ConfirmDialog.init "sprint-close-dialog"
            , actionProblem = Nothing
            , form = Form.init form
            , keys = Api.newKeyBook prefix
            , generation = 0
            }

        ( loaded, cmd ) =
            load model
    in
    ( loaded, Cmd.batch [ Api.get "projects" Api.projectsDecoder ProjectsReply, cmd ] )


load : Model -> ( Model, Cmd Msg )
load model =
    let
        generation =
            model.generation + 1

        next =
            { model | generation = generation }
    in
    case model.target of
        SprintsListing ->
            ( { next | list = Remote.refresh model.list }, Api.get (listPath model) Api.sprintPageDecoder (ListReply generation) )

        SprintsDetail id ->
            ( { next | sprint = Remote.refresh model.sprint, inSprint = Remote.refresh model.inSprint }
            , Cmd.batch
                [ Api.get ("sprints/" ++ String.fromInt id) Api.sprintDecoder (SprintReply generation)
                , Api.get ("issues?sprint=" ++ String.fromInt id ++ "&pageSize=200&sort=key&dir=asc") Api.issuePageDecoder (InSprintReply generation)
                ]
            )

        SprintsCreate ->
            ( next, Cmd.none )

        SprintsEdit id ->
            ( { next | sprint = Remote.refresh model.sprint }, Api.get ("sprints/" ++ String.fromInt id) Api.sprintDecoder (SprintReply generation) )


listPath : Model -> String
listPath model =
    "sprints?pageSize=100"
        ++ (case Select.value model.projectFilter of
                Just project ->
                    "&project=" ++ String.fromInt project

                Nothing ->
                    ""
           )


loadCandidates : Sprint -> Int -> Cmd Msg
loadCandidates sprint generation =
    if sprint.state == "closed" then
        Cmd.none

    else
        Api.get
            ("issues?project=" ++ String.fromInt sprint.projectId ++ "&sprint=none&category=open&pageSize=200&sort=priority&dir=desc")
            Api.issuePageDecoder
            (CandidatesReply generation)


fill : Sprint -> Form.State () -> Form.State ()
fill sprint state =
    state
        |> Form.set fields.project (Just sprint.projectId)
        |> Form.set fields.name sprint.name
        |> Form.set fields.goal sprint.goal
        |> Form.set fields.startDate (Date.fromIso sprint.startDate)
        |> Form.set fields.endDate (Date.fromIso sprint.endDate)
        |> Form.set fields.capacity (Just (toFloat sprint.capacity))
        |> Form.markClean


settle : Remote a -> Result Failure a -> Remote a
settle remote result =
    Remote.settle remote (Result.mapError Api.failureProblem result)


expiredOf : Result Failure a -> Maybe Event
expiredOf result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just Expired

            else
                Nothing

        Ok _ ->
            Nothing


fresh : Int -> Model -> Bool
fresh generation model =
    generation == model.generation


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update { settings } msg model =
    case msg of
        ProjectsReply result ->
            ( { model | projects = settle model.projects result }, Cmd.none, expiredOf result )

        FilterMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.projectFilter

                moved =
                    { model | projectFilter = select }
            in
            if Select.value select /= Select.value model.projectFilter then
                let
                    ( loaded, request ) =
                        load moved
                in
                ( loaded, Cmd.batch [ Cmd.map FilterMsg cmd, request ], Nothing )

            else
                ( moved, Cmd.map FilterMsg cmd, Nothing )

        ListTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.listTable
            in
            ( { model | listTable = table }, Cmd.map ListTableMsg cmd, Nothing )

        SprintTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.sprintTable
            in
            ( { model | sprintTable = table }, Cmd.map SprintTableMsg cmd, Nothing )

        CandidateTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.candidateTable
            in
            ( { model | candidateTable = table }, Cmd.map CandidateTableMsg cmd, Nothing )

        Reload ->
            let
                ( loaded, cmd ) =
                    load { model | actionProblem = Nothing }
            in
            ( loaded, cmd, Nothing )

        ListReply generation result ->
            if fresh generation model then
                ( { model | list = settle model.list result }, Cmd.none, expiredOf result )

            else
                ( model, Cmd.none, Nothing )

        SprintReply generation result ->
            if not (fresh generation model) then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok sprint ->
                        ( { model
                            | sprint = settle model.sprint result
                            , form = fill sprint model.form
                            , candidates =
                                if sprint.state == "closed" then
                                    Remote.NotAsked

                                else
                                    Remote.refresh model.candidates
                          }
                        , if model.target == SprintsDetail sprint.id then
                            loadCandidates sprint generation

                          else
                            Cmd.none
                        , Nothing
                        )

                    Err _ ->
                        ( { model | sprint = settle model.sprint result }, Cmd.none, expiredOf result )

        InSprintReply generation result ->
            if fresh generation model then
                ( { model | inSprint = settle model.inSprint result }, Cmd.none, expiredOf result )

            else
                ( model, Cmd.none, Nothing )

        CandidatesReply generation result ->
            if fresh generation model then
                ( { model | candidates = settle model.candidates result }, Cmd.none, expiredOf result )

            else
                ( model, Cmd.none, Nothing )

        AddSelected ->
            move settings (Table.selectedIds Ids.int model.candidateTable) True model

        RemoveSelected ->
            move settings (Table.selectedIds Ids.int model.sprintTable) False model

        MovedReply generation result ->
            if not (fresh generation model) then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok value ->
                        let
                            skipped =
                                D.decodeValue (D.field "skipped" (D.list (D.field "reason" D.string))) value |> Result.withDefault []

                            ( loaded, cmd ) =
                                load
                                    { model
                                        | actionProblem =
                                            if List.isEmpty skipped then
                                                Nothing

                                            else
                                                Just (String.join "; " (List.map (TextBulk.reasonText (Settings.locale settings)) (List.take 3 skipped)))
                                        , keys = Api.keyDone model.keys
                                        , sprintTable = Table.clearSelection model.sprintTable
                                        , candidateTable = Table.clearSelection model.candidateTable
                                    }
                        in
                        ( loaded, cmd, Nothing )

                    Err failure ->
                        ( { model | actionProblem = Just (failureText failure) }, Cmd.none, expiredOf result )

        AskStart ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "sprint-start" model.startDialog
            in
            ( { model | startDialog = dialog }, Cmd.map StartDialogMsg cmd, Nothing )

        AskClose ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "sprint-close" model.closeDialog
            in
            ( { model | closeDialog = dialog }, Cmd.map CloseDialogMsg cmd, Nothing )

        StartDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.startDialog
            in
            ( { model | startDialog = dialog }, Cmd.map StartDialogMsg cmd, Nothing )

        CloseDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.closeDialog
            in
            ( { model | closeDialog = dialog }, Cmd.map CloseDialogMsg cmd, Nothing )

        ConfirmStart ->
            lifecycle "start" model

        ConfirmClose ->
            lifecycle "close" model

        LifecycleReply generation result ->
            if not (fresh generation model) then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok _ ->
                        let
                            ( startClosed, startCmd ) =
                                ConfirmDialog.close model.startDialog

                            ( closeClosed, closeCmd ) =
                                ConfirmDialog.close model.closeDialog

                            ( loaded, cmd ) =
                                load { model | startDialog = startClosed, closeDialog = closeClosed, actionProblem = Nothing, keys = Api.keyDone model.keys }
                        in
                        ( loaded, Cmd.batch [ cmd, Cmd.map StartDialogMsg startCmd, Cmd.map CloseDialogMsg closeCmd ], Nothing )

                    Err failure ->
                        let
                            problem =
                                Api.failureProblem failure
                        in
                        ( { model
                            | startDialog = ConfirmDialog.setFailed problem model.startDialog
                            , closeDialog = ConfirmDialog.setFailed problem model.closeDialog
                          }
                        , Cmd.none
                        , expiredOf result
                        )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, Nothing )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale settings) form model.form
            in
            case attempt.request of
                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

                Just request ->
                    let
                        v =
                            request.values

                        common =
                            [ ( "name", E.string v.name )
                            , ( "goal", E.string (Maybe.withDefault "" v.goal) )
                            , ( "startDate", E.string (Date.toIso v.startDate) )
                            , ( "endDate", E.string (Date.toIso v.endDate) )
                            , ( "capacity", E.int (Maybe.map round v.capacity |> Maybe.withDefault 0) )
                            ]

                        ( method, path, body ) =
                            case model.target of
                                SprintsEdit id ->
                                    ( "PUT", "sprints/" ++ String.fromInt id, E.object common )

                                _ ->
                                    ( "POST", "sprints", E.object (( "projectId", E.int v.project ) :: common) )

                        ( key, keys ) =
                            Api.keyFor body model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.send { method = method, path = path, body = Just body, key = Just key } Api.sprintDecoder (Replied request.ticket)
                        ]
                    , Nothing
                    )

        Replied ticket (Ok sprint) ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok "saved") form model.form
            in
            ( { model | form = state, keys = Api.keyDone model.keys }, Cmd.map FormMsg cmd, Just (Saved sprint) )

        Replied ticket (Err failure) ->
            let
                error =
                    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
                        Submission.Rejected (List.map (\( field, message ) -> { field = field, message = message }) (Dict.toList failure.fields))

                    else
                        Submission.Failed (Api.failureProblem failure)

                ( state, cmd ) =
                    Form.finish ticket (Err error) form model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, expiredOf (Err failure) )


failureText : Failure -> String
failureText failure =
    String.join " " (failure.message :: failure.details)


{-| Put issues into this sprint (`True`) or back into the backlog (`False`).
-}
move : Settings -> List Int -> Bool -> Model -> ( Model, Cmd Msg, Maybe Event )
move _ ids into model =
    case ( ids, model.target ) of
        ( _ :: _, SprintsDetail sprintId ) ->
            let
                body =
                    Bulk.body (Bulk.Ids ids)
                        [ ( "sprintId"
                          , if into then
                                E.int sprintId

                            else
                                E.null
                          )
                        ]
                        False

                ( key, keys ) =
                    Api.keyFor body model.keys
            in
            ( { model | keys = keys, actionProblem = Nothing }
            , Api.send { method = "POST", path = "issues/bulk", body = Just body, key = Just key } D.value (MovedReply model.generation)
            , Nothing
            )

        _ ->
            ( model, Cmd.none, Nothing )


lifecycle : String -> Model -> ( Model, Cmd Msg, Maybe Event )
lifecycle action model =
    case model.target of
        SprintsDetail id ->
            let
                path =
                    "sprints/" ++ String.fromInt id ++ "/" ++ action

                ( key, keys ) =
                    Api.keyFor (E.string path) model.keys
            in
            ( { model
                | keys = keys
                , startDialog = ConfirmDialog.setBusy model.startDialog
                , closeDialog = ConfirmDialog.setBusy model.closeDialog
              }
            , Api.send { method = "POST", path = path, body = Just (E.object []), key = Just key } Api.sprintDecoder (LifecycleReply model.generation)
            , Nothing
            )

        _ ->
            ( model, Cmd.none, Nothing )


overlays : Context -> Model -> List (Overlay Msg)
overlays { settings } model =
    let
        l =
            Settings.locale settings

        name =
            Remote.toMaybe model.sprint |> Maybe.map .name |> Maybe.withDefault ""
    in
    [ ConfirmDialog.view StartDialogMsg
        [ ConfirmDialog.message (Copy.startSprintMessage l)
        , ConfirmDialog.confirmLabel (Copy.startSprint l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm ConfirmStart
        , ConfirmDialog.settings settings
        ]
        model.startDialog
        (Copy.startSprint l ++ " " ++ name)
    , ConfirmDialog.view CloseDialogMsg
        [ ConfirmDialog.message (Copy.closeSprintMessage l)
        , ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.confirmLabel (Copy.closeSprint l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm ConfirmClose
        , ConfirmDialog.settings settings
        ]
        model.closeDialog
        (Copy.closeSprint l ++ " " ++ name)
    ]



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        isAdmin =
            ctx.can "sprint.manage"
    in
    case model.target of
        SprintsListing ->
            listView settings isAdmin model

        SprintsDetail _ ->
            detailView settings isAdmin model

        SprintsCreate ->
            Layout.stack [ Layout.gap 4 ]
                [ PageHeader.view [ PageHeader.title (Copy.newSprint (Settings.locale settings)), PageHeader.backLink { href = "/sprints", label = Copy.cancel (Settings.locale settings) } ]
                , formView settings model
                ]

        SprintsEdit id ->
            Layout.stack [ Layout.gap 4 ]
                (PageHeader.view [ PageHeader.title (Copy.editSprint (Settings.locale settings)), PageHeader.backLink { href = "/sprints/" ++ String.fromInt id, label = Copy.cancel (Settings.locale settings) } ]
                    :: RemoteView.view [ RemoteView.id "sprint-form-record", RemoteView.onRetry Reload, RemoteView.settings settings ] model.sprint (\_ -> [ formView settings model ])
                )


stateBadge : Settings -> Sprint -> Html msg
stateBadge settings sprint =
    let
        l =
            Settings.locale settings
    in
    case sprint.state of
        "active" ->
            Badge.status Theme.Primary (Copy.sprintState l "active")

        "closed" ->
            Badge.status Theme.Neutral (Copy.sprintState l "closed")

        _ ->
            Badge.status Theme.Info (Copy.sprintState l "planned")


percent : Int -> Int -> Float
percent part whole =
    if whole == 0 then
        0

    else
        toFloat part * 100 / toFloat whole


listView : Settings -> Bool -> Model -> Html Msg
listView settings isAdmin model =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.sprints l)
            , PageHeader.subtitle (Copy.sprintsHint l)
            , PageHeader.actions
                (if isAdmin then
                    [ Button.view [ Button.primary, Button.href (Link.internal "/sprints/new"), Button.settings settings ] (Copy.newSprint l) ]

                 else
                    []
                )
            ]
        , Select.view FilterMsg
            [ Select.label (Copy.project l)
            , Select.options (Remote.toMaybe model.projects |> Maybe.withDefault [] |> List.map (\p -> Select.option p.id (p.key ++ " · " ++ p.name)))
            , Select.clearable
            , Select.placeholder (Copy.projectAll l)
            , Select.settings settings
            ]
            model.projectFilter
        , Table.view ListTableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.ariaLabel (Copy.sprints l)
            , Table.remote (Remote.map .items model.list)
            , Table.columns
                [ Table.text (Table.columnId "name") (Copy.name l) .name [ Table.minWidth 200, Table.cell (\s -> Link.view [ Link.settings settings ] (Link.internal ("/sprints/" ++ String.fromInt s.id)) s.name) ]
                , Table.text (Table.columnId "project") (Copy.project l) .projectKey [ Table.width 100 ]
                , Table.custom (Table.columnId "state") (Copy.status l) (stateBadge settings) [ Table.width 120 ]
                , Table.text (Table.columnId "start") (Copy.startDate l) .startDate [ Table.width 120 ]
                , Table.text (Table.columnId "end") (Copy.endDate l) .endDate [ Table.width 120 ]
                , Table.int (Table.columnId "points") (Copy.plannedPoints l) .points [ Table.width 110, Table.alignRight ]
                , Table.int (Table.columnId "capacity") (Copy.capacity l) .capacity [ Table.width 100, Table.alignRight ]
                , Table.progress (Table.columnId "done") (Copy.done l) (\s -> percent s.donePoints s.points) [ Table.width 160 ]
                ]
            , Table.settings settings
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.emptyState [ EmptyState.title (Copy.noSprints l), EmptyState.settings settings ]
            ]
            model.listTable
        ]


detailView : Settings -> Bool -> Model -> Html Msg
detailView settings isAdmin model =
    let
        l =
            Settings.locale settings

        title =
            Remote.toMaybe model.sprint |> Maybe.map .name |> Maybe.withDefault (Copy.sprints l)

        actions =
            case ( isAdmin, Remote.toMaybe model.sprint ) of
                ( True, Just sprint ) ->
                    List.filterMap identity
                        [ if sprint.state == "closed" then
                            Nothing

                          else
                            Just (Button.view [ Button.href (Link.internal ("/sprints/" ++ String.fromInt sprint.id ++ "/edit")), Button.settings settings ] (Copy.edit l))
                        , if sprint.state == "planned" then
                            Just (Button.view [ Button.id "sprint-start", Button.primary, Button.onClick AskStart, Button.settings settings ] (Copy.startSprint l))

                          else
                            Nothing
                        , if sprint.state == "active" then
                            Just (Button.view [ Button.id "sprint-close", Button.onClick AskClose, Button.settings settings ] (Copy.closeSprint l))

                          else
                            Nothing
                        ]

                _ ->
                    []
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = "/sprints", label = Copy.sprints l }
            , PageHeader.actions actions
            ]
            :: RemoteView.view [ RemoteView.id "sprint-detail", RemoteView.onRetry Reload, RemoteView.settings settings ] model.sprint (detailBody settings isAdmin model)
        )


detailBody : Settings -> Bool -> Model -> Sprint -> List (Html Msg)
detailBody settings isAdmin model sprint =
    let
        l =
            Settings.locale settings

        editable =
            isAdmin && sprint.state /= "closed"

        planned =
            Remote.toMaybe model.inSprint |> Maybe.map .total |> Maybe.withDefault sprint.issueCount
    in
    [ Card.view [ Card.title (Copy.sprintSummary l) ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Layout.row [ Layout.gap 3, Layout.alignCenter ] [ stateBadge settings sprint, Text.text (sprint.startDate ++ " – " ++ sprint.endDate) ]
            , if sprint.goal == "" then
                Html.text ""

              else
                Text.paragraph sprint.goal
            , DescriptionList.view [ DescriptionList.columns 4, DescriptionList.settings settings ]
                [ DescriptionList.text (Copy.project l) sprint.projectKey
                , DescriptionList.text (Copy.issues l) (String.fromInt planned)
                , DescriptionList.text (Copy.plannedPoints l) (String.fromInt sprint.points)
                , DescriptionList.text (Copy.capacity l) (String.fromInt sprint.capacity)
                ]
            , Progress.view [ Progress.outOf sprint.donePoints sprint.points, Progress.label (Copy.donePoints l), Progress.showValue, Progress.settings settings ]
            , if sprint.capacity > 0 && sprint.points > sprint.capacity then
                Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (Copy.overcommitted l)

              else
                Html.text ""
            , case model.actionProblem of
                Just message ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings settings ] message

                Nothing ->
                    Html.text ""
            ]
        ]
    , Card.view [ Card.title (Copy.inSprint l) ]
        (RemoteView.view [ RemoteView.id "sprint-issues-remote", RemoteView.onRetry Reload, RemoteView.settings settings ]
            model.inSprint
            (\_ ->
                [ sprintIssues settings editable model ]
            )
        )
    , if editable then
        Card.view [ Card.title (Copy.backlogCandidates l) ]
            (RemoteView.view [ RemoteView.id "sprint-candidates-remote", RemoteView.onRetry Reload, RemoteView.settings settings ]
                model.candidates
                (\_ -> [ candidateIssues settings model ])
            )

      else
        Html.text ""
    ]


categoryTone : String -> Theme.Tone
categoryTone category =
    case category of
        "done" ->
            Theme.Success

        "doing" ->
            Theme.Primary

        _ ->
            Theme.Neutral


nonEmptyOr : String -> String -> String
nonEmptyOr fallback value =
    if value == "" then
        fallback

    else
        value


sprintIssues : Settings -> Bool -> Model -> Html Msg
sprintIssues settings editable model =
    planTable settings SprintTableMsg (Remote.map .items model.inSprint) (Copy.inSprint (Settings.locale settings)) editable (Button.view [ Button.small, Button.onClick RemoveSelected, Button.settings settings ] (Copy.removeFromSprint (Settings.locale settings))) model.sprintTable


candidateIssues : Settings -> Model -> Html Msg
candidateIssues settings model =
    planTable settings CandidateTableMsg (Remote.map .items model.candidates) (Copy.backlogCandidates (Settings.locale settings)) True (Button.view [ Button.small, Button.primary, Button.onClick AddSelected, Button.settings settings ] (Copy.addToSprint (Settings.locale settings))) model.candidateTable


planTable : Settings -> (Table.Msg -> Msg) -> Remote (List Issue) -> String -> Bool -> Html Msg -> Table.State Int -> Html Msg
planTable settings toMsg rows label selectable action state =
    let
        l =
            Settings.locale settings
    in
    Table.view toMsg
        ([ Table.rowId Ids.int .id
         , Table.rowLabel .key
         , Table.ariaLabel label
         , Table.remote rows
         , Table.columns
            [ Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 100, Table.cell (\i -> Link.view [ Link.settings settings ] (Link.internal ("/issues/" ++ i.key)) i.key) ]
            , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 220, Table.wrap ]
            , Table.status (Table.columnId "status") (Copy.status l) (\i -> ( categoryTone i.statusCategory, i.statusName )) [ Table.width 130 ]
            , Table.int (Table.columnId "estimate") (Copy.estimate l) .estimate [ Table.width 90, Table.alignRight ]
            , Table.text (Table.columnId "assignee") (Copy.assignee l) (\i -> nonEmptyOr (Copy.unassigned l) i.assigneeName) [ Table.width 150 ]
            ]
         , Table.settings settings
         , Table.emptyState [ EmptyState.title (Copy.noIssues l), EmptyState.settings settings ]
         ]
            ++ (if selectable then
                    [ Table.selectable, Table.bulkActions [ action ] ]

                else
                    []
               )
        )
        state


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
            case model.target of
                SprintsEdit _ ->
                    True

                _ ->
                    False

        projectOptions =
            Remote.map (List.filter (not << .archived) >> List.map (\p -> Select.option p.id (p.key ++ " · " ++ p.name))) model.projects
    in
    FormLayout.view [ FormLayout.id "sprint-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ Form.summary v
        , FormLayout.section (Copy.sprintSection l)
            (Copy.sprintSectionHint l)
            [ FormLayout.grid 2
                [ Form.select v fields.project projectOptions [ Select.label (Copy.project l), Select.disabled editing, Select.settings settings ]
                , Form.textInput v fields.name [ TextInput.label (Copy.name l), TextInput.autofocus ]
                , FormLayout.fullRow (Form.textArea v fields.goal [ TextArea.label (Copy.goal l), TextArea.rows 3 ])
                , Form.datePicker v fields.startDate [ DatePicker.label (Copy.startDate l), DatePicker.settings settings ]
                , Form.datePicker v fields.endDate [ DatePicker.label (Copy.endDate l), DatePicker.settings settings ]
                , Form.numberInput v fields.capacity [ NumberInput.label (Copy.capacity l), NumberInput.settings settings ]
                ]
            ]
        , FormLayout.unsavedFlag [] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.id "sprint-save", Button.primary, Button.submit, Button.loading saving, Button.settings settings ] (Copy.save l)
            ]
        ]
