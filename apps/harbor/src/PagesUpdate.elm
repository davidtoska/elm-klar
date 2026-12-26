module PagesUpdate exposing (afterCommand, again, discuss, pagesMsg, refreshPages, sameRoutePages)

{-| Main's half of the screens in `Pages`: what a reply or a message of one of them changes, and
what a visit loads.
-}

import Api exposing (Actor, DemoUser, Failure, User)
import Api.Print
import Api.Records exposing (Detail, Outcome, Page, Workspace)
import Api.Stock
import Api.Supply
import App exposing (Model, Msg(..), authenticationFailure, commandEnv, context, currentActor, currentUser, get, listDid, scoped, settleReply, viewsEnv)
import Browser
import Browser.Navigation as Nav
import Command
import Context exposing (Context)
import Desk
import DeskForms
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
import Process
import Route exposing (Route)
import Screen exposing (Screen(..), screenOf)
import Task
import Time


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
            Page.StockLevels.update (viewsEnv model) msg model.pages.levels |> levelsDid model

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
                                    case currentUser next of
                                        Just user ->
                                            { next | pages = { pages | purchaseLines = Page.PurchaseLines.received (context next user) (currencyOf purchase) (Maybe.map Tuple.first before == Just purchase.id) purchase.lines pages.purchaseLines } }
                                                |> purchaseMarked

                                        Nothing ->
                                            next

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
                        env =
                            { scope = scoped model, keySeed = (context model user).keySeed, path = "purchases/" ++ purchase.id ++ "/commands", revision = purchase.revision }

                        ( lines, cmd, out ) =
                            Page.PurchaseLines.update (context model user) (currencyOf purchase) env linesMsg model.pages.purchaseLines

                        pages =
                            model.pages

                        next =
                            purchaseMarked { model | pages = { pages | purchaseLines = lines } }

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
            Page.Purchases.update model.nonce (scoped model) msg model.pages.purchases |> purchasesDid model

        ShipmentMsg msg ->
            case currentUser model of
                Just user ->
                    Page.Shipment.update (context model user) (scoped model) msg model.pages.shipment |> shipmentDid model

                Nothing ->
                    ( model, Cmd.none )

        InvoicesMsg msg ->
            Page.Invoices.update (viewsEnv model) msg model.pages.invoices |> invoicesDid model

        ShipmentsMsg msg ->
            Page.Shipments.update (scoped model) msg model.pages.shipments |> shipmentsDid model

        DeskMsg msg ->
            case currentUser model of
                Just user ->
                    Desk.update (deskEnv model user) msg model.pages.desk |> deskDid model

                Nothing ->
                    ( model, Cmd.none )

        ReplenishmentMsg msg ->
            case currentActor model of
                Just _ ->
                    Page.Replenishment.update (scoped model) model.nonce msg model.pages.replenishment |> replenishmentDid model

                Nothing ->
                    ( model, Cmd.none )


currencyOf : Api.Supply.Purchase -> Money.Currency
currencyOf purchase =
    Money.currency purchase.currency |> Maybe.withDefault Money.nok


purchaseMarked : Model -> Model
purchaseMarked =
    App.marked
        (\ctx model ->
            Remote.toMaybe model.pages.purchase
                |> Maybe.map (\purchase -> Page.PurchaseLines.isDirty ctx (currencyOf purchase) model.pages.purchaseLines)
                |> Maybe.withDefault False
        )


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

        Page.ShipmentBoard.Address query ->
            listDid next mapped (Ok (Just query))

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
            -- An answer may come when another page is shown.
            if Route.kind model.route == "receiving" then
                listDid next mapped (Ok (Just (Page.Receiving.address receiving)))

            else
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
            { model | pages = { pages | shipment = shipment }, guard = LeaveGuard.setDirty "pick" (Page.Shipment.isDirty shipment) model.guard }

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
    pagesDid (\p -> { p | levels = levels }) LevelsMsg { model | guard = LeaveGuard.setDirty "transfer" (Page.StockLevels.isDirty levels) model.guard } cmd out


ledgerDid : Model -> ( Page.Ledger.Model, Cmd Page.Ledger.Msg, Page.Ledger.Out ) -> ( Model, Cmd Msg )
ledgerDid model ( ledger, cmd, out ) =
    pagesDid (\p -> { p | ledger = ledger }) LedgerMsg model cmd out


pagesDid : (Pages -> Pages) -> (m -> PagesMsg) -> Model -> Cmd m -> Result () (Maybe String) -> ( Model, Cmd Msg )
pagesDid put wrap model cmd out =
    listDid { model | pages = put model.pages } (Cmd.map (wrap >> PagesMsg) cmd) out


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
            Page.Requests.enter (scoped base) base.query (again pages.requests) |> requestsDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowBatch ->
            ( { base | pages = { pages | batch = fresh pages.batch .id } }, load ("stock/" ++ id) Api.Stock.batchDecoder BatchReply )

        Just ShowStockLevels ->
            Page.StockLevels.enter (viewsEnv base) base.query (again pages.levels) |> levelsDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowLedger ->
            Page.Ledger.enter (scoped base) base.query pages.ledger |> ledgerDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowPurchase ->
            ( { base | pages = { pages | purchase = fresh pages.purchase .id } }, load ("purchases/" ++ id) Api.Supply.purchaseDecoder PurchaseReply )

        Just ShowPurchases ->
            Page.Purchases.enter (scoped base) base.query (again pages.purchases) |> purchasesDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowInvoices ->
            Page.Invoices.enter (viewsEnv base) base.query (again pages.invoices) |> invoicesDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowShipment ->
            Page.Shipment.load (scoped base) id pages.shipment |> (\( m, cmd ) -> ( { base | pages = { pages | shipment = m } }, Cmd.batch [ workspaceCmd, Cmd.map (ShipmentMsg >> PagesMsg) cmd ] ))

        Just ShowShipments ->
            Page.Shipments.enter (scoped base) base.query (again pages.shipments) |> shipmentsDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

        Just ShowReceiving ->
            Page.Receiving.enter (scoped base) base.query pages.receiving |> (\( m, cmd ) -> receivingDid base ( m, cmd, Page.Receiving.Stay )) |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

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
            Page.ShipmentBoard.enter (scoped base) base.query pages.deliveryBoard |> (\( m, cmd ) -> ( { base | pages = { pages | deliveryBoard = m } }, Cmd.batch [ workspaceCmd, Cmd.map (DeliveryBoardMsg >> PagesMsg) cmd ] ))

        Just ShowReplenishment ->
            Page.Replenishment.enter (scoped base) base.query pages.replenishment |> (\( m, cmd ) -> ( { base | pages = { pages | replenishment = m } }, Cmd.batch [ workspaceCmd, Cmd.map (ReplenishmentMsg >> PagesMsg) cmd ] ))

        Just other ->
            case currentUser base |> Maybe.andThen (\user -> Desk.enter (deskEnv base user) other pages.desk) of
                Just step ->
                    deskDid base step |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

                Nothing ->
                    ( base, workspaceCmd )

        Nothing ->
            ( base, workspaceCmd )


{-| The address changed its query only: the requests list follows it.
-}
sameRoutePages : Maybe Screen -> Model -> ( Model, Cmd Msg )
sameRoutePages screen model =
    case screen of
        Just ShowRequests ->
            Page.Requests.enter (scoped model) model.query model.pages.requests |> requestsDid model

        Just ShowStockLevels ->
            Page.StockLevels.enter (viewsEnv model) model.query model.pages.levels |> levelsDid model

        Just ShowLedger ->
            Page.Ledger.enter (scoped model) model.query model.pages.ledger |> ledgerDid model

        Just ShowPurchases ->
            Page.Purchases.enter (scoped model) model.query model.pages.purchases |> purchasesDid model

        Just ShowInvoices ->
            Page.Invoices.enter (viewsEnv model) model.query model.pages.invoices |> invoicesDid model

        Just ShowShipments ->
            Page.Shipments.enter (scoped model) model.query model.pages.shipments |> shipmentsDid model

        Just ShowReceiving ->
            Page.Receiving.queryChanged (scoped model) model.query model.pages.receiving |> (\( m, cmd ) -> receivingDid model ( m, cmd, Page.Receiving.Stay ))

        Just ShowDeliveryBoard ->
            Page.ShipmentBoard.follow (scoped model) model.query model.pages.deliveryBoard |> (\( board, cmd ) -> deliveryBoardDid model ( board, cmd, Page.ShipmentBoard.Stay ))

        Just other ->
            case currentUser model |> Maybe.andThen (\user -> Desk.queryChanged (deskEnv model user) other model.pages.desk) of
                Just step ->
                    deskDid model step

                Nothing ->
                    ( model, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


deskEnv : Model -> Api.User -> Desk.Env
deskEnv model user =
    { ctx = context model user
    , scope = scoped model
    , record = Route.record model.route
    , query = model.query
    , locked = Command.isDirty model.command || Command.isBusy model.command
    }


deskDid : Model -> ( Desk.Model, Cmd Desk.Msg, Desk.Out ) -> ( Model, Cmd Msg )
deskDid model ( desk, cmd, out ) =
    let
        pages =
            model.pages

        next =
            { model | pages = { pages | desk = desk }, guard = LeaveGuard.setDirty "discussion" (DeskForms.isDirty desk) model.guard }

        mapped =
            Cmd.map (DeskMsg >> PagesMsg) cmd
    in
    case out of
        Desk.Stay ->
            ( next, mapped )

        Desk.Replace query ->
            listDid next mapped (Ok (Just query))

        Desk.Open address ->
            ( next, Cmd.batch [ mapped, Nav.pushUrl model.key address ] )

        Desk.Act action ->
            -- The queue shows its detail pane and gives it the focus; the heading of the form takes it after that.
            ( next, Cmd.batch [ mapped, Task.perform (\_ -> CommandMsg (Command.OpenAction action)) (Process.sleep 100) ] )

        Desk.CloseForm ->
            ( { next | command = Command.closeEditor next.command }, mapped )

        Desk.SignedOut failure ->
            ( authenticationFailure failure next, mapped )


{-| The discussion follows the page: every load of an order or an offer asks for its comments too. A form
that was left is dropped here too.
-}
discuss : ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
discuss ( model, cmd ) =
    case currentUser model of
        Just user ->
            Desk.discuss (deskEnv model user) (screenOf user model.route) model.pages.desk
                |> (\( desk, more ) -> deskDid model ( DeskForms.leave (Just (screenOf user model.route)) desk, more, Desk.Stay ))
                |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

        Nothing ->
            ( model, cmd )


{-| A saved action: a queue goes on to its next item, any other screen opens the record.
-}
afterCommand : Screen -> Cmd Msg -> Model -> ( Model, Cmd Msg )
afterCommand screen open model =
    case currentUser model |> Maybe.andThen (\user -> Desk.decided (deskEnv model user) screen model.pages.desk) of
        Just ( desk, cmd ) ->
            deskDid model ( desk, cmd, Desk.Stay )

        Nothing ->
            ( model, open )


{-| A list that is entered, or whose rows may have changed, asks the server again also when its
address is the one it already shows. (The ledger only grows at its top and keeps its scroll place.)
-}
again : { list | asked : Bool } -> { list | asked : Bool }
again list =
    { list | asked = False }
