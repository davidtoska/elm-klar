module Page.Billing exposing (Model, Msg, enter, init, update, view)

{-| Billing of one organisation, read form (screen 37, S19): the subscription (plan, interval,
seats, price, period, a scheduled change, the payment method, the credit balance), the upcoming
invoice, the organisation's latest invoices and the change history. Changes to the plan are S20.
-}

import Api
import Api.Billing as Billing exposing (EstimateLine, Invoice, Subscription, SubscriptionChange, Upcoming)
import Context exposing (Context, Out(..))
import Copy.Invoices as Texts
import Html exposing (Html)
import Json.Decode as Decode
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
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Page.Invoices as Invoices
import Route
import Time
import Ui


type alias Model =
    { tenant : Int
    , subscription : Remote Subscription
    , upcoming : Remote Upcoming
    , invoices : Remote (List Invoice)
    , upcomingTable : Table.State String
    , invoicesTable : Table.State Int
    , changesTable : Table.State Int
    }


type Msg
    = GotSubscription Int (Result Api.Failure Subscription)
    | GotUpcoming Int (Result Api.Failure Upcoming)
    | GotInvoices Int (Result Api.Failure (List Invoice))
    | Retry
    | UpcomingMsg Table.Msg
    | InvoicesMsg Table.Msg
    | ChangesMsg Table.Msg
    | Open Invoice


init : Model
init =
    { tenant = 0
    , subscription = Remote.NotAsked
    , upcoming = Remote.NotAsked
    , invoices = Remote.NotAsked
    , upcomingTable = Table.init "billing-upcoming"
    , invoicesTable = Table.init "billing-invoices"
    , changesTable = Table.init "billing-changes"
    }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenant model =
    let
        base =
            if model.tenant == tenant then
                { model | subscription = Remote.refresh model.subscription, upcoming = Remote.refresh model.upcoming, invoices = Remote.refresh model.invoices }

            else
                { init | tenant = tenant, subscription = Remote.Loading, upcoming = Remote.Loading, invoices = Remote.Loading }
    in
    ( base, fetch context tenant, [] )


fetch : Context -> Int -> Cmd Msg
fetch context tenant =
    let
        locale =
            Settings.locale context.settings

        path tail =
            "/api/tenants/" ++ String.fromInt tenant ++ tail
    in
    Cmd.batch
        [ Api.request { locale = locale, method = "GET", path = path "/subscription", key = "", body = Nothing, decoder = Billing.subscriptionDecoder, toMsg = GotSubscription tenant }
        , Api.request { locale = locale, method = "GET", path = path "/billing/upcoming", key = "", body = Nothing, decoder = Billing.upcomingDecoder, toMsg = GotUpcoming tenant }
        , Api.request
            { locale = locale
            , method = "GET"
            , path = path "/invoices?pageSize=12&sort=issued&dir=desc"
            , key = ""
            , body = Nothing
            , decoder = Decode.field "items" (Decode.list Billing.invoiceDecoder)
            , toMsg = GotInvoices tenant
            }
        ]


settle : Remote a -> Result Api.Failure a -> ( Remote a, List Out )
settle current result =
    case result of
        Ok value ->
            ( Remote.Loaded value, [] )

        Err failure ->
            if failure.status == 401 then
                ( current, [ SessionEnded ] )

            else
                ( Remote.settle current (Err (Api.toProblem failure)), [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        GotSubscription tenant result ->
            if tenant /= model.tenant then
                ( model, Cmd.none, [] )

            else
                settle model.subscription result |> (\( value, out ) -> ( { model | subscription = value }, Cmd.none, out ))

        GotUpcoming tenant result ->
            if tenant /= model.tenant then
                ( model, Cmd.none, [] )

            else
                settle model.upcoming result |> (\( value, out ) -> ( { model | upcoming = value }, Cmd.none, out ))

        GotInvoices tenant result ->
            if tenant /= model.tenant then
                ( model, Cmd.none, [] )

            else
                settle model.invoices result |> (\( value, out ) -> ( { model | invoices = value }, Cmd.none, out ))

        Retry ->
            ( { model | subscription = Remote.Loading, upcoming = Remote.Loading, invoices = Remote.Loading }, fetch context model.tenant, [] )

        UpcomingMsg inner ->
            Table.update inner model.upcomingTable |> (\( table, cmd ) -> ( { model | upcomingTable = table }, Cmd.map UpcomingMsg cmd, [] ))

        InvoicesMsg inner ->
            Table.update inner model.invoicesTable |> (\( table, cmd ) -> ( { model | invoicesTable = table }, Cmd.map InvoicesMsg cmd, [] ))

        ChangesMsg inner ->
            Table.update inner model.changesTable |> (\( table, cmd ) -> ( { model | changesTable = table }, Cmd.map ChangesMsg cmd, [] ))

        Open invoice ->
            ( model, Cmd.none, [ Go (Route.href (Route.TenantInvoice model.tenant invoice.id)) ] )


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        allInvoices =
            if context.user.kind == "staff" && Context.can context "invoice.read" then
                [ Button.view
                    [ Button.secondary
                    , Button.id "billing-all-invoices"
                    , Button.icon Icon.fileText
                    , Button.href (Link.internal (Route.href Route.Invoices ++ "?tenant=" ++ String.fromInt model.tenant))
                    , Button.settings context.settings
                    ]
                    (Texts.allInvoices locale)
                ]

            else
                []
    in
    { header = Ui.pageHeader { title = Texts.billingTitle locale, subtitle = Texts.billingIntro locale, actions = allInvoices }
    , body =
        Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                model.subscription
                (\subscription -> [ subscriptionCard context subscription ])
                ++ RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                    model.upcoming
                    (\upcoming -> [ upcomingCard context model upcoming ])
                ++ [ invoicesCard context model
                   , case model.subscription of
                        Remote.Loaded subscription ->
                            changesCard context model subscription

                        _ ->
                            Html.text ""
                   ]
            )
    }


subscriptionCard : Context -> Subscription -> Html Msg
subscriptionCard context subscription =
    let
        locale =
            Settings.locale context.settings

        date =
            Format.date locale

        pending =
            case subscription.pending of
                Just p ->
                    [ DescriptionList.text (Texts.pendingChange locale) (Texts.pendingText locale { plan = p.planName, seats = p.seats, interval = p.interval, from = date p.from }) ]

                Nothing ->
                    []

        ending =
            if subscription.cancelAtPeriodEnd then
                [ DescriptionList.text (Texts.endsOn locale) (date subscription.periodEnd) ]

            else
                []
    in
    Card.view [ Card.title (Texts.subscriptionTitle locale) ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings context.settings ]
            ([ DescriptionList.text (Texts.plan locale) subscription.planName
             , DescriptionList.text (Texts.interval locale) (Texts.intervalName locale subscription.interval)
             , DescriptionList.text (Texts.seats locale) (String.fromInt subscription.seats)
             , DescriptionList.text (Texts.price locale)
                (case subscription.customPrice of
                    Just custom ->
                        Texts.customPrice locale (Money.toString locale custom)

                    Nothing ->
                        Money.toString locale subscription.price
                )
             , DescriptionList.html (Texts.colStatus locale) (Badge.view [ Badge.settings context.settings ] (Texts.subscriptionStatus locale subscription.status))
             , DescriptionList.text (Texts.period locale) (date subscription.periodStart ++ " - " ++ date subscription.periodEnd)
             , DescriptionList.text (Texts.paymentMethod locale) (Texts.methodText locale subscription.paymentMethod subscription.cardLast4)
             , DescriptionList.text (Texts.creditBalance locale) (Money.toString locale subscription.creditBalance)
             ]
                ++ pending
                ++ ending
            )
        ]


lineColumns : Locale -> List (Table.Column EstimateLine Msg)
lineColumns locale =
    [ Table.text (Table.columnId "description") (Texts.colDescription locale) .description [ Table.minWidth 280, Table.unsortable ]
    , Table.int (Table.columnId "quantity") (Texts.colQuantity locale) .quantity [ Table.alignRight, Table.width 140, Table.unsortable ]
    , Table.money (Table.columnId "amount") (Texts.colAmount locale) .amount [ Table.width 160, Table.unsortable ]
    ]


upcomingCard : Context -> Model -> Upcoming -> Html Msg
upcomingCard context model upcoming =
    let
        locale =
            Settings.locale context.settings

        money =
            Money.toString locale
    in
    Card.view [ Card.title (Texts.upcomingTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.caption (Texts.upcomingIntro locale (Format.date locale upcoming.issueOn) (Format.date locale upcoming.periodStart ++ " - " ++ Format.date locale upcoming.periodEnd))
            , Table.view UpcomingMsg
                [ Table.ariaLabel (Texts.upcomingTitle locale)
                , Table.settings context.settings
                , Table.unpaged
                , Table.columns (lineColumns locale)
                , Table.remote (Remote.Loaded upcoming.lines)
                , Table.rowId Ids.string (\l -> l.kind ++ l.metric ++ l.description)
                ]
                model.upcomingTable
            , Layout.stack [ Layout.gap 1, Layout.alignEnd ]
                ([ Text.paragraph (Texts.netLine locale (money upcoming.net))
                 , Text.paragraph (Texts.vatLine locale upcoming.vatRateBp (money upcoming.vat))
                 ]
                    ++ (if upcoming.vatNote /= "" then
                            [ Text.caption upcoming.vatNote ]

                        else
                            []
                       )
                    ++ (if Money.isZero upcoming.balanceApplied then
                            []

                        else
                            [ Text.paragraph (Texts.balanceLine locale (money upcoming.balanceApplied)) ]
                       )
                    ++ [ Text.strong (Texts.dueLine locale (money upcoming.due)) ]
                )
            ]
        ]


invoicesCard : Context -> Model -> Html Msg
invoicesCard context model =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.invoicesTitle locale) ]
        (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
            model.invoices
            (\invoices ->
                [ Table.view InvoicesMsg
                    [ Table.ariaLabel (Texts.invoicesTitle locale)
                    , Table.settings context.settings
                    , Table.unpaged
                    , Table.columns
                        [ Table.text (Table.columnId "number") (Texts.colNumber locale) .number [ Table.width 170, Table.unsortable ]
                        , Table.badge (Table.columnId "status") (Texts.colStatus locale) (\i -> ( Invoices.statusTone i.status, Texts.statusName locale i.status )) [ Table.width 140, Table.unsortable ]
                        , Table.date (Table.columnId "issued") (Texts.colIssued locale) .issuedOn [ Table.width 120, Table.unsortable ]
                        , Table.date (Table.columnId "due") (Texts.colDue locale) .dueOn [ Table.width 120, Table.unsortable ]
                        , Table.money (Table.columnId "total") (Texts.colTotal locale) .total [ Table.width 140, Table.unsortable ]
                        , Table.money (Table.columnId "remaining") (Texts.colRemaining locale) .remaining [ Table.width 140, Table.unsortable ]
                        ]
                    , Table.remote (Remote.Loaded invoices)
                    , Table.rowId Ids.int .id
                    , Table.onRowClick Open
                    ]
                    model.invoicesTable
                ]
            )
        )


changesCard : Context -> Model -> Subscription -> Html Msg
changesCard context model subscription =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.changesTitle locale) ]
        [ if List.isEmpty subscription.changes then
            Text.paragraph (Texts.changesEmpty locale)

          else
            Table.view ChangesMsg
                [ Table.ariaLabel (Texts.changesTitle locale)
                , Table.settings context.settings
                , Table.unpaged
                , Table.columns
                    [ Table.dateTime (Table.columnId "at") (Texts.colAt locale) .at [ Table.width 180, Table.unsortable ]
                    , Table.text (Table.columnId "change") (Texts.colChange locale) (changeText locale) [ Table.minWidth 300, Table.unsortable ]
                    , Table.text (Table.columnId "user") (Texts.colUser locale) .userName [ Table.width 180, Table.unsortable ]
                    ]
                , Table.remote (Remote.Loaded subscription.changes)
                , Table.rowId Ids.int (\c -> Time.posixToMillis c.at)
                ]
                model.changesTable
        ]


changeText : Locale -> SubscriptionChange -> String
changeText locale change =
    Texts.changeLine locale { kind = change.kind, fromPlan = change.fromPlan, toPlan = change.toPlan, fromSeats = change.fromSeats, toSeats = change.toSeats }
