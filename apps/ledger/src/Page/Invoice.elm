module Page.Invoice exposing (Model, Msg, init, overlays, update, view)

{-| An invoice or a credit note: the status diagram, lines with their VAT codes, the KID, payments,
the audit trail, and the actions the status allows (`Ledger.Actions`): issue a draft (after a
confirmation), register a payment (a modal with the bank account), credit an unpaid invoice in
full, print.
-}

import Api
import Api.Invoices
import Copy.Invoice as C
import Copy.Invoices as T
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Ledger.Actions as Actions
import Route
import Ui exposing (Effect(..))



-- FORMS


type alias PayFields =
    { date : Form.Field (Maybe Date.Date)
    , amount : Form.Field (Maybe Float)
    , account : Form.Field (Maybe String)
    }


type alias PayValues =
    { date : Date.Date
    , amount : Float
    , account : String
    }


payForm : Form.Form () PayFields PayValues
payForm =
    Spec.define "payment" PayFields PayValues
        |> Spec.with (Spec.date "Payment date" |> Spec.required |> Spec.serverKey "date")
        |> Spec.with (Spec.number "Amount" |> Spec.required |> Spec.range 0.01 100000000)
        |> Spec.with (Spec.choice Ids.string "Bank account" |> Spec.required |> Spec.serverKey "bankAccountId")
        |> Spec.build


payFields : PayFields
payFields =
    Form.fields payForm


type alias CreditFields =
    { date : Form.Field (Maybe Date.Date)
    , reason : Form.Field String
    }


type alias CreditValues =
    { date : Date.Date
    , reason : String
    }


creditForm : Form.Form () CreditFields CreditValues
creditForm =
    Spec.define "credit" CreditFields CreditValues
        |> Spec.with (Spec.date "Credit note date" |> Spec.required |> Spec.serverKey "date")
        |> Spec.with (Spec.text "Reason" |> Spec.required |> Spec.rules [ Validate.maxLength 200 ])
        |> Spec.build


creditFields : CreditFields
creditFields =
    Form.fields creditForm



-- MODEL


type alias Model =
    { id : Int
    , invoice : Remote Api.Invoices.Invoice
    , lines : Table.State Int
    , payments : Table.State Int
    , pay : Form.State ()
    , credit : Form.State ()
    , confirm : ConfirmDialog.State
    , payDialog : Modal.State
    , accounts : Remote (List Api.Invoices.BankAccount)
    , today : Maybe Date.Date
    , keys : Api.Keys
    }


type Msg
    = GotInvoice (Result Api.Failure Api.Invoices.Invoice)
    | GotAccounts (Result Api.Failure (List Api.Invoices.BankAccount))
    | Reload
    | LinesMsg Table.Msg
    | PaymentsMsg Table.Msg
    | AskIssue
    | Issue
    | CancelIssue
    | ConfirmMsg ConfirmDialog.Msg
    | Issued (Result Api.Failure Api.Invoices.Invoice)
    | OpenPay
    | PayDialogMsg Modal.Msg
    | ClosePay
    | FocusCredit
    | PayMsg Form.Msg
    | Pay
    | Paid Submission.Ticket (Result Api.Failure Api.Invoices.Invoice)
    | CreditMsg Form.Msg
    | Credit
    | Credited Submission.Ticket (Result Api.Failure Api.Invoices.Invoice)
    | NoOp


init : String -> Settings -> Int -> ( Model, Cmd Msg )
init seed settings id =
    let
        today =
            Settings.today settings
    in
    ( { id = id
      , invoice = Remote.NotAsked |> Remote.refresh
      , lines = Table.init "invoice-lines"
      , payments = Table.init "invoice-payments"
      , pay = freshPay today Nothing
      , credit = freshCredit today
      , confirm = ConfirmDialog.init "invoice-issue-dialog"
      , payDialog = Modal.init "invoice-pay-dialog"
      , accounts = Remote.NotAsked |> Remote.refresh
      , today = today
      , keys = Api.initKeys seed
      }
    , Cmd.batch [ load id, Ui.get "/api/meta" Api.Invoices.bankAccountsDecoder GotAccounts ]
    )


freshPay : Maybe Date.Date -> Maybe Api.Invoices.Invoice -> Form.State ()
freshPay today invoice =
    Form.init payForm
        |> (case today of
                Just d ->
                    Form.set payFields.date (Just d)

                Nothing ->
                    identity
           )
        |> (case invoice of
                Just i ->
                    Form.set payFields.amount (Just (toFloat (Money.toMinor i.row.outstanding) / 100))

                Nothing ->
                    identity
           )
        |> Form.markClean


freshCredit : Maybe Date.Date -> Form.State ()
freshCredit today =
    Form.init creditForm
        |> (case today of
                Just d ->
                    Form.set creditFields.date (Just d)

                Nothing ->
                    identity
           )
        |> Form.markClean


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/invoices/" ++ String.fromInt id) Api.Invoices.invoiceDecoder GotInvoice


post : Settings -> String -> Api.Keys -> Encode.Value -> (Result Api.Failure Api.Invoices.Invoice -> Msg) -> ( Cmd Msg, Api.Keys )
post settings path keys body toMsg =
    let
        ( key, next ) =
            Api.takeKey keys
    in
    ( Api.requestIn (Settings.locale settings) { method = "POST", path = path, key = key, body = Just body, decoder = Api.Invoices.invoiceDecoder, toMsg = toMsg }
    , next
    )


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    let
        base =
            "/api/invoices/" ++ String.fromInt model.id

        locale =
            Settings.locale settings
    in
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

        GotInvoice result ->
            let
                ( invoice, effect ) =
                    Ui.settle model.invoice result
            in
            ( { model
                | invoice = invoice
                , pay =
                    if Form.isDirty model.pay then
                        model.pay

                    else
                        freshPay model.today (Result.toMaybe result) |> defaultAccount model.accounts
              }
            , Cmd.none
            , effect
            )

        GotAccounts result ->
            let
                ( accounts, effect ) =
                    Ui.settle model.accounts result
            in
            ( { model | accounts = accounts, pay = defaultAccount accounts model.pay }, Cmd.none, effect )

        Reload ->
            ( { model | invoice = Remote.refresh model.invoice }
            , Cmd.batch [ load model.id, Klar.focus "invoice-body" NoOp ]
            , NoEffect
            )

        LinesMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.lines
            in
            ( { model | lines = table }, Cmd.map LinesMsg cmd, NoEffect )

        PaymentsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.payments
            in
            ( { model | payments = table }, Cmd.map PaymentsMsg cmd, NoEffect )

        AskIssue ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "invoice-issue" (ConfirmDialog.clearFailure model.confirm)
            in
            ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, NoEffect )

        CancelIssue ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.confirm
                in
                ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, NoEffect )

        ConfirmMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, NoEffect )

        Issue ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( cmd, keys ) =
                        post settings (base ++ "/issue") model.keys (Encode.object []) Issued
                in
                ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }, cmd, NoEffect )

        Issued result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok invoice ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.confirm
                    in
                    ( { model
                        | confirm = dialog
                        , keys = keys
                        , invoice = Remote.settle model.invoice (Ok invoice)
                        , pay = freshPay model.today (Just invoice) |> defaultAccount model.accounts
                      }
                    , Cmd.batch [ Cmd.map ConfirmMsg cmd, Klar.focus "invoice-status" NoOp ]
                    , NoEffect
                    )

                Err failure ->
                    ( { model | confirm = ConfirmDialog.setFailed (Api.toProblem failure) model.confirm, keys = keys }
                    , Cmd.none
                    , failed failure
                    )

        OpenPay ->
            let
                ( dialog, cmd ) =
                    Modal.open "invoice-pay" model.payDialog
            in
            ( { model | payDialog = dialog }, Cmd.map PayDialogMsg cmd, NoEffect )

        ClosePay ->
            let
                ( dialog, cmd ) =
                    Modal.close model.payDialog
            in
            ( { model | payDialog = dialog }, Cmd.map PayDialogMsg cmd, NoEffect )

        PayDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.payDialog
            in
            ( { model | payDialog = dialog }, Cmd.map PayDialogMsg cmd, NoEffect )

        FocusCredit ->
            ( model, Klar.focus (Form.domId creditFields.reason) NoOp, NoEffect )

        PayMsg inner ->
            let
                ( state, cmd ) =
                    Form.update payForm inner model.pay
            in
            ( { model | pay = state }, Cmd.map PayMsg cmd, NoEffect )

        Pay ->
            let
                attempt =
                    Form.submit locale payForm model.pay

                ( key, keys ) =
                    Api.takeKey model.keys

                send r =
                    Api.requestIn locale
                        { method = "POST"
                        , path = base ++ "/payments"
                        , key = key
                        , body =
                            Just
                                (Encode.object
                                    [ ( "date", Encode.string (Date.toIso r.values.date) )
                                    , ( "amount", Encode.int (round (r.values.amount * 100)) )
                                    , ( "bankAccountId", Encode.int (String.toInt r.values.account |> Maybe.withDefault 0) )
                                    ]
                                )
                        , decoder = Api.Invoices.invoiceDecoder
                        , toMsg = Paid r.ticket
                        }
            in
            ( { model | pay = attempt.state, keys = keys }
            , Cmd.batch [ Cmd.map PayMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
            , NoEffect
            )

        Paid ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> C.paymentSaved locale) |> Result.mapError Api.submissionError)
                        payForm
                        model.pay

                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok invoice ->
                    let
                        ( dialog, closeCmd ) =
                            Modal.close model.payDialog
                    in
                    ( { model
                        | pay = Form.markClean state |> keepAmountFor invoice
                        , payDialog = dialog
                        , keys = keys
                        , invoice = Remote.settle model.invoice (Ok invoice)
                      }
                    , Cmd.batch [ Cmd.map PayMsg cmd, Cmd.map PayDialogMsg closeCmd ]
                    , NoEffect
                    )

                Err failure ->
                    ( { model | pay = state, keys = keys }, Cmd.map PayMsg cmd, failed failure )

        CreditMsg inner ->
            let
                ( state, cmd ) =
                    Form.update creditForm inner model.credit
            in
            ( { model | credit = state }, Cmd.map CreditMsg cmd, NoEffect )

        Credit ->
            let
                attempt =
                    Form.submit locale creditForm model.credit

                ( key, keys ) =
                    Api.takeKey model.keys

                send r =
                    Api.requestIn locale
                        { method = "POST"
                        , path = base ++ "/credit-note"
                        , key = key
                        , body =
                            Just
                                (Encode.object
                                    [ ( "date", Encode.string (Date.toIso r.values.date) )
                                    , ( "reason", Encode.string r.values.reason )
                                    ]
                                )
                        , decoder = Api.Invoices.invoiceDecoder
                        , toMsg = Credited r.ticket
                        }
            in
            ( { model | credit = attempt.state, keys = keys }
            , Cmd.batch [ Cmd.map CreditMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
            , NoEffect
            )

        Credited ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> C.saved locale) |> Result.mapError Api.submissionError)
                        creditForm
                        model.credit

                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok note ->
                    ( { model | credit = Form.markClean state, keys = keys }
                    , Cmd.map CreditMsg cmd
                    , GoTo (Route.href (Route.InvoiceDetail note.row.id))
                    )

                Err failure ->
                    ( { model | credit = state, keys = keys }, Cmd.map CreditMsg cmd, failed failure )


failed : Api.Failure -> Effect
failed failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect


{-| The bank account of a payment starts as the operating account (1920), or the first one of the chart.
-}
defaultAccount : Remote (List Api.Invoices.BankAccount) -> Form.State () -> Form.State ()
defaultAccount accounts state =
    case ( Form.get payFields.account state, Remote.toMaybe accounts ) of
        ( Nothing, Just list ) ->
            case List.filter (\a -> a.code == "1920") list ++ list |> List.head of
                Just a ->
                    let
                        set =
                            Form.set payFields.account (Just (String.fromInt a.id)) state
                    in
                    if Form.isDirty state then
                        set

                    else
                        Form.markClean set

                Nothing ->
                    state

        _ ->
            state


{-| After a payment the next one defaults to what is still owed.
-}
keepAmountFor : Api.Invoices.Invoice -> Form.State () -> Form.State ()
keepAmountFor invoice state =
    state
        |> Form.set payFields.amount (Just (toFloat (Money.toMinor invoice.row.outstanding) / 100))
        |> Form.markClean



-- VIEW


lineColumns : Locale -> List (Table.Column ( Int, Api.Invoices.InvoiceLine ) Msg)
lineColumns locale =
    [ Table.text (Table.columnId "description") (C.description locale) (\( _, l ) -> l.description) [ Table.minWidth 240, Table.unsortable ]
    , Table.int (Table.columnId "quantity") (C.quantity locale) (\( _, l ) -> l.quantity) [ Table.unsortable ]
    , Table.money (Table.columnId "unitPrice") (C.unitPrice locale) (\( _, l ) -> l.unitPrice) [ Table.unsortable ]
    , Table.text (Table.columnId "vatCode") (C.vatCode locale) (\( _, l ) -> l.vatCode ++ " (" ++ vatText l.vatBp ++ ")") [ Table.unsortable, Table.alignRight ]
    , Table.money (Table.columnId "net") (C.net locale) (\( _, l ) -> l.net) [ Table.unsortable, Table.footerSum ]
    , Table.money (Table.columnId "vat") (C.vat locale) (\( _, l ) -> l.vat) [ Table.unsortable, Table.footerSum ]
    ]


vatText : Int -> String
vatText bp =
    String.fromInt (bp // 100) ++ " %"


paymentColumns : Settings -> List (Table.Column Api.Invoices.Payment Msg)
paymentColumns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "date") (C.date locale) (\p -> Ui.date settings p.date) [ Table.unsortable ]
    , Table.money (Table.columnId "amount") (C.amount locale) .amount [ Table.unsortable, Table.footerSum ]
    , Table.text (Table.columnId "by") (C.createdBy locale) .by [ Table.unsortable ]
    ]


statusBadge : Settings -> String -> Html msg
statusBadge settings code =
    let
        locale =
            Settings.locale settings

        ( tone, label ) =
            case code of
                "credit_note" ->
                    ( Theme.Warning, C.kindName locale code )

                "invoice" ->
                    ( Theme.Neutral, C.kindName locale code )

                "issued" ->
                    ( Theme.Info, C.statusName locale code )

                "paid" ->
                    ( Theme.Success, C.statusName locale code )

                "credited" ->
                    ( Theme.Warning, C.statusName locale code )

                _ ->
                    ( Theme.Neutral, C.statusName locale code )
    in
    Badge.view [ Badge.tone tone, Badge.settings settings ] label


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    let
        locale =
            Settings.locale settings

        invoice =
            Remote.toMaybe model.invoice

        titleOf i =
            if String.isEmpty i.row.number then
                C.statusName locale "draft"

            else
                i.row.number

        can i action =
            Actions.availability locale permissions i.row action

        issuing =
            ConfirmDialog.isBusy model.confirm

        actionButtons i =
            [ Actions.button settings
                { id = "invoice-issue", label = C.actionIssue locale, icon = Icon.send, primary = True, loading = issuing, onClick = Just AskIssue, href = Nothing }
                (can i Actions.Issue)
            , Actions.button settings
                { id = "invoice-pay", label = C.registerPayment locale, icon = Icon.creditCard, primary = False, loading = False, onClick = Just OpenPay, href = Nothing }
                (can i Actions.Pay)
            , Actions.button settings
                { id = "invoice-credit-action", label = C.creditInFull locale, icon = Icon.undo, primary = False, loading = False, onClick = Just FocusCredit, href = Nothing }
                (can i Actions.Credit)
            , Actions.button settings
                { id = "invoice-print", label = C.print locale, icon = Icon.receipt, primary = False, loading = False, onClick = Nothing, href = Just (Route.href (Route.PrintInvoice i.row.id)) }
                (can i Actions.Print)
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = invoice |> Maybe.map titleOf |> Maybe.withDefault (C.kindName locale "invoice")
            , subtitle = invoice |> Maybe.map (.row >> .customerName) |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Invoices, Route.title locale Route.Invoices )
            , actions =
                case invoice of
                    Just i ->
                        actionButtons i

                    Nothing ->
                        []
            , badges =
                case invoice of
                    Just i ->
                        [ statusBadge settings i.row.kind, statusBadge settings i.row.status ]

                    Nothing ->
                        []
            }
        , case invoice of
            Just i ->
                Card.view [ Card.title (C.statusDiagram locale), Card.headingLevel 2, Card.id "invoice-lifecycle" ]
                    [ Actions.lifecycle settings i.row.status ]

            Nothing ->
                Html.text ""
        , Card.view [ Card.title (C.details locale), Card.headingLevel 2, Card.id "invoice-body" ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (C.loading locale), RemoteView.settings settings ]
                model.invoice
                (\i -> [ details settings i ])
            )
        , Card.view [ Card.title (C.lines locale), Card.headingLevel 2 ]
            [ Table.view LinesMsg
                [ Table.ariaLabel (C.lines locale)
                , Table.settings settings
                , Table.columns (lineColumns locale)
                , Table.rowId Ids.int Tuple.first
                , Table.remote (Remote.map (\i -> List.indexedMap Tuple.pair i.lines) model.invoice)
                , Table.onRetry Reload
                , Table.emptyState [ EmptyState.title (C.noLines locale) ]
                ]
                model.lines
            ]
        , Card.view [ Card.title (C.payments locale), Card.headingLevel 2 ]
            [ Table.view PaymentsMsg
                [ Table.ariaLabel (C.payments locale)
                , Table.settings settings
                , Table.columns (paymentColumns settings)
                , Table.rowId Ids.int .id
                , Table.remote (Remote.map .payments model.invoice)
                , Table.onRetry Reload
                , Table.emptyState [ EmptyState.title (C.noPayments locale) ]
                ]
                model.payments
            ]
        , case invoice of
            Just i ->
                if can i Actions.Credit == Actions.Available then
                    viewCredit settings model

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , Card.view [ Card.title (C.auditTrail locale), Card.headingLevel 2 ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (C.loading locale), RemoteView.settings settings ]
                model.invoice
                (\i -> [ Ui.trail settings (C.auditTrail locale) i.trail ])
            )
        ]


{-| The issue confirmation and the payment modal. The confirmation says what the posting will be, from
the draft's own figures; the number and the KID are assigned by the server when it is confirmed.
-}
overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings

        invoice =
            Remote.toMaybe model.invoice

        consequences =
            case invoice of
                Just i ->
                    T.issueConsequences locale
                        { gross = Ui.money settings i.row.gross
                        , net = Ui.money settings i.row.net
                        , vat = Ui.money settings i.row.vat
                        }

                Nothing ->
                    []
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (C.confirmIssueBody locale (invoice |> Maybe.map (\i -> Ui.money settings i.row.gross) |> Maybe.withDefault ""))
        , ConfirmDialog.consequences consequences
        , ConfirmDialog.confirmLabel (C.confirmIssueButton locale)
        , ConfirmDialog.cancelLabel (C.cancelIssue locale)
        , ConfirmDialog.onConfirm Issue
        , ConfirmDialog.onCancel CancelIssue
        , ConfirmDialog.settings settings
        ]
        model.confirm
        (C.confirmIssueTitle locale)
    , Modal.view PayDialogMsg
        [ Modal.medium, Modal.onRequestClose ClosePay, Modal.settings settings ]
        model.payDialog
        (C.registerPayment locale)
        (case invoice of
            Just i ->
                [ viewPay settings i model ]

            Nothing ->
                []
        )
    ]


details : Settings -> Api.Invoices.Invoice -> Html Msg
details settings i =
    let
        locale =
            Settings.locale settings

        row =
            i.row

        invoiceLink id label =
            Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.InvoiceDetail id))) label

        optional label value =
            DescriptionList.maybe label
                (if String.isEmpty value then
                    Nothing

                 else
                    Just value
                )
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
        ([ DescriptionList.html (C.customer locale)
            (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.CustomerDetail row.customerId))) row.customerName)
         , DescriptionList.text (C.status locale) (C.statusName locale row.status ++ overdueText locale row.overdue)
         , DescriptionList.text (C.issueDate locale) (Ui.date settings row.issueDate)
         , DescriptionList.text (C.due locale) (Ui.date settings row.dueDate)
         , DescriptionList.text (C.currency locale)
            (if row.currency == "NOK" then
                row.currency

             else
                row.currency ++ " (" ++ String.fromFloat (toFloat i.ratePpm / 1000000) ++ " NOK)"
            )
         , optional (C.kid locale) i.kid
         , DescriptionList.text (C.net locale) (Ui.money settings row.net)
         , DescriptionList.text (C.vat locale) (Ui.money settings row.vat)
         , DescriptionList.text (C.gross locale) (Ui.money settings row.gross)
         , DescriptionList.text (C.paid locale) (Ui.money settings row.paid)
         , DescriptionList.text (C.outstanding locale) (Ui.money settings row.outstanding)
         , optional (C.note locale) i.note
         , DescriptionList.text (C.createdBy locale) i.createdBy
         ]
            ++ (case i.creditOf of
                    Just id ->
                        [ DescriptionList.html (C.creditOf locale) (invoiceLink id (C.originalInvoice locale)) ]

                    Nothing ->
                        []
               )
            ++ (case i.creditedBy of
                    Just id ->
                        [ DescriptionList.html (C.creditedBy locale) (invoiceLink id (C.creditNoteLink locale)) ]

                    Nothing ->
                        []
               )
            ++ (case i.entryId of
                    Just id ->
                        [ DescriptionList.html (C.journalEntry locale)
                            (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.JournalDetail id))) (C.openEntry locale))
                        ]

                    Nothing ->
                        []
               )
        )


overdueText : Locale -> Bool -> String
overdueText locale overdue =
    if overdue then
        " - " ++ C.overdue locale

    else
        ""


viewPay : Settings -> Api.Invoices.Invoice -> Model -> Html Msg
viewPay settings invoice model =
    let
        locale =
            Settings.locale settings
    in
    Ui.formFrame settings
        { id = "payment-form"
        , form = payForm
        , state = model.pay
        , toMsg = PayMsg
        , onSave = Pay
        , saveLabel = C.registerPayment locale
        , cancel = Nothing
        , labels =
            [ ( Form.domId payFields.date, C.date locale )
            , ( Form.domId payFields.amount, C.amount locale )
            , ( Form.domId payFields.account, T.bankAccount locale )
            ]
        , body =
            \bound f ->
                [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                    [ Form.datePicker bound f.date [ DatePicker.label (C.date locale), DatePicker.settings settings ]
                    , Form.numberInput bound
                        f.amount
                        [ NumberInput.label (C.amount locale ++ " (" ++ invoice.row.currency ++ ")")
                        , NumberInput.hint (C.outstanding locale ++ ": " ++ Ui.money settings invoice.row.outstanding)
                        , NumberInput.decimals 2
                        , NumberInput.alignRight
                        , NumberInput.settings settings
                        ]
                    , Form.select bound
                        f.account
                        (Remote.map
                            (List.map (\a -> Select.option (String.fromInt a.id) (T.bankAccountName locale a.code a.name a.nameNb)))
                            model.accounts
                        )
                        [ Select.label (T.bankAccount locale), Select.settings settings ]
                    ]
                ]
        }


viewCredit : Settings -> Model -> Html Msg
viewCredit settings model =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (C.createCreditNote locale), Card.headingLevel 2, Card.id "invoice-credit" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (C.creditHint locale)
            , Ui.formFrame settings
                { id = "credit-form"
                , form = creditForm
                , state = model.credit
                , toMsg = CreditMsg
                , onSave = Credit
                , saveLabel = C.createCreditNote locale
                , cancel = Nothing
                , labels =
                    [ ( Form.domId creditFields.date, C.date locale )
                    , ( Form.domId creditFields.reason, C.reason locale )
                    ]
                , body =
                    \bound f ->
                        [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                            [ Form.datePicker bound f.date [ DatePicker.label (C.date locale), DatePicker.settings settings ]
                            , Form.textInput bound f.reason [ TextInput.label (C.reason locale), TextInput.settings settings ]
                            ]
                        ]
                }
            ]
        ]
