module Page.Invoice exposing (Model, Msg, init, overlays, update, view)

{-| One invoice (S30): the lines, the payments, where it stands and what can be done with it. A draft is
edited or issued; an issued one takes payments up to what is open; a payment is reversed and an invoice
voided with a reason. Every answer is the whole invoice, so the page never adds amounts itself.
-}

import Api
import Api.Fees as Data exposing (Detail, Payment)
import Context exposing (Context)
import Copy.Fees as Words
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.AuditLog as AuditLog
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.StateMachine as Machine
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.InvoiceActionSpec as Spec
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , data : Remote Detail
    , modal : Modal.State
    , ask : Ask
    , pay : Form.State ()
    , reason : Form.State ()
    , credit : Form.State ()
    , lines : Table.State Int
    , payments : Table.State Int
    , problem : Maybe String
    , issuing : Bool
    , keys : KlarApi.Keys
    }


{-| What the dialog is about.
-}
type Ask
    = Pay
    | Credit
    | Void
    | Reverse Payment


type Msg
    = Got (Result Remote.Problem Detail)
    | Reload
    | Issue
    | Issued (KlarApi.Reply Detail)
    | Open String Ask
    | Close
    | ModalMsg Modal.Msg
    | PayMsg Form.Msg
    | ReasonMsg Form.Msg
    | CreditMsg Form.Msg
    | Remind
    | Reminded (KlarApi.Reply ())
    | Credited Submission.Ticket (KlarApi.Reply Detail)
    | Send
    | Paid Submission.Ticket (KlarApi.Reply Detail)
    | Explained Submission.Ticket (KlarApi.Reply Detail)
    | LinesMsg Table.Msg
    | PaymentsMsg Table.Msg


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , data = Remote.Loading
      , modal = Modal.init "invoice-dialog"
      , ask = Pay
      , pay = Form.init (Spec.pay (Money.zero Money.nok))
      , reason = Form.init Spec.reason
      , credit = Form.init (Spec.credit (Money.zero Money.nok))
      , lines = Table.init "invoice-lines"
      , payments = Table.init "invoice-payments"
      , problem = Nothing
      , issuing = False
      , keys = KlarApi.keys nonce
      }
    , load context id
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/invoices/" ++ String.fromInt id) Data.detailDecoder Got


saving : Model -> Bool
saving model =
    List.any (\form -> Submission.status (Form.submission form) == FormLayout.Submitting) [ model.pay, model.reason, model.credit ]


{-| What is open, which is the most the payment form takes.
-}
open : Model -> Money.Money
open model =
    Remote.toMaybe model.data |> Maybe.map (.invoice >> .balance) |> Maybe.withDefault (Money.zero Money.nok)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        tx =
            text locale

        post path fields toMsg =
            { language = Context.language context.settings
            , method = "POST"
            , path = path
            , body = Just (Encode.object fields)
            , decoder = Data.detailDecoder
            , toMsg = toMsg
            }

        version =
            ( "version", Encode.int (Remote.toMaybe model.data |> Maybe.map (.invoice >> .version) |> Maybe.withDefault 0) )

        at =
            "/api/invoices/" ++ String.fromInt model.id

        failed failure settled =
            ( { settled | problem = Just (Api.reason locale failure) }
            , if Remote.kind failure == Remote.conflict then
                -- somebody else was first: the invoice as it is now, or the next try would be refused too
                load context model.id

              else
                Cmd.none
            , Ui.ended (Err failure)
            )
    in
    case msg of
        Got result ->
            Ui.settle model.data result |> (\( data, effect ) -> ( { model | data = data }, Cmd.none, effect ))

        Reload ->
            ( { model | data = Remote.refresh model.data, problem = Nothing }, load context model.id, NoEffect )

        Issue ->
            if model.issuing then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( keys, sending ) =
                        Api.write (post (at ++ "/issue") [ version ] Issued) model.keys
                in
                ( { model | issuing = True, keys = keys, problem = Nothing }, sending, NoEffect )

        Issued reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | issuing = False, keys = keys }
            in
            case result of
                Ok detail ->
                    ( { settled | data = Remote.Loaded detail }, Cmd.none, Notice (tx "Fakturaen er utstedt" "Invoice issued") detail.invoice.number )

                Err failure ->
                    failed failure settled

        Remind ->
            if model.issuing then
                ( model, Cmd.none, NoEffect )

            else
                let
                    -- the server reminds a payer once in 14 days, so two presses are one reminder
                    ( keys, sending ) =
                        Api.writeAnew
                            { language = Context.language context.settings
                            , method = "POST"
                            , path = "/api/invoices/remind"
                            , body = Just (Encode.object [ ( "ids", Encode.list Encode.int [ model.id ] ) ])
                            , decoder = Decode.succeed ()
                            , toMsg = Reminded
                            }
                            model.keys
                in
                ( { model | issuing = True, keys = keys, problem = Nothing }, sending, NoEffect )

        Reminded reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | issuing = False, keys = keys }
            in
            case result of
                Ok () ->
                    ( { settled | data = Remote.refresh model.data }, load context model.id, Notice (tx "Purringen er sendt" "Reminder sent") (tx "Betaleren har fått en melding." "The payer got a message.") )

                Err failure ->
                    failed failure settled

        Open opener ask ->
            let
                pay =
                    Form.init (Spec.pay (open model))
                        |> Form.set Spec.payFields.receivedOn (Settings.today context.settings)
                        |> Form.set Spec.payFields.method (Just "bank")
                        |> Form.markClean

                ( modal, cmd ) =
                    Modal.open opener
                        (Modal.setInitialFocus
                            [ case ask of
                                Pay ->
                                    Form.domId Spec.payFields.amount

                                Credit ->
                                    Form.domId Spec.creditFields.description

                                _ ->
                                    Form.domId Spec.reasonFields.reason
                            ]
                            model.modal
                        )
            in
            ( { model | modal = modal, ask = ask, pay = pay, reason = Form.init Spec.reason, credit = Form.init (Spec.credit (open model)) }, Cmd.map ModalMsg cmd, NoEffect )

        Close ->
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, NoEffect ))

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, NoEffect ))

        PayMsg inner ->
            Form.update (Spec.pay (open model)) inner model.pay |> (\( form, cmd ) -> ( { model | pay = form }, Cmd.map PayMsg cmd, NoEffect ))

        ReasonMsg inner ->
            Form.update Spec.reason inner model.reason |> (\( form, cmd ) -> ( { model | reason = form }, Cmd.map ReasonMsg cmd, NoEffect ))

        CreditMsg inner ->
            Form.update (Spec.credit (open model)) inner model.credit |> (\( form, cmd ) -> ( { model | credit = form }, Cmd.map CreditMsg cmd, NoEffect ))

        Send ->
            if saving model then
                ( model, Cmd.none, NoEffect )

            else if model.ask == Pay then
                let
                    attempt =
                        Form.submit locale (Spec.pay (open model)) model.pay

                    ( keys, sending ) =
                        Api.whenValid attempt.request (\r -> post (at ++ "/payments") (version :: Spec.encodePay r.values) (Paid r.ticket)) model.keys
                in
                ( { model | pay = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map PayMsg attempt.cmd, sending ]
                , NoEffect
                )

            else if model.ask == Credit then
                let
                    attempt =
                        Form.submit locale (Spec.credit (open model)) model.credit

                    ( keys, sending ) =
                        Api.whenValid attempt.request (\r -> post (at ++ "/credit") (version :: Spec.encodeCredit r.values) (Credited r.ticket)) model.keys
                in
                ( { model | credit = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map CreditMsg attempt.cmd, sending ]
                , NoEffect
                )

            else
                let
                    attempt =
                        Form.submit locale Spec.reason model.reason

                    ( path, extra ) =
                        case model.ask of
                            Reverse payment ->
                                ( "/api/payments/" ++ String.fromInt payment.id ++ "/reverse", [] )

                            _ ->
                                ( at ++ "/void", [ version ] )

                    ( keys, sending ) =
                        Api.whenValid attempt.request (\r -> post path (( "reason", Encode.string r.values.reason ) :: extra) (Explained r.ticket)) model.keys
                in
                ( { model | reason = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map ReasonMsg attempt.cmd, sending ]
                , NoEffect
                )

        Paid ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( form, cmd ) =
                    Form.finish ticket (submitted result) (Spec.pay (open model)) model.pay
            in
            done context (tx "Betalingen er ført" "Payment recorded") result { model | pay = form, keys = keys } (Cmd.map PayMsg cmd)

        Credited ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( form, cmd ) =
                    Form.finish ticket (submitted result) (Spec.credit (open model)) model.credit
            in
            done context (tx "Kreditnotaen er laget" "Credit note written") result { model | credit = form, keys = keys } (Cmd.map CreditMsg cmd)

        Explained ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( form, cmd ) =
                    Form.finish ticket (submitted result) Spec.reason model.reason
            in
            done context
                (if model.ask == Void then
                    tx "Fakturaen er annullert" "Invoice voided"

                 else
                    tx "Betalingen er tilbakeført" "Payment reversed"
                )
                result
                { model | reason = form, keys = keys }
                (Cmd.map ReasonMsg cmd)

        LinesMsg inner ->
            Table.update inner model.lines |> (\( table, cmd ) -> ( { model | lines = table }, Cmd.map LinesMsg cmd, NoEffect ))

        PaymentsMsg inner ->
            Table.update inner model.payments |> (\( table, cmd ) -> ( { model | payments = table }, Cmd.map PaymentsMsg cmd, NoEffect ))


{-| The dialog closes on an answer; a conflict reads the invoice again under the open dialog.
-}
done : Context -> String -> Result Remote.Problem Detail -> Model -> Cmd Msg -> ( Model, Cmd Msg, Effect )
done context title result model cmd =
    case result of
        Ok detail ->
            let
                ( modal, closing ) =
                    Modal.close model.modal
            in
            ( { model | modal = modal, data = Remote.Loaded detail, problem = Nothing }, Cmd.batch [ cmd, Cmd.map ModalMsg closing ], Notice title detail.invoice.number )

        Err failure ->
            ( model
            , if Remote.kind failure == Remote.conflict then
                Cmd.batch [ cmd, load context model.id ]

              else
                cmd
            , Ui.ended result
            )


{-| The answer as a form takes it in; what it says is the notice of `done`.
-}
submitted : Result Remote.Problem a -> Result Submission.Error String
submitted result =
    result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError



-- VIEW


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx =
            text locale

        invoice =
            Remote.toMaybe model.data |> Maybe.map .invoice

        button attributes label =
            Button.view (Button.settings settings :: attributes) label
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title =
                case invoice of
                    Just i ->
                        if i.number == "" then
                            tx "Kladd" "Draft invoice"

                        else
                            i.number

                    Nothing ->
                        tx "Faktura" "Invoice"
            , subtitle = invoice |> Maybe.map (\i -> i.student ++ ", " ++ Words.kind locale i.kind ++ " " ++ i.term) |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Invoices, tx "Fakturaer" "Invoices" )
            , actions =
                (case ( Context.can context "fees.write", invoice ) of
                    ( True, Just i ) ->
                        List.concat
                            [ if i.status == "draft" then
                                [ button [ Button.primary, Button.id "invoice-issue", Button.loading model.issuing, Button.onClick Issue ] (tx "Utsted" "Issue")
                                , button [ Button.secondary, Button.id "invoice-edit", Button.href (Link.internal (Route.href (Route.InvoiceEdit i.id))) ] (tx "Rediger" "Edit")
                                ]

                              else
                                []
                            , if i.status == "issued" || i.status == "partly_paid" then
                                [ button [ Button.primary, Button.id "invoice-pay", Button.onClick (Open "invoice-pay" Pay) ] (tx "Før betaling" "Record payment")
                                , button [ Button.secondary, Button.id "invoice-credit", Button.onClick (Open "invoice-credit" Credit) ] (tx "Krediter" "Credit")
                                ]

                              else
                                []
                            , if i.overdue then
                                [ button [ Button.secondary, Button.id "invoice-remind", Button.loading model.issuing, Button.onClick Remind ] (tx "Send purring" "Send reminder") ]

                              else
                                []
                            , if i.status == "draft" || (i.status == "issued" && Money.isZero i.credited) then
                                [ button [ Button.secondary, Button.id "invoice-void", Button.onClick (Open "invoice-void" Void) ] (tx "Annuller" "Void") ]

                              else
                                []
                            ]

                    _ ->
                        []
                )
                    ++ [ button [ Button.secondary, Button.id "invoice-print", Button.href (Link.internal (Route.href (Route.PrintInvoice model.id))) ] (tx "Utskrift" "Print view") ]
            , badges =
                case invoice of
                    Just i ->
                        Badge.status (Words.tone { i | overdue = False }) (Words.status locale i.status)
                            :: (if i.overdue then
                                    [ Badge.status Theme.Danger (Words.overdue locale) ]

                                else
                                    []
                               )

                    Nothing ->
                        []
            }
        , case model.problem of
            Just message ->
                Alert.view [ Alert.id "invoice-problem", Alert.tone Theme.Danger, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , Layout.stack [] (RemoteView.view [ RemoteView.settings settings, RemoteView.onRetry Reload ] model.data (body context model >> List.singleton))
        ]


body : Context -> Model -> Detail -> Html Msg
body context model detail =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx =
            text locale

        i =
            detail.invoice

        day =
            Maybe.map (Ui.date settings) >> Maybe.withDefault "-"
    in
    Layout.stack [ Layout.gap 4 ]
        [ Stat.row
            [ Stat.view [ Stat.id "invoice-total", Stat.label (tx "Beløp" "Total"), Stat.money i.total, Stat.settings settings ]
            , Stat.view [ Stat.id "invoice-paid", Stat.label (tx "Betalt" "Paid"), Stat.money i.paid, Stat.settings settings ]
            , Stat.view [ Stat.id "invoice-credited", Stat.label (tx "Kreditert" "Credited"), Stat.money i.credited, Stat.settings settings ]
            , Stat.view [ Stat.id "invoice-balance", Stat.label (tx "Rest" "Balance"), Stat.money i.balance, Stat.settings settings ]
            ]
        , if i.kind == "credit" then
            Html.text ""

          else
            Machine.view [ Machine.id "invoice-status", Machine.settings settings ] (machine locale i.status)
        , if i.voidReason == "" then
            Html.text ""

          else
            Alert.view [ Alert.id "invoice-voided", Alert.settings settings ] (tx "Annullert: " "Voided: " ++ i.voidReason)
        , DescriptionList.view [ DescriptionList.settings settings, DescriptionList.columns 2 ]
            [ DescriptionList.html (tx "Elev" "Student") (ListKit.link settings (Route.StudentDetail i.studentId) (i.student ++ " (" ++ i.studentNumber ++ ")"))
            , DescriptionList.html (tx "Betaler" "Payer") (ListKit.link settings (Route.GuardianDetail i.guardianId) i.guardian)
            , DescriptionList.text (tx "Utstedt" "Issued") (day i.issuedOn)
            , DescriptionList.text (tx "Forfall" "Due") (day i.dueOn)
            , DescriptionList.text "KID"
                (if i.kid == "" then
                    "-"

                 else
                    i.kid
                )
            , DescriptionList.text (tx "Purringer" "Reminders")
                (case i.lastRemindedOn of
                    Just on ->
                        String.fromInt i.reminders ++ tx ", sist " ", last on " ++ Ui.date settings on

                    Nothing ->
                        "0"
                )
            , DescriptionList.html (tx "Kreditnotaer" "Credit notes")
                (case ( i.creditsId, detail.credits ) of
                    ( Just original, _ ) ->
                        ListKit.link settings (Route.InvoiceDetail original) (tx "Krediterer " "Credits " ++ i.creditsNumber)

                    ( Nothing, [] ) ->
                        Html.text "-"

                    ( Nothing, notes ) ->
                        Layout.stack [ Layout.gap 1 ]
                            (List.map
                                (\note -> ListKit.link settings (Route.InvoiceDetail note.id) (note.number ++ ": " ++ Money.toString locale note.amount ++ ", " ++ note.reason))
                                notes
                            )
                )
            , DescriptionList.text (tx "Merknad" "Note")
                (if i.note == "" then
                    "-"

                 else
                    i.note
                )
            ]
        , Text.heading (tx "Linjer" "Lines")
        , Table.view LinesMsg
            [ Table.ariaLabel (tx "Linjer" "Lines")
            , Table.remote (Remote.Loaded detail.lines)
            , Table.settings settings
            , Table.rowId Ids.int .id
            , Table.columns
                [ Table.text (Table.columnId "description") (tx "Beskrivelse" "Description") .description [ Table.minWidth 220, Table.unsortable ]
                , Table.int (Table.columnId "quantity") (tx "Antall" "Quantity") .quantity [ Table.width 100, Table.unsortable ]
                , Table.money (Table.columnId "unit") (tx "Pris" "Price") .unit [ Table.width 150, Table.unsortable ]
                , Table.money (Table.columnId "amount") (tx "Beløp" "Amount") .amount [ Table.width 150, Table.unsortable ]
                ]
            ]
            model.lines
        , Text.heading (tx "Betalinger" "Payments")
        , Table.view PaymentsMsg
            [ Table.ariaLabel (tx "Betalinger" "Payments")
            , Table.remote (Remote.Loaded detail.payments)
            , Table.settings settings
            , Table.rowId Ids.int .id
            , Table.columns
                ([ Table.text (Table.columnId "receivedOn") (tx "Mottatt" "Received") (.receivedOn >> Ui.date settings) [ Table.width 130, Table.unsortable ]
                 , Table.money (Table.columnId "amount") (tx "Beløp" "Amount") .amount [ Table.width 150, Table.unsortable ]
                 , Table.text (Table.columnId "method") (tx "Måte" "Method") (.method >> Words.method locale) [ Table.width 100, Table.unsortable ]
                 , Table.text (Table.columnId "reference") (tx "Referanse" "Reference") .reference [ Table.width 130, Table.unsortable ]
                 , Table.text (Table.columnId "by") (tx "Ført av" "Recorded by") .recordedBy [ Table.minWidth 140, Table.unsortable ]
                 , Table.text (Table.columnId "state")
                    "Status"
                    (\p ->
                        if p.reversed then
                            tx "Tilbakeført: " "Reversed: " ++ p.reverseReason

                        else
                            tx "Mottatt" "Received"
                    )
                    [ Table.minWidth 180, Table.unsortable ]
                 ]
                    ++ (if Context.can context "fees.write" then
                            [ Table.custom (Table.columnId "actions")
                                (tx "Handlinger" "Actions")
                                (\p ->
                                    if p.reversed then
                                        Html.text ""

                                    else
                                        Button.view
                                            [ Button.small
                                            , Button.secondary
                                            , Button.id ("payment-reverse-" ++ String.fromInt p.id)
                                            , Button.onClick (Open ("payment-reverse-" ++ String.fromInt p.id) (Reverse p))
                                            , Button.settings settings
                                            ]
                                            (tx "Tilbakefør" "Reverse")
                                )
                                [ Table.width 130 ]
                            ]

                        else
                            []
                       )
                )
            , Table.emptyState [ EmptyState.title (tx "Ingen betalinger" "No payments") ]
            ]
            model.payments
        , AuditLog.view [ AuditLog.id "invoice-history", AuditLog.settings settings ]
            { label = tx "Historikk" "History"
            , ids = Ids.int
            , entries = Remote.Loaded (List.map (Ui.trailEntry context.settings) detail.trail)
            }
        ]


{-| Where the invoice stands. The buttons are the page's own: each needs a form or a check.
-}
machine : Locale -> String -> Machine.Machine String String
machine locale current =
    let
        state id terminal =
            { id = id, label = Words.status locale id, terminal = terminal }
    in
    { states = [ state "draft" False, state "issued" False, state "partly_paid" False, state "paid" False, state "void" True ]
    , transitions =
        [ { from = "draft", to = "issued", event = "issue", label = text locale "Utsted" "Issue" }
        , { from = "issued", to = "partly_paid", event = "part", label = text locale "Delbetaling" "Part payment" }
        , { from = "partly_paid", to = "paid", event = "rest", label = text locale "Resten betales" "Rest paid" }
        , { from = "issued", to = "paid", event = "all", label = text locale "Betales helt" "Full payment" }
        , { from = "issued", to = "void", event = "void", label = text locale "Annuller" "Void" }
        ]
    , current = current
    }


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx =
            text locale

        ( title, action ) =
            case model.ask of
                Pay ->
                    ( tx "Før betaling" "Record payment", tx "Før betaling" "Record payment" )

                Credit ->
                    ( tx "Krediter fakturaen" "Credit the invoice", tx "Lag kreditnota" "Write credit note" )

                Void ->
                    ( tx "Annuller fakturaen" "Void the invoice", tx "Annuller fakturaen" "Void invoice" )

                Reverse payment ->
                    ( tx "Tilbakefør " "Reverse " ++ Money.toString locale payment.amount, tx "Tilbakefør" "Reverse payment" )

        fields =
            if model.ask == Pay then
                let
                    bound =
                        Form.bind locale PayMsg (Spec.pay (open model)) model.pay
                in
                [ Text.paragraph (tx "Åpent på fakturaen: " "Open on the invoice: " ++ Money.toString locale (open model))
                , Form.summary bound
                , FormLayout.grid 2
                    [ Form.moneyInput bound Spec.payFields.amount [ MoneyInput.settings settings ]
                    , Form.datePicker bound Spec.payFields.receivedOn [ DatePicker.settings settings ]
                    , Form.select bound Spec.payFields.method (Remote.Loaded (List.map (\m -> Select.option m (Words.method locale m)) [ "bank", "card", "cash" ])) [ Select.settings settings ]
                    , Form.textInput bound Spec.payFields.reference [ TextInput.settings settings ]
                    ]
                ]

            else if model.ask == Credit then
                let
                    bound =
                        Form.bind locale CreditMsg (Spec.credit (open model)) model.credit
                in
                [ Text.paragraph (tx "Kreditnotaen trekkes fra det som står åpent: " "The credit note comes off what is open: " ++ Money.toString locale (open model))
                , Form.summary bound
                , Form.textInput bound Spec.creditFields.description [ TextInput.settings settings ]
                , Form.moneyInput bound Spec.creditFields.amount [ MoneyInput.settings settings ]
                , Form.textArea bound Spec.creditFields.reason [ TextArea.rows 3, TextArea.settings settings ]
                ]

            else
                let
                    bound =
                        Form.bind locale ReasonMsg Spec.reason model.reason
                in
                [ Text.paragraph
                    (if model.ask == Void then
                        tx "En annullert faktura kan ikke åpnes igjen. Lag en ny hvis kravet står." "A void invoice cannot be opened again. Make a new one if the charge stands."

                     else
                        tx "Beløpet blir åpent på fakturaen igjen. Betalingen blir stående i listen som tilbakeført." "The amount is open on the invoice again. The payment stays in the list as reversed."
                    )
                , Form.summary bound
                , Form.textArea bound Spec.reasonFields.reason [ TextArea.rows 3, TextArea.settings settings ]
                ]

        submission =
            if model.ask == Pay then
                Form.submission model.pay

            else if model.ask == Credit then
                Form.submission model.credit

            else
                Form.submission model.reason
    in
    [ Modal.view ModalMsg
        [ Modal.onRequestClose Close, Modal.busy (saving model), Modal.settings settings ]
        model.modal
        title
        [ FormLayout.view [ FormLayout.id "invoice-dialog-form", FormLayout.onSubmit Send, FormLayout.saving (saving model), FormLayout.settings settings ]
            (fields
                ++ [ FormLayout.actions
                        [ Submission.view [ FormLayout.onRetry Send, FormLayout.settings settings ] submission
                        , Layout.spacer
                        , Button.view [ Button.secondary, Button.onClick Close, Button.id "invoice-dialog-cancel", Button.settings settings ] (tx "Avbryt" "Cancel")
                        , Button.view [ Button.primary, Button.submit, Button.id "invoice-dialog-save", Button.loading (saving model), Button.settings settings ] action
                        ]
                   ]
            )
        ]
    ]
