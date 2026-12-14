module Page.Vehicle exposing (Model, Msg, failure, init, update, view)

{-| One vehicle: its facts, the maintenance history (schedule and complete, manager)
and its latest routes.
-}

import Api exposing (Failure, Maintenance, VehicleDetail)
import Browser.Navigation as Nav
import Copy exposing (Key(..))
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Ui exposing (Ctx)


type alias Model =
    { id : Int
    , detail : Remote VehicleDetail
    , maintenance : Table.State Int
    , routes : Table.State Int
    , schedule : Form.State ()
    , attempt : Ui.Attempt
    , completing : Maybe Int
    , completeAttempt : Ui.Attempt
    , problem : Maybe Failure
    , notice : Maybe Key
    }


type Msg
    = Got Int (Result Failure VehicleDetail)
    | Reload
    | MaintenanceTable Table.Msg
    | RoutesTable Table.Msg
    | OpenRoute Int
    | ScheduleMsg Form.Msg
    | Schedule
    | Scheduled Submission.Ticket (Result Failure (List Maintenance))
    | Complete Int
    | Completed (Result Failure (List Maintenance))
    | DismissNotice



-- THE SCHEDULE FORM


type alias ScheduleFields =
    { kind : Form.Field (Maybe String)
    , due : Form.Field (Maybe Date.Date)
    , note : Form.Field String
    }


type alias ScheduleValues =
    { kind : String
    , due : Date.Date
    , note : Maybe String
    }


maintenanceKinds : List String
maintenanceKinds =
    [ "service", "inspection", "repair", "tires" ]


scheduleForm : Locale -> Form.Form () ScheduleFields ScheduleValues
scheduleForm locale =
    Spec.define "maintenance" ScheduleFields ScheduleValues
        |> Spec.with (Spec.choice Ids.string (Copy.text locale Kind) |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.date (Copy.text locale DueOn) |> Spec.required |> Spec.serverKey "dueOn")
        |> Spec.with (Spec.text (Copy.text locale Note) |> Spec.rules [ Validate.maxLength 500 ] |> Spec.serverKey "note")
        |> Spec.build


scheduleFields : ScheduleFields
scheduleFields =
    Form.fields (scheduleForm Klar.Locale.en)


scheduleInitial : Form.State ()
scheduleInitial =
    Form.init (scheduleForm Klar.Locale.en)
        |> Form.set scheduleFields.kind (Just "service")
        |> Form.markClean



-- UPDATE


init : Int -> ( Model, Cmd Msg )
init id =
    ( { id = id
      , detail = Remote.Loading
      , maintenance = Table.init "vehicle-maintenance"
      , routes = Table.init "vehicle-routes"
      , schedule = scheduleInitial
      , attempt = Nothing
      , completing = Nothing
      , completeAttempt = Nothing
      , problem = Nothing
      , notice = Nothing
      }
    , load id
    )


load : Int -> Cmd Msg
load id =
    Api.get ("/api/vehicles/" ++ String.fromInt id) Api.vehicleDetailDecoder (Got id)


submitting : Model -> Bool
submitting model =
    Submission.status (Form.submission model.schedule) == FormLayout.Submitting


update : Ctx -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    let
        locale =
            Settings.locale ctx.settings
    in
    case msg of
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none )

            else
                ( { model | detail = Remote.settle model.detail (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            ( { model | detail = Remote.refresh model.detail, problem = Nothing }, load model.id )

        MaintenanceTable inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.maintenance
            in
            ( { model | maintenance = table }, Cmd.map MaintenanceTable cmd )

        RoutesTable inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.routes
            in
            ( { model | routes = table }, Cmd.map RoutesTable cmd )

        OpenRoute id ->
            ( model, Nav.pushUrl ctx.navKey ("/routes/" ++ String.fromInt id) )

        ScheduleMsg inner ->
            let
                ( state, cmd ) =
                    Form.update (scheduleForm locale) inner model.schedule
            in
            ( { model | schedule = state }, Cmd.map ScheduleMsg cmd )

        Schedule ->
            if submitting model then
                ( model, Cmd.none )

            else
                let
                    attempt =
                        Form.submit locale (scheduleForm locale) model.schedule

                    next =
                        { model | schedule = attempt.state, notice = Nothing }
                in
                case attempt.request of
                    Nothing ->
                        ( next, Cmd.map ScheduleMsg attempt.cmd )

                    Just request ->
                        let
                            body =
                                E.object
                                    [ ( "kind", E.string request.values.kind )
                                    , ( "dueOn", E.string (Date.toIso request.values.due) )
                                    , ( "note", E.string (Maybe.withDefault "" request.values.note) )
                                    ]

                            ( key, remembered ) =
                                Ui.attemptKey ctx model.attempt (E.encode 0 body)
                        in
                        ( { next | attempt = remembered }
                        , Cmd.batch
                            [ Cmd.map ScheduleMsg attempt.cmd
                            , Api.send "POST"
                                ("/api/vehicles/" ++ String.fromInt model.id ++ "/maintenance")
                                (Just key)
                                (Just body)
                                Api.maintenanceListDecoder
                                (Scheduled request.ticket)
                            ]
                        )

        Scheduled ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> Copy.text locale MaintenanceScheduled) |> Result.mapError Api.submissionError)
                        (scheduleForm locale)
                        model.schedule
            in
            case result of
                Ok items ->
                    -- a repair also moves the vehicle to maintenance, so the record is read again
                    ( { model
                        | schedule = scheduleInitial
                        , attempt = Nothing
                        , notice = Just MaintenanceScheduled
                        , detail = Remote.map (\d -> { d | maintenance = items }) model.detail |> Remote.refresh
                      }
                    , Cmd.batch [ Cmd.map ScheduleMsg cmd, load model.id ]
                    )

                Err f ->
                    ( { model | schedule = state, attempt = Ui.attemptAnswered (Just f) model.attempt }, Cmd.map ScheduleMsg cmd )

        Complete id ->
            if model.completing /= Nothing then
                ( model, Cmd.none )

            else
                let
                    body =
                        E.object []

                    ( key, remembered ) =
                        Ui.attemptKey ctx model.completeAttempt (String.fromInt id)
                in
                ( { model | completing = Just id, completeAttempt = remembered, problem = Nothing, notice = Nothing }
                , Api.send "POST" ("/api/maintenance/" ++ String.fromInt id ++ "/complete") (Just key) (Just body) Api.maintenanceListDecoder Completed
                )

        Completed (Ok items) ->
            ( { model
                | completing = Nothing
                , completeAttempt = Nothing
                , notice = Just MaintenanceCompleted
                , detail = Remote.map (\d -> { d | maintenance = items }) model.detail |> Remote.refresh
              }
            , load model.id
            )

        Completed (Err f) ->
            ( { model | completing = Nothing, problem = Just f, completeAttempt = Ui.attemptAnswered (Just f) model.completeAttempt }, Cmd.none )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        Scheduled _ (Err f) ->
            Just f

        Completed (Err f) ->
            Just f

        _ ->
            Nothing



-- VIEW


view : Ctx -> Model -> Html Msg
view ctx model =
    let
        s =
            ctx.settings

        t =
            Ui.t s

        locale =
            Settings.locale s

        maybeVehicle =
            Remote.toMaybe model.detail |> Maybe.map .vehicle

        manager =
            ctx.user.role == "manager"
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            ([ PageHeader.title (maybeVehicle |> Maybe.map .plate |> Maybe.withDefault (t VehicleTitle))
             , PageHeader.backLink { href = "/vehicles", label = t BackToVehicles }
             , PageHeader.actions
                (Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings s ] (t Refresh)
                    :: (if manager then
                            [ Button.view [ Button.primary, Button.icon Icon.edit, Button.href (Link.internal ("/vehicles/" ++ String.fromInt model.id ++ "/edit")), Button.settings s ] (t Edit) ]

                        else
                            []
                       )
                )
             ]
                ++ (case maybeVehicle of
                        Just v ->
                            [ PageHeader.badges [ Badge.status (Ui.vehicleTone v.status) (Copy.status locale v.status) ] ]

                        Nothing ->
                            []
                   )
            )
        , Layout.stack [ Layout.gap 4 ]
            ((case ( model.notice, model.problem ) of
                ( _, Just f ) ->
                    [ Ui.failureAlert s f ]

                ( Just key, Nothing ) ->
                    [ Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings s ] (t key) ]

                _ ->
                    []
             )
                ++ RemoteView.view [ RemoteView.id "vehicle-detail", RemoteView.onRetry Reload, RemoteView.settings s ]
                    model.detail
                    (\detail -> sections ctx model detail manager)
            )
        ]


sections : Ctx -> Model -> VehicleDetail -> Bool -> List (Html Msg)
sections ctx model detail manager =
    let
        s =
            ctx.settings

        t =
            Ui.t s

        locale =
            Settings.locale s

        v =
            detail.vehicle

        busy =
            submitting model

        bound =
            Form.bind locale ScheduleMsg (scheduleForm locale) model.schedule
    in
    [ Card.view [ Card.title (t VehicleTitle), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings s ]
            [ DescriptionList.text (t Depot) v.depotName
            , DescriptionList.text (t Kind) (Copy.status locale v.kind)
            , DescriptionList.text (t Capacity) (Ui.kg s v.capacityKg)
            , DescriptionList.text (t Odometer) (Format.int locale v.odometerKm ++ " km")
            , DescriptionList.text (t NextService) (Ui.dateText s v.nextServiceOn)
            ]
        ]
    , Card.view [ Card.title (t MaintenanceHistory), Card.headingLevel 2 ]
        [ Table.view MaintenanceTable
            [ Table.rowId Ids.int .id
            , Table.rowLabel (\m -> Copy.status locale m.kind)
            , Table.remote (Remote.map .maintenance model.detail)
            , Table.columns
                [ Table.text (Table.columnId "kind") (t Kind) (\m -> Copy.status locale m.kind) []
                , Table.maybeDate (Table.columnId "due") (t DueOn) (\m -> Date.fromIso m.dueOn) []
                , Table.maybeDate (Table.columnId "done") (t DoneOn) (\m -> m.doneOn |> Maybe.andThen Date.fromIso) []
                , Table.text (Table.columnId "note") (t Note) .note [ Table.minWidth 200 ]
                , Table.actions (Table.columnId "actions")
                    (t Actions)
                    (\m ->
                        if manager && m.doneOn == Nothing then
                            [ Button.view
                                [ Button.secondary
                                , Button.small
                                , Button.icon Icon.check
                                , Button.loading (model.completing == Just m.id)
                                , Button.ariaDisabled (model.completing /= Nothing)
                                , Button.onClick (Complete m.id)
                                , Button.settings s
                                ]
                                (t MarkDone)
                            ]

                        else
                            []
                    )
                    []
                ]
            , Table.ariaLabel (t MaintenanceHistory)
            , Table.settings s
            , Table.onRetry Reload
            , Table.emptyState [ EmptyState.title (t NoMaintenance) ]
            ]
            model.maintenance
        ]
    , if manager then
        Card.view [ Card.title (t ScheduleMaintenance), Card.headingLevel 2 ]
            [ FormLayout.view [ FormLayout.id "maintenance-form", FormLayout.settings s, FormLayout.onSubmit Schedule, FormLayout.saving busy ]
                [ Form.summary bound
                , FormLayout.grid 3
                    [ Form.select bound
                        scheduleFields.kind
                        (Remote.Loaded (List.map (\k -> Select.option k (Copy.status locale k)) maintenanceKinds))
                        [ Select.settings s ]
                    , Form.datePicker bound scheduleFields.due [ DatePicker.settings s ]
                    , Form.textInput bound scheduleFields.note [ TextInput.settings s ]
                    ]
                , FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry Schedule, FormLayout.settings s ] (Form.submission model.schedule)
                    , Layout.spacer
                    , Button.view [ Button.primary, Button.submit, Button.loading busy, Button.settings s ] (t ScheduleMaintenance)
                    ]
                ]
            ]

      else
        Html.text ""
    , Card.view [ Card.title (t RecentRoutes), Card.headingLevel 2 ]
        [ Table.view RoutesTable
            [ Table.rowId Ids.int .id
            , Table.rowLabel .code
            , Table.remote (Remote.map .routes model.detail)
            , Table.columns
                [ Table.text (Table.columnId "code") (t Number) .code []
                , Table.maybeDate (Table.columnId "day") (t PlannedOn) (\r -> Date.fromIso r.plannedOn) []
                , Table.text (Table.columnId "driver") (t DriverLabel) .driverName []
                , Table.status (Table.columnId "status") (t Status) (\r -> ( Ui.routeTone r.status, Copy.status locale r.status )) []
                , Table.progress (Table.columnId "progress") (t Progress) (\r -> percent r.doneStops r.stops) []
                ]
            , Table.onRowClick (\r -> OpenRoute r.id)
            , Table.ariaLabel (t RecentRoutes)
            , Table.settings s
            , Table.onRetry Reload
            , Table.emptyState [ EmptyState.title (t NoRoutes) ]
            ]
            model.routes
        ]
    ]


percent : Int -> Int -> Float
percent done total =
    if total > 0 then
        toFloat done * 100 / toFloat total

    else
        0
