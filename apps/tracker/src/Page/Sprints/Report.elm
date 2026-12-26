module Page.Sprints.Report exposing
    ( Model
    , Msg(..)
    , Update
    , burndown
    , committedLabel
    , groupedTable
    , init
    , initPrint
    , overlays
    , showsDaysLeft
    , tiles
    , update
    , view
    )

{-| The sprint report (screen 15): tiles, burndown against the ideal line, the issues grouped by
outcome, and for a lead the start confirmation and the close dialog that asks where open issues go.
The print page (`Page.Sprints.Print`) draws the same data as a document.
-}

import Api exposing (Failure, Page, Sprint)
import Api.Sprint as ApiSprint exposing (Item, Report)
import Context exposing (Context)
import Copy
import Copy.Count as Count
import Copy.Failure
import Copy.Sprint as CopySprint
import Copy.SprintReport as T
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Sprint
import Ui


type alias Model =
    { id : Int
    , print : Bool
    , report : Remote Report
    , table : Table.State Int
    , startDialog : ConfirmDialog.State
    , closeModal : Modal.State
    , planned : Remote (List Sprint)
    , target : Select.State Int
    , problem : Maybe String
    , keys : Api.KeyBook
    , generation : Int
    }


type Msg
    = ReportReply Int (Result Failure Report)
    | PlannedReply Int (Result Failure (Page Sprint))
    | TableMsg Table.Msg
    | Retry
    | AskStart
    | StartDialogMsg ConfirmDialog.Msg
    | ConfirmStart
    | AskClose
    | CloseModalMsg Modal.Msg
    | TargetMsg (Select.Msg Int)
    | ConfirmClose
    | Done Int (Result Failure Sprint)
    | PrintNow


{-| The model, a command, and whether the session has ended.
-}
type alias Update =
    ( Model, Cmd Msg, Bool )


init : Context -> Int -> ( Model, Cmd Msg )
init =
    start False


initPrint : Context -> Int -> ( Model, Cmd Msg )
initPrint =
    start True


start : Bool -> Context -> Int -> ( Model, Cmd Msg )
start print ctx id =
    load
        { id = id
        , print = print
        , report = Remote.Loading
        , table = Table.init "sprint-report-issues"
        , startDialog = ConfirmDialog.init "sprint-report-start-dialog"
        , closeModal = Modal.init "sprint-report-close-modal"
        , planned = Remote.NotAsked
        , target = Select.init "sprint-report-target"
        , problem = Nothing
        , keys = Api.newKeyBook (ctx.keySeed ++ "report-")
        , generation = 0
        }


load : Model -> ( Model, Cmd Msg )
load model =
    let
        generation =
            model.generation + 1
    in
    ( { model | generation = generation, report = Remote.refresh model.report }
    , Api.get
        (if model.print then
            "print/sprint/" ++ String.fromInt model.id

         else
            "sprints/" ++ String.fromInt model.id ++ "/report"
        )
        ApiSprint.reportDecoder
        (ReportReply generation)
    )


expired : Failure -> Bool
expired failure =
    failure.status == 401


update : Locale -> Msg -> Model -> Update
update l msg model =
    case msg of
        ReportReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, False )

            else
                case result of
                    Ok report ->
                        ( { model | report = Remote.settle model.report (Ok report) }
                        , if report.sprint.state == "active" then
                            Api.get ("sprints?project=" ++ String.fromInt report.sprint.projectId ++ "&state=planned&pageSize=50") Api.sprintPageDecoder (PlannedReply generation)

                          else
                            Cmd.none
                        , False
                        )

                    Err failure ->
                        ( { model | report = Remote.settle model.report (Err (Api.failureProblem failure)) }, Cmd.none, expired failure )

        PlannedReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, False )

            else
                case result of
                    Ok page ->
                        ( { model | planned = Remote.Loaded page.items }, Cmd.none, False )

                    Err failure ->
                        ( { model | planned = Remote.Failed (Api.failureProblem failure) }, Cmd.none, expired failure )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, False )

        Retry ->
            let
                ( loaded, cmd ) =
                    load model
            in
            ( loaded, cmd, False )

        AskStart ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "sprint-start" model.startDialog
            in
            ( { model | startDialog = dialog, problem = Nothing }, Cmd.map StartDialogMsg cmd, False )

        StartDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.startDialog
            in
            ( { model | startDialog = dialog }, Cmd.map StartDialogMsg cmd, False )

        ConfirmStart ->
            lifecycle "start" (E.object []) { model | startDialog = ConfirmDialog.setBusy model.startDialog }

        AskClose ->
            let
                ( modal, cmd ) =
                    Modal.open "sprint-close" model.closeModal
            in
            ( { model | closeModal = modal, problem = Nothing, target = Select.setValue Nothing model.target }, Cmd.map CloseModalMsg cmd, False )

        CloseModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.closeModal
            in
            ( { model | closeModal = modal }, Cmd.map CloseModalMsg cmd, False )

        TargetMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.target
            in
            ( { model | target = select }, Cmd.map TargetMsg cmd, False )

        ConfirmClose ->
            lifecycle "close"
                (E.object
                    [ ( "moveOpenTo"
                      , case Select.value model.target of
                            Just id ->
                                E.int id

                            Nothing ->
                                E.null
                      )
                    ]
                )
                model

        Done generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, False )

            else
                case result of
                    Ok _ ->
                        let
                            ( startClosed, startCmd ) =
                                ConfirmDialog.close model.startDialog

                            ( modal, modalCmd ) =
                                Modal.close model.closeModal

                            ( loaded, cmd ) =
                                load { model | startDialog = startClosed, closeModal = modal, problem = Nothing, keys = Api.keyDone model.keys }
                        in
                        ( loaded, Cmd.batch [ cmd, Cmd.map StartDialogMsg startCmd, Cmd.map CloseModalMsg modalCmd ], False )

                    Err failure ->
                        ( { model
                            | startDialog = ConfirmDialog.setFailed (Api.failureProblem failure) model.startDialog
                            , problem = Just (Copy.Failure.withDetails l failure)
                          }
                        , Cmd.none
                        , expired failure
                        )

        PrintNow ->
            -- Main turns this into the `printPage` port before it gets here.
            ( model, Cmd.none, False )


lifecycle : String -> E.Value -> Model -> Update
lifecycle action payload model =
    let
        path =
            "sprints/" ++ String.fromInt model.id ++ "/" ++ action

        ( key, keys ) =
            Api.keyFor (E.object [ ( "path", E.string path ), ( "body", payload ) ]) model.keys
    in
    ( { model | keys = keys, problem = Nothing }
    , Api.send { method = "POST", path = path, body = Just payload, key = Just key } Api.sprintDecoder (Done model.generation)
    , False
    )



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        title =
            Remote.toMaybe model.report |> Maybe.map (.sprint >> .name) |> Maybe.withDefault (T.reportTitle l)

        actions =
            case Remote.toMaybe model.report of
                Just report ->
                    List.filterMap identity
                        [ if report.canManage then
                            Just (Button.view [ Button.id "sprint-plan", Button.href (Link.internal ("/sprints/" ++ String.fromInt model.id ++ "/plan")), Button.settings settings ] (T.planLink l))

                          else
                            Nothing
                        , if report.canManage && report.sprint.state == "planned" then
                            Just (Button.view [ Button.id "sprint-start", Button.primary, Button.onClick AskStart, Button.settings settings ] (CopySprint.startSprint l))

                          else
                            Nothing
                        , if report.canManage && report.sprint.state == "active" then
                            Just (Button.view [ Button.id "sprint-close", Button.onClick AskClose, Button.settings settings ] (CopySprint.closeSprint l))

                          else
                            Nothing
                        , Just (Button.view [ Button.id "sprint-print", Button.href (Link.internal ("/print/sprint/" ++ String.fromInt model.id)), Button.newTab, Button.settings settings ] (T.printButton l))
                        ]

                Nothing ->
                    []
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view
            [ PageHeader.title title
            , PageHeader.subtitle (T.reportTitle l)
            , PageHeader.backLink { href = "/sprints", label = Copy.sprints l }
            , PageHeader.actions actions
            ]
            :: RemoteView.view [ RemoteView.id "sprint-report", RemoteView.onRetry Retry, RemoteView.settings settings ] model.report (content settings model)
        )


content : Settings -> Model -> Report -> List (Html Msg)
content settings model report =
    let
        l =
            Settings.locale settings
    in
    [ Text.paragraph (String.join " · " [ CopySprint.sprintState l report.sprint.state, Ui.periodText settings report.sprint, report.sprint.projectKey ])
    , if report.sprint.goal == "" then
        Html.text ""

      else
        Text.paragraph report.sprint.goal
    , tiles settings report
    , if report.sprint.state == "planned" then
        Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (T.noCommitment l)

      else
        Html.text ""
    , if report.capacityTotal > 0 && report.committedPoints > report.capacityTotal then
        Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ]
            ((if report.sprint.state == "planned" then
                T.plannedOverCapacity

              else
                T.overCapacity
             )
                l
                report.committedPoints
                report.capacityTotal
            )

      else
        Html.text ""
    , case model.problem of
        Just message ->
            Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings settings ] message

        Nothing ->
            Html.text ""
    , burndown settings False (Remote.Loaded report)
    , groupedTable settings TableMsg model.table True report
    ]


{-| What the first number is called: a sprint that has not started has planned points, no commitment.
-}
committedLabel : Locale -> Report -> String
committedLabel l report =
    if report.sprint.state == "planned" then
        T.plannedTile l

    else
        T.committedTile l


{-| Days left are counted for the sprint that runs, not for one that waits or is closed.
-}
showsDaysLeft : Report -> Bool
showsDaysLeft report =
    report.sprint.state == "active"


{-| The tiles of a report: committed (or planned), completed, added after start, removed, remaining, and
the days left of a sprint that runs.
-}
tiles : Settings -> Report -> Html msg
tiles settings report =
    let
        l =
            Settings.locale settings

        tile id label value caption =
            Stat.view [ Stat.id id, Stat.label label, Stat.int value, Stat.unit (Count.pointsWord l value), Stat.caption caption, Stat.settings settings ]
    in
    Stat.row
        ([ tile "sprint-tile-committed" (committedLabel l report) report.committedPoints (Count.issues l report.committedIssues)
         , tile "sprint-tile-completed" (T.completedTile l) report.completedPoints (Count.issues l report.completedIssues)
         , tile "sprint-tile-added" (T.addedAfterStart l) report.addedPoints (Count.issues l report.addedIssues)
         , tile "sprint-tile-removed" (T.removedTile l) report.removedPoints (Count.issues l report.removedIssues)
         , tile "sprint-tile-remaining" (T.remainingTile l) report.remainingPoints (T.velocityHint l report.velocity)
         ]
            ++ (if showsDaysLeft report then
                    [ Stat.view [ Stat.id "sprint-tile-days", Stat.label (T.daysLeftTile l), Stat.int report.daysLeft, Stat.settings settings ] ]

                else
                    []
               )
        )


{-| Remaining points per day against the ideal line (dashed), weekends flat.
-}
burndown : Settings -> Bool -> Remote Report -> Html msg
burndown settings showTable remote =
    let
        l =
            Settings.locale settings
    in
    Chart.lineRemote
        ([ Chart.title (T.burndownTitle l), Chart.ariaLabel (T.burndownTitle l), Chart.height 280, Chart.settings settings ]
            ++ (if showTable then
                    [ Chart.showTable ]

                else
                    []
               )
        )
        (Remote.map (chartData l) remote)


chartData : Locale -> Report -> Chart.Data
chartData l report =
    let
        ideal =
            Sprint.idealLine report.committedPoints (List.map .weekend report.days)

        rows =
            List.map2 Tuple.pair report.days ideal
                |> List.filterMap (\( day, i ) -> Date.fromIso day.day |> Maybe.map (\d -> ( d, day.remaining, i )))
    in
    Chart.byDate (List.map (\( d, _, _ ) -> d) rows)
        [ Chart.seriesMaybe (T.remainingSeries l) (List.map (\( _, r, _ ) -> Maybe.map toFloat r) rows)
        , Chart.series (T.idealSeries l) (List.map (\( _, _, i ) -> i) rows) |> Chart.dashed
        ]


{-| The issues of the sprint grouped by outcome, from `sprint_issues`.
-}
groupedTable : Settings -> (Table.Msg -> msg) -> Table.State Int -> Bool -> Report -> Html msg
groupedTable settings toMsg state interactive report =
    let
        l =
            Settings.locale settings
    in
    Table.view toMsg
        ([ Table.rowId Ids.int .id
         , Table.rowLabel .key
         , Table.ariaLabel (T.issuesTitle l)
         , Table.remote (Remote.Loaded report.items)
         , Table.groupBy (Table.columnId "outcome")
         , Table.columns
            [ Table.text (Table.columnId "outcome") (Copy.status l) (\i -> T.groupName l i.group) [ Table.width 170, Table.hiddenByDefault ]
            , Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 100, Table.cell (\i -> Link.view [ Link.settings settings ] (Link.internal ("/issues/" ++ i.key)) i.key) ]
            , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 220, Table.wrap ]
            , Table.text (Table.columnId "assignee") (Copy.assignee l) (\i -> nonEmptyOr (Copy.unassigned l) i.assignee) [ Table.width 150 ]
            , Table.int (Table.columnId "points") (Copy.estimate l) .points [ Table.width 90, Table.alignRight, Table.footerSum ]
            ]
         , Table.settings settings
         , Table.emptyState [ EmptyState.title (Copy.noIssues l), EmptyState.settings settings ]
         ]
            ++ (if interactive then
                    [ Table.exportCsv ("sprint-" ++ String.fromInt report.sprint.id ++ ".csv") ]

                else
                    []
               )
        )
        state


nonEmptyOr : String -> String -> String
nonEmptyOr fallback value =
    if value == "" then
        fallback

    else
        value


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        report =
            Remote.toMaybe model.report

        name =
            report |> Maybe.map (.sprint >> .name) |> Maybe.withDefault ""

        open : List Item
        open =
            report |> Maybe.map (.items >> List.filter (\i -> i.group == 2)) |> Maybe.withDefault []

        startMessage =
            case report of
                Just r ->
                    T.startAsk l { points = r.committedPoints, issues = r.committedIssues, capacity = r.capacityTotal }

                Nothing ->
                    ""

        targets =
            Remote.toMaybe model.planned |> Maybe.withDefault []
    in
    [ ConfirmDialog.view StartDialogMsg
        [ ConfirmDialog.message startMessage
        , ConfirmDialog.confirmLabel (CopySprint.startSprint l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm ConfirmStart
        , ConfirmDialog.settings settings
        ]
        model.startDialog
        (CopySprint.startSprint l ++ " " ++ name)
    , Modal.view CloseModalMsg
        [ Modal.settings settings
        , Modal.footer
            [ Button.view [ Button.id "sprint-close-confirm", Button.primary, Button.onClick ConfirmClose, Button.settings settings ] (T.closeConfirm l) ]
        ]
        model.closeModal
        (T.closeTitle l name)
        [ Layout.stack [ Layout.gap 3 ]
            [ if List.isEmpty open then
                Text.paragraph (T.closeNothingOpen l)

              else
                Text.paragraph (T.closeAsk l (List.length open) ++ " " ++ String.join ", " (List.map .key (List.take 8 open)))
            , Select.view TargetMsg
                [ Select.label (T.closeWhere l)
                , Select.options (List.map (\s -> Select.option s.id s.name) targets)
                , Select.clearable
                , Select.placeholder (T.backlogOption l)
                , Select.settings settings
                ]
                model.target
            , case model.problem of
                Just message ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings settings ] message

                Nothing ->
                    Html.text ""
            ]
        ]
    ]
