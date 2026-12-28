module Page.LeaveRequest exposing (Model, Msg, init, overlays, subscriptions, update, view)

{-| One leave request (screen 14): the facts, the approval flow with its steps and
approvers (a deputy, an escalated or an overriding approver says so), the status as a
state machine whose enabled events are what the viewer may do now, the comment thread and
the trail.

  - Approve, reject and cancel are events of the machine; rejecting asks for a reason in a
    dialog, cancelling says how many days come back.
  - "Undo my decision" is shown while the server says it may still be taken back.
  - The step labels arrive from the server in English; `Copy.Leave.stepLabel` translates them.

-}

import Api
import Api.Document
import Api.Leave as Leave exposing (Detail)
import Context exposing (Context)
import Copy.Leave as C
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.AuditLog as AuditLog
import Klar.Button as Button
import Klar.Card as Card
import Klar.CommentThread as Thread
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.StateMachine as Machine
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Page.DocumentDialogs as Dialogs
import Page.SickSpell as SickSpell
import Route
import Ui
import Ui.Document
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


{-| `asked` is the event the page showed when a dialog was opened: "try again" in the open dialog is the same
write, whatever the page has read since.
-}
type alias Model =
    { id : Int
    , detail : Remote Detail
    , thread : Thread.State
    , sending : Bool
    , commentError : Maybe String
    , cancelDialog : ConfirmDialog.State
    , rejectDialog : ConfirmDialog.State
    , rejectText : String
    , asked : Int
    , busy : Bool
    , notice : Maybe String
    , keys : KlarApi.Keys
    , documents : Dialogs.Model
    , spell : SickSpell.Model
    }


type Msg
    = GotDetail (Result Remote.Problem Detail)
    | ThreadMsg Thread.Msg
    | PostComment (Thread.Submission Int)
    | Commented (Thread.Submission Int) (KlarApi.Reply ())
    | Happened Event
    | CancelDialogMsg ConfirmDialog.Msg
    | RejectDialogMsg ConfirmDialog.Msg
    | ConfirmCancel
    | CloseCancel
    | ConfirmReject
    | CloseReject
    | RejectText String
    | Revoke
    | Wrote Done (KlarApi.Reply ())
    | Reload
    | DismissNotice
    | NoOp
    | AttachCertificate Int
    | Download Int
    | DocumentsMsg Dialogs.Msg
    | SpellMsg SickSpell.Msg


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id
      , detail = Remote.Loading
      , thread = Thread.init "leave-comments"
      , sending = False
      , commentError = Nothing
      , cancelDialog = ConfirmDialog.init "cancel-leave-dialog"
      , rejectDialog = ConfirmDialog.init "reject-leave-dialog" |> ConfirmDialog.setInitialFocus [ "reject-reason" ]
      , rejectText = ""
      , asked = 0
      , busy = False
      , notice = Nothing
      , keys = Context.keys ctx "leave-request"
      , documents = Dialogs.init ctx
      , spell = SickSpell.init ctx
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
            ( { model | detail = Remote.settle model.detail result, busy = False }, Cmd.none, Ui.expired result )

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

                ( keys, cmd ) =
                    Api.write (Ui.lang ctx)
                        { method = "POST", url = path model.id ++ "/comments", body = Just payload }
                        (D.succeed ())
                        (Commented submission)
                        model.keys
            in
            ( { model | sending = True, commentError = Nothing, keys = keys }, cmd, False )

        Commented submission reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok () ->
                    ( { model | sending = False, keys = keys, thread = Thread.acknowledge submission model.thread }, load ctx model.id, False )

                Err failure ->
                    ( { model | sending = False, keys = keys, commentError = Just (Ui.explain (Ui.lang ctx) failure) }, Cmd.none, Ui.expired result )

        Happened event ->
            case event of
                Approve ->
                    write ctx Approved "/decision" (eventOf model) [ ( "approve", E.bool True ), ( "comment", E.string "" ) ] model

                Reject ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.open (openerId ctx model Reject) model.rejectDialog
                    in
                    ( { model | rejectDialog = dialog, rejectText = "", asked = eventOf model }, Cmd.map RejectDialogMsg cmd, False )

                CancelRequest ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.open (openerId ctx model CancelRequest) model.cancelDialog
                    in
                    ( { model | cancelDialog = dialog, asked = eventOf model }, Cmd.map CancelDialogMsg cmd, False )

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
            write ctx Cancelled "/cancel" model.asked [] { model | cancelDialog = ConfirmDialog.setBusy model.cancelDialog }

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
            write ctx Rejected "/decision" model.asked [ ( "approve", E.bool False ), ( "comment", E.string (String.trim model.rejectText) ) ] { model | rejectDialog = ConfirmDialog.setBusy model.rejectDialog }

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
            write ctx Revoked "/decision/revoke" (eventOf model) [] model

        Wrote done reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                dialogs =
                    case result of
                        Ok () ->
                            closeDialogs { model | keys = keys }

                        Err failure ->
                            case done of
                                Cancelled ->
                                    ( { model | keys = keys, cancelDialog = ConfirmDialog.setFailed failure model.cancelDialog }, Cmd.none )

                                Rejected ->
                                    ( { model | keys = keys, rejectDialog = ConfirmDialog.setFailed failure model.rejectDialog }, Cmd.none )

                                _ ->
                                    ( { model | keys = keys, busy = False, notice = Just (Ui.explain (Ui.lang ctx) failure) }, Cmd.none )
            in
            case result of
                Ok () ->
                    -- the button that was pressed goes with the state it changed
                    ( Tuple.first dialogs, Cmd.batch [ Tuple.second dialogs, load ctx model.id, Klar.focus "leave-status" NoOp ], False )

                Err _ ->
                    -- it may have gone through, or somebody else was first: the request as it is now
                    if Ui.expired result then
                        ( Tuple.first dialogs, Tuple.second dialogs, True )

                    else
                        ( Tuple.first dialogs, Cmd.batch [ Tuple.second dialogs, load ctx model.id ], False )

        Reload ->
            ( { model | detail = Remote.Loading }, load ctx model.id, False )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )

        NoOp ->
            ( model, Cmd.none, False )

        AttachCertificate employeeId ->
            let
                ( documents, cmd ) =
                    Dialogs.openUpload ctx "attach-certificate" { employee = Just employeeId, leave = Just model.id } model.documents
            in
            ( { model | documents = documents }, Cmd.map DocumentsMsg cmd, False )

        Download id ->
            ( model, Api.download (Api.Document.contentPath id), False )

        SpellMsg inner ->
            let
                ( spell, cmd, out ) =
                    SickSpell.update ctx inner model.spell

                next =
                    { model | spell = spell }
            in
            case out of
                SickSpell.Changed ->
                    ( { next | detail = Remote.refresh model.detail }, Cmd.batch [ Cmd.map SpellMsg cmd, load ctx model.id ], False )

                SickSpell.Expired ->
                    ( next, Cmd.map SpellMsg cmd, True )

                SickSpell.Stay ->
                    ( next, Cmd.map SpellMsg cmd, False )

        DocumentsMsg inner ->
            let
                ( documents, cmd, out ) =
                    Dialogs.update ctx inner model.documents

                next =
                    { model | documents = documents }
            in
            case out of
                Dialogs.Changed _ ->
                    ( { next | detail = Remote.refresh model.detail }, Cmd.batch [ Cmd.map DocumentsMsg cmd, load ctx model.id ], False )

                Dialogs.Expired ->
                    ( next, Cmd.map DocumentsMsg cmd, True )

                Dialogs.Stay ->
                    ( next, Cmd.map DocumentsMsg cmd, False )


{-| The progress of a certificate that is sent.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.map DocumentsMsg (Dialogs.subscriptions model.documents)


closeDialogs : Model -> ( Model, Cmd Msg )
closeDialogs model =
    let
        ( cancelDialog, c1 ) =
            ConfirmDialog.close model.cancelDialog

        ( rejectDialog, c2 ) =
            ConfirmDialog.close model.rejectDialog
    in
    ( { model | cancelDialog = cancelDialog, rejectDialog = rejectDialog, busy = True }, Cmd.batch [ Cmd.map CancelDialogMsg c1, Cmd.map RejectDialogMsg c2 ] )


{-| The newest thing that happened to the request, as the page shows it.
-}
eventOf : Model -> Int
eventOf model =
    Remote.toMaybe model.detail |> Maybe.map .event |> Maybe.withDefault 0


{-| A step of the request. The event says what the person saw when they chose it, so the same step after
the request was set back is another write than the one before.
-}
write : Context -> Done -> String -> Int -> List ( String, E.Value ) -> Model -> ( Model, Cmd Msg, Bool )
write ctx done suffix event answer model =
    let
        ( keys, cmd ) =
            Api.write (Ui.lang ctx)
                { method = "POST", url = path model.id ++ suffix, body = Just (E.object (answer ++ [ ( "event", E.int event ) ])) }
                (D.succeed ())
                (Wrote done)
                model.keys
    in
    ( { model | keys = keys, busy = True }, cmd, False )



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
        , { from = "pending", to = "cancelled", event = CancelRequest, label = tr "Trekk tilbake søknaden" "Cancel the request" }
        , { from = "approved", to = "cancelled", event = CancelRequest, label = tr "Trekk tilbake søknaden" "Cancel the request" }
        ]
    , current = d.request.status
    }


openerId : Context -> Model -> Event -> String
openerId ctx model event =
    Remote.toMaybe model.detail
        |> Maybe.map
            (\d ->
                if event == CancelRequest && d.request.canShorten then
                    "shorten-leave"

                else
                    Machine.eventId "leave-status" event (machine ctx d |> allowOnly d)
            )
        |> Maybe.withDefault "leave-status"



-- View


{-| Back to where the request belongs: one's own under My time off, another person's under Leave requests.
-}
backLink : Context -> Model -> PageHeader.Attribute msg
backLink ctx model =
    if Remote.toMaybe model.detail |> Maybe.map (\d -> d.request.employeeId /= ctx.user.employeeId) |> Maybe.withDefault False then
        PageHeader.backLink { href = Route.href Route.LeaveRequests, label = Ui.pick ctx "Fraværssøknader" "Leave requests" }

    else
        PageHeader.backLink { href = Route.href Route.Leave, label = Ui.pick ctx "Mitt fravær" "My time off" }


view : Context -> Model -> Html Msg
view ctx model =
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title (Ui.pick ctx "Fraværssøknad" "Leave request")
            , PageHeader.subtitle (Remote.toMaybe model.detail |> Maybe.map (\d -> d.request.employeeName ++ ", " ++ C.kindName (Ui.lang ctx) d.request.code) |> Maybe.withDefault "")
            , PageHeader.badges (Remote.toMaybe model.detail |> Maybe.map (\d -> [ Ui.Leave.statusBadge ctx d.request.status ]) |> Maybe.withDefault [])
            , backLink ctx model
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
    in
    [ Layout.grid [ Layout.minColumn 420, Layout.gap 6 ]
        [ Card.view [ Card.title (Ui.pick ctx "Fakta" "Facts") ]
            [ Ui.Leave.facts ctx r ]
        , Card.view [ Card.title (Ui.pick ctx "Status" "Status"), Card.id "leave-status-card" ]
            [ Layout.stack [ Layout.gap 4 ]
                [ Machine.view
                    [ Machine.id "leave-status"
                    , Machine.settings ctx.settings
                    , Machine.onTransition Happened
                    ]
                    (machine ctx d |> allowOnly d)
                , Layout.row [ Layout.gap 3 ]
                    ((if r.canEdit then
                        [ Button.view [ Button.secondary, Button.id "edit-leave", Button.icon Icon.edit, Button.href (Link.internal (Route.href (Route.LeaveEdit r.id))), Button.settings ctx.settings ] (Ui.pick ctx "Endre" "Change") ]

                      else
                        []
                     )
                        ++ (if r.canShorten then
                                -- not an event of the machine: shortened leave stays approved
                                [ Button.view [ Button.secondary, Button.id "shorten-leave", Button.icon Icon.calendar, Button.onClick (Happened CancelRequest), Button.settings ctx.settings ] (Ui.pick ctx "Kort ned" "Shorten") ]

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
    , d.spell |> Maybe.map (SickSpell.card ctx model.spell d.event r >> Html.map SpellMsg) |> Maybe.withDefault (Html.text "")
    , d.certificate |> Maybe.map (certificateCard ctx r) |> Maybe.withDefault (Html.text "")
    , Card.view [ Card.title (Ui.pick ctx "Godkjenning" "Approval"), Card.id "leave-approval" ]
        [ Ui.Leave.approval ctx d ]
    , Card.view [ Card.title (Ui.pick ctx "Kommentarer" "Comments") ]
        [ Thread.view ThreadMsg
            (if d.canComment then
                [ Thread.onSubmit PostComment
                , Thread.sending model.sending
                , Thread.errorMaybe model.commentError
                , Thread.maxLength 2000
                , Thread.settings ctx.settings
                ]

             else
                [ Thread.settings ctx.settings ]
            )
            { label = Ui.pick ctx "Kommentarer til søknaden" "Comments on the request"
            , ids = Ids.int
            , comments = Remote.Loaded (List.map (\c -> Thread.comment { id = c.id, author = c.authorName, body = c.body, at = c.createdAt }) d.comments)
            }
            model.thread
        , if d.questionAsked then
            Ui.Leave.questionNote ctx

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


{-| The medical certificate of a sick leave, for the person and for HR.
-}
certificateCard : Context -> Leave.Request -> Api.Document.Certificate -> Html Msg
certificateCard ctx r certificate =
    let
        t =
            Ui.pick ctx
    in
    Card.view [ Card.title (t "Sykmelding" "Medical certificate"), Card.id "leave-certificate" ]
        [ Layout.stack [ Layout.gap 3 ]
            ((if r.needsCertificate then
                [ Text.paragraph (t "Fraværet er lengre enn egenmeldingen dekker. Legg ved sykmeldingen." "The absence is longer than self-certification covers. Attach the certificate.") ]

              else if List.isEmpty certificate.items then
                [ Text.muted (t "Egenmelding: ingen sykmelding trengs." "Self-certified: no certificate is needed.") ]

              else
                [ ListItem.list [ ListItem.ariaLabel (t "Sykmelding" "Medical certificate"), ListItem.undivided ]
                    (List.map
                        (\document ->
                            ListItem.view
                                [ ListItem.icon Icon.file
                                , ListItem.secondary (Ui.Document.details ctx document)
                                , ListItem.trailing [ Button.iconOnly [ Button.secondary, Button.small, Button.id ("download-document-" ++ String.fromInt document.id), Button.onClick (Download document.id), Button.settings ctx.settings ] Icon.download (t "Last ned " "Download " ++ document.title) ]
                                ]
                                document.title
                        )
                        certificate.items
                    )
                ]
             )
                ++ (if certificate.canAttach then
                        [ Layout.row [] [ Button.view [ Button.primary, Button.id "attach-certificate", Button.icon Icon.upload, Button.onClick (AttachCertificate r.employeeId), Button.settings ctx.settings ] (t "Legg ved sykmelding" "Attach certificate") ] ]

                    else
                        []
                   )
            )
        ]


{-| What the viewer may do: the machine offers cancel when the server says so, and a
decision when the viewer can decide. An event that is not theirs is not drawn.
-}
allowOnly : Detail -> Machine.Machine String Event -> Machine.Machine String Event
allowOnly d m =
    { m
        | transitions =
            List.filter
                (\t ->
                    case t.event of
                        CancelRequest ->
                            d.request.canCancel && not d.request.canShorten

                        _ ->
                            d.canDecide
                )
                m.transitions
    }



-- Dialogs


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        r =
            Remote.toMaybe model.detail |> Maybe.map .request

        lang =
            Ui.lang ctx

        shortens =
            r |> Maybe.map .canShorten |> Maybe.withDefault False

        consequence =
            case r of
                Just req ->
                    if req.canShorten then
                        [ Ui.pick ctx "Fraværet slutter i går. Dagene fra og med i dag kommer tilbake på saldoen." "The leave ends yesterday. The days from today on come back to the balance." ]

                    else if req.status == "approved" then
                        [ C.amount lang req.amountC ++ Ui.pick ctx " kommer tilbake på saldoen." " come back to the balance." ]

                    else
                        [ Ui.pick ctx "Søknaden trekkes tilbake." "The request is withdrawn." ]

                Nothing ->
                    []
    in
    [ ConfirmDialog.view CancelDialogMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message
            (if shortens then
                Ui.pick ctx "Vil du korte ned dette fraværet?" "Do you want to shorten this leave?"

             else
                Ui.pick ctx "Er du sikker på at du vil trekke tilbake denne søknaden?" "Do you want to cancel this request?"
            )
        , ConfirmDialog.consequences consequence
        , ConfirmDialog.confirmLabel
            (if shortens then
                Ui.pick ctx "Ja, kort ned" "Yes, shorten it"

             else
                Ui.pick ctx "Ja, trekk tilbake" "Yes, cancel it"
            )
        , ConfirmDialog.onConfirm ConfirmCancel
        , ConfirmDialog.onCancel CloseCancel
        , ConfirmDialog.settings ctx.settings
        ]
        model.cancelDialog
        (if shortens then
            Ui.pick ctx "Korte ned fraværet?" "Shorten the leave?"

         else
            Ui.pick ctx "Trekk tilbake søknaden?" "Cancel the request?"
        )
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
        ++ Klar.Overlay.map SpellMsg (SickSpell.overlay ctx model.id model.spell)
        :: List.map (Klar.Overlay.map DocumentsMsg) (Dialogs.overlays ctx model.documents)
