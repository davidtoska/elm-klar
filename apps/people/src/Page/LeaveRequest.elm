module Page.LeaveRequest exposing (Model, Msg, init, overlays, update, view)

{-| One leave request (screen 14): the facts, the approval flow with its steps and
approvers (a deputy, an escalated or an overriding approver says so), the status as a
state machine whose enabled events are what the viewer may do now, the comment thread and
the trail.

  - Approve, reject and cancel are events of the machine; rejecting asks for a reason in a
    dialog, cancelling says how many days come back.
  - "Undo my decision" is shown while the server says it may still be taken back.
  - The step labels arrive from the server in English; `Copy.Leave.stepLabel` translates them.

-}

import Api exposing (Failure)
import Api.Leave as Leave exposing (Approver, Detail, Step)
import Context exposing (Context)
import Copy.Leave as C
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.ApprovalFlow as ApprovalFlow
import Klar.AuditLog as AuditLog
import Klar.Avatar as Avatar
import Klar.Button as Button
import Klar.Card as Card
import Klar.CommentThread as Thread
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.StateMachine as Machine
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Route
import Time
import Ui
import Ui.Leave


type Event
    = Approve
    | Reject
    | CancelRequest


type Done
    = Approved
    | Rejected
    | Cancelled
    | Revoked


type alias Model =
    { id : Int
    , detail : Remote Detail
    , thread : Thread.State
    , sending : Bool
    , commentError : Maybe String
    , cancelDialog : ConfirmDialog.State
    , rejectDialog : ConfirmDialog.State
    , rejectText : String
    , busy : Bool
    , notice : Maybe String
    , writes : Api.Writes
    }


type Msg
    = GotDetail (Result Failure Detail)
    | ThreadMsg Thread.Msg
    | PostComment (Thread.Submission Int)
    | Commented (Thread.Submission Int) (Result Failure ())
    | Happened Event
    | CancelDialogMsg ConfirmDialog.Msg
    | RejectDialogMsg ConfirmDialog.Msg
    | ConfirmCancel
    | CloseCancel
    | ConfirmReject
    | CloseReject
    | RejectText String
    | Revoke
    | Wrote Done (Result Failure ())
    | Reload
    | DismissNotice


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id
      , detail = Remote.Loading
      , thread = Thread.init "leave-comments"
      , sending = False
      , commentError = Nothing
      , cancelDialog = ConfirmDialog.init "cancel-leave-dialog"
      , rejectDialog = ConfirmDialog.init "reject-leave-dialog"
      , rejectText = ""
      , busy = False
      , notice = Nothing
      , writes = Api.noWrites
      }
    , load ctx id
    )


path : Int -> String
path id =
    "/api/leave/requests/" ++ String.fromInt id


load : Context -> Int -> Cmd Msg
load ctx id =
    Api.get (Ui.lang ctx) (path id) Leave.detailDecoder GotDetail



-- Update


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        GotDetail result ->
            ( { model | detail = Ui.settle model.detail result, busy = False }, Cmd.none, Ui.expired result )

        ThreadMsg inner ->
            let
                ( thread, cmd ) =
                    Thread.update inner model.thread
            in
            ( { model | thread = thread }, Cmd.map ThreadMsg cmd, False )

        PostComment submission ->
            let
                payload =
                    E.object [ ( "body", E.string (Thread.submissionBody submission) ) ]

                ( key, writes ) =
                    Api.keyFor ctx.keySeed "comment" payload model.writes
            in
            ( { model | sending = True, commentError = Nothing, writes = writes }
            , Api.send (Ui.lang ctx) "POST" (path model.id ++ "/comments") key payload (D.succeed ()) (Commented submission)
            , False
            )

        Commented submission result ->
            let
                writes =
                    Api.settleWrite result model.writes
            in
            case result of
                Ok () ->
                    ( { model | sending = False, writes = writes, thread = Thread.acknowledge submission model.thread }, load ctx model.id, False )

                Err failure ->
                    ( { model | sending = False, writes = writes, commentError = Just failure.message }, Cmd.none, Ui.expired result )

        Happened event ->
            case event of
                Approve ->
                    write ctx Approved "POST" "/decision" (E.object [ ( "approve", E.bool True ), ( "comment", E.string "" ) ]) model

                Reject ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.open (openerId ctx model Reject) model.rejectDialog
                    in
                    ( { model | rejectDialog = dialog, rejectText = "" }, Cmd.map RejectDialogMsg cmd, False )

                CancelRequest ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.open (openerId ctx model CancelRequest) model.cancelDialog
                    in
                    ( { model | cancelDialog = dialog }, Cmd.map CancelDialogMsg cmd, False )

        CancelDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.cancelDialog
            in
            ( { model | cancelDialog = dialog }, Cmd.map CancelDialogMsg cmd, False )

        RejectDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.rejectDialog
            in
            ( { model | rejectDialog = dialog }, Cmd.map RejectDialogMsg cmd, False )

        ConfirmCancel ->
            write ctx Cancelled "POST" "/cancel" (E.object []) { model | cancelDialog = ConfirmDialog.setBusy model.cancelDialog }

        CloseCancel ->
            if ConfirmDialog.isBusy model.cancelDialog then
                ( model, Cmd.none, False )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.cancelDialog
                in
                ( { model | cancelDialog = dialog }, Cmd.map CancelDialogMsg cmd, False )

        ConfirmReject ->
            write ctx Rejected "POST" "/decision" (E.object [ ( "approve", E.bool False ), ( "comment", E.string (String.trim model.rejectText) ) ]) { model | rejectDialog = ConfirmDialog.setBusy model.rejectDialog }

        CloseReject ->
            if ConfirmDialog.isBusy model.rejectDialog then
                ( model, Cmd.none, False )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.rejectDialog
                in
                ( { model | rejectDialog = dialog }, Cmd.map RejectDialogMsg cmd, False )

        RejectText text ->
            ( { model | rejectText = text }, Cmd.none, False )

        Revoke ->
            write ctx Revoked "POST" "/decision/revoke" (E.object []) model

        Wrote done result ->
            let
                writes =
                    Api.settleWrite result model.writes

                dialogs =
                    case result of
                        Ok () ->
                            closeDialogs { model | writes = writes }

                        Err failure ->
                            case done of
                                Cancelled ->
                                    ( { model | writes = writes, cancelDialog = ConfirmDialog.setFailed (Api.toProblem failure) model.cancelDialog }, Cmd.none )

                                Rejected ->
                                    ( { model | writes = writes, rejectDialog = ConfirmDialog.setFailed (Api.toProblem failure) model.rejectDialog }, Cmd.none )

                                _ ->
                                    ( { model | writes = writes, busy = False, notice = Just failure.message }, Cmd.none )
            in
            case result of
                Ok () ->
                    ( Tuple.first dialogs, Cmd.batch [ Tuple.second dialogs, load ctx model.id ], False )

                Err _ ->
                    ( Tuple.first dialogs, Tuple.second dialogs, Ui.expired result )

        Reload ->
            ( { model | detail = Remote.Loading }, load ctx model.id, False )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )


closeDialogs : Model -> ( Model, Cmd Msg )
closeDialogs model =
    let
        ( cancelDialog, c1 ) =
            ConfirmDialog.close model.cancelDialog

        ( rejectDialog, c2 ) =
            ConfirmDialog.close model.rejectDialog
    in
    ( { model | cancelDialog = cancelDialog, rejectDialog = rejectDialog, busy = True }, Cmd.batch [ Cmd.map CancelDialogMsg c1, Cmd.map RejectDialogMsg c2 ] )


write : Context -> Done -> String -> String -> E.Value -> Model -> ( Model, Cmd Msg, Bool )
write ctx done method suffix payload model =
    let
        ( key, writes ) =
            Api.keyFor ctx.keySeed (suffix ++ String.fromInt model.id) payload model.writes
    in
    ( { model | writes = writes, busy = True }
    , Api.send (Ui.lang ctx) method (path model.id ++ suffix) key payload (D.succeed ()) (Wrote done)
    , False
    )



-- The machine


machine : Context -> Detail -> Machine.Machine String Event
machine ctx d =
    let
        tr nb en =
            Ui.pick ctx nb en
    in
    { states =
        [ { id = "pending", label = C.statusLabel (Ui.lang ctx) "pending", terminal = False }
        , { id = "approved", label = C.statusLabel (Ui.lang ctx) "approved", terminal = False }
        , { id = "rejected", label = C.statusLabel (Ui.lang ctx) "rejected", terminal = True }
        , { id = "cancelled", label = C.statusLabel (Ui.lang ctx) "cancelled", terminal = True }
        ]
    , transitions =
        [ { from = "pending", to = "approved", event = Approve, label = tr "Godkjenn" "Approve" }
        , { from = "pending", to = "rejected", event = Reject, label = tr "Avslå" "Reject" }
        , { from = "pending", to = "cancelled", event = CancelRequest, label = cancelLabel ctx d }
        , { from = "approved", to = "cancelled", event = CancelRequest, label = cancelLabel ctx d }
        ]
    , current = d.request.status
    }


cancelLabel : Context -> Detail -> String
cancelLabel ctx d =
    if d.request.canShorten then
        Ui.pick ctx "Forkort" "Shorten"

    else
        Ui.pick ctx "Kanseller søknaden" "Cancel the request"


openerId : Context -> Model -> Event -> String
openerId ctx model event =
    Remote.toMaybe model.detail
        |> Maybe.map (\d -> Machine.eventId "leave-status" event (machine ctx d |> allowOnly d))
        |> Maybe.withDefault "leave-status"



-- View


view : Context -> Model -> Html Msg
view ctx model =
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title (Ui.pick ctx "Fraværssøknad" "Leave request")
            , PageHeader.subtitle (Remote.toMaybe model.detail |> Maybe.map (\d -> d.request.employeeName ++ ", " ++ C.kindName (Ui.lang ctx) d.request.code) |> Maybe.withDefault "")
            , PageHeader.badges (Remote.toMaybe model.detail |> Maybe.map (\d -> [ Ui.Leave.statusBadge ctx d.request.status ]) |> Maybe.withDefault [])
            , PageHeader.backLink { href = Route.href Route.Leave, label = Ui.pick ctx "Mitt fravær" "My time off" }
            ]
            :: (case model.notice of
                    Just text ->
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] text ]

                    Nothing ->
                        []
               )
            ++ RemoteView.view [ RemoteView.id "leave-request", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                model.detail
                (\d -> content ctx model d)
        )


content : Context -> Model -> Detail -> List (Html Msg)
content ctx model d =
    let
        lang =
            Ui.lang ctx

        r =
            d.request

        item label value =
            if value == "" then
                []

            else
                [ DescriptionList.text label value ]
    in
    [ Layout.grid [ Layout.minColumn 420, Layout.gap 6 ]
        [ Card.view [ Card.title (Ui.pick ctx "Fakta" "Facts") ]
            [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                (item (Ui.pick ctx "Person" "Person") r.employeeName
                    ++ item (Ui.pick ctx "Avdeling" "Department") r.departmentName
                    ++ item (Ui.pick ctx "Type" "Type") (C.kindName lang r.code)
                    ++ item (Ui.pick ctx "Periode" "Period") (C.dateRange lang r.startDate r.endDate ++ halves ctx r)
                    ++ item (Ui.pick ctx "Dager" "Days") (C.amount lang r.amountC)
                    ++ item (Ui.pick ctx "Begrunnelse" "Reason") r.reason
                    ++ item (Ui.pick ctx "Status" "Status") (C.statusLabel lang r.status)
                    ++ item (Ui.pick ctx "Avgjort av" "Decided by") r.decidedByName
                    ++ item (Ui.pick ctx "Kommentar til avgjørelsen" "Comment on the decision") r.decisionComment
                )
            , if r.needsCertificate then
                Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (Ui.pick ctx "Mangler sykmelding." "A medical certificate is missing.")

              else
                Html.text ""
            ]
        , Card.view [ Card.title (Ui.pick ctx "Status" "Status"), Card.id "leave-status-card" ]
            [ Layout.stack [ Layout.gap 4 ]
                [ Machine.view
                    [ Machine.id "leave-status"
                    , Machine.settings ctx.settings
                    , Machine.onTransition Happened
                    , Machine.notAllowed Approve (Ui.pick ctx "Du kan ikke godkjenne denne nå." "You cannot approve this now.")
                    , Machine.notAllowed Reject (Ui.pick ctx "Du kan ikke avslå denne nå." "You cannot reject this now.")
                    ]
                    (machine ctx d |> allowOnly d)
                , Layout.row [ Layout.gap 3 ]
                    ((if r.canEdit then
                        [ Button.view [ Button.secondary, Button.id "edit-leave", Button.icon Icon.edit, Button.href (Link.internal (Route.href (Route.LeaveEdit r.id))), Button.settings ctx.settings ] (Ui.pick ctx "Endre" "Change") ]

                      else
                        []
                     )
                        ++ (if d.canRevoke then
                                [ Button.view [ Button.secondary, Button.id "revoke-decision", Button.icon Icon.undo, Button.loading model.busy, Button.onClick Revoke, Button.settings ctx.settings ] (Ui.pick ctx "Angre min avgjørelse" "Undo my decision") ]

                            else
                                []
                           )
                    )
                ]
            ]
        ]
    , Card.view [ Card.title (Ui.pick ctx "Godkjenning" "Approval"), Card.id "leave-approval" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ ApprovalFlow.view (personOf d)
                [ ApprovalFlow.id "leave-flow"
                , ApprovalFlow.viewer (Just ctx.user.employeeId)
                , ApprovalFlow.ariaLabel (Ui.pick ctx "Godkjenningstrinn" "Approval steps")
                , ApprovalFlow.settings ctx.settings
                ]
                (flowOf ctx d)
            , Text.muted (C.flowLabel lang d.flow)
            , Layout.stack [ Layout.gap 1 ] (List.concatMap (approverNotes ctx) d.steps)
            ]
        ]
    , Card.view [ Card.title (Ui.pick ctx "Kommentarer" "Comments") ]
        [ Thread.view ThreadMsg
            [ Thread.onSubmit PostComment
            , Thread.sending model.sending
            , Thread.errorMaybe model.commentError
            , Thread.maxLength 2000
            , Thread.settings ctx.settings
            ]
            { label = Ui.pick ctx "Kommentarer til søknaden" "Comments on the request"
            , ids = Ids.int
            , comments = Remote.Loaded (List.map (\c -> Thread.comment { id = c.id, author = c.authorName, body = c.body, at = c.createdAt }) d.comments)
            }
            model.thread
        , if d.questionAsked then
            Text.muted (Ui.pick ctx "Et spørsmål er stilt. Søknaden venter fortsatt." "A question has been asked. The request is still pending.")

          else
            Html.text ""
        ]
    , Card.view [ Card.title (Ui.pick ctx "Historikk" "Trail") ]
        [ AuditLog.view [ AuditLog.id "leave-trail", AuditLog.settings ctx.settings ]
            { label = Ui.pick ctx "Historikk for søknaden" "Trail of the request"
            , ids = Ids.int
            , entries =
                Remote.Loaded
                    (List.indexedMap
                        (\i t -> AuditLog.entry { id = i, actor = t.userName, action = C.trailAction lang t.action, at = t.at } |> AuditLog.withDetail t.summary)
                        d.trail
                    )
            }
        ]
    ]


{-| What the viewer may do: the machine offers cancel when the server says so, and a
decision when the viewer can decide. Without an enabled event the buttons stay disabled
with the reason.
-}
allowOnly : Detail -> Machine.Machine String Event -> Machine.Machine String Event
allowOnly d m =
    { m
        | transitions =
            List.filter
                (\t ->
                    case t.event of
                        CancelRequest ->
                            d.request.canCancel || d.request.canShorten

                        _ ->
                            d.canDecide
                )
                m.transitions
    }


halves : Context -> Leave.Request -> String
halves ctx r =
    case ( r.halfStart, r.halfEnd ) of
        ( True, True ) ->
            " (" ++ Ui.pick ctx "halv dag først og sist" "half days at both ends" ++ ")"

        ( True, False ) ->
            " (" ++ Ui.pick ctx "halv første dag" "half first day" ++ ")"

        ( False, True ) ->
            " (" ++ Ui.pick ctx "halv siste dag" "half last day" ++ ")"

        _ ->
            ""


personOf : Detail -> Int -> Avatar.Entry
personOf d id =
    Avatar.entry (Dict.get id (names d) |> Maybe.withDefault "?")


names : Detail -> Dict Int String
names d =
    d.steps |> List.concatMap .approvers |> List.map (\a -> ( a.employeeId, a.name )) |> Dict.fromList


{-| The server's steps as an `ApprovalFlow`. A step without a named approver cannot be
drawn (the flow needs one) and is listed in the note under it.
-}
flowOf : Context -> Detail -> ApprovalFlow.Flow Int
flowOf ctx d =
    ApprovalFlow.flow (List.filterMap (stepOf ctx) d.steps)


stepOf : Context -> Step -> Maybe (ApprovalFlow.Step Int)
stepOf ctx s =
    case List.map decided s.approvers of
        first :: rest ->
            ApprovalFlow.step (C.stepLabel (Ui.lang ctx) s.label)
                (if s.quorum == "all" then
                    ApprovalFlow.all

                 else
                    ApprovalFlow.any
                )
                first
                rest
                |> withDue s.due
                |> Just

        [] ->
            Nothing


withDue : String -> ApprovalFlow.Step Int -> ApprovalFlow.Step Int
withDue due step =
    case Date.fromIso due of
        Just day ->
            ApprovalFlow.withDue (Date.toPosix Time.utc day) step

        Nothing ->
            step


decided : Approver -> ApprovalFlow.Approver Int
decided a =
    ApprovalFlow.approver a.employeeId
        (case a.decision of
            "approved" ->
                ApprovalFlow.approved { at = a.decidedAt, comment = nonEmpty a.comment }

            "rejected" ->
                ApprovalFlow.rejected { at = a.decidedAt, comment = nonEmpty a.comment }

            _ ->
                ApprovalFlow.pending
        )


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.trim text == "" then
        Nothing

    else
        Just text


{-| Lines under the flow: who acts for whom, who was added, who decided as HR, and a
step nobody is named for.
-}
approverNotes : Context -> Step -> List (Html msg)
approverNotes ctx s =
    let
        lang =
            Ui.lang ctx

        label =
            C.stepLabel lang s.label

        note a =
            case C.approverRole lang a of
                "" ->
                    []

                text ->
                    [ Text.muted (label ++ ": " ++ a.name ++ ", " ++ text) ]
    in
    List.concatMap note s.approvers
        ++ (if List.isEmpty s.approvers then
                [ Text.muted (label ++ ": " ++ Ui.pick ctx "ingen navngitt godkjenner, HR kan avgjøre." "no named approver, HR may decide.") ]

            else
                []
           )



-- Dialogs


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        r =
            Remote.toMaybe model.detail |> Maybe.map .request

        lang =
            Ui.lang ctx

        consequence =
            case r of
                Just req ->
                    if req.status == "approved" then
                        [ C.amount lang req.amountC ++ Ui.pick ctx " kommer tilbake på saldoen." " come back to the balance." ]

                    else
                        [ Ui.pick ctx "Søknaden trekkes tilbake." "The request is withdrawn." ]

                Nothing ->
                    []
    in
    [ ConfirmDialog.view CancelDialogMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (Ui.pick ctx "Er du sikker på at du vil kansellere denne søknaden?" "Do you want to cancel this request?")
        , ConfirmDialog.consequences consequence
        , ConfirmDialog.confirmLabel (Ui.pick ctx "Ja, kanseller" "Yes, cancel it")
        , ConfirmDialog.onConfirm ConfirmCancel
        , ConfirmDialog.onCancel CloseCancel
        , ConfirmDialog.settings ctx.settings
        ]
        model.cancelDialog
        (Ui.pick ctx "Kanseller søknaden?" "Cancel the request?")
    , ConfirmDialog.view RejectDialogMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.body
            [ TextArea.view
                [ TextArea.label (Ui.pick ctx "Begrunnelse" "Reason")
                , TextArea.id "reject-reason"
                , TextArea.value model.rejectText
                , TextArea.onInput RejectText
                , TextArea.rows 3
                , TextArea.required
                , TextArea.settings ctx.settings
                ]
            ]
        , ConfirmDialog.confirmLabel (Ui.pick ctx "Avslå" "Reject")
        , ConfirmDialog.confirmDisabled (String.trim model.rejectText == "")
        , ConfirmDialog.onConfirm ConfirmReject
        , ConfirmDialog.onCancel CloseReject
        , ConfirmDialog.settings ctx.settings
        ]
        model.rejectDialog
        (Ui.pick ctx "Avslå søknaden?" "Reject the request?")
    ]
