module Page.Dashboard exposing (Model, Msg, init, refresh, update, view)

{-| The dashboard (S18, screen 2): seven tiles, four charts and the "For you" card. Every tile and
every chart is its own request with its own retry, so one failure hides nothing else. A user who
may not read the ledger (sales) asks for the receivables and "For you" only. An empty company
gets an empty state with two actions in place of the charts.
-}

import Api
import Api.Dashboard as D
import Copy
import Copy.Bills as B
import Copy.Dashboard as T
import Copy.Reports as Reports
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Theme as Theme
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { ledger : Bool
    , payables : Remote D.Payables
    , cash : Remote D.Cash
    , receivables : Remote D.Receivables
    , vat : Remote D.Vat
    , result : Remote D.ResultTile
    , bank : Remote D.Bank
    , invoiced : Remote D.Invoiced
    , months : Remote D.Months
    , aged : Remote D.Aged
    , forecast : Remote D.Forecast
    , classes : Remote D.Classes
    , forYou : Remote D.ForYou
    , close : Remote D.CloseStatus
    }


type Tile
    = TCash
    | TReceivables
    | TVat
    | TResult
    | TBank
    | TInvoiced
    | TMonths
    | TAged
    | TForecast
    | TClasses
    | TForYou
    | TClose
    | TPayables


type Msg
    = GotCash (Result Api.Failure D.Cash)
    | GotReceivables (Result Api.Failure D.Receivables)
    | GotVat (Result Api.Failure D.Vat)
    | GotResult (Result Api.Failure D.ResultTile)
    | GotBank (Result Api.Failure D.Bank)
    | GotInvoiced (Result Api.Failure D.Invoiced)
    | GotMonths (Result Api.Failure D.Months)
    | GotAged (Result Api.Failure D.Aged)
    | GotForecast (Result Api.Failure D.Forecast)
    | GotClasses (Result Api.Failure D.Classes)
    | GotForYou (Result Api.Failure D.ForYou)
    | GotPayables (Result Api.Failure D.Payables)
    | GotClose (Result Api.Failure D.CloseStatus)
    | Reload Tile
    | SelectMonth Int
    | SelectAged Int


ledgerTiles : List Tile
ledgerTiles =
    [ TCash, TVat, TResult, TBank, TInvoiced, TMonths, TAged, TForecast, TClasses, TClose, TPayables ]


{-| `permissions` decide what is asked: without `ledger.read` only the receivables and "For you".
-}
init : List String -> ( Model, Cmd Msg )
init permissions =
    let
        ledger =
            List.member "ledger.read" permissions

        asked =
            TReceivables
                :: TForYou
                :: (if ledger then
                        ledgerTiles

                    else
                        []
                   )

        start tile remote =
            if List.member tile asked then
                Remote.refresh remote

            else
                remote
    in
    ( { ledger = ledger
      , payables = start TPayables Remote.NotAsked
      , cash = start TCash Remote.NotAsked
      , receivables = start TReceivables Remote.NotAsked
      , vat = start TVat Remote.NotAsked
      , result = start TResult Remote.NotAsked
      , bank = start TBank Remote.NotAsked
      , invoiced = start TInvoiced Remote.NotAsked
      , months = start TMonths Remote.NotAsked
      , aged = start TAged Remote.NotAsked
      , forecast = start TForecast Remote.NotAsked
      , classes = start TClasses Remote.NotAsked
      , forYou = start TForYou Remote.NotAsked
      , close = start TClose Remote.NotAsked
      }
    , Cmd.batch (List.map load asked)
    )


get : String -> Decoder a -> (Result Api.Failure a -> Msg) -> Cmd Msg
get name decoder toMsg =
    Ui.get ("/api/reports/dashboard/" ++ name) decoder toMsg


load : Tile -> Cmd Msg
load tile =
    case tile of
        TCash ->
            get "cash" D.cashDecoder GotCash

        TReceivables ->
            get "receivables" D.receivablesDecoder GotReceivables

        TVat ->
            get "vat" D.vatDecoder GotVat

        TResult ->
            get "result" D.resultDecoder GotResult

        TBank ->
            get "bank" D.bankDecoder GotBank

        TInvoiced ->
            get "invoiced" D.invoicedDecoder GotInvoiced

        TMonths ->
            get "revenue-costs" D.monthsDecoder GotMonths

        TAged ->
            get "aged" D.agedDecoder GotAged

        TForecast ->
            get "cash-forecast" D.forecastDecoder GotForecast

        TClasses ->
            get "cost-classes" D.classesDecoder GotClasses

        TForYou ->
            get "for-you" D.forYouDecoder GotForYou

        TPayables ->
            get "payables" D.payablesDecoder GotPayables

        TClose ->
            get "close" D.closeDecoder GotClose


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        GotCash result ->
            settle model.cash result (\r -> { model | cash = r })

        GotReceivables result ->
            settle model.receivables result (\r -> { model | receivables = r })

        GotVat result ->
            settle model.vat result (\r -> { model | vat = r })

        GotResult result ->
            settle model.result result (\r -> { model | result = r })

        GotBank result ->
            settle model.bank result (\r -> { model | bank = r })

        GotInvoiced result ->
            settle model.invoiced result (\r -> { model | invoiced = r })

        GotMonths result ->
            settle model.months result (\r -> { model | months = r })

        GotAged result ->
            settle model.aged result (\r -> { model | aged = r })

        GotForecast result ->
            settle model.forecast result (\r -> { model | forecast = r })

        GotClasses result ->
            settle model.classes result (\r -> { model | classes = r })

        GotForYou result ->
            settle model.forYou result (\r -> { model | forYou = r })

        GotPayables result ->
            settle model.payables result (\r -> { model | payables = r })

        GotClose result ->
            settle model.close result (\r -> { model | close = r })

        Reload tile ->
            ( refreshed tile model, load tile, NoEffect )

        SelectMonth index ->
            case model.months |> Remote.toMaybe |> Maybe.andThen (List.drop index >> List.head) of
                Just m ->
                    ( model, Cmd.none, GoTo (Route.href Route.Journal ++ Url.Builder.toQuery [ Url.Builder.string "from" (m.month ++ "-01"), Url.Builder.string "to" (monthEnd m.month) ]) )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        SelectAged index ->
            case model.aged |> Remote.toMaybe |> Maybe.andThen (List.drop index >> List.head) of
                Just b ->
                    ( model
                    , Cmd.none
                    , GoTo
                        (Route.href Route.Invoices
                            ++ Url.Builder.toQuery
                                ([ ( "dueFrom", b.dueFrom ), ( "dueTo", b.dueTo ) ]
                                    |> List.filter (\( _, v ) -> v /= "")
                                    |> List.map (\( n, v ) -> Url.Builder.string n v)
                                )
                        )
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )


settle : Remote a -> Result Api.Failure a -> (Remote a -> Model) -> ( Model, Cmd Msg, Effect )
settle old result set =
    let
        ( next, effect ) =
            Ui.settle old result
    in
    ( set next, Cmd.none, effect )


{-| Ask again for every tile that was asked before. The old figures stay on screen until the new
ones arrive (S23: the polling of Main).
-}
refresh : Model -> ( Model, Cmd Msg )
refresh model =
    let
        asked =
            List.filter (\( _, isAsked ) -> isAsked)
                [ ( TCash, not (Remote.isNotAsked model.cash) )
                , ( TReceivables, not (Remote.isNotAsked model.receivables) )
                , ( TVat, not (Remote.isNotAsked model.vat) )
                , ( TResult, not (Remote.isNotAsked model.result) )
                , ( TBank, not (Remote.isNotAsked model.bank) )
                , ( TInvoiced, not (Remote.isNotAsked model.invoiced) )
                , ( TMonths, not (Remote.isNotAsked model.months) )
                , ( TAged, not (Remote.isNotAsked model.aged) )
                , ( TForecast, not (Remote.isNotAsked model.forecast) )
                , ( TClasses, not (Remote.isNotAsked model.classes) )
                , ( TForYou, not (Remote.isNotAsked model.forYou) )
                , ( TPayables, not (Remote.isNotAsked model.payables) )
                , ( TClose, not (Remote.isNotAsked model.close) )
                ]
                |> List.map Tuple.first
    in
    ( List.foldl refreshed model asked, Cmd.batch (List.map load asked) )


refreshed : Tile -> Model -> Model
refreshed tile model =
    case tile of
        TCash ->
            { model | cash = Remote.refresh model.cash }

        TReceivables ->
            { model | receivables = Remote.refresh model.receivables }

        TVat ->
            { model | vat = Remote.refresh model.vat }

        TResult ->
            { model | result = Remote.refresh model.result }

        TBank ->
            { model | bank = Remote.refresh model.bank }

        TInvoiced ->
            { model | invoiced = Remote.refresh model.invoiced }

        TMonths ->
            { model | months = Remote.refresh model.months }

        TAged ->
            { model | aged = Remote.refresh model.aged }

        TForecast ->
            { model | forecast = Remote.refresh model.forecast }

        TClasses ->
            { model | classes = Remote.refresh model.classes }

        TForYou ->
            { model | forYou = Remote.refresh model.forYou }

        TPayables ->
            { model | payables = Remote.refresh model.payables }

        TClose ->
            { model | close = Remote.refresh model.close }


monthEnd : String -> String
monthEnd month =
    case String.split "-" month |> List.filterMap String.toInt of
        [ year, m ] ->
            let
                leap =
                    (modBy 4 year == 0 && modBy 100 year /= 0) || modBy 400 year == 0

                days =
                    if m == 2 then
                        if leap then
                            29

                        else
                            28

                    else if List.member m [ 4, 6, 9, 11 ] then
                        30

                    else
                        31
            in
            month ++ "-" ++ String.fromInt days

        _ ->
            month ++ "-28"



-- VIEW


major : Money -> Float
major money =
    toFloat (Money.toMinor money) / 100


kroner : Settings -> Float -> String
kroner settings value =
    Money.fromMinor Money.nok (round (value * 100))
        |> Maybe.map (Money.toAmountString (Settings.locale settings))
        |> Maybe.withDefault (String.fromFloat value)


link : String -> Attribute
link path =
    Stat.href (Link.internal path)


type alias Attribute =
    Stat.Attribute Msg


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        empty =
            model.forYou |> Remote.toMaybe |> Maybe.map .empty |> Maybe.withDefault False
    in
    Layout.stack [ Layout.gap 4 ]
        ([ Ui.pageHeader settings
            { title = Copy.dashboard locale
            , subtitle = ""
            , back = Nothing
            , actions = []
            , badges = []
            }
         , tiles settings model
         ]
            ++ (if not model.ledger then
                    [ forYouCard settings model ]

                else if empty then
                    [ emptyCompany settings ]

                else
                    [ Layout.grid [ Layout.columns 2, Layout.minColumn 300, Layout.gap 4 ]
                        [ card (Reports.dashRevenueExpenses locale) (revenueChart settings model)
                        , card (Reports.dashAged locale) (agedChart settings model)
                        , card (T.forecastTitle locale) (forecastChart settings model)
                        , card (T.costClassesTitle locale) (classesChart settings model)
                        ]
                    , Layout.grid [ Layout.columns 2, Layout.minColumn 300, Layout.gap 4 ]
                        [ forYouCard settings model
                        , closeCard settings model
                        ]
                    ]
               )
        )


card : String -> Html Msg -> Html Msg
card title body =
    Card.view [ Card.title title, Card.headingLevel 2 ] [ body ]


tiles : Settings -> Model -> Html Msg
tiles settings model =
    let
        locale =
            Settings.locale settings

        receivables =
            Stat.view
                [ Stat.label (Reports.dashReceivables locale)
                , Stat.id "tile-receivables"
                , Stat.onRetry (Reload TReceivables)
                , Stat.remote model.receivables
                    (\r ->
                        [ Stat.money r.total
                        , Stat.caption (T.overdueCaption locale r.overdueCount (Ui.amount settings r.overdue))
                        , link (Route.href Route.Invoices ++ "?status=issued")
                        ]
                    )
                , Stat.settings settings
                ]
    in
    if model.ledger then
        Stat.row
            [ Stat.view
                [ Stat.label (Reports.dashCash locale)
                , Stat.id "tile-cash"
                , Stat.onRetry (Reload TCash)
                , Stat.remote model.cash (\c -> [ Stat.money c.balance, link (Route.href Route.Bank) ])
                , Stat.settings settings
                ]
            , receivables
            , Stat.view
                [ Stat.label (B.tileOwed locale)
                , Stat.id "tile-payables"
                , Stat.onRetry (Reload TPayables)
                , Stat.remote model.payables
                    (\p ->
                        [ Stat.money p.total
                        , Stat.caption (T.overdueCaption locale p.overdueCount (Ui.amount settings p.overdue))
                        , link (Route.href Route.Bills ++ "?status=approved")
                        ]
                    )
                , Stat.settings settings
                ]
            , Stat.view
                [ Stat.label (T.vatLabel locale)
                , Stat.id "tile-vat"
                , Stat.onRetry (Reload TVat)
                , Stat.remote model.vat (\v -> [ Stat.money v.payable, Stat.caption (T.vatCaption locale (Ui.date settings v.dueDate)), link (Route.href (Route.VatReturn v.term)) ])
                , Stat.settings settings
                ]
            , Stat.view
                [ Stat.label (T.resultLabel locale)
                , Stat.id "tile-result"
                , Stat.onRetry (Reload TResult)
                , Stat.remote model.result
                    (\r -> [ Stat.money r.result, Stat.moneyChange { current = r.result, previous = r.previous }, Stat.caption (T.margin locale (percent locale r.marginBp)), link (Route.href Route.Journal) ])
                , Stat.settings settings
                ]
            , Stat.view
                [ Stat.label (T.bankLabel locale)
                , Stat.id "tile-bank"
                , Stat.onRetry (Reload TBank)
                , Stat.remote model.bank (\b -> [ Stat.int b.open, link (Route.href Route.Bank) ])
                , Stat.settings settings
                ]
            , Stat.view
                [ Stat.label (T.invoicedLabel locale)
                , Stat.id "tile-invoiced"
                , Stat.onRetry (Reload TInvoiced)
                , Stat.remote model.invoiced
                    (\i ->
                        [ Stat.money i.amount
                        , Stat.moneyChange { current = i.amount, previous = i.previous }
                        , Stat.caption (T.invoicedCaption locale i.count)
                        , link (Route.href Route.Invoices ++ Url.Builder.toQuery [ Url.Builder.string "from" i.from, Url.Builder.string "to" i.to ])
                        ]
                    )
                , Stat.settings settings
                ]
            ]

    else
        Stat.row
            [ receivables
            , Stat.view
                [ Stat.label (T.myDrafts locale)
                , Stat.id "tile-drafts"
                , Stat.onRetry (Reload TForYou)
                , Stat.remote model.forYou (\f -> [ Stat.int f.drafts, link (Route.href Route.Invoices ++ "?status=draft") ])
                , Stat.settings settings
                ]
            , Stat.view
                [ Stat.label (T.myOverdue locale)
                , Stat.id "tile-overdue-customers"
                , Stat.onRetry (Reload TForYou)
                , Stat.remote model.forYou (\f -> [ Stat.int f.overdueCustomers, link (Route.href Route.Invoices ++ "?overdue=true") ])
                , Stat.settings settings
                ]
            ]


percent : Locale.Locale -> Int -> String
percent locale basisPoints =
    let
        tenths =
            (basisPoints + 5) // 10

        text =
            String.fromInt (tenths // 10) ++ "." ++ String.fromInt (abs (modBy 10 tenths))
    in
    Locale.pick locale { nb = String.replace "." "," text, en = text }


revenueChart : Settings -> Model -> Html Msg
revenueChart settings model =
    let
        locale =
            Settings.locale settings
    in
    Chart.comboRemote
        [ Chart.id "dashboard-revenue"
        , Chart.ariaLabel (Reports.dashRevenueExpenses locale)
        , Chart.valueFormat (kroner settings)
        , Chart.onSelect SelectMonth
        , Chart.onRetry (Reload TMonths)
        , Chart.emptyText (Reports.chartEmpty locale)
        , Chart.settings settings
        ]
        (Remote.map
            (\months ->
                let
                    days =
                        List.filterMap (\m -> Date.fromIso (m.month ++ "-01")) months
                in
                Chart.byDate days
                    [ Chart.series (Reports.dashRevenue locale) (List.map (.revenue >> major) months) |> Chart.asBars |> Chart.withTone Theme.Success
                    , Chart.series (Reports.dashExpenses locale) (List.map (.expenses >> major) months) |> Chart.asBars |> Chart.withTone Theme.Danger
                    ]
            )
            model.months
        )


agedChart : Settings -> Model -> Html Msg
agedChart settings model =
    let
        locale =
            Settings.locale settings
    in
    Chart.barRemote
        [ Chart.id "dashboard-aged"
        , Chart.ariaLabel (Reports.dashAged locale)
        , Chart.valueFormat (kroner settings)
        , Chart.valueLabels
        , Chart.hideLegend
        , Chart.onSelect SelectAged
        , Chart.onRetry (Reload TAged)
        , Chart.emptyText (Reports.chartEmpty locale)
        , Chart.settings settings
        ]
        (Remote.map
            (\buckets ->
                Chart.byCategory (List.map (.key >> Reports.ageBucket locale) buckets)
                    [ Chart.series (Reports.dashReceivables locale) (List.map (.amount >> major) buckets) |> Chart.withTone Theme.Info ]
            )
            model.aged
        )


forecastChart : Settings -> Model -> Html Msg
forecastChart settings model =
    let
        locale =
            Settings.locale settings
    in
    Chart.comboRemote
        [ Chart.id "dashboard-forecast"
        , Chart.ariaLabel (T.forecastTitle locale)
        , Chart.valueFormat (kroner settings)
        , Chart.onRetry (Reload TForecast)
        , Chart.emptyText (Reports.chartEmpty locale)
        , Chart.settings settings
        ]
        (Remote.map
            (\weeks ->
                Chart.byDate (List.filterMap (.start >> Date.fromIso) weeks)
                    [ Chart.series (T.forecastReceipts locale) (List.map (.receipts >> major) weeks) |> Chart.asBars |> Chart.withTone Theme.Success
                    , Chart.series (T.forecastPayments locale) (List.map (.payments >> major) weeks) |> Chart.asBars |> Chart.withTone Theme.Danger
                    , Chart.series (T.forecastBalance locale) (List.map (.balance >> major) weeks) |> Chart.withTone Theme.Info
                    ]
            )
            model.forecast
        )


classesChart : Settings -> Model -> Html Msg
classesChart settings model =
    let
        locale =
            Settings.locale settings
    in
    Chart.donutRemote
        [ Chart.id "dashboard-classes"
        , Chart.ariaLabel (T.costClassesTitle locale)
        , Chart.valueFormat (kroner settings)
        , Chart.onRetry (Reload TClasses)
        , Chart.emptyText (Reports.chartEmpty locale)
        , Chart.settings settings
        ]
        (Remote.map (List.map (\k -> Chart.segment (T.className locale k.class) (major k.amount))) model.classes)


approvalHref : D.ForYou -> String
approvalHref f =
    if f.approvals == 1 && f.approvalPeriod > 0 then
        Route.href (Route.PeriodDetail f.approvalPeriod)

    else
        Route.href Route.Periods


forYouCard : Settings -> Model -> Html Msg
forYouCard settings model =
    let
        locale =
            Settings.locale settings

        item text path =
            ListItem.view [ ListItem.href path ] text

        rows f =
            List.filterMap identity
                [ if f.drafts > 0 then
                    Just (item (T.forYouDrafts locale f.drafts) (Route.href Route.Invoices ++ "?status=draft"))

                  else
                    Nothing
                , if f.overdueCustomers > 0 then
                    Just (item (T.forYouOverdue locale f.overdueCustomers) (Route.href Route.Invoices ++ "?overdue=true"))

                  else
                    Nothing
                , if f.bills > 0 then
                    Just (item (T.forYouBills locale f.bills (Ui.money settings f.billsGross)) (Route.href Route.Bills ++ Url.Builder.toQuery [ Url.Builder.string "view" (B.awaitingMe locale) ]))

                  else
                    Nothing
                , if f.approvals > 0 then
                    Just (item (T.forYouApprovals locale f.approvals) (approvalHref f))

                  else
                    Nothing
                ]
    in
    Card.view [ Card.title (T.forYou locale), Card.headingLevel 2, Card.id "dashboard-for-you" ]
        (RemoteView.view
            [ RemoteView.onRetry (Reload TForYou), RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
            model.forYou
            (\f ->
                if List.isEmpty (rows f) then
                    [ Html.p [] [ Html.text (T.forYouNothing locale) ] ]

                else
                    [ ListItem.list [ ListItem.ariaLabel (T.forYou locale) ] (rows f) ]
            )
        )


closeCard : Settings -> Model -> Html Msg
closeCard settings model =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (T.closeStatus locale), Card.headingLevel 2, Card.id "dashboard-close" ]
        (RemoteView.view
            [ RemoteView.onRetry (Reload TClose), RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
            model.close
            (\c ->
                case c of
                    Nothing ->
                        [ Html.p [] [ Html.text (T.closeAllClosed locale) ] ]

                    Just p ->
                        [ Layout.stack [ Layout.gap 2 ]
                            [ Html.p [] [ Html.text (T.closeSummary locale p.label p.status p.failing p.total) ]
                            , if p.overdue then
                                Badge.view [ Badge.tone Theme.Danger, Badge.settings settings ] (T.closeOverdue locale p.due)

                              else
                                Html.p [] [ Html.text (T.closeDue locale p.due) ]
                            , Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.PeriodDetail p.id))) (T.closeOpen locale p.label)
                            ]
                        ]
            )
        )


emptyCompany : Settings -> Html Msg
emptyCompany settings =
    let
        locale =
            Settings.locale settings
    in
    EmptyState.view
        [ EmptyState.title (T.emptyTitle locale)
        , EmptyState.description (T.emptyDescription locale)
        , EmptyState.settings settings
        , EmptyState.actions
            [ Button.view [ Button.settings settings, Button.href (Link.internal (Route.href Route.BankImport)) ] (T.importBank locale)
            , Button.view [ Button.settings settings, Button.href (Link.internal (Route.href Route.InvoiceNew)) ] (T.createInvoice locale)
            ]
        ]
