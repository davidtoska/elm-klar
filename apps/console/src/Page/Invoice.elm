module Page.Invoice exposing (Model, Msg, enter, init, overlays, update, view)

{-| One invoice (screen 35), for both routes: the platform's (`/invoices/{id}`) and the
organisation's (`/tenants/{id}/invoices/{iid}`). Read-only in this slice: the lines, the VAT line
with its note, the balance applied, the payments with the failure explained, the credit notes and
the dunning `StateMachine`. Another organisation's invoice is Not found, as on the server.
-}

import Api
import Api.Billing as Billing exposing (Detail, Line, Payment)
import Ask
import Billing.InvoiceActions as Actions
import Context exposing (Context, Out(..))
import Copy.Invoices as Texts
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.StateMachine as Machine
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Page.Invoices as Invoices
import Page.NotFound
import Route
import Transport
import Ui


type alias Model =
    { tenant : Maybe Int
    , id : Int
    , detail : Remote Detail
    , missing : Bool
    , lines : Table.State Int
    , payments : Table.State Int
    , actions : Actions.Model
    , voiding : Ask.State Billing.Invoice
    , busy : Bool
    , said : String
    , keys : KlarApi.Keys
    }


type Msg
    = Got Int (Result Remote.Problem Detail)
    | Retry
    | LinesMsg Table.Msg
    | PaymentsMsg Table.Msg
    | ActionsMsg Actions.Msg
    | OpenDialog Actions.Mode
    | Act String String
    | AskVoid Billing.Invoice
    | VoidMsg Ask.Msg
    | Acted (KlarApi.Reply ())


type Event
    = Event


init : Model
init =
    { tenant = Nothing
    , id = 0
    , detail = Remote.NotAsked
    , missing = False
    , lines = Table.init "invoice-lines"
    , payments = Table.init "invoice-payments"
    , actions = Actions.init
    , voiding = Ask.init "invoice-void-dialog"
    , busy = False
    , said = ""
    , keys = KlarApi.keys ""
    }


enter : Context -> Maybe Int -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenant id model =
    if model.id == id && model.tenant == tenant && model.detail /= Remote.NotAsked then
        ( model
        , if context.opened then
            fetch context tenant id

          else
            Cmd.none
        , []
        )

    else
        ( { init | tenant = tenant, id = id, detail = Remote.Loading }, fetch context tenant id, [] )


fetch : Context -> Maybe Int -> Int -> Cmd Msg
fetch context tenant id =
    Transport.send (Settings.locale context.settings) (KlarApi.get (Billing.detailPath tenant id) Billing.detailDecoder) (Got id)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok detail ->
                        ( { model | detail = Remote.Loaded detail }, Cmd.none, [] )

                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else if Remote.kind failure == Remote.notFound then
                            ( { model | missing = True }, Cmd.none, [] )

                        else
                            ( { model | detail = Remote.settle model.detail (Err failure) }, Cmd.none, [] )

        Retry ->
            ( { model | detail = Remote.Loading }, fetch context model.tenant model.id, [] )

        LinesMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.lines
            in
            ( { model | lines = table }, Cmd.map LinesMsg cmd, [] )

        PaymentsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.payments
            in
            ( { model | payments = table }, Cmd.map PaymentsMsg cmd, [] )

        ActionsMsg inner ->
            let
                ( next, cmd, out ) =
                    Actions.update context inner model.actions

                reload =
                    if next.done then
                        fetch context model.tenant model.id

                    else
                        Cmd.none
            in
            ( { model | actions = { next | done = False } }, Cmd.batch [ Cmd.map ActionsMsg cmd, reload ], out )

        OpenDialog mode ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    Actions.open context mode detail model.actions
                        |> (\( next, cmd ) -> ( { model | actions = next }, Cmd.map ActionsMsg cmd, [] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        AskVoid invoice ->
            Ask.open "invoice-void" invoice model.voiding
                |> (\( voiding, cmd ) -> ( { model | voiding = voiding }, Cmd.map VoidMsg cmd, [] ))

        VoidMsg inner ->
            case Ask.update inner model.voiding of
                ( voiding, cmd, Just _ ) ->
                    let
                        ( next, sent, out ) =
                            update context (Act "void" (Actions.labels (Settings.locale context.settings)).voided) { model | voiding = voiding }
                    in
                    ( next, Cmd.batch [ Cmd.map VoidMsg cmd, sent ], out )

                ( voiding, cmd, Nothing ) ->
                    ( { model | voiding = voiding }, Cmd.map VoidMsg cmd, [] )

        Act suffix said ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    ( keys, request ) =
                        Context.write context
                            { method = "POST"
                            , url = "/api/invoices/" ++ String.fromInt model.id ++ "/" ++ suffix
                            , body = Just (Encode.object [])
                            }
                            (Decode.succeed ())
                            model.keys
                in
                ( { model | busy = True, said = said, keys = keys }
                , Transport.send (Settings.locale context.settings) request Acted
                , []
                )

        Acted reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok () ->
                    ( settled, fetch context model.tenant model.id, [ Notify Theme.Success model.said ] )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else
                        ( settled, Cmd.none, [ Notify Theme.Danger (Api.message (Settings.locale context.settings) failure) ] )


dunning : Locale -> Detail -> Machine.Machine String Event
dunning locale detail =
    let
        invoice =
            detail.invoice

        state id label terminal =
            { id = id, label = label, terminal = terminal }

        step from to label =
            { from = from, to = to, event = Event, label = label }

        current =
            case invoice.status of
                "paid" ->
                    "paid"

                "uncollectible" ->
                    "uncollectible"

                _ ->
                    if invoice.dunningStep <= 0 then
                        "open"

                    else if invoice.dunningStep == 1 then
                        "retry1"

                    else
                        "retry2"
    in
    { states =
        [ state "open" (Texts.dunningOpen locale) False
        , state "retry1" (Texts.dunningRetry locale 1) False
        , state "retry2" (Texts.dunningRetry locale 2) False
        , state "uncollectible" (Texts.statusName locale "uncollectible") False
        , state "paid" (Texts.statusName locale "paid") True
        ]
    , transitions =
        [ step "open" "retry1" (Texts.dunningFailed locale)
        , step "retry1" "retry2" (Texts.dunningFailed locale)
        , step "retry2" "uncollectible" (Texts.dunningFailed locale)
        , step "open" "paid" (Texts.dunningPaid locale)
        , step "retry1" "paid" (Texts.dunningPaid locale)
        , step "retry2" "paid" (Texts.dunningPaid locale)
        , step "uncollectible" "paid" (Texts.dunningPaid locale)
        ]
    , current = current
    }


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        actions =
            case model.detail of
                Remote.Loaded detail ->
                    [ Button.view
                        [ Button.secondary
                        , Button.id "invoice-back"
                        , Button.icon Icon.arrowLeft
                        , Button.href (Link.internal (backHref model detail))
                        , Button.settings context.settings
                        ]
                        (Texts.backLabel locale)
                    ]
                        ++ (if Context.canInTenant context "billing.invoices" then
                                [ Button.view
                                    [ Button.primary
                                    , Button.id "invoice-print"
                                    , Button.icon Icon.print
                                    , Button.href (Link.internal (Route.href (Route.PrintInvoice detail.invoice.tenantId detail.invoice.id)))
                                    , Button.settings context.settings
                                    ]
                                    (Texts.print locale)
                                ]

                            else
                                []
                           )
                        ++ manageButtons context model detail

                _ ->
                    []

        title =
            case model.detail of
                Remote.Loaded detail ->
                    detail.invoice.number

                _ ->
                    Texts.title1 locale
    in
    if model.missing then
        { header = Html.text "", body = Page.NotFound.view context }

    else
        { header = Ui.pageHeader { title = title, subtitle = Texts.subtitle1 locale, actions = actions }
        , body =
            Layout.stack [ Layout.gap 3 ]
                (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                    model.detail
                    (\detail -> body context model detail)
                )
        }


{-| Record payment, Retry, Credit note and Void: staff with `invoice.manage`, on an invoice that
can take them.
-}
manageButtons : Context -> Model -> Detail -> List (Html Msg)
manageButtons context model detail =
    let
        l =
            Actions.labels (Settings.locale context.settings)

        invoice =
            detail.invoice

        collectable =
            invoice.kind == "invoice" && (invoice.status == "open" || invoice.status == "uncollectible")

        button id label attrs msg =
            Button.view ([ Button.secondary, Button.id id, Button.ariaDisabled model.busy, Button.onClick msg, Button.settings context.settings ] ++ attrs) label
    in
    if context.user.kind /= "staff" || not (Context.can context "invoice.manage") then
        []

    else
        (if collectable then
            [ button "invoice-pay" l.pay [] (OpenDialog Actions.Pay)
            , button "invoice-retry" l.retry [] (Act "retry" l.retried)
            ]

         else
            []
        )
            ++ (if invoice.kind == "invoice" && invoice.status /= "void" && invoice.status /= "draft" then
                    [ button "invoice-credit" l.credit [] (OpenDialog Actions.Credit) ]

                else
                    []
               )
            ++ (if collectable && Money.isZero detail.paid then
                    [ button "invoice-void" l.void [ Button.danger ] (AskVoid invoice) ]

                else
                    []
               )


{-| The dialogs, for `AppShell.overlays`.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    Overlay.map ActionsMsg (Actions.overlay context model.actions)
        :: Ask.overlay context.settings VoidMsg (\invoice -> Texts.voidQuestion locale { number = invoice.number, amount = Money.toString locale invoice.total, tenant = invoice.tenantName }) model.voiding


backHref : Model -> Detail -> String
backHref model _ =
    case model.tenant of
        Just tenant ->
            Route.href (Route.TenantBilling tenant)

        Nothing ->
            Route.href Route.Invoices


body : Context -> Model -> Detail -> List (Html Msg)
body context model detail =
    let
        locale =
            Settings.locale context.settings

        invoice =
            detail.invoice

        date =
            Format.date locale

        money =
            Money.toString locale

        tenantItem =
            if context.user.kind == "staff" then
                [ DescriptionList.html (Texts.colTenant locale)
                    (Button.view
                        [ Button.link
                        , Button.id "invoice-tenant"
                        , Button.href (Link.internal (Route.href (Route.Tenant invoice.tenantId)))
                        , Button.settings context.settings
                        ]
                        invoice.tenantName
                    )
                ]

            else
                []

        creditsItem =
            case detail.creditsInvoiceId of
                Just id ->
                    [ DescriptionList.html (Texts.creditsInvoice locale)
                        (Button.view
                            [ Button.link
                            , Button.id "invoice-credits"
                            , Button.href (Link.internal (Route.href (otherRoute model id)))
                            , Button.settings context.settings
                            ]
                            detail.creditsNumber
                        )
                    ]

                Nothing ->
                    []

        retry =
            case detail.nextRetryOn of
                Just day ->
                    [ DescriptionList.text (Texts.nextRetry locale) (date day) ]

                Nothing ->
                    []
    in
    [ Card.view [ Card.title (Texts.summary locale) ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings context.settings ]
            (tenantItem
                ++ [ DescriptionList.html (Texts.colStatus locale) (Badge.view [ Badge.tone (Invoices.statusTone invoice.status), Badge.settings context.settings ] (Texts.statusName locale invoice.status))
                   , DescriptionList.text (Texts.kind locale) (Texts.kindName locale invoice.kind invoice.reason)
                   , DescriptionList.text (Texts.colIssued locale) (date invoice.issuedOn)
                   , DescriptionList.text (Texts.colDue locale) (date invoice.dueOn)
                   , DescriptionList.text (Texts.period locale) (date invoice.periodStart ++ " - " ++ date invoice.periodEnd)
                   , DescriptionList.text (Texts.reference locale) detail.paymentReference
                   , DescriptionList.text (Texts.language locale) (Texts.languageName locale detail.language)
                   ]
                ++ creditsItem
                ++ retry
            )
        ]
    , Card.view [ Card.title (Texts.linesTitle locale) ]
        [ Table.view LinesMsg
            [ Table.ariaLabel (Texts.linesTitle locale)
            , Table.settings context.settings
            , Table.unpaged
            , Table.columns (lineColumns locale)
            , Table.remote (Remote.Loaded detail.lines)
            , Table.rowId Ids.int .id
            ]
            model.lines
        , Layout.stack [ Layout.gap 1, Layout.alignEnd ]
            ([ Text.paragraph (Texts.netLine locale (money invoice.net))
             , Text.paragraph (Texts.vatLine locale detail.vatRateBp (money invoice.vat))
             ]
                ++ (if detail.vatNote /= "" then
                        [ Text.caption detail.vatNote ]

                    else
                        []
                   )
                ++ (if Money.isZero detail.balanceApplied then
                        []

                    else
                        [ Text.paragraph (Texts.balanceLine locale (money detail.balanceApplied)) ]
                   )
                ++ [ Text.strong (Texts.totalLine locale (money invoice.total))
                   , Text.paragraph (Texts.remainingLine locale (money invoice.remaining))
                   ]
            )
        ]
    , dunningCard context detail
    , paymentsCard context model detail
    , creditNotesCard context model detail
    ]


otherRoute : Model -> Int -> Route.Route
otherRoute model id =
    case model.tenant of
        Just tenant ->
            Route.TenantInvoice tenant id

        Nothing ->
            Route.Invoice id


lineColumns : Locale -> List (Table.Column Line Msg)
lineColumns locale =
    [ Table.text (Table.columnId "description") (Texts.colDescription locale) .description [ Table.minWidth 280, Table.unsortable ]
    , Table.int (Table.columnId "quantity") (Texts.colQuantity locale) .quantity [ Table.alignRight, Table.width 140, Table.unsortable ]
    , Table.text (Table.columnId "unit") (Texts.colUnit locale) (unitText locale) [ Table.alignRight, Table.width 160, Table.unsortable ]
    , Table.money (Table.columnId "amount") (Texts.colAmount locale) .amount [ Table.width 160, Table.unsortable ]
    ]


unitText : Locale -> Line -> String
unitText locale line =
    if line.unitPriceMicro == 0 then
        ""

    else
        Billing.unitPrice locale (Money.currencyOf line.amount) line.unitPriceMicro


dunningCard : Context -> Detail -> Html Msg
dunningCard context detail =
    let
        locale =
            Settings.locale context.settings
    in
    if detail.invoice.kind == "creditNote" || detail.invoice.status == "void" || detail.invoice.status == "draft" then
        Html.text ""

    else
        Card.view [ Card.title (Texts.dunningTitle locale) ]
            [ Machine.view [ Machine.id "invoice-dunning", Machine.settings context.settings ] (dunning locale detail) ]


paymentsCard : Context -> Model -> Detail -> Html Msg
paymentsCard context model detail =
    let
        locale =
            Settings.locale context.settings
    in
    if detail.invoice.kind == "creditNote" then
        Html.text ""

    else
        Card.view [ Card.title (Texts.paymentsTitle locale) ]
            [ if List.isEmpty detail.payments then
                Text.paragraph (Texts.paymentsEmpty locale)

              else
                Layout.stack [ Layout.gap 3 ]
                    [ Table.view PaymentsMsg
                        [ Table.ariaLabel (Texts.paymentsTitle locale)
                        , Table.settings context.settings
                        , Table.unpaged
                        , Table.columns
                            [ Table.dateTime (Table.columnId "at") (Texts.colAt locale) .at [ Table.width 180, Table.unsortable ]
                            , Table.badge (Table.columnId "status") (Texts.colStatus locale) (\p -> ( paymentTone p, Texts.paymentStatus locale p.status )) [ Table.width 140, Table.unsortable ]
                            , Table.text (Table.columnId "method") (Texts.colMethod locale) (.method >> Texts.paymentMethodName locale) [ Table.width 140, Table.unsortable ]
                            , Table.money (Table.columnId "amount") (Texts.colAmount locale) .amount [ Table.width 160, Table.unsortable ]
                            ]
                        , Table.remote (Remote.Loaded detail.payments)
                        , Table.rowId Ids.int .id
                        ]
                        model.payments
                    , Timeline.view [ Timeline.ariaLabel (Texts.paymentsTitle locale), Timeline.compact, Timeline.id "invoice-attempts", Timeline.settings context.settings ]
                        (List.map (attempt locale) (List.reverse detail.payments))
                    ]
            ]


paymentTone : Payment -> Theme.Tone
paymentTone payment =
    if payment.status == "succeeded" then
        Theme.Success

    else
        Theme.Danger


attempt : Locale -> Payment -> Timeline.Event Msg
attempt locale payment =
    Timeline.event ("payment-" ++ String.fromInt payment.id)
        payment.at
        (Texts.attemptLine locale (payment.status == "succeeded") (Money.toString locale payment.amount))
        |> Timeline.withTone (paymentTone payment)
        |> (if payment.status /= "succeeded" then
                Timeline.withDescription (Texts.failureText locale payment.failureCode)

            else
                identity
           )


creditNotesCard : Context -> Model -> Detail -> Html Msg
creditNotesCard context model detail =
    let
        locale =
            Settings.locale context.settings
    in
    if List.isEmpty detail.creditNotes then
        Html.text ""

    else
        Card.view [ Card.title (Texts.creditNotesTitle locale) ]
            [ Layout.stack [ Layout.gap 2 ]
                (List.map
                    (\note ->
                        Layout.row [ Layout.gap 3, Layout.alignCenter ]
                            [ Button.view
                                [ Button.link
                                , Button.id ("credit-note-" ++ String.fromInt note.id)
                                , Button.href (Link.internal (Route.href (otherRoute model note.id)))
                                , Button.settings context.settings
                                ]
                                note.number
                            , Text.caption (Format.date locale note.issuedOn)
                            , Text.strong (Money.toString locale note.total)
                            ]
                    )
                    detail.creditNotes
                )
            ]
