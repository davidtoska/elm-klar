module Page.Sprints exposing
    ( init
    , isMissing
    , overlays
    , update
    , view
    )

{-| Sprints: the list per project, the plan of one sprint (issues in the sprint and the
backlog to pick from, start and close) and the create and edit form.
-}

import Api exposing (Issue, Page, Sprint)
import Context exposing (Context)
import Copy
import Copy.Project as Copy
import Copy.Sprint as Copy
import Discard
import Html exposing (Html)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Page.Sprints.Form exposing (fields, form)
import Page.Sprints.Plan as Plan
import Page.Sprints.Print as Print
import Page.Sprints.Report as Report
import Page.Sprints.Suggestion as Suggestion
import Page.Sprints.Types exposing (Event(..), Model, Msg(..))
import Page.Sprints.View as View
import Route exposing (SprintsTarget(..))
import Url.Builder


init : Context -> SprintsTarget -> ( Model, Cmd Msg )
init ctx target =
    let
        projectKey =
            ctx.currentProject

        list =
            (ServerList.init "sprints" []).state
                |> ServerList.setParamNames [ "project" ]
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
            , modal = Modal.init "sprint-form-modal"
            , discard = Discard.init "sprint-form-modal"
            , editing = Nothing
            , sprint = Remote.NotAsked
            , plan = Plan.init (ctx.keySeed ++ "plan-")
            , startDialog = ConfirmDialog.init "sprint-start-dialog"
            , closeDialog = ConfirmDialog.init "sprint-close-dialog"
            , actionProblem = Nothing
            , form = Form.init form
            , suggestion = Nothing
            , keys = KlarApi.keys (ctx.keySeed ++ "sprint")
            , forms = KlarApi.keys (ctx.keySeed ++ "sprint-form")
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
            ( { next | sprint = Remote.refresh model.sprint }
            , Api.get ("sprints/" ++ String.fromInt id) Api.sprintDecoder (SprintReply generation)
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
    Url.Builder.relative [ "sprints" ] (KlarApi.listParams (\_ -> []) request)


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


expiredOf : Result Remote.Problem a -> Maybe Event
expiredOf result =
    case result of
        Err problem ->
            if KlarApi.sessionEnded problem then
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
            ( { model | projects = Remote.settle model.projects result }, Cmd.none, expiredOf result )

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

                        Err problem ->
                            Err problem

                ( loaded, cmd ) =
                    follow model (ServerList.update (ServerList.got request answer) model.list)
            in
            ( loaded, cmd, expiredOf result )

        PlanMsg inner ->
            let
                ( plan, cmd, event ) =
                    Plan.update ctx inner model.plan
            in
            ( { model | plan = plan }
            , Cmd.batch
                (Cmd.map PlanMsg cmd
                    :: (if event == Just Plan.Changed then
                            [ Api.get ("sprints/" ++ String.fromInt model.plan.sprintId) Api.sprintDecoder (SprintReply model.generation) ]

                        else
                            []
                       )
                )
            , if event == Just Plan.Expired then
                Just Expired

              else
                Nothing
            )

        ReportMsg inner ->
            let
                ( report, cmd, ended ) =
                    Report.update (Settings.locale ctx.settings) inner model.report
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
                        let
                            ( plan, planCmd ) =
                                if model.target == SprintsPlan sprint.id && not (Plan.isFor sprint.id model.plan) then
                                    Plan.start sprint model.plan

                                else
                                    ( model.plan, Cmd.none )
                        in
                        ( { model | sprint = Remote.settle model.sprint result, plan = plan }, Cmd.map PlanMsg planCmd, Nothing )

                    Err _ ->
                        ( { model | sprint = Remote.settle model.sprint result }, Cmd.none, expiredOf result )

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

        LifecycleReply generation reply ->
            let
                ( settled, result ) =
                    Api.behind (Api.settle reply) model
            in
            if not (fresh generation settled) then
                ( settled, Cmd.none, Nothing )

            else
                case result of
                    Ok _ ->
                        let
                            ( startClosed, startCmd ) =
                                ConfirmDialog.close settled.startDialog

                            ( closeClosed, closeCmd ) =
                                ConfirmDialog.close settled.closeDialog

                            ( loaded, cmd ) =
                                load { settled | startDialog = startClosed, closeDialog = closeClosed, actionProblem = Nothing }
                        in
                        ( loaded, Cmd.batch [ cmd, Cmd.map StartDialogMsg startCmd, Cmd.map CloseDialogMsg closeCmd ], Nothing )

                    Err problem ->
                        ( { settled
                            | startDialog = ConfirmDialog.setFailed problem settled.startDialog
                            , closeDialog = ConfirmDialog.setFailed problem settled.closeDialog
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
                        |> Maybe.andThen (\key -> Remote.toMaybe model.projects |> Maybe.andThen (List.filter (\p -> p.key == key && View.manages ctx p.id) >> List.head))
                        |> Maybe.map .id

                state =
                    case record of
                        Just sprint ->
                            fill sprint fresh_

                        Nothing ->
                            Form.set fields.project projectId fresh_ |> Form.markClean

                ( modal, cmd ) =
                    Modal.open
                        (if record == Nothing then
                            "sprint-new"

                         else
                            "sprint-edit"
                        )
                        model.modal
            in
            ( Api.newKeys { model | form = state, editing = record, modal = modal, suggestion = Nothing }
            , Cmd.batch
                [ Cmd.map FormModalMsg cmd
                , case ( record, projectId ) of
                    ( Nothing, Just id ) ->
                        Suggestion.get id Suggested

                    _ ->
                        Cmd.none
                ]
            , Nothing
            )

        FormModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map FormModalMsg cmd, Nothing )

        CloseForm ->
            Discard.request messages (Form.isDirty model.form) model |> withoutEvent

        DiscardMsg inner ->
            Discard.update messages inner model |> withoutEvent

        DropForm ->
            Discard.drop messages model |> withoutEvent

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                project =
                    Form.get fields.project state
            in
            ( { model | form = state }
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , case ( model.editing, project, project == Form.get fields.project model.form ) of
                    ( Nothing, Just id, False ) ->
                        Suggestion.get id Suggested

                    _ ->
                        Cmd.none
                ]
            , Nothing
            )

        Suggested (Ok next) ->
            if model.editing == Nothing then
                ( { model | form = Suggestion.apply model.suggestion next model.form, suggestion = Just next }, Cmd.none, Nothing )

            else
                ( model, Cmd.none, Nothing )

        Suggested (Err problem) ->
            -- The suggestion is a help, not a need: the form stays empty and says nothing.
            ( model, Cmd.none, expiredOf (Err problem) )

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

                        ( sent, write ) =
                            Api.write { method = method, path = path, body = Just body } Api.sprintDecoder (Replied request.ticket) { model | form = attempt.state }
                    in
                    ( sent, Cmd.batch [ Cmd.map FormMsg attempt.cmd, write ], Nothing )

        Replied ticket reply ->
            case Api.settle reply model of
                ( settled, Ok sprint ) ->
                    let
                        ( state, cmd ) =
                            Form.finish ticket (Ok (Copy.saved (Settings.locale settings))) form settled.form

                        ( modal, close ) =
                            Modal.close settled.modal

                        ( loaded, reload ) =
                            load { settled | form = state, modal = modal, editing = Nothing }
                    in
                    ( loaded
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map FormModalMsg close, reload ]
                    , if model.editing == Nothing then
                        Just (Saved sprint)

                      else
                        Nothing
                    )

                ( settled, Err problem ) ->
                    let
                        ( state, cmd ) =
                            Form.finish ticket (Err (KlarApi.submissionError problem)) form settled.form

                        failed =
                            { settled | form = state }
                    in
                    if Remote.kind problem == Remote.conflict then
                        -- Someone saved first: read the current copy, so that opening the form again edits it.
                        let
                            ( loaded, reload ) =
                                load failed
                        in
                        ( loaded, Cmd.batch [ Cmd.map FormMsg cmd, reload ], Nothing )

                    else
                        ( failed, Cmd.map FormMsg cmd, expiredOf (Err problem) )


messages : Discard.Messages Msg
messages =
    { toModal = FormModalMsg, toDiscard = DiscardMsg }


withoutEvent : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Maybe Event )
withoutEvent ( model, cmd ) =
    ( model, cmd, Nothing )


lifecycle : String -> Model -> ( Model, Cmd Msg, Maybe Event )
lifecycle action model =
    case model.target of
        SprintsPlan id ->
            { model | startDialog = ConfirmDialog.setBusy model.startDialog, closeDialog = ConfirmDialog.setBusy model.closeDialog }
                |> Api.behind (Api.write { method = "POST", path = "sprints/" ++ String.fromInt id ++ "/" ++ action, body = Nothing } Api.sprintDecoder (LifecycleReply model.generation))
                |> withoutEvent

        _ ->
            ( model, Cmd.none, Nothing )


{-| The sprint of the address does not exist.
-}
isMissing : Model -> Bool
isMissing model =
    Api.isMissing model.sprint || (hasReport model.target && Api.isMissing model.report.report)


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    if hasReport model.target then
        List.map (Overlay.map ReportMsg) (Report.overlays ctx model.report)

    else
        View.formOverlay ctx model ++ planOverlays ctx model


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
