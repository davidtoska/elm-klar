module Page.Bill exposing (Model, Msg, init, overlays, update, view)

{-| One bill (screen 36): the facts, its lines, the approval as an `ApprovalFlow` (one step, or two
at or above the company's threshold), its payments and its history. The buttons are the steps of
its life: Edit, Submit and Void for the person who enters bills, Approve and Reject (with a reason)
for whoever the waiting step belongs to, Register payment, and Reverse. A person who may approve
bills but not this one sees Approve with the reason it is not theirs; the server refuses it too.
-}

import Api
import Api.Bills exposing (Bill)
import Copy
import Copy.Bills as B
import Copy.Customers as Words
import Copy.PaymentRuns as P
import Html exposing (Html)
import Html.Attributes as Attributes
import Json.Encode as Encode
import Klar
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
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ledger.Actions as Actions
import Page.BillPay as BillPay
import Route
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , bill : Remote Bill
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    , failure : Maybe String

    -- a step was just taken here: the page says so, and the notice has the focus, as the button
    -- that had it is gone
    , stepped : Bool
    , acting : Maybe String
    , table : Table.State Int
    , payments : Table.State Int
    , pay : BillPay.Model
    , dialog : ConfirmDialog.State
    , asking : Asking
    , text : String
    , fieldError : Maybe String
    }


{-| The two actions that ask why.
-}
type Asking
    = ToReject
    | ToReverse


type Msg
    = Got (Result Remote.Problem Bill)
    | NoOp
    | Reload
    | Act String
    | Done (KlarApi.Reply Bill)
    | TableMsg Table.Msg
    | PaymentsMsg Table.Msg
    | OpenPay
    | PayMsg BillPay.Msg
    | Ask Asking
    | TextChanged String
    | Confirm
    | Cancel
    | DialogMsg ConfirmDialog.Msg
    | Answered (KlarApi.Reply Bill)


init : String -> Int -> ( Model, Cmd Msg )
init seed id =
    ( { id = id
      , bill = Remote.NotAsked |> Remote.refresh
      , keys = KlarApi.keys (seed ++ "-bill")
      , openings = KlarApi.keys (seed ++ "-bill")
      , failure = Nothing
      , stepped = False
      , acting = Nothing
      , table = Table.init "bill-lines-table"
      , payments = Table.init "bill-payments-table"
      , pay = BillPay.init seed
      , dialog = ConfirmDialog.init "bill-dialog"
      , asking = ToReject
      , text = ""
      , fieldError = Nothing
      }
    , load id
    )


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/bills/" ++ String.fromInt id) Api.Bills.billDecoder Got


post : Settings -> Model -> String -> Encode.Value -> (KlarApi.Reply Bill -> Msg) -> ( KlarApi.Keys, Cmd Msg )
post settings model action body toMsg =
    Ui.write (Settings.locale settings)
        { method = "POST", url = "/api/bills/" ++ String.fromInt model.id ++ "/" ++ action, body = Just body }
        Api.Bills.billDecoder
        toMsg
        model.keys


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        Got result ->
            let
                ( bill, effect ) =
                    Ui.settle model.bill result
            in
            ( { model | bill = bill }, Cmd.none, effect )

        Reload ->
            ( { model | bill = Remote.refresh model.bill, failure = Nothing }, load model.id, NoEffect )

        Act action ->
            -- without a dialog a press is told from the one before by the bill as the person saw it: every step
            -- of the approval raises the revision, and the page reads the bill again after an answer that failed
            if model.acting /= Nothing then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( keys, cmd ) =
                        post settings model action (Encode.object [ ( "revision", Encode.int (Remote.toMaybe model.bill |> Maybe.map .revision |> Maybe.withDefault 0) ) ]) Done
                in
                ( { model | keys = keys, failure = Nothing, stepped = False, acting = Just action }, cmd, NoEffect )

        Done reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, acting = Nothing }
            in
            case result of
                Ok bill ->
                    ( { settled | bill = Remote.Loaded bill, stepped = True }, Klar.focus doneId NoOp, NoEffect )

                Err failure ->
                    -- somebody may have decided it meanwhile: show the bill as it is now
                    ( { settled | failure = Just (Api.explain (Settings.locale settings) failure), bill = Remote.refresh model.bill }, load model.id, Ui.unauthorized failure )

        NoOp ->
            ( model, Cmd.none, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        PaymentsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.payments
            in
            ( { model | payments = table }, Cmd.map PaymentsMsg cmd, NoEffect )

        OpenPay ->
            case Remote.toMaybe model.bill of
                Just bill ->
                    let
                        ( pay, cmd ) =
                            BillPay.open settings bill model.pay
                    in
                    ( { model | pay = pay, failure = Nothing }, Cmd.map PayMsg cmd, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        PayMsg inner ->
            let
                ( pay, cmd, outcome ) =
                    BillPay.update settings model.id inner model.pay
            in
            case outcome of
                BillPay.Paid bill ->
                    ( { model | pay = pay, bill = Remote.Loaded bill }, Cmd.map PayMsg cmd, NoEffect )

                BillPay.Lost ->
                    ( { model | pay = pay }, Cmd.map PayMsg cmd, Unauthorized )

                BillPay.Stay ->
                    ( { model | pay = pay }, Cmd.map PayMsg cmd, NoEffect )

        Ask asking ->
            let
                ( openings, keys ) =
                    KlarApi.newKeys model.openings

                ( dialog, cmd ) =
                    ConfirmDialog.open (buttonId asking) (ConfirmDialog.clearFailure model.dialog)
            in
            ( { model | dialog = dialog, asking = asking, keys = keys, openings = openings, text = "", fieldError = Nothing, failure = Nothing, stepped = False }, Cmd.map DialogMsg cmd, NoEffect )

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
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( action, field ) =
                        case model.asking of
                            ToReject ->
                                ( "reject", "comment" )

                            ToReverse ->
                                ( "reverse", "reason" )

                    ( keys, cmd ) =
                        post settings model action (Encode.object [ ( field, Encode.string model.text ) ]) Answered
                in
                ( { model | keys = keys, dialog = ConfirmDialog.setBusy model.dialog, fieldError = Nothing }, cmd, NoEffect )

        Answered reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok bill ->
                    let
                        ( closed, cmd, effect ) =
                            closeDialog { settled | bill = Remote.Loaded bill, stepped = True }
                    in
                    ( closed, Cmd.batch [ cmd, Klar.focus doneId NoOp ], effect )

                Err failure ->
                    ( { settled
                        | dialog = ConfirmDialog.setFailed failure model.dialog
                        , fieldError =
                            case Api.fieldMessage "comment" failure of
                                Just message ->
                                    Just message

                                Nothing ->
                                    Api.fieldMessage "reason" failure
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
    ( { model | dialog = dialog, fieldError = Nothing }, Cmd.map DialogMsg cmd, NoEffect )


doneId : String
doneId =
    "bill-done"


buttonId : Asking -> String
buttonId asking =
    case asking of
        ToReject ->
            "bill-reject"

        ToReverse ->
            "bill-reverse"



-- VIEW


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings

        number =
            Remote.toMaybe model.bill |> Maybe.map .number |> Maybe.withDefault ""

        ( verb, text ) =
            case model.asking of
                ToReject ->
                    ( B.reject locale, B.rejectText locale )

                ToReverse ->
                    ( B.reverse locale, B.reverseText locale )
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message text
        , ConfirmDialog.body
            [ TextInput.view
                [ TextInput.id "bill-reason"
                , TextInput.label (B.reason locale)
                , TextInput.required
                , TextInput.value model.text
                , TextInput.onInput TextChanged
                , TextInput.errorMaybe model.fieldError
                , TextInput.settings settings
                ]
            ]
        , ConfirmDialog.confirmLabel verb
        , ConfirmDialog.cancelLabel (Copy.cancel locale)
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel Cancel
        , ConfirmDialog.settings settings
        ]
        model.dialog
        (verb ++ " " ++ number)
    , Overlay.map PayMsg (BillPay.overlay settings (Remote.toMaybe model.bill) model.pay)
    ]


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    let
        locale =
            Settings.locale settings

        loaded =
            Remote.toMaybe model.bill
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.pageHeader settings
            { title = Maybe.map .number loaded |> Maybe.withDefault (B.bill locale)
            , subtitle = ""
            , back = Just ( Route.href Route.Bills, B.bills locale )
            , actions = Maybe.map (actions settings permissions model.acting) loaded |> Maybe.withDefault []
            , badges = Maybe.map (badges locale) loaded |> Maybe.withDefault []
            }
            :: (case model.failure of
                    Just message ->
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.id "bill-failure", Alert.settings settings ] message ]

                    Nothing ->
                        []
               )
            ++ (case ( model.stepped, loaded ) of
                    ( True, Just bill ) ->
                        [ Html.div [ Attributes.id doneId, Attributes.tabindex -1 ]
                            [ Alert.view [ Alert.tone Theme.Success, Alert.settings settings ] (B.stepDone locale bill) ]
                        ]

                    _ ->
                        []
               )
            ++ RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.bill
                (\b ->
                    [ facts settings b
                    , linesCard settings model.table b
                    , approvalCard settings b
                    , paymentsCard settings model.payments b
                    , Card.view [ Card.title (B.history locale), Card.headingLevel 2, Card.id "bill-history" ] [ Ui.trail settings (B.history locale) b.trail ]
                    ]
                )
        )


badges : Locale -> Bill -> List (Html msg)
badges locale b =
    Badge.status
        (case b.status of
            "approved" ->
                Theme.Info

            "paid" ->
                Theme.Success

            "submitted" ->
                Theme.Warning

            "rejected" ->
                Theme.Danger

            _ ->
                Theme.Neutral
        )
        (B.statusName locale b.status)
        :: (if b.overdue then
                [ Badge.status Theme.Danger (B.dueOverdue locale) ]

            else
                []
           )


actions : Settings -> List String -> Maybe String -> Bill -> List (Html Msg)
actions settings permissions acting bill =
    let
        locale =
            Settings.locale settings

        may permission available =
            if List.member permission permissions then
                available

            else
                Actions.Hidden

        when condition available =
            if condition then
                available

            else
                Actions.Hidden

        button id label icon primary msg =
            Actions.button settings { id = id, label = label, icon = icon, primary = primary, loading = acting == Just (String.dropLeft 5 id), onClick = Just msg, href = Nothing }

        editable =
            bill.status == "draft" || bill.status == "rejected"

        decide =
            when (bill.status == "submitted")
                (case bill.block of
                    "" ->
                        Actions.Available

                    "sameUser" ->
                        Actions.Unavailable (B.blockSameUser locale)

                    "alreadyDecided" ->
                        Actions.Unavailable (B.blockAlreadyDecided locale)

                    _ ->
                        Actions.Unavailable (B.blockNotYourStep locale)
                )
    in
    [ if editable && List.member "bill.enter" permissions then
        Button.view
            [ Button.settings settings
            , Button.id "bill-edit"
            , Button.secondary
            , Button.icon Icon.edit
            , Button.href (Link.internal (Route.href (Route.BillEdit bill.id)))
            ]
            (Words.edit locale)

      else
        Html.text ""
    , button "bill-void" (B.void locale) Icon.close False (Act "void") (may "bill.enter" (when editable Actions.Available))
    , button "bill-submit" (B.submit locale) Icon.send True (Act "submit") (may "bill.enter" (when (bill.status == "draft") Actions.Available))
    , button "bill-reject" (B.reject locale) Icon.close False (Ask ToReject) (may "bill.approve" decide)
    , button "bill-approve" (B.approve locale) Icon.check True (Act "approve") (may "bill.approve" decide)
    , button "bill-reverse"
        (B.reverse locale)
        Icon.undo
        False
        (Ask ToReverse)
        (may "journal.reverse"
            (when (bill.status == "approved" || bill.status == "paid")
                (if Money.toMinor bill.paid > 0 then
                    Actions.Unavailable (B.hasPayments locale)

                 else
                    Actions.Available
                )
            )
        )
    , button "bill-pay" (B.payBill locale) Icon.creditCard True OpenPay (may "payment.register" (when (bill.status == "approved") Actions.Available))
    ]


facts : Settings -> Bill -> Html Msg
facts settings b =
    let
        locale =
            Settings.locale settings

        filled text =
            if String.isEmpty text then
                Nothing

            else
                Just text

        linked route label =
            Link.view [ Link.settings settings ] (Link.internal (Route.href route)) label
    in
    Card.view [ Card.title (B.bill locale), Card.headingLevel 2, Card.id "bill-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ] <|
            [ DescriptionList.html (B.supplier locale) (linked (Route.SupplierDetail b.supplierId) b.supplierName)
            , DescriptionList.text (B.supplierRef locale) b.supplierRef
            , DescriptionList.text (B.billDate locale) (Ui.date settings b.billDate)
            , DescriptionList.text (B.dueDate locale) (Ui.date settings b.dueDate)
            , DescriptionList.text (B.total locale) (Ui.money settings b.gross)
            , DescriptionList.text (B.outstanding locale) (Ui.money settings b.outstanding)
            , DescriptionList.maybe (B.kid locale) (filled b.kid)
            , DescriptionList.text (B.enteredBy locale) b.enteredByName
            , DescriptionList.html (B.journalEntry locale)
                (case b.entryId of
                    Just id ->
                        linked (Route.JournalDetail id) b.entryNumber

                    Nothing ->
                        Html.text "-"
                )
            , DescriptionList.maybe (B.memo locale) (filled (Ui.memo locale b))
            ]
                ++ (case b.run of
                        Just run ->
                            [ DescriptionList.html (P.run locale) (linked (Route.PaymentRun run.id) (P.inRun locale run.number (Ui.date settings run.payDate))) ]

                        Nothing ->
                            []
                   )
        ]


linesCard : Settings -> Table.State Int -> Bill -> Html Msg
linesCard settings table b =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (B.lines locale), Card.headingLevel 2, Card.id "bill-lines" ]
        [ Table.view TableMsg
            [ Table.ariaLabel (B.lines locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "description") (B.description locale) .description [ Table.minWidth 200, Table.unsortable ]
                , Table.text (Table.columnId "account") (B.account locale) .accountCode [ Table.width 110, Table.unsortable ]
                , Table.text (Table.columnId "vatCode") (B.vatCode locale) .vatCode [ Table.width 100, Table.unsortable ]
                , Table.money (Table.columnId "net") (B.amount locale) .net [ Table.unsortable ]
                , Table.money (Table.columnId "vat") (B.vat locale) .vat [ Table.unsortable ]
                ]
            , Table.rowId Ids.int .index
            , Table.remote (Remote.Loaded b.lines)
            ]
            table
        ]


{-| The steps of the latest round; nothing before the bill is submitted. The buttons that decide
are in the page header, so the flow itself only shows.
-}
approvalCard : Settings -> Bill -> Html Msg
approvalCard settings b =
    let
        locale =
            Settings.locale settings

        seatOf s =
            let
                at =
                    { at = Date.posixFromIso s.decidedAt
                    , comment =
                        if String.isEmpty s.comment then
                            Nothing

                        else
                            Just s.comment
                    }
            in
            ApprovalFlow.approver ( s.userId, s.name )
                (case s.decision of
                    "approved" ->
                        ApprovalFlow.approved at

                    "rejected" ->
                        ApprovalFlow.rejected at

                    _ ->
                        ApprovalFlow.pending
                )

        stepOf s =
            case List.map seatOf s.seats of
                first :: rest ->
                    Just (ApprovalFlow.step (B.step locale s.step) ApprovalFlow.any first rest)

                [] ->
                    Nothing
    in
    if List.isEmpty b.steps then
        Html.text ""

    else
        Card.view [ Card.title (B.approvals locale), Card.headingLevel 2, Card.id "bill-approvals" ]
            [ ApprovalFlow.view (Tuple.second >> Avatar.entry)
                [ ApprovalFlow.id "bill-flow", ApprovalFlow.settings settings ]
                (ApprovalFlow.flow (List.filterMap stepOf b.steps))
            ]


paymentsCard : Settings -> Table.State Int -> Bill -> Html Msg
paymentsCard settings table b =
    let
        locale =
            Settings.locale settings
    in
    if b.entryId == Nothing then
        Html.text ""

    else
        Card.view [ Card.title (B.payments locale), Card.headingLevel 2, Card.id "bill-payments" ]
            [ Table.view PaymentsMsg
                [ Table.ariaLabel (B.payments locale)
                , Table.settings settings
                , Table.columns
                    [ Table.text (Table.columnId "date") (B.payDate locale) (\p -> Ui.date settings p.date) [ Table.width 140, Table.unsortable ]
                    , Table.text (Table.columnId "entry") (B.journalEntry locale) .entryNumber [ Table.width 130, Table.unsortable, Table.cell (\p -> Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.JournalDetail p.entryId))) p.entryNumber) ]
                    , Table.text (Table.columnId "source")
                        (B.source locale)
                        (\p ->
                            if p.reversed then
                                B.paymentReversed locale

                            else if p.fromBank then
                                B.paymentFromBank locale

                            else
                                B.paymentRegistered locale ++ ": " ++ p.createdBy
                        )
                        [ Table.unsortable ]
                    , Table.money (Table.columnId "amount") (B.payAmount locale) .amount [ Table.unsortable ]
                    ]
                , Table.rowId Ids.int .id
                , Table.remote (Remote.Loaded b.payments)
                , Table.emptyState [ EmptyState.title (B.noPayments locale) ]
                ]
                table
            ]
