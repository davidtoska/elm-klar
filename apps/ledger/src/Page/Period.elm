module Page.Period exposing (Model, Msg, init, overlays, update, view)

{-| The close workspace of one period (screen 24, plan 5.3): the checklist in an `Accordion`
with a link to the rows that fail, the `ApprovalFlow` (prepared by, controller; due on the 15th
of the next month), the request, approve, reject and reopen actions in one `ConfirmDialog`, and
after the close the locked banner with the totals stored at close.
-}

import Api
import Api.Period exposing (Checklist, Detail, Item)
import Copy.Period as P
import Copy.Reports as Reports
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Accordion as Accordion
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ledger.Actions as Actions
import Route
import Time
import Ui exposing (Effect(..))


type Action
    = DoRequest
    | DoApprove
    | DoReject
    | DoReopen


type alias Model =
    { id : Int
    , detail : Remote Detail
    , checklist : Remote Checklist
    , accordion : Accordion.State String
    , dialog : ConfirmDialog.State
    , pending : Maybe Action
    , text : String
    , fieldError : Maybe String
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = GotDetail (Result Remote.Problem Detail)
    | GotChecklist (Result Remote.Problem Checklist)
    | Reload
    | AccordionMsg (Accordion.Msg String)
    | Ask Action
    | TextChanged String
    | Confirm
    | Cancel
    | DialogMsg ConfirmDialog.Msg
    | Done (KlarApi.Reply Detail)


init : String -> Int -> ( Model, Cmd Msg )
init seed id =
    ( { id = id
      , detail = Remote.NotAsked |> Remote.refresh
      , checklist = Remote.NotAsked |> Remote.refresh
      , accordion = Accordion.init "period-checklist" |> Accordion.expandAll [ "checklist" ]
      , dialog = ConfirmDialog.init "period-dialog"
      , pending = Nothing
      , text = ""
      , fieldError = Nothing
      , keys = KlarApi.keys (seed ++ "-period")
      , openings = KlarApi.keys (seed ++ "-period")
      }
    , load id
    )


load : Int -> Cmd Msg
load id =
    Cmd.batch
        [ Ui.get ("/api/periods/" ++ String.fromInt id) Api.Period.detailDecoder GotDetail
        , Ui.get ("/api/periods/" ++ String.fromInt id ++ "/checklist") Api.Period.checklistDecoder GotChecklist
        ]


pathOf : Action -> String
pathOf action =
    case action of
        DoRequest ->
            "request-close"

        DoApprove ->
            "approve-close"

        DoReject ->
            "reject-close"

        DoReopen ->
            "reopen"


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        GotDetail result ->
            let
                ( detail, effect ) =
                    Ui.settle model.detail result
            in
            ( { model | detail = detail }, Cmd.none, effect )

        GotChecklist result ->
            let
                ( checklist, effect ) =
                    Ui.settle model.checklist result
            in
            ( { model | checklist = checklist }, Cmd.none, effect )

        Reload ->
            ( { model | detail = Remote.refresh model.detail, checklist = Remote.refresh model.checklist }, load model.id, NoEffect )

        AccordionMsg inner ->
            let
                ( accordion, cmd ) =
                    Accordion.update inner model.accordion
            in
            ( { model | accordion = accordion }, Cmd.map AccordionMsg cmd, NoEffect )

        Ask action ->
            let
                ( openings, keys ) =
                    KlarApi.newKeys model.openings

                ( dialog, cmd ) =
                    ConfirmDialog.open ("period-" ++ pathOf action) (ConfirmDialog.clearFailure model.dialog)
            in
            ( { model | dialog = dialog, pending = Just action, text = "", fieldError = Nothing, keys = keys, openings = openings }, Cmd.map DialogMsg cmd, NoEffect )

        TextChanged text ->
            ( { model | text = text, fieldError = Nothing }, Cmd.none, NoEffect )

        Cancel ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, NoEffect )

            else
                closeDialog model

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        Confirm ->
            case model.pending of
                Just action ->
                    if ConfirmDialog.isBusy model.dialog then
                        ( model, Cmd.none, NoEffect )

                    else
                        let
                            body =
                                case action of
                                    DoRequest ->
                                        Encode.object [ ( "note", Encode.string model.text ) ]

                                    DoApprove ->
                                        Encode.object []

                                    _ ->
                                        Encode.object [ ( "reason", Encode.string model.text ) ]

                            ( keys, send ) =
                                Ui.write (Settings.locale settings)
                                    { method = "POST", url = "/api/periods/" ++ String.fromInt model.id ++ "/" ++ pathOf action, body = Just body }
                                    Api.Period.detailDecoder
                                    Done
                                    model.keys
                        in
                        ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys, fieldError = Nothing }, send, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Done reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok detail ) ->
                    let
                        ( closed, cmd, effect ) =
                            closeDialog { model | detail = Remote.settle model.detail (Ok detail), keys = keys }
                    in
                    ( closed, Cmd.batch [ cmd, load model.id ], effect )

                ( keys, Err failure ) ->
                    ( { model
                        | dialog = ConfirmDialog.setFailed failure model.dialog
                        , fieldError = Api.fieldMessage "reason" failure
                        , keys = keys
                      }
                    , Cmd.none
                    , Ui.unauthorized failure
                    )


closeDialog : Model -> ( Model, Cmd Msg, Effect )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, pending = Nothing, fieldError = Nothing }, Cmd.map DialogMsg cmd, NoEffect )



-- VIEW


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings

        label =
            model.detail |> Remote.toMaybe |> Maybe.map .label |> Maybe.withDefault ""

        copy =
            case model.pending of
                Just DoApprove ->
                    { text = P.approveText locale, confirm = P.approve locale, tone = Theme.Warning }

                Just DoReject ->
                    { text = P.rejectText locale, confirm = P.reject locale, tone = Theme.Danger }

                Just DoReopen ->
                    { text = P.reopenText locale, confirm = P.reopen locale, tone = Theme.Danger }

                _ ->
                    { text = P.requestText locale, confirm = P.request locale, tone = Theme.Info }

        field =
            case model.pending of
                Just DoApprove ->
                    []

                Just DoRequest ->
                    [ TextInput.view [ TextInput.id "period-note", TextInput.label (P.noteLabel locale), TextInput.value model.text, TextInput.onInput TextChanged, TextInput.settings settings ] ]

                _ ->
                    [ TextInput.view
                        [ TextInput.id "period-reason"
                        , TextInput.label (P.reasonLabel locale)
                        , TextInput.required
                        , TextInput.value model.text
                        , TextInput.onInput TextChanged
                        , TextInput.errorMaybe model.fieldError
                        , TextInput.settings settings
                        ]
                    ]
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone copy.tone
        , ConfirmDialog.message (label ++ ": " ++ copy.text)
        , ConfirmDialog.body field
        , ConfirmDialog.confirmLabel copy.confirm
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel Cancel
        , ConfirmDialog.settings settings
        ]
        model.dialog
        (copy.confirm ++ " " ++ label)
    ]


view : Settings -> List String -> String -> Model -> Html Msg
view settings permissions me model =
    let
        locale =
            Settings.locale settings
    in
    case model.detail of
        Remote.Loaded d ->
            Layout.stack [ Layout.gap 4 ]
                [ Ui.pageHeader settings
                    { title = Reports.colPeriod locale ++ " " ++ d.label
                    , subtitle = P.workspaceIntro locale
                    , back = Just ( Route.href Route.Periods, Reports.listLabelPeriods locale )
                    , actions = actionButtons settings permissions me model d
                    , badges = [ statusBadge settings d.status ]
                    }
                , banner settings d
                , if d.note /= "" then
                    Text.caption (P.note locale d.note)

                  else
                    Html.text ""
                , checklistCard settings model d
                , flowCard settings me d
                , snapshotCard settings d
                ]

        _ ->
            Layout.stack [ Layout.gap 4 ]
                [ Ui.pageHeader settings { title = Reports.colPeriod locale, subtitle = "", back = Just ( Route.href Route.Periods, Reports.listLabelPeriods locale ), actions = [], badges = [] }
                , remoteBody settings model.detail (\_ -> Html.text "")
                ]


statusBadge : Settings -> String -> Html msg
statusBadge settings status =
    let
        locale =
            Settings.locale settings
    in
    case status of
        "open" ->
            Badge.status Theme.Success (Reports.periodOpen locale)

        "closing" ->
            Badge.status Theme.Warning (Reports.periodClosing locale)

        _ ->
            Badge.status Theme.Neutral (Reports.periodClosed locale)


banner : Settings -> Detail -> Html Msg
banner settings d =
    let
        locale =
            Settings.locale settings
    in
    if d.status == "closed" then
        Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (P.closedBanner locale d.closedBy (Ui.date settings (String.left 10 d.closedAt)))

    else
        Html.text ""


actionButtons : Settings -> List String -> String -> Model -> Detail -> List (Html Msg)
actionButtons settings permissions me model d =
    let
        locale =
            Settings.locale settings

        button id label primary action =
            Button.view
                [ if primary then
                    Button.primary

                  else
                    Button.secondary
                , Button.id id
                , Button.onClick (Ask action)
                , Button.settings settings
                ]
                label

        canRequest =
            model.checklist |> Remote.toMaybe |> Maybe.map .canRequest |> Maybe.withDefault False
    in
    case d.status of
        "open" ->
            if Ui.roleOf permissions "period.requestClose" then
                [ Actions.button settings
                    { id = "period-request"
                    , label = P.request locale
                    , icon = Icon.send
                    , primary = True
                    , loading = False
                    , onClick = Just (Ask DoRequest)
                    , href = Nothing
                    }
                    (if canRequest then
                        Actions.Available

                     else
                        Actions.Unavailable (P.requestBlocked locale)
                    )
                ]

            else
                []

        "closing" ->
            if Ui.roleOf permissions "period.approve" then
                if d.requestedBy == me then
                    []

                else
                    [ button "period-approve" (P.approve locale) True DoApprove, button "period-reject" (P.reject locale) False DoReject ]

            else
                []

        _ ->
            if Ui.roleOf permissions "period.reopen" then
                [ button "period-reopen" (P.reopen locale) False DoReopen ]

            else
                []


checklistCard : Settings -> Model -> Detail -> Html Msg
checklistCard settings model _ =
    let
        locale =
            Settings.locale settings

        row item =
            Layout.row [ Layout.gap 3, Layout.wrap ]
                [ if item.failing then
                    Badge.status
                        (if item.blocking then
                            Theme.Danger

                         else
                            Theme.Warning
                        )
                        (if item.blocking then
                            P.failingCount locale item.count

                         else
                            P.warningWord locale
                        )

                  else
                    Badge.status Theme.Success (P.passes locale)
                , if item.failing then
                    Link.view [ Link.settings settings ] (Link.internal item.href) (P.itemLabel locale item)

                  else
                    Html.span [] [ Html.text (P.itemLabel locale item) ]
                ]
    in
    Card.view [ Card.title (P.checklistTitle locale), Card.headingLevel 2, Card.id "period-checklist-card" ]
        [ remoteBody settings
            model.checklist
            (\c ->
                Accordion.view AccordionMsg
                    [ Accordion.settings settings ]
                    model.accordion
                    [ Accordion.section Ids.string "checklist" (P.checklistTitle locale) [ Layout.stack [ Layout.gap 2 ] (List.map row c.items) ]
                        |> Accordion.withCount (List.length (List.filter (\i -> i.failing && i.blocking) c.items))
                    ]
            )
        ]


flowCard : Settings -> String -> Detail -> Html Msg
flowCard settings me d =
    let
        locale =
            Settings.locale settings

        decision seat =
            case seat.decision of
                "approved" ->
                    ApprovalFlow.approved { at = Nothing, comment = Nothing }

                "rejected" ->
                    ApprovalFlow.rejected { at = Nothing, comment = Just seat.comment }

                _ ->
                    ApprovalFlow.pending

        seatsOf step =
            List.filter (\s -> s.step == step) d.seats |> List.map (\s -> ApprovalFlow.approver s.approver (decision s))

        due =
            Date.posixFromIso (d.closeDue ++ "T12:00:00Z")

        -- An open period whose last round was not rejected was closed once and reopened: that
        -- approval belongs to the close that is undone.
        over =
            d.status == "open" && not (List.any (\s -> s.decision == "rejected") d.seats)
    in
    Card.view [ Card.title (P.flowTitle locale), Card.headingLevel 2, Card.id "period-flow-card" ]
        [ case ( over, seatsOf "prepared", seatsOf "controller" ) of
            ( True, _ :: _, _ ) ->
                Text.caption (P.reopenedNotRequested locale)

            ( False, first :: _, second :: others ) ->
                Layout.stack [ Layout.gap 2 ]
                    [ Text.caption (P.dueOn locale (Ui.date settings d.closeDue))
                    , ApprovalFlow.view Avatar.entry
                        [ ApprovalFlow.id "period-flow", ApprovalFlow.viewer (Just me), ApprovalFlow.settings settings ]
                        (ApprovalFlow.flow
                            [ ApprovalFlow.step (P.preparedStep locale) ApprovalFlow.all first []
                            , ApprovalFlow.step (P.controllerStep locale) ApprovalFlow.any second others
                                |> withDue due
                            ]
                        )
                    ]

            _ ->
                Text.caption (P.notRequested locale)
        ]


withDue : Maybe Time.Posix -> ApprovalFlow.Step a -> ApprovalFlow.Step a
withDue due step =
    case due of
        Just posix ->
            ApprovalFlow.withDue posix step

        Nothing ->
            step


snapshotCard : Settings -> Detail -> Html Msg
snapshotCard settings d =
    let
        locale =
            Settings.locale settings
    in
    case d.snapshot of
        Just s ->
            Card.view [ Card.title (P.snapshotTitle locale), Card.headingLevel 2, Card.id "period-snapshot-card" ]
                [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                    [ DescriptionList.text (P.totalsDebit locale) (Ui.amount settings s.debit)
                    , DescriptionList.text (P.totalsCredit locale) (Ui.amount settings s.credit)
                    , DescriptionList.text (P.totalsAccounts locale) (String.fromInt s.accounts)
                    , DescriptionList.text (P.totalsEntries locale) (String.fromInt s.entries)
                    ]
                , if d.unchanged then
                    Alert.view [ Alert.tone Theme.Success, Alert.settings settings ] (P.unchanged locale)

                  else
                    Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] (P.changed locale)
                ]

        Nothing ->
            Html.text ""


remoteBody : Settings -> Remote a -> (a -> Html Msg) -> Html Msg
remoteBody settings remote content =
    case Remote.toMaybe remote of
        Just value ->
            content value

        Nothing ->
            if Remote.isFailed remote then
                Layout.row [ Layout.gap 3 ]
                    [ Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] (P.loadFailed (Settings.locale settings))
                    , Button.view [ Button.secondary, Button.id "period-retry", Button.onClick Reload, Button.settings settings ] (P.retry (Settings.locale settings))
                    ]

            else
                Text.caption "..."
