module Page.Billing exposing (Model, Msg, enter, init, overlays, update, view)

{-| Billing of one organisation, read form (screen 37, S19): the subscription (plan, interval,
seats, price, period, a scheduled change, the payment method, the credit balance), the upcoming
invoice, the organisation's latest invoices and the change history. S20 adds Change plan, Cancel
at period end and Resume, the scheduled-change alert and, for staff, Extend trial.
-}

import Api
import Api.Billing as Billing exposing (EstimateLine, Invoice, Next(..), Pending, Subscription, SubscriptionChange, Upcoming)
import Ask
import Billing.ChangePlan as ChangePlan
import Billing.TenantScope as TenantScope
import Billing.Trial as Trial
import Context exposing (Context, Out(..))
import Copy.Change as ChangeTexts
import Copy.Invoices as Texts
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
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
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Invoices as Invoices
import Route
import Time
import Ui


type alias Model =
    { tenant : Int
    , subscription : Remote Subscription
    , upcoming : Remote Next
    , invoices : Remote (List Invoice)
    , upcomingTable : Table.State String
    , invoicesTable : Table.State Int
    , changesTable : Table.State Int
    , change : ChangePlan.Model
    , trial : Trial.Model
    , ending : Ask.State { date : String, pending : Maybe String }
    , keys : Api.Keys
    , busy : Bool
    }


type Msg
    = GotSubscription Int (Result Api.Failure Subscription)
    | SendSim String
    | GotUpcoming Int (Result Api.Failure Next)
    | GotInvoices Int (Result Api.Failure (List Invoice))
    | Retry
    | UpcomingMsg Table.Msg
    | InvoicesMsg Table.Msg
    | ChangesMsg Table.Msg
    | Open Invoice
    | ChangeMsg ChangePlan.Msg
    | TrialMsg Trial.Msg
    | OpenChange Subscription
    | OpenTrial
    | AskEnd { date : String, pending : Maybe String }
    | EndMsg Ask.Msg
    | Send String String
    | Wrote String (Result Api.Failure ())


init : Model
init =
    { tenant = 0
    , subscription = Remote.NotAsked
    , upcoming = Remote.NotAsked
    , invoices = Remote.NotAsked
    , upcomingTable = Table.init "billing-upcoming"
    , invoicesTable = Table.init "billing-invoices"
    , changesTable = Table.init "billing-changes"
    , change = ChangePlan.init
    , trial = Trial.init
    , ending = Ask.init "billing-cancel-dialog"
    , keys = Api.initKeys
    , busy = False
    }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenant model =
    let
        base =
            if model.tenant == tenant then
                { model | subscription = Remote.refresh model.subscription, upcoming = Remote.refresh model.upcoming, invoices = Remote.refresh model.invoices }

            else
                { init | tenant = tenant, subscription = Remote.Loading, upcoming = Remote.Loading, invoices = Remote.Loading, keys = Api.initKeys }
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
        ([ Api.request { locale = locale, method = "GET", path = path "/subscription", key = "", body = Nothing, decoder = Billing.subscriptionDecoder, toMsg = GotSubscription tenant }
         , Api.request { locale = locale, method = "GET", path = path "/billing/upcoming", key = "", body = Nothing, decoder = Billing.upcomingDecoder, toMsg = GotUpcoming tenant }
         ]
            ++ (if Context.canInTenant context "billing.invoices" then
                    [ Api.request
                        { locale = locale
                        , method = "GET"
                        , path = path "/invoices?pageSize=12&sort=issued&dir=desc"
                        , key = ""
                        , body = Nothing
                        , decoder = Decode.field "items" (Decode.list Billing.invoiceDecoder)
                        , toMsg = GotInvoices tenant
                        }
                    ]

                else
                    []
               )
        )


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

        OpenChange subscription ->
            ChangePlan.open context model.tenant subscription model.change
                |> (\( next, cmd ) -> ( { model | change = next }, Cmd.map ChangeMsg cmd, [] ))

        OpenTrial ->
            Trial.open context model.tenant model.trial
                |> (\( next, cmd ) -> ( { model | trial = next }, Cmd.map TrialMsg cmd, [] ))

        AskEnd about ->
            Ask.open "billing-cancel" about model.ending
                |> (\( ending, cmd ) -> ( { model | ending = ending }, Cmd.map EndMsg cmd, [] ))

        EndMsg inner ->
            case Ask.update inner model.ending of
                ( ending, cmd, Just { date } ) ->
                    let
                        ( next, sent, out ) =
                            update context (Send "/subscription/cancel" (ChangeTexts.endingText (Settings.locale context.settings) date)) { model | ending = ending }
                    in
                    ( next, Cmd.batch [ Cmd.map EndMsg cmd, sent ], out )

                ( ending, cmd, Nothing ) ->
                    ( { model | ending = ending }, Cmd.map EndMsg cmd, [] )

        ChangeMsg inner ->
            let
                ( next, cmd, out ) =
                    ChangePlan.update context inner model.change
            in
            reloaded context next.done { model | change = { next | done = False } } (Cmd.map ChangeMsg cmd) out

        TrialMsg inner ->
            let
                ( next, cmd, out ) =
                    Trial.update context inner model.trial
            in
            reloaded context next.done { model | trial = { next | done = False } } (Cmd.map TrialMsg cmd) out

        SendSim sim ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    ( key, keys ) =
                        Api.takeKey context.keySeed model.keys
                in
                ( { model | busy = True, keys = keys }
                , Api.request
                    { locale = Settings.locale context.settings
                    , method = "PUT"
                    , path = "/api/tenants/" ++ String.fromInt model.tenant ++ "/subscription/payment-sim"
                    , key = key
                    , body = Just (Encode.object [ ( "sim", Encode.string sim ) ])
                    , decoder = Decode.succeed ()
                    , toMsg = Wrote (Texts.simSaved (Settings.locale context.settings) sim)
                    }
                , []
                )

        Send suffix said ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    ( key, keys ) =
                        Api.takeKey context.keySeed model.keys
                in
                ( { model | busy = True, keys = keys }
                , Api.request
                    { locale = Settings.locale context.settings
                    , method = "POST"
                    , path = "/api/tenants/" ++ String.fromInt model.tenant ++ suffix
                    , key = key
                    , body = Just (Encode.object [])
                    , decoder = Decode.succeed ()
                    , toMsg = Wrote said
                    }
                , []
                )

        Wrote said result ->
            let
                settled =
                    { model | busy = False, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok () ->
                    reloaded context True settled Cmd.none [ Notify Theme.Success said ]

                Err failure ->
                    if failure.status == 401 then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else
                        ( settled, Cmd.none, [ Notify Theme.Danger failure.message ] )


{-| After a change of the subscription every answer of the page is read again, and the old one stays
on the screen until it comes.
-}
reloaded : Context -> Bool -> Model -> Cmd Msg -> List Out -> ( Model, Cmd Msg, List Out )
reloaded context changed model cmd out =
    if changed then
        ( { model | subscription = Remote.refresh model.subscription, upcoming = Remote.refresh model.upcoming, invoices = Remote.refresh model.invoices }
        , Cmd.batch [ cmd, fetch context model.tenant ]
        , out
        )

    else
        ( model, cmd, out )


{-| The dialogs, for `AppShell.overlays`.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    [ Overlay.map ChangeMsg (ChangePlan.overlay context model.change)
    , Overlay.map TrialMsg (Trial.overlay context model.trial)
    ]
        ++ Ask.overlay context.settings EndMsg (ChangeTexts.endQuestion (Settings.locale context.settings)) model.ending


{-| May the person change the plan or seats (cancel = False) or cancel and resume (cancel = True)?
Staff hold `subscription.manage` for both; a member holds the tenant permission.
-}
may : Context -> Bool -> Bool
may context cancel =
    if context.user.kind == "staff" then
        Context.can context "subscription.manage"

    else
        Context.can context
            (if cancel then
                "billing.cancel"

             else
                "billing.changePlan"
            )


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
                    , Button.href (Link.internal (Route.href Route.Invoices ++ "?" ++ TenantScope.address model.tenant []))
                    , Button.settings context.settings
                    ]
                    (Texts.allInvoices locale)
                ]

            else
                []
    in
    { header = Ui.pageHeader { title = Texts.billingTitle locale, subtitle = Texts.billingIntro locale, actions = subscriptionActions context model ++ allInvoices }
    , body =
        Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                model.subscription
                (\subscription -> alerts context subscription ++ [ subscriptionCard context subscription ])
                ++ RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                    model.upcoming
                    (\next -> [ nextCard context model next ])
                ++ [ if Context.canInTenant context "billing.invoices" then
                        invoicesCard context model

                     else
                        Html.text ""
                   , case model.subscription of
                        Remote.Loaded subscription ->
                            changesCard context model subscription

                        _ ->
                            Html.text ""
                   ]
            )
    }


subscriptionActions : Context -> Model -> List (Html Msg)
subscriptionActions context model =
    -- the buttons stay while the page is read again: one of them has the focus
    case Remote.toMaybe model.subscription of
        Just subscription ->
            let
                locale =
                    Settings.locale context.settings

                button id label attrs msg =
                    Button.view ([ Button.secondary, Button.id id, Button.ariaDisabled (model.busy || Remote.isRefreshing model.subscription), Button.onClick msg, Button.settings context.settings ] ++ attrs) label

                open =
                    subscription.status /= "cancelled"
            in
            List.concat
                [ if open && may context False then
                    [ button "billing-change-plan" (ChangeTexts.changePlan locale) [ Button.primary ] (OpenChange subscription) ]

                  else
                    []
                , if open && may context True && subscription.cancelAtPeriodEnd then
                    [ button "billing-resume" (ChangeTexts.resume locale) [] (Send "/subscription/resume" (ChangeTexts.resumeDone locale)) ]

                  else if open && may context True then
                    [ button "billing-cancel" (ChangeTexts.cancelAtEnd locale) [ Button.danger ] (AskEnd { date = Format.date locale subscription.periodEnd, pending = Maybe.map (termsOf >> ChangeTexts.pendingTarget locale (termsOf subscription)) subscription.pending }) ]

                  else
                    []
                , if subscription.status == "trialing" && context.user.kind == "staff" && Context.can context "subscription.manage" then
                    [ button "billing-extend-trial" (ChangeTexts.extendTitle locale) [] OpenTrial ]

                  else
                    []
                , if context.user.kind == "staff" && Context.can context "subscription.manage" then
                    List.map
                        (\sim ->
                            button ("billing-sim-" ++ sim)
                                (Texts.simLabel locale sim)
                                (if sim == subscription.paymentSim then
                                    [ Button.primary ]

                                 else
                                    []
                                )
                                (SendSim sim)
                        )
                        [ "ok", "declined", "insufficientFunds", "expiredCard" ]

                  else
                    []
                ]

        Nothing ->
            []


alerts : Context -> Subscription -> List (Html Msg)
alerts context subscription =
    let
        locale =
            Settings.locale context.settings
    in
    List.filterMap identity
        [ subscription.pending
            |> Maybe.map
                (\p ->
                    Alert.view
                        [ Alert.tone Theme.Info
                        , Alert.title (ChangeTexts.pendingTitle locale)
                        , Alert.id "billing-pending"
                        , Alert.actions
                            [ if may context False then
                                Button.view
                                    [ Button.secondary
                                    , Button.id "billing-cancel-change"
                                    , Button.onClick (Send "/subscription/cancel-change" (ChangeTexts.cancelChangeDone locale))
                                    , Button.settings context.settings
                                    ]
                                    (ChangeTexts.cancelChange locale)

                              else
                                Html.text ""
                            ]
                        , Alert.settings context.settings
                        ]
                        (pendingText locale subscription p)
                )
        , if subscription.cancelAtPeriodEnd then
            Just (Alert.view [ Alert.tone Theme.Warning, Alert.id "billing-ending", Alert.settings context.settings ] (ChangeTexts.endingText locale (Format.date locale subscription.periodEnd)))

          else
            Nothing
        ]


{-| What the scheduled change alters, and when.
-}
pendingText : Locale -> Subscription -> Pending -> String
pendingText locale now p =
    ChangeTexts.pendingText locale (termsOf now) (termsOf p) (Format.date locale p.from)


termsOf : { a | planName : String, seats : Int, interval : String } -> { plan : String, seats : Int, interval : String }
termsOf t =
    { plan = t.planName, seats = t.seats, interval = t.interval }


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
                    [ DescriptionList.text (Texts.pendingChange locale) (pendingText locale subscription p) ]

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
             , DescriptionList.text (Texts.seats locale) (Format.int locale subscription.seats)
             , DescriptionList.text (Texts.price locale)
                (case subscription.customPrice of
                    Just custom ->
                        Texts.customPrice locale (Money.toString locale custom)

                    Nothing ->
                        Money.toString locale subscription.price
                )
             , DescriptionList.html (Texts.colStatus locale) (Badge.view [ Badge.tone (Ui.statusTone subscription.status), Badge.settings context.settings ] (Texts.subscriptionStatus locale subscription.status))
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


nextCard : Context -> Model -> Next -> Html Msg
nextCard context model next =
    let
        locale =
            Settings.locale context.settings

        none say date =
            Card.view [ Card.title (Texts.upcomingTitle locale) ]
                [ Layout.stack [ Layout.id "billing-no-upcoming" ] [ Text.paragraph (say locale (Format.date locale date)) ] ]
    in
    case next of
        NextInvoice upcoming ->
            upcomingCard context model upcoming

        SubscriptionEnds date ->
            none ChangeTexts.noneEnds date

        MovesToFree date ->
            none ChangeTexts.noneFree date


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
                , Table.rowId Ids.int .id
                ]
                model.changesTable
        ]


changeText : Locale -> SubscriptionChange -> String
changeText locale change =
    ChangeTexts.changeLine locale { kind = change.kind, fromPlan = change.fromPlan, toPlan = change.toPlan, fromSeats = change.fromSeats, toSeats = change.toSeats, fromInterval = change.fromInterval, toInterval = change.toInterval }
