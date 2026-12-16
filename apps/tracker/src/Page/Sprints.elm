module Page.Sprints exposing
    ( init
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
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Page.Sprints.Print as Print
import Page.Sprints.Report as Report
import Page.Sprints.Types exposing (Event(..), Model, Msg(..), fields, form)
import Page.Sprints.View as View
import Route exposing (SprintsTarget(..))
import Url.Builder


init : Context -> SprintsTarget -> ( Model, Cmd Msg )
init ctx target =
    let
        prefix =
            ctx.keySeed

        projectKey =
            ctx.currentProject

        list =
            (ServerList.init "sprints" []).state
                |> ServerList.setParams (projectParams projectKey)
                |> .state

        ( report, reportCmd ) =
            case target of
                SprintsDetail id ->
                    Report.init ctx id

                SprintsPrint id ->
                    Report.initPrint ctx id

                _ ->
                    Report.init ctx 0

        model =
            { target = target
            , projects = Remote.Loading
            , projectFilter = Select.init "sprint-project-filter" |> Select.setValue projectKey
            , list = list
            , formModal = Modal.init "sprint-form-modal"
            , editing = Nothing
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
            , report = report
            }

        ( loaded, cmd ) =
            load model
    in
    ( loaded
    , Cmd.batch
        [ Api.get "projects" Api.projectsDecoder ProjectsReply
        , cmd
        , if hasReport target then
            Cmd.map ReportMsg reportCmd

          else
            Cmd.none
        ]
    )


hasReport : SprintsTarget -> Bool
hasReport target =
    case target of
        SprintsDetail _ ->
            True

        SprintsPrint _ ->
            True

        _ ->
            False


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
            follow next (ServerList.refresh model.list)

        SprintsDetail _ ->
            ( next, Cmd.none )

        SprintsPrint _ ->
            ( next, Cmd.none )

        SprintsPlan id ->
            ( { next | sprint = Remote.refresh model.sprint, inSprint = Remote.refresh model.inSprint }
            , Cmd.batch
                [ Api.get ("sprints/" ++ String.fromInt id) Api.sprintDecoder (SprintReply generation)
                , Api.get ("issues?sprint=" ++ String.fromInt id ++ "&pageSize=200&sort=key&dir=asc") Api.issuePageDecoder (InSprintReply generation)
                ]
            )


projectParams : Maybe String -> List ( String, String )
projectParams project =
    case project of
        Just key ->
            [ ( "project", key ) ]

        Nothing ->
            []


{-| What the list asks for becomes requests: the one place that knows the address of the sprint list.
-}
follow : Model -> ServerList.Step Int Sprint -> ( Model, Cmd Msg )
follow model step =
    ( { model | list = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (\request -> Api.get (listPath request) Api.sprintPageDecoder (ListGot request)) step.requests)
    )


listPath : ServerList.Request -> String
listPath request =
    Api.listUrl "sprints"
        { sort =
            List.head request.query.sort
                |> Maybe.map (\( column, direction ) -> ( Table.columnName column, direction == Table.Ascending ))
        , page = request.offset // max 1 request.limit + 1
        , pageSize = request.limit
        , search = request.query.search
        }
        (List.map (\( name, value ) -> Url.Builder.string name value) request.params)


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
update ctx msg model =
    let
        settings =
            ctx.settings
    in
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
                        follow moved (ServerList.setParams (projectParams (Select.value select)) model.list)
                in
                ( loaded, Cmd.batch [ Cmd.map FilterMsg cmd, request ], Nothing )

            else
                ( moved, Cmd.map FilterMsg cmd, Nothing )

        ListMsg inner ->
            let
                ( loaded, cmd ) =
                    follow model (ServerList.update inner model.list)
            in
            ( loaded, cmd, Nothing )

        ListGot request result ->
            let
                answer =
                    case result of
                        Ok page ->
                            Ok { rows = page.items, total = Just page.total }

                        Err failure ->
                            Err (Api.toProblem failure)

                ( loaded, cmd ) =
                    follow model (ServerList.update (ServerList.got request answer) model.list)
            in
            ( loaded, cmd, expiredOf result )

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

        ReportMsg inner ->
            let
                ( report, cmd, ended ) =
                    Report.update inner model.report
            in
            ( { model | report = report }
            , Cmd.map ReportMsg cmd
            , if ended then
                Just Expired

              else
                Nothing
            )

        Reload ->
            let
                ( loaded, cmd ) =
                    load { model | actionProblem = Nothing }
            in
            ( loaded, cmd, Nothing )

        SprintReply generation result ->
            if not (fresh generation model) then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok sprint ->
                        ( { model
                            | sprint = settle model.sprint result
                            , candidates =
                                if sprint.state == "closed" then
                                    Remote.NotAsked

                                else
                                    Remote.refresh model.candidates
                          }
                        , if model.target == SprintsPlan sprint.id then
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

        OpenForm record ->
            let
                fresh_ =
                    Form.init form

                projectId =
                    ctx.currentProject
                        |> Maybe.andThen (\key -> Remote.toMaybe model.projects |> Maybe.andThen (List.filter (\p -> p.key == key) >> List.head))
                        |> Maybe.map .id

                state =
                    case record of
                        Just sprint ->
                            fill sprint fresh_

                        Nothing ->
                            Form.set fields.project projectId fresh_

                ( modal, cmd ) =
                    Modal.open
                        (if record == Nothing then
                            "sprint-new"

                         else
                            "sprint-edit"
                        )
                        model.formModal
            in
            ( { model | form = state, editing = record, formModal = modal }, Cmd.map FormModalMsg cmd, Nothing )

        FormModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.formModal
            in
            ( { model | formModal = modal }, Cmd.map FormModalMsg cmd, Nothing )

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
                            case model.editing of
                                Just sprint ->
                                    ( "PUT", "sprints/" ++ String.fromInt sprint.id, E.object (( "version", E.int sprint.version ) :: common) )

                                Nothing ->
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
            let
                ( modal, close ) =
                    Modal.close model.formModal

                saved =
                    { model | form = state, keys = Api.keyDone model.keys, formModal = modal, editing = Nothing }

                ( loaded, reload ) =
                    load saved
            in
            ( loaded
            , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map FormModalMsg close, reload ]
            , if model.editing == Nothing then
                Just (Saved sprint)

              else
                Nothing
            )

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
            if failure.status == 409 then
                -- Someone saved first: read the current copy, so that opening the form again edits it.
                let
                    ( loaded, reload ) =
                        load { model | form = state }
                in
                ( loaded, Cmd.batch [ Cmd.map FormMsg cmd, reload ], Nothing )

            else
                ( { model | form = state }, Cmd.map FormMsg cmd, expiredOf (Err failure) )


failureText : Failure -> String
failureText failure =
    String.join " " (failure.message :: failure.details)


{-| Put issues into this sprint (`True`) or back into the backlog (`False`).
-}
move : Settings -> List Int -> Bool -> Model -> ( Model, Cmd Msg, Maybe Event )
move _ ids into model =
    case ( ids, model.target ) of
        ( _ :: _, SprintsPlan sprintId ) ->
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
        SprintsPlan id ->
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
overlays ctx model =
    if hasReport model.target then
        List.map (Overlay.map ReportMsg) (Report.overlays ctx model.report)

    else
        View.formOverlay ctx.settings model :: planOverlays ctx model


planOverlays : Context -> Model -> List (Overlay Msg)
planOverlays { settings } model =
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


view : Context -> Model -> Html Msg
view ctx model =
    case model.target of
        SprintsDetail _ ->
            Html.map ReportMsg (Report.view ctx model.report)

        SprintsPrint _ ->
            Html.map ReportMsg (Print.view ctx model.report)

        _ ->
            View.view ctx model
