module App exposing (Model, Msg(..), authenticationFailure, commandEnv, context, currentActor, currentUser, customersDid, get, onSameRoute, orderDid, ordersDid, ordersMsg, pagesMsg, persistPreferences, quotationMsg, quotationsDid, recordRoute, refreshPages, sameRoutePages, scoped, settleReply, shortcutMsg, shortcuts)

{-| Main's model, its messages and the small helpers every part of Main uses. `Pages` holds the screens' state.
-}

import Api exposing (Actor, DemoUser, Failure, User)
import Api.Print
import Api.Records exposing (Detail, Outcome, Page, Workspace)
import Api.Stock
import Api.Supply
import Browser
import Browser.Navigation as Nav
import Command
import Context exposing (Context)
import Dict
import File exposing (File)
import Json.Decode as D
import Json.Encode as E
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Page.Customer
import Page.CustomerForm
import Page.Customers as Customers
import Page.Invoices
import Page.Ledger
import Page.Order
import Page.Orders as Orders
import Page.Portal
import Page.PortalOffer
import Page.PortalOrder
import Page.PurchaseLines
import Page.Purchases
import Page.Quotation
import Page.Quotations as Quotations
import Page.Receiving
import Page.Replenishment
import Page.Request
import Page.Requests
import Page.Shipment
import Page.ShipmentBoard
import Page.Shipments
import Page.SignIn as SignIn
import Page.StockLevels
import Pages exposing (Pages, PagesMsg(..))
import Route exposing (Route)
import Screen exposing (Screen(..))
import Task
import Time


type alias Model =
    { key : Nav.Key
    , nonce : String
    , route : Route
    , shell : AppShell.State String
    , guard : LeaveGuard.Guard String Route
    , settings : Settings.Settings
    , session : Remote User
    , previousActor : Maybe Actor
    , signIn : SignIn.Model
    , userMenu : Menu.State
    , workspace : Remote Workspace
    , page : Remote Page
    , detail : Remote Detail
    , table : Table.State String
    , command : Command.State
    , generation : Int
    , notice : Maybe ( Theme.Tone, String )
    , uploading : Bool
    , customers : Customers.Model
    , query : String
    , customer : Page.Customer.Model
    , customerForm : Maybe Page.CustomerForm.Model
    , orders : Orders.Model
    , order : Page.Order.Model
    , quotation : Page.Quotation.Model
    , quotations : Quotations.Model
    , shortcuts : Shortcut.State
    , pages : Pages
    }


type Msg
    = ShellMsg AppShell.Msg
    | GuardMsg LeaveGuard.Msg
    | LinkClicked Browser.UrlRequest
    | SessionReply Int (Result Failure User)
    | WorkspaceReply Int (Result Failure Workspace)
    | PageReply Int (Result Failure Page)
    | DetailReply Int (Result Failure Detail)
    | SignInMsg SignIn.Msg
    | UserMenuMsg Menu.Msg
    | SwitchDemoUser DemoUser
    | DemoSwitched (Result Failure User)
    | Logout
    | LoggedOut (Result Failure Bool)
    | TableMsg Table.Msg
    | CommandMsg Command.Msg
    | Refresh
    | Tick Time.Posix
    | ToggleLocale
    | SetLocale Locale.Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density
    | DismissNotice
    | ChooseFile
    | FileChosen File
    | FileUploaded Int (Result Failure Outcome)
    | CustomersMsg Customers.Msg
    | CustomerMsg Page.Customer.Msg
    | CustomerFormMsg Page.CustomerForm.Msg
    | OrdersMsg Orders.Msg
    | OrderMsg Page.Order.Msg
    | QuotationMsg Page.Quotation.Msg
    | QuotationsMsg Quotations.Msg
    | ShortcutMsg Shortcut.Msg
    | PagesMsg PagesMsg
    | NoOp


currentUser : Model -> Maybe User
currentUser model =
    Remote.toMaybe model.session


currentActor : Model -> Maybe Actor
currentActor model =
    currentUser model |> Maybe.map .actor


context : Model -> User -> Context
context model user =
    Context.init model.settings user model.nonce


scoped : Model -> String -> String
scoped model =
    Api.scoped (currentActor model)


get : Model -> String -> D.Decoder a -> (Result Failure a -> Msg) -> Cmd Msg
get model path decoder toMsg =
    Api.get (scoped model path) decoder toMsg


{-| A page's state is kept while the route stays the same, and fresh on another route.
-}
onSameRoute : Route -> Model -> (Model -> a) -> a -> a
onSameRoute route model read fresh =
    if route == model.route then
        read model

    else
        fresh


{-| A step of the customer list: its commands, and the address it says the list is at now.
-}
customersDid : Model -> ( Customers.Model, Cmd Customers.Msg, Customers.Out ) -> ( Model, Cmd Msg )
customersDid model ( customers, cmd, out ) =
    listDid { model | customers = customers } (Cmd.map CustomersMsg cmd) out


{-| A step of the order list (H12), as `customersDid`.
-}
ordersMsg : Orders.Msg -> Model -> ( Model, Cmd Msg )
ordersMsg inner model =
    case currentUser model of
        Just user ->
            Orders.update (context model user) (scoped model) inner model.orders |> ordersDid model

        Nothing ->
            ( model, Cmd.none )


ordersDid : Model -> ( Orders.Model, Cmd Orders.Msg, Orders.Out ) -> ( Model, Cmd Msg )
ordersDid model ( orders, cmd, out ) =
    listDid { model | orders = orders } (Cmd.map OrdersMsg cmd) out


quotationsDid : Model -> ( Quotations.Model, Cmd Quotations.Msg, Quotations.Out ) -> ( Model, Cmd Msg )
quotationsDid model ( quotations, cmd, out ) =
    listDid { model | quotations = quotations } (Cmd.map QuotationsMsg cmd) out


pagesDid : (Pages -> Pages) -> (m -> PagesMsg) -> Model -> Cmd m -> Result () (Maybe String) -> ( Model, Cmd Msg )
pagesDid put wrap model cmd out =
    listDid { model | pages = put model.pages } (Cmd.map (wrap >> PagesMsg) cmd) out


listDid : Model -> Cmd Msg -> Result () (Maybe String) -> ( Model, Cmd Msg )
listDid next cmd out =
    case out of
        Err () ->
            ( authenticationFailure (Failure 401 "unauthenticated" "" Dict.empty) next, cmd )

        Ok (Just query) ->
            ( { next | query = query }
            , Cmd.batch
                [ cmd
                , if query == next.query then
                    Cmd.none

                  else
                    Nav.replaceUrl next.key (Route.href next.route ++ Route.withQuery query)
                ]
            )

        Ok Nothing ->
            ( next, cmd )


{-| A step of the order workspace: a 401 ends the session.
-}
orderDid : Model -> ( Page.Order.Model, Cmd Page.Order.Msg, Page.Order.Out ) -> ( Model, Cmd Msg )
orderDid model ( order, cmd, out ) =
    case out of
        Page.Order.SignedOut failure ->
            ( authenticationFailure failure { model | order = order }, Cmd.map OrderMsg cmd )

        Page.Order.Stay ->
            ( { model | order = order }, Cmd.map OrderMsg cmd )


{-| A step of the quotation workspace: a 401 ends the session.
-}
quotationDid : Model -> ( Page.Quotation.Model, Cmd Page.Quotation.Msg, Page.Quotation.Out ) -> ( Model, Cmd Msg )
quotationDid model ( quotation, cmd, out ) =
    case out of
        Page.Quotation.SignedOut failure ->
            ( authenticationFailure failure { model | quotation = quotation }, Cmd.map QuotationMsg cmd )

        Page.Quotation.Stay ->
            ( { model | quotation = quotation }, Cmd.map QuotationMsg cmd )

        Page.Quotation.Review submit ->
            -- "Save and request review": the saved revision's own `submit` form opens.
            ( { model | quotation = quotation }, Cmd.batch [ Cmd.map QuotationMsg cmd, Task.perform (\_ -> CommandMsg (Command.OpenAction submit)) (Task.succeed ()) ] )


{-| The root list of keyboard shortcuts (Klar.Shortcut: one list at the root, built from the
route): `Mod+S` saves the lines of the quotation workspace, also from inside a grid cell.
-}
shortcuts : Model -> List (Shortcut.Shortcut Msg)
shortcuts model =
    if Route.kind model.route == "quotations" && Route.record model.route /= "" then
        [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 's')) "Quotation" "Save" (QuotationMsg Page.Quotation.save) |> Shortcut.inInputs ]

    else
        []


shortcutMsg : Shortcut.Msg -> Model -> ( Model, Cmd Msg )
shortcutMsg inner model =
    case Shortcut.update (shortcuts model) inner model.shortcuts of
        ( state, Just (QuotationMsg fired) ) ->
            quotationMsg fired { model | shortcuts = state }

        ( state, _ ) ->
            ( { model | shortcuts = state }, Cmd.none )


commandEnv : Model -> Command.Env
commandEnv model =
    { nonce = model.nonce
    , scope = scoped model
    , locale = Settings.locale model.settings
    , kind = Route.kind model.route
    , record = Route.record model.route
    , revision =
        -- The record page, the order or the quotation workspace, the portal offer or the request page: whichever holds the record of the address.
        [ Remote.toMaybe model.detail, Remote.toMaybe model.quotation.quote |> Maybe.map Tuple.first, Remote.toMaybe model.order.order |> Maybe.map Tuple.first ]
            |> List.filterMap identity
            |> List.filter (\d -> d.record.id == Route.record model.route)
            |> List.head
            |> Maybe.map (.record >> .revision)
            |> orElse (Remote.toMaybe model.pages.offer |> Maybe.andThen (onRecord model .id .revision))
            |> orElse (Remote.toMaybe model.pages.request |> Maybe.andThen (onRecord model .id .revision))
            |> orElse (Remote.toMaybe model.pages.batch |> Maybe.andThen (onRecord model .id .revision))
            |> orElse (Remote.toMaybe model.pages.purchase |> Maybe.andThen (onRecord model .id .revision))
            |> Maybe.withDefault 0
    , zone = Settings.zone model.settings
    }


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback first =
    case first of
        Just _ ->
            first

        Nothing ->
            fallback


onRecord : Model -> (a -> String) -> (a -> Int) -> a -> Maybe Int
onRecord model id revision page =
    if id page == Route.record model.route then
        Just (revision page)

    else
        Nothing


{-| A message of the quotation workspace, which needs the context (its grid reads the locale).
-}
quotationMsg : Page.Quotation.Msg -> Model -> ( Model, Cmd Msg )
quotationMsg inner model =
    case currentUser model of
        Just user ->
            Page.Quotation.update (context model user) (scoped model) inner model.quotation |> quotationDid model

        Nothing ->
            ( model, Cmd.none )


authenticationFailure : Failure -> Model -> Model
authenticationFailure failure model =
    if failure.status == 401 || failure.status == 403 then
        { model
            | session = Remote.Failed (Api.failureProblem failure)
            , previousActor = currentActor model |> Maybe.map Just |> Maybe.withDefault model.previousActor
            , workspace = Remote.NotAsked
            , page = Remote.NotAsked
            , detail = Remote.NotAsked
            , generation = model.generation + 1
        }

    else
        model


{-| A reply for the current generation: a 401 or 403 ends the session, and the data is
settled unless the session ended.
-}
settleReply : Int -> Result Failure a -> Model -> (Remote a -> Model -> Model) -> (Result Failure a -> Remote a) -> ( Model, Cmd Msg )
settleReply generation result model set settled =
    if generation /= model.generation then
        ( model, Cmd.none )

    else
        let
            next =
                case result of
                    Err failure ->
                        authenticationFailure failure model

                    Ok _ ->
                        model
        in
        if currentActor next == Nothing then
            ( set Remote.NotAsked next, Cmd.none )

        else
            ( set (settled result) next, Cmd.none )


{-| The person's choices go to the browser (the port Main gives) and, signed in, to the server.
-}
persistPreferences : (String -> Cmd Msg) -> Model -> ( Model, Cmd Msg )
persistPreferences savePreferences model =
    let
        encoded =
            Settings.encodePreferences model.settings

        ( sequence, command ) =
            Command.takeSequence model.command
    in
    ( { model | command = command }
    , Cmd.batch
        [ savePreferences (E.encode 0 encoded)
        , case currentActor model of
            Just _ ->
                Api.change (model.nonce ++ "-preferences-" ++ String.fromInt sequence) "PUT" (scoped model "preferences") (Just encoded) (D.field "locale" D.string) (\_ -> NoOp)

            Nothing ->
                Cmd.none
        ]
    )


{-| Where a command's outcome goes: a customer's accepted offer is an order in the portal, and an
offer sent back for a change leaves the portal home; staff open the record's own page.
-}
recordRoute : Model -> String -> String -> Route
recordRoute model kind record =
    case ( Maybe.map .role (currentActor model), kind ) of
        ( Just "customer", "orders" ) ->
            Route model.route.org (Route.PortalOrder record)

        ( Just "customer", "quotations" ) ->
            Route model.route.org Route.Portal

        _ ->
            Route.forRecord model.route.org kind record


{-| A reply of one of the H15 screens, for the current generation: a failure of sign-in ends the session.
-}
pagesMsg : PagesMsg -> Model -> ( Model, Cmd Msg )
pagesMsg inner model =
    let
        set change remote m =
            { m | pages = change remote m.pages }

        settled current result =
            Remote.settle current (Result.mapError Api.failureProblem result)
    in
    case inner of
        HomeReply generation result ->
            settleReply generation result model (set (\r p -> { p | home = r })) (settled model.pages.home)

        OfferReply generation result ->
            settleReply generation result model (set (\r p -> { p | offer = r })) (settled model.pages.offer)

        OrderReply generation result ->
            settleReply generation result model (set (\r p -> { p | order = r })) (settled model.pages.order)

        RequestReply generation result ->
            settleReply generation result model (set (\r p -> { p | request = r })) (settled model.pages.request)

        RequestsMsg msg ->
            Page.Requests.update (scoped model) msg model.pages.requests |> requestsDid model

        BatchReply generation result ->
            settleReply generation result model (set (\r p -> { p | batch = r })) (settled model.pages.batch)

        LevelsMsg msg ->
            Page.StockLevels.update (scoped model) msg model.pages.levels |> levelsDid model

        LedgerMsg msg ->
            Page.Ledger.update (scoped model) msg model.pages.ledger |> ledgerDid model

        PurchaseReply generation result ->
            let
                before =
                    Remote.toMaybe model.pages.purchase |> Maybe.map (\p -> ( p.id, p.revision ))
            in
            settleReply generation result model (set (\r p -> { p | purchase = r })) (settled model.pages.purchase)
                |> Tuple.mapFirst
                    (\next ->
                        case Remote.toMaybe next.pages.purchase of
                            Just purchase ->
                                if before == Just ( purchase.id, purchase.revision ) then
                                    next

                                else
                                    let
                                        pages =
                                            next.pages
                                    in
                                    { next | pages = { pages | purchaseLines = Page.PurchaseLines.setRows purchase.lines pages.purchaseLines } }

                            Nothing ->
                                next
                    )

        PurchaseTabsMsg tabMsg ->
            Tabs.update tabMsg model.pages.purchaseTabs
                |> (\( tabs, cmd ) ->
                        let
                            pages =
                                model.pages
                        in
                        ( { model | pages = { pages | purchaseTabs = tabs } }, Cmd.map (PurchaseTabsMsg >> PagesMsg) cmd )
                   )

        PurchaseLinesMsg linesMsg ->
            case ( currentUser model, Remote.toMaybe model.pages.purchase ) of
                ( Just user, Just purchase ) ->
                    let
                        currency =
                            Money.currency purchase.currency |> Maybe.withDefault Money.nok

                        env =
                            { scope = scoped model, keySeed = (context model user).keySeed, path = "purchases/" ++ purchase.id ++ "/commands", revision = purchase.revision }

                        ( lines, cmd, out ) =
                            Page.PurchaseLines.update (context model user) currency env linesMsg model.pages.purchaseLines

                        pages =
                            model.pages

                        next =
                            { model | pages = { pages | purchaseLines = lines } }

                        mapped =
                            Cmd.map (PurchaseLinesMsg >> PagesMsg) cmd
                    in
                    case out of
                        Page.PurchaseLines.Saved ->
                            ( next, Cmd.batch [ mapped, Task.perform (\_ -> Refresh) (Task.succeed ()) ] )

                        Page.PurchaseLines.Unauthorized failure ->
                            ( authenticationFailure failure next, mapped )

                        Page.PurchaseLines.Idle ->
                            ( next, mapped )

                _ ->
                    ( model, Cmd.none )

        ReceivingMsg msg ->
            case currentUser model of
                Just user ->
                    Page.Receiving.update (context model user) (scoped model) msg model.pages.receiving |> receivingDid model

                Nothing ->
                    ( model, Cmd.none )

        NoteReply (Ok note) ->
            let
                pages =
                    model.pages
            in
            ( { model | pages = { pages | note = Remote.Loaded note } }, Cmd.none )

        NoteReply (Err failure) ->
            let
                pages =
                    model.pages
            in
            if failure.status == 401 then
                ( authenticationFailure failure model, Cmd.none )

            else
                ( { model | pages = { pages | note = Remote.Failed (Api.failureProblem failure) } }, Cmd.none )

        DeliveryBoardMsg msg ->
            case currentUser model of
                Just user ->
                    Page.ShipmentBoard.update (context model user) (scoped model) msg model.pages.deliveryBoard |> deliveryBoardDid model

                Nothing ->
                    ( model, Cmd.none )

        PurchasesMsg msg ->
            Page.Purchases.update (scoped model) msg model.pages.purchases |> purchasesDid model

        ShipmentMsg msg ->
            case currentUser model of
                Just user ->
                    Page.Shipment.update (context model user) (scoped model) msg model.pages.shipment |> shipmentDid model

                Nothing ->
                    ( model, Cmd.none )

        InvoicesMsg msg ->
            Page.Invoices.update (scoped model) msg model.pages.invoices |> invoicesDid model

        ShipmentsMsg msg ->
            Page.Shipments.update (scoped model) msg model.pages.shipments |> shipmentsDid model

        ReplenishmentMsg msg ->
            case currentActor model of
                Just _ ->
                    Page.Replenishment.update (scoped model) model.nonce msg model.pages.replenishment |> replenishmentDid model

                Nothing ->
                    ( model, Cmd.none )


deliveryBoardDid : Model -> ( Page.ShipmentBoard.Model, Cmd Page.ShipmentBoard.Msg, Page.ShipmentBoard.Out ) -> ( Model, Cmd Msg )
deliveryBoardDid model ( board, cmd, out ) =
    let
        pages =
            model.pages

        next =
            { model | pages = { pages | deliveryBoard = board } }

        mapped =
            Cmd.map (DeliveryBoardMsg >> PagesMsg) cmd
    in
    case out of
        Page.ShipmentBoard.Stay ->
            ( next, mapped )

        Page.ShipmentBoard.SignedOut failure ->
            ( authenticationFailure failure next, mapped )


receivingDid : Model -> ( Page.Receiving.Model, Cmd Page.Receiving.Msg, Page.Receiving.Out ) -> ( Model, Cmd Msg )
receivingDid model ( receiving, cmd, out ) =
    let
        pages =
            model.pages

        next =
            { model | pages = { pages | receiving = receiving } }

        mapped =
            Cmd.map (ReceivingMsg >> PagesMsg) cmd
    in
    case out of
        Page.Receiving.Stay ->
            ( next, mapped )

        Page.Receiving.SignedOut failure ->
            ( authenticationFailure failure next, mapped )


purchasesDid : Model -> ( Page.Purchases.Model, Cmd Page.Purchases.Msg, Page.Purchases.Out ) -> ( Model, Cmd Msg )
purchasesDid model ( purchases, cmd, out ) =
    pagesDid (\p -> { p | purchases = purchases }) PurchasesMsg model cmd out


shipmentDid : Model -> ( Page.Shipment.Model, Cmd Page.Shipment.Msg, Page.Shipment.Out ) -> ( Model, Cmd Msg )
shipmentDid model ( shipment, cmd, out ) =
    let
        pages =
            model.pages

        next =
            { model | pages = { pages | shipment = shipment } }

        mapped =
            Cmd.map (ShipmentMsg >> PagesMsg) cmd
    in
    case out of
        Page.Shipment.Stay ->
            ( next, mapped )

        Page.Shipment.SignedOut failure ->
            ( authenticationFailure failure next, mapped )


invoicesDid : Model -> ( Page.Invoices.Model, Cmd Page.Invoices.Msg, Page.Invoices.Out ) -> ( Model, Cmd Msg )
invoicesDid model ( invoices, cmd, out ) =
    pagesDid (\p -> { p | invoices = invoices }) InvoicesMsg model cmd out


shipmentsDid : Model -> ( Page.Shipments.Model, Cmd Page.Shipments.Msg, Page.Shipments.Out ) -> ( Model, Cmd Msg )
shipmentsDid model ( shipments, cmd, out ) =
    pagesDid (\p -> { p | shipments = shipments }) ShipmentsMsg model cmd out


replenishmentDid : Model -> ( Page.Replenishment.Model, Cmd Page.Replenishment.Msg, Page.Replenishment.Out ) -> ( Model, Cmd Msg )
replenishmentDid model ( replenishment, cmd, out ) =
    let
        pages =
            model.pages

        next =
            { model | pages = { pages | replenishment = replenishment } }
    in
    case out of
        Page.Replenishment.Stay ->
            ( next, Cmd.map (ReplenishmentMsg >> PagesMsg) cmd )

        Page.Replenishment.SignedOut failure ->
            ( authenticationFailure failure next, Cmd.map (ReplenishmentMsg >> PagesMsg) cmd )


requestsDid : Model -> ( Page.Requests.Model, Cmd Page.Requests.Msg, Page.Requests.Out ) -> ( Model, Cmd Msg )
requestsDid model ( requests, cmd, out ) =
    pagesDid (\p -> { p | requests = requests }) RequestsMsg model cmd out


levelsDid : Model -> ( Page.StockLevels.Model, Cmd Page.StockLevels.Msg, Page.StockLevels.Out ) -> ( Model, Cmd Msg )
levelsDid model ( levels, cmd, out ) =
    pagesDid (\p -> { p | levels = levels }) LevelsMsg model cmd out


ledgerDid : Model -> ( Page.Ledger.Model, Cmd Page.Ledger.Msg, Page.Ledger.Out ) -> ( Model, Cmd Msg )
ledgerDid model ( ledger, cmd, out ) =
    pagesDid (\p -> { p | ledger = ledger }) LedgerMsg model cmd out


{-| What the timer and a visit load for the screens of H15 (the fallback of Main's refresh). A
page of another record than the one the address names shows its loading state, not the old one.
-}
refreshPages : Maybe Screen -> Model -> Cmd Msg -> ( Model, Cmd Msg )
refreshPages screen base workspaceCmd =
    let
        pages =
            base.pages

        id =
            Route.record base.route

        generation =
            base.generation

        fresh current idOf =
            if (Remote.toMaybe current |> Maybe.map idOf) == Just id then
                Remote.refresh current

            else
                Remote.Loading

        load path decoder toMsg =
            Cmd.batch [ workspaceCmd, get base path decoder (toMsg generation >> PagesMsg) ]
    in
    case screen of
        Just ShowPortal ->
            ( { base | pages = { pages | home = Remote.refresh pages.home } }, load "portal" Page.Portal.decoder HomeReply )

        Just ShowPortalOffer ->
            ( { base | pages = { pages | offer = fresh pages.offer .id } }, load ("portal-offer/" ++ id) Page.PortalOffer.decoder OfferReply )

        Just ShowPortalOrder ->
            ( { base | pages = { pages | order = fresh pages.order .id } }, load ("portal-order/" ++ id) Page.PortalOrder.decoder OrderReply )

        Just ShowRequest ->
            ( { base | pages = { pages | request = fresh pages.request .id } }, load ("requests/" ++ id) Page.Request.decoder RequestReply )

        Just ShowRequests ->
            Page.Requests.enter (scoped base) base.query pages.requests |> requestsDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowBatch ->
            ( { base | pages = { pages | batch = fresh pages.batch .id } }, load ("stock/" ++ id) Api.Stock.batchDecoder BatchReply )

        Just ShowStockLevels ->
            Page.StockLevels.enter (scoped base) base.query pages.levels |> levelsDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowLedger ->
            Page.Ledger.enter (scoped base) base.query pages.ledger |> ledgerDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowPurchase ->
            ( { base | pages = { pages | purchase = fresh pages.purchase .id } }, load ("purchases/" ++ id) Api.Supply.purchaseDecoder PurchaseReply )

        Just ShowPurchases ->
            Page.Purchases.enter (scoped base) base.query pages.purchases |> purchasesDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowInvoices ->
            Page.Invoices.enter (scoped base) base.query pages.invoices |> invoicesDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowShipment ->
            Page.Shipment.load (scoped base) id pages.shipment |> (\( m, cmd ) -> ( { base | pages = { pages | shipment = m } }, Cmd.batch [ workspaceCmd, Cmd.map (ShipmentMsg >> PagesMsg) cmd ] ))

        Just ShowShipments ->
            Page.Shipments.enter (scoped base) base.query pages.shipments |> shipmentsDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowReceiving ->
            Page.Receiving.enter (scoped base) pages.receiving |> (\( m, cmd ) -> ( { base | pages = { pages | receiving = m } }, Cmd.batch [ workspaceCmd, Cmd.map (ReceivingMsg >> PagesMsg) cmd ] ))

        Just ShowPrint ->
            let
                doc =
                    case base.route.page of
                        Route.Print name _ ->
                            name

                        _ ->
                            ""
            in
            case ( Api.Print.path doc id, Api.Print.decoder doc id ) of
                ( Just path, Just decoder ) ->
                    ( { base | pages = { pages | note = Remote.Loading } }, Api.get (scoped base path) decoder (NoteReply >> PagesMsg) )

                _ ->
                    ( base, Cmd.none )

        Just ShowDeliveryBoard ->
            Page.ShipmentBoard.enter (scoped base) pages.deliveryBoard |> (\( m, cmd ) -> ( { base | pages = { pages | deliveryBoard = m } }, Cmd.batch [ workspaceCmd, Cmd.map (DeliveryBoardMsg >> PagesMsg) cmd ] ))

        Just ShowReplenishment ->
            Page.Replenishment.enter (scoped base) base.query pages.replenishment |> (\( m, cmd ) -> ( { base | pages = { pages | replenishment = m } }, Cmd.batch [ workspaceCmd, Cmd.map (ReplenishmentMsg >> PagesMsg) cmd ] ))

        _ ->
            ( base, workspaceCmd )


{-| The address changed its query only: the requests list follows it.
-}
sameRoutePages : Maybe Screen -> Model -> ( Model, Cmd Msg )
sameRoutePages screen model =
    case screen of
        Just ShowRequests ->
            Page.Requests.enter (scoped model) model.query model.pages.requests |> requestsDid model

        Just ShowStockLevels ->
            Page.StockLevels.enter (scoped model) model.query model.pages.levels |> levelsDid model

        Just ShowLedger ->
            Page.Ledger.enter (scoped model) model.query model.pages.ledger |> ledgerDid model

        Just ShowPurchases ->
            Page.Purchases.enter (scoped model) model.query model.pages.purchases |> purchasesDid model

        Just ShowInvoices ->
            Page.Invoices.enter (scoped model) model.query model.pages.invoices |> invoicesDid model

        Just ShowShipments ->
            Page.Shipments.enter (scoped model) model.query model.pages.shipments |> shipmentsDid model

        _ ->
            ( model, Cmd.none )
