module Page.Inbox exposing (Model, Msg, init, overlays, update, view)

{-| The Inbox (screen 3): what waits for the signed-in person, one request at a time in a
`WorkQueue`. On the selected line `a` approves, `x` rejects (a reason is required), `u`
takes the last decision back and `e` opens the request; the next line is selected after a
decision, and the toast that follows has an Undo. The keys work only while the queue has
focus and are listed under it.
-}

import Api exposing (Failure)
import Api.Leave as Leave exposing (InboxItem)
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy.Leave as C
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Shortcut as Shortcut
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.Toast as Toast
import Klar.WorkQueue as WorkQueue
import Route
import Ui


type alias Model =
    { items : Remote (List InboxItem)
    , total : Int
    , queue : WorkQueue.State
    , rejectDialog : ConfirmDialog.State
    , rejectText : String
    , rejectId : Maybe Int
    , toasts : Toast.State Msg
    , busy : Bool
    , notice : Maybe String
    , lastDecided : Maybe Int
    , selectNext : Maybe Int
    , writes : Api.Writes
    }


type Msg
    = GotInbox (Result Failure ( List InboxItem, Int ))
    | QueueMsg WorkQueue.Msg
    | Approve Int
    | OpenReject Int
    | RejectDialogMsg ConfirmDialog.Msg
    | RejectText String
    | ConfirmReject
    | CloseReject
    | UndoLast
    | Wrote Kind Int (Result Failure ())
    | OpenRequest Int
    | ToastMsg Toast.Msg
    | Reload
    | DismissNotice


type Kind
    = Approved
    | Rejected
    | Undone


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { items = Remote.Loading
      , total = 0
      , queue = WorkQueue.init "inbox-queue"
      , rejectDialog = ConfirmDialog.init "inbox-reject-dialog"
      , rejectText = ""
      , rejectId = Nothing
      , toasts = Toast.init "inbox-toasts"
      , busy = False
      , notice = Nothing
      , lastDecided = Nothing
      , selectNext = Nothing
      , writes = Api.noWrites
      }
    , load ctx
    )


load : Context -> Cmd Msg
load ctx =
    Api.get (Ui.lang ctx) "/api/inbox?pageSize=100" Leave.inboxDecoder GotInbox


path : Int -> String -> String
path id suffix =
    "/api/leave/requests/" ++ String.fromInt id ++ suffix



-- Update


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotInbox result ->
            case result of
                Ok ( items, total ) ->
                    let
                        loaded =
                            { model | items = Remote.Loaded items, total = total, busy = False }

                        wanted =
                            case model.selectNext of
                                Just id ->
                                    Just id

                                Nothing ->
                                    WorkQueue.selected Ids.int model.queue

                        target =
                            case List.filter (\i -> Just i.id == wanted) items of
                                found :: _ ->
                                    Just found.id

                                [] ->
                                    List.head items |> Maybe.map .id
                    in
                    ( { loaded | selectNext = Nothing, queue = WorkQueue.setSelected Ids.int target model.queue }
                    , Cmd.none
                    , [ InboxChanged total ]
                    )

                Err failure ->
                    ( { model | items = Ui.settle model.items (Err failure), busy = False }, Cmd.none, endOf result )

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue
            in
            ( { model | queue = queue }, Cmd.map QueueMsg cmd, [] )

        Approve id ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                write ctx Approved id "/decision" (E.object [ ( "approve", E.bool True ), ( "comment", E.string "" ) ]) model

        OpenReject id ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "inbox-reject" model.rejectDialog
            in
            ( { model | rejectDialog = dialog, rejectText = "", rejectId = Just id }, Cmd.map RejectDialogMsg cmd, [] )

        RejectDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.rejectDialog
            in
            ( { model | rejectDialog = dialog }, Cmd.map RejectDialogMsg cmd, [] )

        RejectText text ->
            ( { model | rejectText = text }, Cmd.none, [] )

        ConfirmReject ->
            case model.rejectId of
                Just id ->
                    write ctx Rejected id "/decision" (E.object [ ( "approve", E.bool False ), ( "comment", E.string (String.trim model.rejectText) ) ]) { model | rejectDialog = ConfirmDialog.setBusy model.rejectDialog }

                Nothing ->
                    ( model, Cmd.none, [] )

        CloseReject ->
            if ConfirmDialog.isBusy model.rejectDialog then
                ( model, Cmd.none, [] )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.rejectDialog
                in
                ( { model | rejectDialog = dialog }, Cmd.map RejectDialogMsg cmd, [] )

        UndoLast ->
            case model.lastDecided of
                Just id ->
                    write ctx Undone id "/decision/revoke" (E.object []) { model | lastDecided = Nothing, selectNext = Just id }

                Nothing ->
                    ( model, Cmd.none, [] )

        Wrote kind id result ->
            let
                writes =
                    Api.settleWrite result model.writes
            in
            case result of
                Ok () ->
                    let
                        ( dialog, dialogCmd ) =
                            ConfirmDialog.close model.rejectDialog

                        ( toasts, toastCmd ) =
                            toast ctx kind id model.toasts
                    in
                    ( { model | writes = writes, rejectDialog = dialog, toasts = toasts, lastDecided = lastOf kind id, notice = Nothing }
                    , Cmd.batch [ Cmd.map RejectDialogMsg dialogCmd, Cmd.map ToastMsg toastCmd, load ctx ]
                    , []
                    )

                Err failure ->
                    ( { model
                        | writes = writes
                        , busy = False
                        , selectNext = Nothing
                        , rejectDialog =
                            if kind == Rejected then
                                ConfirmDialog.setFailed (Api.toProblem failure) model.rejectDialog

                            else
                                model.rejectDialog
                        , notice =
                            if kind == Rejected then
                                Nothing

                            else
                                Just failure.message
                      }
                    , Cmd.none
                    , endOf result
                    )

        OpenRequest id ->
            ( model, Nav.pushUrl ctx.key (Route.href (Route.LeaveRequest id)), [] )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd, [] )

        Reload ->
            ( { model | items = Remote.Loading }, load ctx, [] )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, [] )


endOf : Result Failure a -> List Out
endOf result =
    if Ui.expired result then
        [ SessionEnded ]

    else
        []


lastOf : Kind -> Int -> Maybe Int
lastOf kind id =
    if kind == Undone then
        Nothing

    else
        Just id


toast : Context -> Kind -> Int -> Toast.State Msg -> ( Toast.State Msg, Cmd Toast.Msg )
toast ctx kind _ toasts =
    case kind of
        Approved ->
            Toast.push
                [ Toast.tone Theme.Success
                , Toast.message (Ui.pick ctx "Godkjent." "Approved.")
                , Toast.action (Ui.pick ctx "Angre" "Undo") UndoLast
                , Toast.settings ctx.settings
                ]
                toasts

        Rejected ->
            Toast.push [ Toast.tone Theme.Info, Toast.message (Ui.pick ctx "Avslått." "Rejected."), Toast.settings ctx.settings ] toasts

        Undone ->
            Toast.push [ Toast.tone Theme.Info, Toast.message (Ui.pick ctx "Avgjørelsen er trukket tilbake." "Decision undone."), Toast.settings ctx.settings ] toasts


{-| The decision is sent now and the line after the decided one is selected when the
refreshed queue comes.
-}
write : Context -> Kind -> Int -> String -> E.Value -> Model -> ( Model, Cmd Msg, List Out )
write ctx kind id suffix payload model =
    let
        ( key, writes ) =
            Api.keyFor ctx.keySeed (suffix ++ String.fromInt id) payload model.writes

        next =
            if kind == Undone then
                Just id

            else
                nextAfter id (Remote.toMaybe model.items |> Maybe.withDefault [])
    in
    ( { model | writes = writes, busy = True, selectNext = next }
    , Api.send (Ui.lang ctx) "POST" (path id suffix) key payload (D.succeed ()) (Wrote kind id)
    , []
    )


nextAfter : Int -> List InboxItem -> Maybe Int
nextAfter id items =
    let
        ids =
            List.map .id items

        after =
            ids |> List.drop 1 |> List.map2 Tuple.pair ids |> List.filter (\( here, _ ) -> here == id) |> List.head |> Maybe.map Tuple.second
    in
    case after of
        Just next ->
            Just next

        Nothing ->
            ids |> List.filter (\i -> i /= id) |> List.reverse |> List.head



-- View


view : Context -> Model -> Html Msg
view ctx model =
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title (Ui.pick ctx "Innboks" "Inbox")
            , PageHeader.subtitle (String.fromInt model.total ++ Ui.pick ctx " venter på deg" " waiting for you")
            ]
            :: (case model.notice of
                    Just text ->
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] text ]

                    Nothing ->
                        []
               )
            ++ [ queueView ctx model ]
        )


queueView : Context -> Model -> Html Msg
queueView ctx model =
    let
        lang =
            Ui.lang ctx
    in
    WorkQueue.view QueueMsg
        [ WorkQueue.settings ctx.settings
        , WorkQueue.onRetry Reload
        , WorkQueue.totalCount model.total
        , WorkQueue.meta (\i -> [ { text = C.amount lang i.request.amountC, tone = Nothing } ])
        , WorkQueue.onKey
            [ { keys = Shortcut.char 'a', label = Ui.pick ctx "Godkjenn" "Approve", onPress = Approve }
            , { keys = Shortcut.char 'x', label = Ui.pick ctx "Avslå" "Reject", onPress = OpenReject }
            , { keys = Shortcut.char 'u', label = Ui.pick ctx "Angre siste avgjørelse" "Undo my last decision", onPress = \_ -> UndoLast }
            , { keys = Shortcut.char 'e', label = Ui.pick ctx "Åpne søknaden" "Open the request", onPress = OpenRequest }
            ]
        ]
        { label = Ui.pick ctx "Søknader som venter" "Requests waiting"
        , items = model.items
        , ids = Ids.int
        , id = .id
        , title = \i -> i.request.employeeName ++ ": " ++ C.kindName lang i.request.code
        , summary = summary ctx
        , detail = detail ctx model
        }
        model.queue


summary : Context -> InboxItem -> String
summary ctx i =
    (if i.questionAsked then
        Ui.pick ctx "Spørsmål stilt. " "Question asked. "

     else
        ""
    )
        ++ C.dateRange (Ui.lang ctx) i.request.startDate i.request.endDate


detail : Context -> Model -> InboxItem -> Html Msg
detail ctx model i =
    let
        lang =
            Ui.lang ctx

        r =
            i.request

        item label value =
            if value == "" then
                []

            else
                [ DescriptionList.text label value ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
            (item (Ui.pick ctx "Person" "Person") r.employeeName
                ++ item (Ui.pick ctx "Avdeling" "Department") r.departmentName
                ++ item (Ui.pick ctx "Type" "Type") (C.kindName lang r.code)
                ++ item (Ui.pick ctx "Periode" "Period") (C.dateRange lang r.startDate r.endDate)
                ++ item (Ui.pick ctx "Dager" "Days") (C.amount lang r.amountC)
                ++ item (Ui.pick ctx "Begrunnelse" "Reason") r.reason
            )
        , if i.questionAsked then
            Text.muted (Ui.pick ctx "Et spørsmål er stilt. Søknaden venter fortsatt." "A question has been asked. The request is still pending.")

          else
            Html.text ""
        , Layout.row [ Layout.gap 3 ]
            [ Button.view [ Button.primary, Button.id "inbox-approve", Button.icon Icon.check, Button.loading model.busy, Button.onClick (Approve i.id), Button.settings ctx.settings ] (Ui.pick ctx "Godkjenn" "Approve")
            , Button.view [ Button.secondary, Button.id "inbox-reject", Button.onClick (OpenReject i.id), Button.settings ctx.settings ] (Ui.pick ctx "Avslå" "Reject")
            , Button.view [ Button.ghost, Button.id "inbox-open", Button.href (Link.internal (Route.href (Route.LeaveRequest i.id))), Button.settings ctx.settings ] (Ui.pick ctx "Åpne" "Open")
            ]
        ]



-- Dialogs


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ ConfirmDialog.view RejectDialogMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.body
            [ TextArea.view
                [ TextArea.label (Ui.pick ctx "Begrunnelse" "Reason")
                , TextArea.id "inbox-reject-reason"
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
    , Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts
    ]
