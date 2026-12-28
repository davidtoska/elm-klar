module Page.Vendor exposing (Env, Model, Msg, Out(..), enter, init, isDirty, leave, overlays, update, view)

{-| The two pages of the supplier's portal (H40): a request for offers with the supplier's own offers, and
a purchase with its lines, its days and what was reported late. Each action is a typed form in a
`Dialog`. The home is `Page.Portal`.
-}

import Api
import Api.Vendor as Vendor exposing (Offer, Purchase, Request)
import Context exposing (Context)
import Copy.Portal as P
import Copy.Vendor as T
import Date.Text
import Dialog
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Timeline as Timeline
import Page.VendorForms as Forms
import Route
import Screen exposing (Screen(..))
import Time
import Ui


type alias Env =
    { scope : String -> String, record : String, locale : Locale, seed : String }


type alias Model =
    { request : Remote Request
    , purchase : Remote Purchase
    , offer : Dialog.Model
    , day : Dialog.Model
    , delay : Dialog.Model
    }


type Msg
    = RequestReply String (Result Remote.Problem Request)
    | PurchaseReply String (Result Remote.Problem Purchase)
    | OpenOffer Request
    | OpenDay Purchase
    | OpenDelay
    | OfferMsg Dialog.Msg
    | DayMsg Dialog.Msg
    | DelayMsg Dialog.Msg
    | Again
    | TableMsg


type Out
    = Stay
    | SignedOut Remote.Problem


init : Model
init =
    { request = Remote.NotAsked
    , purchase = Remote.NotAsked
    , offer = Dialog.init "offer-dialog" (Forms.offerForm Money.nok)
    , day = Dialog.init "confirm-dialog" Forms.dayForm
    , delay = Dialog.init "delay-dialog" Forms.reasonForm
    }


isDirty : Model -> Bool
isDirty model =
    List.any Dialog.isDirty [ model.offer, model.day, model.delay ]


leave : Screen -> Model -> Model
leave screen model =
    if List.member screen [ ShowPortalRequest, ShowPortalPurchase ] then
        model

    else
        closed model


closed : Model -> Model
closed model =
    { model | offer = Dialog.reset model.offer, day = Dialog.reset model.day, delay = Dialog.reset model.delay }


{-| A record that is already here stays while it is asked for again; another one starts empty.
-}
enter : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
enter env screen model =
    let
        same idOf current =
            (Remote.toMaybe current |> Maybe.map idOf) == Just env.record
    in
    case screen of
        ShowPortalRequest ->
            if same .id model.request then
                Just ( { model | request = Remote.refresh model.request }, loadRequest env, Stay )

            else
                closed model |> (\m -> Just ( { m | request = Remote.Loading }, loadRequest env, Stay ))

        ShowPortalPurchase ->
            if same .id model.purchase then
                Just ( { model | purchase = Remote.refresh model.purchase }, loadPurchase env, Stay )

            else
                closed model |> (\m -> Just ( { m | purchase = Remote.Loading }, loadPurchase env, Stay ))

        _ ->
            Nothing


loadRequest : Env -> Cmd Msg
loadRequest env =
    Api.get (env.scope ("portal-request/" ++ env.record)) Vendor.requestDecoder (RequestReply env.record)


loadPurchase : Env -> Cmd Msg
loadPurchase env =
    Api.get (env.scope ("portal-purchase/" ++ env.record)) Vendor.purchaseDecoder (PurchaseReply env.record)


update : Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    let
        config about form send =
            { locale = env.locale, form = form, seed = env.seed, done = T.sent env.locale, record = about.id, revision = about.revision, send = send }

        did put wrap load ( dialog, cmd, out ) =
            case out of
                Dialog.Stay ->
                    ( put dialog, Cmd.map wrap cmd, Stay )

                Dialog.Saved _ ->
                    ( put dialog, Cmd.batch [ Cmd.map wrap cmd, load ], Stay )

                Dialog.SignedOut failure ->
                    ( put dialog, Cmd.map wrap cmd, SignedOut failure )

        opened put wrap ( dialog, cmd ) =
            ( put dialog, Cmd.map wrap cmd, Stay )

        onPurchase run =
            Remote.toMaybe model.purchase |> Maybe.map run |> Maybe.withDefault ( model, Cmd.none, Stay )
    in
    case msg of
        RequestReply id result ->
            answered env id result model.request (\remote -> { model | request = remote }) model

        PurchaseReply id result ->
            answered env id result model.purchase (\remote -> { model | purchase = remote }) model

        OpenOffer request ->
            Dialog.open "action-offer" (Forms.offerStart request) model.offer |> opened (\d -> { model | offer = d }) OfferMsg

        OpenDay purchase ->
            Dialog.open "action-acknowledge" (Forms.dayStart purchase) model.day |> opened (\d -> { model | day = d }) DayMsg

        OpenDelay ->
            Dialog.open "action-report-delay" Forms.reasonStart model.delay |> opened (\d -> { model | delay = d }) DelayMsg

        OfferMsg inner ->
            case Remote.toMaybe model.request of
                Just request ->
                    Dialog.update (config request (Forms.offerForm request.currency) (Forms.offerSend env.scope request)) inner model.offer
                        |> did (\d -> { model | offer = d }) OfferMsg (loadRequest env)

                Nothing ->
                    ( model, Cmd.none, Stay )

        DayMsg inner ->
            onPurchase
                (\purchase ->
                    Dialog.update (config purchase Forms.dayForm (Forms.daySend env.scope purchase)) inner model.day
                        |> did (\d -> { model | day = d }) DayMsg (loadPurchase env)
                )

        DelayMsg inner ->
            onPurchase
                (\purchase ->
                    Dialog.update (config purchase Forms.reasonForm (Forms.reasonSend env.scope purchase)) inner model.delay
                        |> did (\d -> { model | delay = d }) DelayMsg (loadPurchase env)
                )

        Again ->
            ( { model
                | request = again model.request
                , purchase = again model.purchase
              }
            , Cmd.batch [ ask model.request (loadRequest env), ask model.purchase (loadPurchase env) ]
            , Stay
            )

        TableMsg ->
            ( model, Cmd.none, Stay )


{-| Try again asks for the page that failed.
-}
again : Remote a -> Remote a
again remote =
    case remote of
        Remote.Failed _ ->
            Remote.Loading

        _ ->
            remote


ask : Remote a -> Cmd Msg -> Cmd Msg
ask remote cmd =
    case remote of
        Remote.Failed _ ->
            cmd

        _ ->
            Cmd.none


answered : Env -> String -> Result Remote.Problem a -> Remote a -> (Remote a -> Model) -> Model -> ( Model, Cmd Msg, Out )
answered env id result current put model =
    if id /= env.record then
        ( model, Cmd.none, Stay )

    else
        case result of
            Ok value ->
                ( put (Remote.Loaded value), Cmd.none, Stay )

            Err failure ->
                if Api.endsSession failure then
                    ( model, Cmd.none, SignedOut failure )

                else
                    ( put (Remote.settle current (Err failure)), Cmd.none, Stay )


overlays : Context -> Screen -> Model -> List (Overlay.Overlay Msg)
overlays ctx screen model =
    let
        locale =
            ctx.locale

        dialog wrap form title intro submit fields state =
            Dialog.view ctx form { title = title, intro = intro, submit = submit, cancel = T.cancel locale, fields = fields } state |> Overlay.map wrap
    in
    case ( screen, Remote.toMaybe model.request, Remote.toMaybe model.purchase ) of
        ( ShowPortalRequest, Just request, _ ) ->
            [ dialog OfferMsg (Forms.offerForm request.currency) (T.giveOffer locale) (T.offerIntro locale (Money.currencyCode request.currency)) (T.sendOffer locale) (Forms.offerView locale request) model.offer ]

        ( ShowPortalPurchase, _, Just purchase ) ->
            [ dialog DayMsg Forms.dayForm (T.confirm locale) (T.confirmIntro locale) (T.confirm locale) Forms.dayView model.day
            , dialog DelayMsg Forms.reasonForm (T.reportDelay locale) (T.delayIntro locale (day ctx purchase.due)) (T.reportDelay locale) Forms.reasonView model.delay
            ]

        _ ->
            []


view : Context -> Screen -> Model -> Html Msg
view ctx screen model =
    if screen == ShowPortalRequest then
        page ctx "portal-request" (\r -> ( r.number, r.product )) (requestActions ctx) (requestBody ctx) model.request

    else
        page ctx "portal-purchase" (\p -> ( p.number, p.warehouse )) (purchaseActions ctx) (purchaseBody ctx) model.purchase


page : Context -> String -> (a -> ( String, String )) -> (a -> List (Html Msg)) -> (a -> List (Html Msg)) -> Remote a -> Html Msg
page ctx id heading actions body remote =
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Remote.toMaybe remote |> Maybe.map (heading >> (\( number, name ) -> [ number, name ] |> List.filter ((/=) "") |> String.join " · ")) |> Maybe.withDefault (T.portal ctx.locale))
            , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "portal"), label = P.back ctx.locale }
            , PageHeader.actions (Remote.toMaybe remote |> Maybe.map actions |> Maybe.withDefault [])
            ]
        , Layout.stack [] (RemoteView.view [ RemoteView.id id, RemoteView.onRetry Again, RemoteView.settings ctx.settings ] remote body)
        ]


{-| The button of an action, when the server lets the supplier take it now.
-}
action : Context -> List String -> String -> Button.Attribute Msg -> Msg -> String -> List (Html Msg)
action ctx can id tone msg label =
    if List.member id can then
        [ Button.view [ tone, Button.id ("action-" ++ id), Button.onClick msg, Button.settings ctx.settings ] label ]

    else
        []


requestActions : Context -> Request -> List (Html Msg)
requestActions ctx request =
    action ctx
        request.can
        "offer"
        Button.primary
        (OpenOffer request)
        (if List.any (\o -> o.status == "submitted") request.offers then
            T.newOffer ctx.locale

         else
            T.giveOffer ctx.locale
        )


day : Context -> String -> String
day ctx =
    Date.Text.short ctx.locale


requestBody : Context -> Request -> List (Html Msg)
requestBody ctx request =
    let
        locale =
            ctx.locale
    in
    [ Layout.row [] [ Badge.status (Ui.statusTone request.status) (T.status locale request.status) ]
    , Card.view [ Card.title (T.request locale), Card.id "request-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings ctx.settings ]
            [ DescriptionList.text (T.product locale) (request.sku ++ " · " ++ request.product)
            , DescriptionList.text (T.quantity locale) (String.fromInt request.quantity)
            , DescriptionList.text (T.deliverTo locale) request.warehouse
            , DescriptionList.text (T.neededBy locale) (day ctx request.needBy)
            , DescriptionList.text (T.answerBy locale) (day ctx request.answerBy)
            , DescriptionList.text (T.message locale) request.message |> DescriptionList.fullWidth
            ]
        ]
    , Card.view [ Card.title (T.yourOffers locale), Card.subtitle (T.onlyYou locale), Card.flush, Card.id "own-offers" ] [ offersTable ctx request.offers ]
    ]


offersTable : Context -> List Offer -> Html Msg
offersTable ctx offers =
    let
        locale =
            ctx.locale

        date key label read =
            Table.text (Table.columnId key) label (read >> day ctx) [ Table.unsortable, Table.width 125 ]

        units key label read =
            Table.int (Table.columnId key) label read [ Table.alignRight, Table.width 110 ]
    in
    table ctx
        "own-offers-table"
        (T.yourOffers locale)
        (T.noOffers locale)
        .id
        [ Table.custom (Table.columnId "status") (P.status locale) (\o -> Badge.status (Ui.statusTone o.status) (T.status locale o.status)) [ Table.unsortable, Table.width 130 ]
        , Table.money (Table.columnId "price") (T.price locale) .price []
        , Table.money (Table.columnId "shipping") (T.shipping locale) .shipping []
        , units "quantity" (T.quantity locale) .quantity
        , units "minimum" (T.minimum locale) .minimum
        , date "due" (T.deliveryDay locale) .due
        , date "validUntil" (T.validUntil locale) .validUntil
        , Table.money (Table.columnId "total") (T.total locale) .total []
        ]
        offers


purchaseActions : Context -> Purchase -> List (Html Msg)
purchaseActions ctx purchase =
    Button.view [ Button.secondary, Button.id "purchase-print", Button.newTab, Button.href (Link.internal (Route.href (Route.Route ctx.user.actor.org (Route.Print "purchase-order" purchase.id)))), Button.settings ctx.settings ] (T.print ctx.locale)
        :: action ctx purchase.can "report-delay" Button.secondary OpenDelay (T.reportDelay ctx.locale)
        ++ action ctx purchase.can "acknowledge" Button.primary (OpenDay purchase) (T.confirm ctx.locale)


purchaseBody : Context -> Purchase -> List (Html Msg)
purchaseBody ctx purchase =
    let
        locale =
            ctx.locale

        cash =
            Money.toString locale
    in
    [ Layout.row [] [ Badge.status (Ui.statusTone purchase.status) (T.status locale purchase.status) ]
    , Card.view [ Card.title (T.purchase locale), Card.id "purchase-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings ctx.settings ]
            [ DescriptionList.text (T.promised locale) (day ctx purchase.due)
            , DescriptionList.text (T.asked locale) (day ctx purchase.asked)
            , DescriptionList.text (T.deliverTo locale) purchase.warehouse
            , DescriptionList.text (T.shipping locale) (cash purchase.shipping)
            , DescriptionList.text (T.total locale) (cash purchase.total)
            ]
        ]
    , Card.view [ Card.title (T.lines locale), Card.flush, Card.id "purchase-lines" ]
        [ table ctx
            "vendor-lines"
            (T.lines locale)
            (T.lines locale)
            .id
            [ Table.text (Table.columnId "product") (T.product locale) (\l -> l.sku ++ " · " ++ l.product) [ Table.minWidth 200 ]
            , Table.int (Table.columnId "quantity") (T.quantity locale) .quantity [ Table.footerSum ]
            , Table.int (Table.columnId "received") (T.received locale) .received [ Table.footerSum ]
            , Table.money (Table.columnId "price") (T.price locale) .price []
            , Table.money (Table.columnId "amount") (T.amount locale) .amount [ Table.footerSum ]
            ]
            purchase.lines
        ]
    , if List.isEmpty purchase.delays then
        Html.text ""

      else
        Card.view [ Card.title (T.delays locale), Card.id "purchase-delays" ]
            [ Timeline.view [ Timeline.settings ctx.settings ]
                (purchase.delays
                    |> List.indexedMap
                        (\n delay ->
                            Timeline.event (String.fromInt n) (Date.posixFromIso delay.at |> Maybe.withDefault (Time.millisToPosix 0)) (T.moved locale (day ctx delay.from) (day ctx delay.to))
                                |> Timeline.withDescription delay.reason
                        )
                    |> List.reverse
                )
            ]
    ]


table : Context -> String -> String -> String -> (row -> String) -> List (Table.Column row Msg) -> List row -> Html Msg
table ctx id label nothing key columns rows =
    Table.view (\_ -> TableMsg)
        [ Table.ariaLabel label
        , Table.rowId Ids.string key
        , Table.remote (Remote.Loaded rows)
        , Table.columns columns
        , Table.unpaged
        , Table.emptyState [ EmptyState.title nothing ]
        , Table.settings ctx.settings
        ]
        (Table.init id)
