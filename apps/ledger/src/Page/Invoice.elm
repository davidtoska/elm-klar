module Page.Invoice exposing (Model, Msg, init, update, view)

{-| An invoice or a credit note: lines, payments, the audit trail, and the actions the status
allows: issue a draft, register a payment, credit an unpaid invoice in full.
-}

import Api
import Api.Invoices
import Copy.Legacy exposing (Key(..), statusBadge, t)
import Dict
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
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
import Klar.Money as Money
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Ui exposing (Effect(..))



-- FORMS


type alias PayFields =
    { date : Form.Field (Maybe Date.Date)
    , amount : Form.Field (Maybe Float)
    }


type alias PayValues =
    { date : Date.Date
    , amount : Float
    }


payForm : Form.Form () PayFields PayValues
payForm =
    Spec.define "payment" PayFields PayValues
        |> Spec.with (Spec.date "Payment date" |> Spec.required |> Spec.serverKey "date")
        |> Spec.with (Spec.number "Amount" |> Spec.required |> Spec.range 0.01 100000000)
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
    , issuing : Bool
    , issueFailure : Maybe Api.Failure
    , today : Maybe Date.Date
    , keys : Api.Keys
    }


type Msg
    = GotInvoice (Result Api.Failure Api.Invoices.Invoice)
    | Reload
    | LinesMsg Table.Msg
    | PaymentsMsg Table.Msg
    | Issue
    | Issued (Result Api.Failure Api.Invoices.Invoice)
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
      , issuing = False
      , issueFailure = Nothing
      , today = today
      , keys = Api.initKeys seed
      }
    , load id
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


post : Settings -> String -> Api.Keys -> String -> Encode.Value -> (Result Api.Failure Api.Invoices.Invoice -> Msg) -> ( Cmd Msg, Api.Keys )
post settings path keys _ body toMsg =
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
                        freshPay model.today (Result.toMaybe result)
              }
            , Cmd.none
            , effect
            )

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

        Issue ->
            if model.issuing then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( cmd, keys ) =
                        post settings (base ++ "/issue") model.keys "issue" (Encode.object []) Issued
                in
                ( { model | issuing = True, issueFailure = Nothing, keys = keys }, cmd, NoEffect )

        Issued result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok invoice ->
                    ( { model
                        | issuing = False
                        , keys = keys
                        , invoice = Remote.settle model.invoice (Ok invoice)
                        , pay = freshPay model.today (Just invoice)
                      }
                    , Klar.focus "invoice-status" NoOp
                    , NoEffect
                    )

                Err failure ->
                    ( { model | issuing = False, issueFailure = Just failure, keys = keys }
                    , Klar.focus "invoice-issue-error" NoOp
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )

        PayMsg inner ->
            let
                ( state, cmd ) =
                    Form.update payForm inner model.pay
            in
            ( { model | pay = state }, Cmd.map PayMsg cmd, NoEffect )

        Pay ->
            let
                attempt =
                    Form.submit (Settings.locale settings) payForm model.pay

                ( key, keys ) =
                    Api.takeKey model.keys

                send r =
                    Api.requestIn (Settings.locale settings)
                        { method = "POST"
                        , path = base ++ "/payments"
                        , key = key
                        , body =
                            Just
                                (Encode.object
                                    [ ( "date", Encode.string (Date.toIso r.values.date) )
                                    , ( "amount", Encode.int (round (r.values.amount * 100)) )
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
                        (result |> Result.map (\_ -> t settings TextPaymentSaved) |> Result.mapError Api.submissionError)
                        payForm
                        model.pay

                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok invoice ->
                    ( { model
                        | pay = Form.markClean state |> keepAmountFor invoice
                        , keys = keys
                        , invoice = Remote.settle model.invoice (Ok invoice)
                      }
                    , Cmd.map PayMsg cmd
                    , NoEffect
                    )

                Err failure ->
                    ( { model | pay = state, keys = keys }
                    , Cmd.map PayMsg cmd
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )

        CreditMsg inner ->
            let
                ( state, cmd ) =
                    Form.update creditForm inner model.credit
            in
            ( { model | credit = state }, Cmd.map CreditMsg cmd, NoEffect )

        Credit ->
            let
                attempt =
                    Form.submit (Settings.locale settings) creditForm model.credit

                ( key, keys ) =
                    Api.takeKey model.keys

                send r =
                    Api.requestIn (Settings.locale settings)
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
                        (result |> Result.map (\_ -> t settings TextSaved) |> Result.mapError Api.submissionError)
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
                    ( { model | credit = state, keys = keys }
                    , Cmd.map CreditMsg cmd
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )


{-| After a payment the next one defaults to what is still owed.
-}
keepAmountFor : Api.Invoices.Invoice -> Form.State () -> Form.State ()
keepAmountFor invoice state =
    state
        |> Form.set payFields.amount (Just (toFloat (Money.toMinor invoice.row.outstanding) / 100))
        |> Form.markClean



-- VIEW


lineColumns : Settings -> List (Table.Column ( Int, Api.Invoices.InvoiceLine ) Msg)
lineColumns settings =
    [ Table.text (Table.columnId "description") (t settings ColDescription) (\( _, l ) -> l.description) [ Table.minWidth 240, Table.unsortable ]
    , Table.int (Table.columnId "quantity") (t settings ColQuantity) (\( _, l ) -> l.quantity) [ Table.unsortable ]
    , Table.money (Table.columnId "unitPrice") (t settings ColUnitPrice) (\( _, l ) -> l.unitPrice) [ Table.unsortable ]
    , Table.text (Table.columnId "vatRate") (t settings ColVatRate) (\( _, l ) -> vatText l.vatBp) [ Table.unsortable, Table.alignRight ]
    , Table.money (Table.columnId "net") (t settings ColNet) (\( _, l ) -> l.net) [ Table.unsortable, Table.footerSum ]
    , Table.money (Table.columnId "vat") (t settings ColVat) (\( _, l ) -> l.vat) [ Table.unsortable, Table.footerSum ]
    ]


vatText : Int -> String
vatText bp =
    String.fromInt (bp // 100) ++ " %"


paymentColumns : Settings -> List (Table.Column Api.Invoices.Payment Msg)
paymentColumns settings =
    [ Table.text (Table.columnId "date") (t settings ColDate) (\p -> Ui.date settings p.date) [ Table.unsortable ]
    , Table.money (Table.columnId "amount") (t settings ColAmount) .amount [ Table.unsortable, Table.footerSum ]
    , Table.text (Table.columnId "by") (t settings ColCreatedBy) .by [ Table.unsortable ]
    ]


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    let
        invoice =
            Remote.toMaybe model.invoice

        canIssue =
            Ui.roleOf permissions "invoice.issue"

        canPay =
            Ui.roleOf permissions "payment.register"

        canCredit =
            Ui.roleOf permissions "invoice.credit"

        titleOf i =
            if String.isEmpty i.row.number then
                t settings StatusDraft

            else
                i.row.number
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = invoice |> Maybe.map titleOf |> Maybe.withDefault (t settings PageInvoice)
            , subtitle = invoice |> Maybe.map (.row >> .customerName) |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Invoices, t settings PageInvoices )
            , actions =
                case invoice of
                    Just i ->
                        if canIssue && i.row.status == "draft" then
                            [ Button.view
                                [ Button.primary
                                , Button.icon Icon.send
                                , Button.loading model.issuing
                                , Button.id "invoice-issue"
                                , Button.onClick Issue
                                , Button.settings settings
                                ]
                                (t settings ActionIssue)
                            ]

                        else
                            []

                    Nothing ->
                        []
            , badges =
                case invoice of
                    Just i ->
                        [ statusBadge settings i.row.kind, statusBadge settings i.row.status ]

                    Nothing ->
                        []
            }
        , viewIssueFailure settings model
        , Card.view [ Card.title (t settings Details), Card.headingLevel 2, Card.id "invoice-body" ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (t settings TextLoading), RemoteView.settings settings ]
                model.invoice
                (\i -> [ details settings i ])
            )
        , Card.view [ Card.title (t settings ColLines), Card.headingLevel 2 ]
            [ Table.view LinesMsg
                [ Table.ariaLabel (t settings ColLines)
                , Table.settings settings
                , Table.columns (lineColumns settings)
                , Table.rowId Ids.int Tuple.first
                , Table.remote (Remote.map (\i -> List.indexedMap Tuple.pair i.lines) model.invoice)
                , Table.onRetry Reload
                , Table.emptyState [ EmptyState.title (t settings NoLines) ]
                ]
                model.lines
            ]
        , Card.view [ Card.title (t settings Payments), Card.headingLevel 2 ]
            [ Table.view PaymentsMsg
                [ Table.ariaLabel (t settings Payments)
                , Table.settings settings
                , Table.columns (paymentColumns settings)
                , Table.rowId Ids.int .id
                , Table.remote (Remote.map .payments model.invoice)
                , Table.onRetry Reload
                , Table.emptyState [ EmptyState.title (t settings NoPayments) ]
                ]
                model.payments
            ]
        , case invoice of
            Just i ->
                Layout.stack [ Layout.gap 4 ]
                    [ if canPay && i.row.kind == "invoice" && i.row.status == "issued" && Money.toMinor i.row.outstanding > 0 then
                        viewPay settings i model

                      else
                        Html.text ""
                    , if canCredit && i.row.kind == "invoice" && i.row.status == "issued" && Money.toMinor i.row.paid == 0 then
                        viewCredit settings model

                      else
                        Html.text ""
                    ]

            Nothing ->
                Html.text ""
        , Card.view [ Card.title (t settings AuditTrail), Card.headingLevel 2 ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (t settings TextLoading), RemoteView.settings settings ]
                model.invoice
                (\i -> [ Ui.trail settings (t settings AuditTrail) i.trail ])
            )
        ]


viewIssueFailure : Settings -> Model -> Html Msg
viewIssueFailure settings model =
    case model.issueFailure of
        Nothing ->
            Html.text ""

        Just failure ->
            Alert.view
                [ Alert.tone Theme.Danger
                , Alert.title (t settings IssueFailed)
                , Alert.id "invoice-issue-error"
                , Alert.settings settings
                ]
                (String.join " " (failure.message :: Dict.values failure.fields))


details : Settings -> Api.Invoices.Invoice -> Html Msg
details settings i =
    let
        row =
            i.row

        invoiceLink id label =
            Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.InvoiceDetail id))) label
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
        ([ DescriptionList.html (t settings ColCustomer)
            (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.CustomerDetail row.customerId))) row.customerName)
         , DescriptionList.text (t settings ColStatus) (statusText settings row.status ++ overdueText settings row.overdue)
         , DescriptionList.text (t settings ColIssueDate) (Ui.date settings row.issueDate)
         , DescriptionList.text (t settings ColDue) (Ui.date settings row.dueDate)
         , DescriptionList.text (t settings ColCurrency)
            (if row.currency == "NOK" then
                row.currency

             else
                row.currency ++ " (" ++ String.fromFloat (toFloat i.ratePpm / 1000000) ++ " NOK)"
            )
         , DescriptionList.text (t settings ColNet) (Ui.money settings row.net)
         , DescriptionList.text (t settings ColVat) (Ui.money settings row.vat)
         , DescriptionList.text (t settings ColGross) (Ui.money settings row.gross)
         , DescriptionList.text (t settings ColPaid) (Ui.money settings row.paid)
         , DescriptionList.text (t settings ColOutstanding) (Ui.money settings row.outstanding)
         , DescriptionList.maybe (t settings ColNote)
            (if String.isEmpty i.note then
                Nothing

             else
                Just i.note
            )
         , DescriptionList.text (t settings ColCreatedBy) i.createdBy
         ]
            ++ (case i.creditOf of
                    Just id ->
                        [ DescriptionList.html (t settings CreditOf) (invoiceLink id (t settings OriginalInvoice)) ]

                    Nothing ->
                        []
               )
            ++ (case i.creditedBy of
                    Just id ->
                        [ DescriptionList.html (t settings CreditedBy) (invoiceLink id (t settings CreditNoteLink)) ]

                    Nothing ->
                        []
               )
            ++ (case i.entryId of
                    Just id ->
                        [ DescriptionList.html (t settings JournalEntry)
                            (Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.JournalDetail id))) (t settings OpenEntry))
                        ]

                    Nothing ->
                        []
               )
        )


statusText : Settings -> String -> String
statusText settings status =
    t settings
        (case status of
            "draft" ->
                StatusDraft

            "issued" ->
                StatusIssued

            "paid" ->
                StatusPaid

            "credited" ->
                StatusCredited

            _ ->
                StatusPosted
        )


overdueText : Settings -> Bool -> String
overdueText settings overdue =
    if overdue then
        " - " ++ t settings StatusOverdue

    else
        ""


viewPay : Settings -> Api.Invoices.Invoice -> Model -> Html Msg
viewPay settings invoice model =
    Card.view [ Card.title (t settings RegisterPayment), Card.headingLevel 2, Card.id "invoice-pay" ]
        [ Ui.formFrame settings
            { id = "payment-form"
            , form = payForm
            , state = model.pay
            , toMsg = PayMsg
            , onSave = Pay
            , saveLabel = t settings RegisterPayment
            , cancel = Nothing
            , labels =
                [ ( Form.domId payFields.date, t settings ColDate )
                , ( Form.domId payFields.amount, t settings ColAmount )
                ]
            , body =
                \bound f ->
                    [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                        [ Form.datePicker bound f.date [ DatePicker.label (t settings ColDate), DatePicker.settings settings ]
                        , Form.numberInput bound
                            f.amount
                            [ NumberInput.label (t settings ColAmount ++ " (" ++ invoice.row.currency ++ ")")
                            , NumberInput.hint (t settings ColOutstanding ++ ": " ++ Ui.money settings invoice.row.outstanding)
                            , NumberInput.decimals 2
                            , NumberInput.alignRight
                            , NumberInput.settings settings
                            ]
                        ]
                    ]
            }
        ]


viewCredit : Settings -> Model -> Html Msg
viewCredit settings model =
    Card.view [ Card.title (t settings CreateCreditNote), Card.headingLevel 2, Card.id "invoice-credit" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (t settings CreditHint)
            , Ui.formFrame settings
                { id = "credit-form"
                , form = creditForm
                , state = model.credit
                , toMsg = CreditMsg
                , onSave = Credit
                , saveLabel = t settings CreateCreditNote
                , cancel = Nothing
                , labels =
                    [ ( Form.domId creditFields.date, t settings ColDate )
                    , ( Form.domId creditFields.reason, t settings ColReason )
                    ]
                , body =
                    \bound f ->
                        [ Layout.grid [ Layout.columns 2, Layout.gap 4 ]
                            [ Form.datePicker bound f.date [ DatePicker.label (t settings ColDate), DatePicker.settings settings ]
                            , Form.textInput bound f.reason [ TextInput.label (t settings ColReason), TextInput.settings settings ]
                            ]
                        ]
                }
            ]
        ]
