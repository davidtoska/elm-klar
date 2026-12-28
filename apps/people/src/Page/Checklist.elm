module Page.Checklist exposing (Model, Msg, init, overlays, refresh, update, view)

{-| One checklist run (screen 23). The Tasks tab lists the tasks stage by stage with what
each one is (a tick, a form to fill in, a text to accept), skip with a reason, and the
decision as buttons, asked about before it is saved and written above the tabs after. The
Process tab, for those who run checklists, draws the stages in order with who does them and
the status the server gives each node: the client replays nothing, so both tabs mark the
same active stage.
-}

import Api
import Api.Checklist as Checklist exposing (Detail, Task)
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.WorkflowNode as WorkflowNode
import Route
import Ui
import Ui.Checklist as Texts


{-| `asked` is how many steps the run had when the question before a decision was opened. A flow that loops
comes back to the same decision with the same words: the number tells the two apart, and the server takes a
decision only at the step it was asked for. A task that is done stays done, so its presses need nothing more.
-}
type alias Model =
    { id : Int
    , detail : Remote Detail
    , tabs : Tabs.State String
    , keys : KlarApi.Keys
    , notice : Maybe String
    , reading : Maybe Int
    , skipDialog : ConfirmDialog.State
    , skipId : Maybe Int
    , skipText : String
    , decision : ConfirmDialog.State
    , chosen : Maybe String
    , asked : Int
    , busy : Bool
    , acted : Maybe Int
    }


type Msg
    = Got (Result Remote.Problem Detail)
    | Wrote (KlarApi.Reply Detail)
    | TabsMsg (Tabs.Msg String)
    | Retry
    | MarkDone Int
    | Read Int
    | Accept Int
    | OpenSkip Int
    | SkipDialogMsg ConfirmDialog.Msg
    | SkipText String
    | ConfirmSkip
    | CloseSkip
    | AskDecision String
    | DecisionMsg ConfirmDialog.Msg
    | ConfirmDecision
    | CloseDecision
    | DismissNotice
    | NoOp


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id
      , detail = Remote.Loading
      , tabs = Tabs.init "checklist-tabs" "tasks"
      , keys = Context.keys ctx "checklist"
      , notice = Nothing
      , reading = Nothing
      , skipDialog = ConfirmDialog.init "checklist-skip-dialog" |> ConfirmDialog.setInitialFocus [ "checklist-skip-reason" ]
      , skipId = Nothing
      , skipText = ""
      , decision = ConfirmDialog.init "checklist-decision-dialog"
      , chosen = Nothing
      , asked = 0
      , busy = False
      , acted = Nothing
      }
    , load ctx id
    )


load : Context -> Int -> Cmd Msg
load ctx id =
    Api.get (Ui.lang ctx) ("/api/checklists/" ++ String.fromInt id) Checklist.detailDecoder Got


refresh : Context -> Model -> ( Model, Cmd Msg )
refresh ctx model =
    ( { model | detail = Remote.refresh model.detail }, load ctx model.id )


{-| What is done to a task or a decision; a press after an answer that was lost is the same write, and
the server answers it as the first.
-}
write : Context -> String -> E.Value -> Model -> ( Model, Cmd Msg, List Out )
write ctx path body model =
    let
        ( keys, cmd ) =
            Api.write (Ui.lang ctx) { method = "POST", url = path, body = Just body } Checklist.detailDecoder Wrote model.keys
    in
    ( { model | keys = keys, busy = True, notice = Nothing }, cmd, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got result ->
            ( { model | detail = Remote.settle model.detail result }, Cmd.none, expiredOut result )

        Wrote reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok detail ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.skipDialog

                        ( decision, decisionCmd ) =
                            ConfirmDialog.close model.decision

                        focus =
                            if model.chosen == Nothing then
                                nextFocus ctx detail model.acted

                            else
                                answersId
                    in
                    ( { model
                        | detail = Remote.Loaded detail
                        , keys = keys
                        , busy = False
                        , reading = Nothing
                        , skipDialog = dialog
                        , skipId = Nothing
                        , decision = decision
                        , chosen = Nothing
                      }
                    , Cmd.batch [ Cmd.map SkipDialogMsg cmd, Cmd.map DecisionMsg decisionCmd, Klar.focus focus NoOp ]
                    , [ InboxStale ]
                    )

                Err failure ->
                    ( { model
                        | keys = keys
                        , busy = False
                        , notice =
                            -- a dialog says it itself
                            if model.skipId == Nothing && model.chosen == Nothing then
                                Just (Ui.explain (Ui.lang ctx) failure)

                            else
                                Nothing
                        , decision =
                            if model.chosen /= Nothing then
                                ConfirmDialog.setFailed failure model.decision

                            else
                                model.decision
                        , skipDialog =
                            if model.skipId /= Nothing then
                                ConfirmDialog.setFailed failure model.skipDialog

                            else
                                model.skipDialog
                      }
                    , Cmd.none
                    , expiredOut result
                    )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, [] )

        Retry ->
            ( { model | detail = Remote.refresh model.detail }, load ctx model.id, [] )

        MarkDone id ->
            write ctx ("/api/checklist-tasks/" ++ String.fromInt id ++ "/done") (E.object []) { model | acted = Just id }

        Read id ->
            ( { model | reading = Just id }, Cmd.none, [] )

        Accept id ->
            write ctx ("/api/checklist-tasks/" ++ String.fromInt id ++ "/acknowledge") (E.object []) { model | acted = Just id }

        OpenSkip id ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open ("task-skip-" ++ String.fromInt id) model.skipDialog
            in
            ( { model | skipDialog = dialog, skipId = Just id, skipText = "" }, Cmd.map SkipDialogMsg cmd, [] )

        SkipDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.skipDialog
            in
            ( { model | skipDialog = dialog }, Cmd.map SkipDialogMsg cmd, [] )

        SkipText text ->
            ( { model | skipText = text }, Cmd.none, [] )

        ConfirmSkip ->
            case model.skipId of
                Just id ->
                    write ctx ("/api/checklist-tasks/" ++ String.fromInt id ++ "/skip") (E.object [ ( "note", E.string (String.trim model.skipText) ) ]) { model | acted = Just id, skipDialog = ConfirmDialog.setBusy model.skipDialog }

                Nothing ->
                    ( model, Cmd.none, [] )

        CloseSkip ->
            if ConfirmDialog.isBusy model.skipDialog then
                ( model, Cmd.none, [] )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.skipDialog
                in
                ( { model | skipDialog = dialog, skipId = Nothing }, Cmd.map SkipDialogMsg cmd, [] )

        AskDecision label ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open ("decide-" ++ label) model.decision

                steps =
                    Remote.toMaybe model.detail |> Maybe.map (.steps >> List.length) |> Maybe.withDefault 0
            in
            ( { model | decision = dialog, chosen = Just label, asked = steps }, Cmd.map DecisionMsg cmd, [] )

        DecisionMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.decision
            in
            ( { model | decision = dialog }, Cmd.map DecisionMsg cmd, [] )

        ConfirmDecision ->
            case model.chosen of
                Just label ->
                    write ctx ("/api/checklists/" ++ String.fromInt model.id ++ "/decision") (E.object [ ( "label", E.string label ), ( "steps", E.int model.asked ) ]) { model | acted = Nothing, decision = ConfirmDialog.setBusy model.decision }

                Nothing ->
                    ( model, Cmd.none, [] )

        CloseDecision ->
            if ConfirmDialog.isBusy model.decision then
                ( model, Cmd.none, [] )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.decision
                in
                -- after a failure the run may have gone on all the same
                ( { model | decision = dialog, chosen = Nothing }, Cmd.batch [ Cmd.map DecisionMsg cmd, load ctx model.id ], [] )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, [] )

        NoOp ->
            ( model, Cmd.none, [] )


{-| Where the focus goes when a task is done and its buttons are gone: the first button of the
next task of the list that the person can do, else the task that was done.
-}
nextFocus : Context -> Detail -> Maybe Int -> String
nextFocus ctx detail acted =
    let
        drawn =
            detail.definition.nodes |> List.concatMap (\node -> List.filter (\task -> task.nodeId == node.id) detail.tasks)

        after tasks =
            case tasks of
                [] ->
                    []

                task :: rest ->
                    if Just task.id == acted then
                        rest

                    else
                        after rest
    in
    case List.filter (\task -> task.canAct && task.status == "open") (after drawn ++ drawn) of
        task :: _ ->
            firstButton ctx task

        [] ->
            acted |> Maybe.map (\id -> "task-" ++ String.fromInt id) |> Maybe.withDefault "checklist-open-employee"


firstButton : Context -> Task -> String
firstButton ctx task =
    (case task.kind of
        "details" ->
            "task-fill-"

        "acknowledge" ->
            if task.assigneeId == ctx.user.employeeId then
                "task-read-"

            else
                "task-skip-"

        "document" ->
            "task-upload-"

        _ ->
            "task-done-"
    )
        ++ String.fromInt task.id


expiredOut : Result Remote.Problem a -> List Out
expiredOut result =
    if Ui.expired result then
        [ SessionEnded ]

    else
        []


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ ConfirmDialog.view SkipDialogMsg
        [ ConfirmDialog.body
            [ TextArea.view
                [ TextArea.label (Ui.pick ctx "Begrunnelse" "Reason")
                , TextArea.id "checklist-skip-reason"
                , TextArea.value model.skipText
                , TextArea.onInput SkipText
                , TextArea.rows 3
                , TextArea.required
                , TextArea.settings ctx.settings
                ]
            ]
        , ConfirmDialog.confirmLabel (Ui.pick ctx "Hopp over" "Skip")
        , ConfirmDialog.confirmDisabled (String.trim model.skipText == "")
        , ConfirmDialog.onConfirm ConfirmSkip
        , ConfirmDialog.onCancel CloseSkip
        , ConfirmDialog.settings ctx.settings
        ]
        model.skipDialog
        (Ui.pick ctx "Hoppe over oppgaven?" "Skip the task?")
    , case ( model.chosen, Remote.toMaybe model.detail ) of
        ( Just label, Just detail ) ->
            let
                question =
                    Texts.question ctx detail label
            in
            ConfirmDialog.view DecisionMsg
                [ ConfirmDialog.tone question.tone
                , ConfirmDialog.consequences question.consequences
                , ConfirmDialog.confirmLabel question.confirm
                , ConfirmDialog.onConfirm ConfirmDecision
                , ConfirmDialog.onCancel CloseDecision
                , ConfirmDialog.settings ctx.settings
                ]
                model.decision
                question.title

        _ ->
            ConfirmDialog.view DecisionMsg [ ConfirmDialog.settings ctx.settings ] model.decision ""
    ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx
    in
    case Remote.toMaybe model.detail of
        Just detail ->
            Layout.stack [ Layout.gap 6 ]
                [ header ctx detail
                , case model.notice of
                    Just text ->
                        Alert.view [ Alert.tone Theme.Danger, Alert.id "checklist-notice", Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] text

                    Nothing ->
                        Html.text ""
                , decisionCard ctx detail
                , Tabs.view TabsMsg
                    [ Tabs.ariaLabel (t "Sjekkliste" "Checklist")
                    , Tabs.tabs
                        (Tabs.tab "tasks" (t "Oppgaver" "Tasks")
                            |> Tabs.withPanel (\() -> tasksTab ctx model detail)
                            |> (\tasks ->
                                    -- the definition speaks the language of those who run checklists
                                    if detail.canManage then
                                        [ tasks, Tabs.tab "process" (t "Prosess" "Process") |> Tabs.withPanel (\() -> processTab ctx detail) ]

                                    else
                                        [ tasks ]
                               )
                        )
                    , Tabs.settings ctx.settings
                    ]
                    model.tabs
                ]

        Nothing ->
            Layout.stack [ Layout.gap 6 ]
                (PageHeader.view [ PageHeader.title (t "Sjekkliste" "Checklist") ]
                    :: Ui.block ctx Retry "checklist" model.detail (\_ -> [])
                )


header : Context -> Detail -> Html Msg
header ctx detail =
    let
        t =
            Ui.pick ctx

        tone =
            case detail.status of
                "done" ->
                    Theme.Success

                "cancelled" ->
                    Theme.Neutral

                _ ->
                    Theme.Info

        statusText =
            case detail.status of
                "done" ->
                    t "Ferdig" "Done"

                "cancelled" ->
                    t "Avbrutt" "Cancelled"

                _ ->
                    t "Pågår" "Running"
    in
    PageHeader.view
        [ PageHeader.title (Texts.kindLabel ctx detail.kind ++ ": " ++ detail.employeeName)
        , PageHeader.subtitle
            ((if detail.kind == "offboarding" then
                t "Siste dag " "Last day "

              else
                t "Første dag " "First day "
             )
                ++ Ui.day ctx detail.anchorDate
            )
        , PageHeader.badges [ Badge.status tone statusText ]
        , PageHeader.actions
            [ Button.view [ Button.secondary, Button.id "checklist-open-employee", Button.href (Link.internal (Route.href (Route.Employee detail.employeeId))), Button.settings ctx.settings ] (t "Åpne ansatt" "Open employee")
            , Button.view [ Button.ghost, Button.id "checklist-back", Button.href (Link.internal (Route.href Route.Checklists)), Button.settings ctx.settings ] (t "Alle sjekklister" "All checklists")
            ]
        ]


stageTitle : Context -> Detail -> String -> String
stageTitle ctx detail id =
    detail.definition.nodes
        |> List.filter (\n -> n.id == id)
        |> List.head
        |> Maybe.map (\n -> Ui.pick ctx n.titleNb n.titleEn)
        |> Maybe.withDefault id


{-| The steps where somebody chose the way out, first to last.
-}
answers : Detail -> List Checklist.Step
answers detail =
    List.filter (\step -> step.outcome == "chosen") detail.steps


{-| Where the focus goes when an outcome is saved and its buttons are gone.
-}
answersId : String
answersId =
    "checklist-answers"


{-| The decision of the checklist: the outcomes that were chosen, with who and when, and the
question while the run waits for one.
-}
decisionCard : Context -> Detail -> Html Msg
decisionCard ctx detail =
    let
        t =
            Ui.pick ctx

        given =
            answers detail

        waits =
            detail.status == "running" && not (List.isEmpty detail.exits)

        node =
            if waits then
                detail.activeNode

            else
                List.reverse given |> List.head |> Maybe.map .nodeId |> Maybe.withDefault ""

        when step =
            String.join ", " (List.filter ((/=) "") [ step.byName, step.at |> Maybe.map (Settings.dateTime ctx.settings) |> Maybe.withDefault "" ])

        saved =
            if List.isEmpty given then
                []

            else
                [ Ui.landing answersId
                    [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                        (List.map (\step -> DescriptionList.text (t "Utfall" "Outcome") (Texts.exitLabel ctx step.label ++ " · " ++ when step)) given)
                    ]
                ]

        asked =
            if not waits then
                []

            else if detail.canDecide then
                [ Text.paragraph (t "Velg utfallet:" "Choose the outcome:")
                , Layout.row [ Layout.gap 2 ]
                    (List.map
                        (\label ->
                            Button.view [ Button.secondary, Button.id ("decide-" ++ label), Button.onClick (AskDecision label), Button.settings ctx.settings ] (Texts.exitLabel ctx label)
                        )
                        detail.exits
                    )
                ]

            else
                [ Text.muted (t "Venter på en avgjørelse fra leder eller HR." "Waiting for a decision from the manager or HR.") ]
    in
    if List.isEmpty (saved ++ asked) then
        Html.text ""

    else
        Card.view [ Card.id "checklist-decision", Card.title (stageTitle ctx detail node) ] [ Layout.stack [ Layout.gap 3 ] (saved ++ asked) ]


tasksTab : Context -> Model -> Detail -> Html Msg
tasksTab ctx model detail =
    let
        t =
            Ui.pick ctx

        stages =
            detail.definition.nodes
                |> List.filter (\n -> List.any (\task -> task.nodeId == n.id) detail.tasks || (n.id == detail.activeNode && detail.status == "running"))
    in
    Layout.stack [ Layout.gap 6 ]
        (List.map
            (\node ->
                let
                    active =
                        node.id == detail.activeNode && detail.status == "running"
                in
                Layout.stack [ Layout.gap 2 ]
                    [ Layout.row [ Layout.gap 2 ]
                        ([ Text.heading (Ui.pick ctx node.titleNb node.titleEn) ]
                            ++ (if active then
                                    [ Html.span [ Attr.id ("tasks-active-" ++ node.id) ] [ Badge.status Theme.Info (t "Aktiv" "Active") ] ]

                                else
                                    []
                               )
                        )
                    , if List.any (\task -> task.nodeId == node.id) detail.tasks then
                        ListItem.list [ ListItem.ariaLabel (Ui.pick ctx node.titleNb node.titleEn), ListItem.listId ("tasks-" ++ node.id) ]
                            (detail.tasks |> List.filter (\task -> task.nodeId == node.id) |> List.map (taskRow ctx model detail))

                      else
                        Text.muted (waitingText ctx detail node)
                    ]
            )
            stages
        )


waitingText : Context -> Detail -> Checklist.DefNode -> String
waitingText ctx detail node =
    case node.kind of
        "wait" ->
            Ui.pick ctx "Venter til " "Waiting until " ++ Ui.day ctx detail.anchorDate

        "decision" ->
            Ui.pick ctx "Venter på en avgjørelse." "Waiting for a decision."

        _ ->
            ""


taskRow : Context -> Model -> Detail -> Task -> Html Msg
taskRow ctx model detail task =
    let
        t =
            Ui.pick ctx

        what =
            case task.kind of
                "details" ->
                    t "Fyll inn" "Fill in"

                "acknowledge" ->
                    t "Les og godta" "Read and accept"

                "document" ->
                    t "Last opp" "Upload"

                _ ->
                    t "Oppgave" "Task"

        who =
            if task.assigneeName == "" then
                Texts.ownerLabel ctx task.owner

            else
                Texts.ownerLabel ctx task.owner ++ " (" ++ task.assigneeName ++ ")"

        state =
            case task.status of
                "done" ->
                    [ Badge.status Theme.Success (t "Ferdig" "Done") ]

                "skipped" ->
                    [ Badge.status Theme.Neutral (t "Hoppet over" "Skipped") ]

                _ ->
                    if task.overdue then
                        [ Badge.status Theme.Danger (t "Forfalt" "Overdue") ]

                    else
                        []

        extra =
            if task.status == "skipped" && task.note /= "" then
                " · " ++ task.note

            else if task.status == "done" && task.doneByName /= "" then
                " · " ++ task.doneByName

            else
                ""
    in
    Html.div [ Attr.id ("task-" ++ String.fromInt task.id), Attr.tabindex -1, Attr.attribute "data-status" task.status ]
        [ ListItem.view
            [ ListItem.secondary (what ++ " · " ++ who ++ " · " ++ t "Frist " "Due " ++ Ui.day ctx task.dueDate ++ extra)
            , ListItem.trailing state
            ]
            (Texts.taskTitle ctx task)
        , if task.canAct && task.status /= "done" && task.status /= "skipped" then
            -- under the text, not beside it: three buttons leave no room for the title on a phone
            Layout.row [ Layout.gap 2 ] (actions ctx model detail task)

          else
            Html.text ""
        , if model.reading == Just task.id && task.kind == "acknowledge" then
            Card.view [ Card.id ("task-text-" ++ String.fromInt task.id) ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ Text.paragraph (Ui.pick ctx task.paramNb task.param)
                    , Button.view [ Button.primary, Button.id ("task-accept-" ++ String.fromInt task.id), Button.loading model.busy, Button.onClick (Accept task.id), Button.settings ctx.settings ] (t "Godta" "Accept")
                    ]
                ]

          else
            Html.text ""
        ]


actions : Context -> Model -> Detail -> Task -> List (Html Msg)
actions ctx model detail task =
    let
        t =
            Ui.pick ctx

        id =
            String.fromInt task.id

        skip =
            Button.view [ Button.ghost, Button.id ("task-skip-" ++ id), Button.onClick (OpenSkip task.id), Button.settings ctx.settings ] (t "Hopp over" "Skip")

        -- the server lets only the person accept a text, and only a manager of checklists skip
        -- a task that completes itself
        mine =
            task.assigneeId == ctx.user.employeeId

        maySkip =
            if ctx.can "checklists.manage" then
                [ skip ]

            else
                []

        done =
            Button.view [ Button.secondary, Button.id ("task-done-" ++ id), Button.loading model.busy, Button.onClick (MarkDone task.id), Button.settings ctx.settings ] (t "Merk som ferdig" "Mark as done")
    in
    case task.kind of
        "details" ->
            [ Button.view [ Button.primary, Button.id ("task-fill-" ++ id), Button.href (Link.internal (Route.href (Route.EmployeeEdit detail.employeeId))), Button.settings ctx.settings ] (t "Fyll inn" "Fill in")
            , Text.muted (t "Ferdig av seg selv når opplysningene er lagret." "Done by itself when the details are saved.")
            ]
                ++ maySkip

        "acknowledge" ->
            (if mine then
                [ Button.view [ Button.primary, Button.id ("task-read-" ++ id), Button.onClick (Read task.id), Button.settings ctx.settings ] (t "Les og godta" "Read and accept") ]

             else
                []
            )
                ++ maySkip

        "document" ->
            [ Button.view [ Button.primary, Button.id ("task-upload-" ++ id), Button.href (Link.internal (Route.href (Route.EmployeeDocuments detail.employeeId))), Button.settings ctx.settings ] (t "Last opp" "Upload") ]
                ++ maySkip

        _ ->
            [ done, skip ]


processTab : Context -> Detail -> Html Msg
processTab ctx detail =
    let
        t =
            Ui.pick ctx

        definition =
            Checklist.toWorkflow (Ui.lang ctx) (Texts.kindLabel ctx detail.kind) detail.definition

        info id =
            detail.nodes |> List.filter (\n -> n.id == id) |> List.head

        statusText n =
            case n.status of
                "active" ->
                    t "Aktiv" "Active"

                "done" ->
                    t "Ferdig" "Done"

                _ ->
                    t "Venter" "Waiting"

        stage node =
            let
                extra =
                    case info node.id of
                        Just n ->
                            { status = statusText n
                            , raw = n.status
                            , owners = n.owners |> List.map (Texts.ownerLabel ctx) |> String.join ", "
                            , detail =
                                String.concat (answers detail |> List.filter (\step -> step.nodeId == n.id) |> List.map (\step -> Texts.exitLabel ctx step.label ++ ", "))
                                    ++ Ui.count ctx n.visits ( "besøk", "besøk" ) ( "visit", "visits" )
                                    ++ ", "
                                    ++ String.fromInt n.openTasks
                                    ++ t " åpne" " open"
                            }

                        Nothing ->
                            { status = "", raw = "waiting", owners = "", detail = "" }
            in
            Html.div [ Attr.id ("stage-" ++ node.id), Attr.attribute "data-status" extra.raw ]
                [ WorkflowNode.view
                    [ WorkflowNode.status extra.status
                    , WorkflowNode.detail extra.detail
                    , WorkflowNode.selected (extra.raw == "active")
                    , WorkflowNode.settings ctx.settings
                    ]
                    { node | performerRole = extra.owners }
                ]
    in
    Layout.stack [ Layout.gap 2 ] (List.map stage definition.nodes)
