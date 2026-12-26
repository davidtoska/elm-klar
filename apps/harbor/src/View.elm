module View exposing (navigation, view)

{-| Main's view: the sign-in page, or the shell with the screen the route shows for the person.
Split out of Main in H10.
-}

import Api exposing (User)
import App exposing (Model, Msg(..), context, currentUser, scoped, shortcuts)
import Browser
import Command
import Context exposing (Context)
import Copy
import Copy.Admin
import Copy.Shell as Shell
import Desk
import Html
import Klar
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Text as Text
import Live
import Page.Batch
import Page.Customer
import Page.CustomerForm
import Page.Customers as Customers
import Page.Invoices
import Page.Ledger
import Page.NoAccess
import Page.NotFound
import Page.Order
import Page.Orders as Orders
import Page.Portal
import Page.PortalOffer
import Page.PortalOrder
import Page.Print
import Page.Purchase
import Page.PurchaseLines
import Page.Purchases
import Page.Quotation
import Page.Quotations as Quotations
import Page.Receiving
import Page.Record
import Page.Replenishment
import Page.Request
import Page.Requests as Requests
import Page.Settings
import Page.Shipment
import Page.ShipmentBoard
import Page.Shipments
import Page.SignIn as SignIn
import Page.StockLevels
import Pages exposing (PagesMsg(..))
import Palette
import Route
import Screen exposing (Screen(..), screenOf)
import Ui
import Ui.ActionForm as ActionForm


navigation : Model -> List (SideNav.Entry String Msg)
navigation model =
    case currentUser model of
        Just user ->
            Ui.navigation (context model user)

        Nothing ->
            []


pageTitle : Model -> User -> String
pageTitle model user =
    Screen.title (Settings.locale model.settings) (screenOf user model.route) model.route (Remote.toMaybe model.detail |> Maybe.map (.record >> .title))


view : Model -> Browser.Document Msg
view model =
    case currentUser model of
        Nothing ->
            { title = Copy.signIn (Settings.locale model.settings) ++ " - " ++ Shell.appName
            , body = [ Klar.stylesheetFor model.settings, SignIn.view model.settings model.session model.signIn |> Html.map SignInMsg ]
            }

        Just user ->
            { title = pageTitle model user ++ " - " ++ Shell.appName
            , body =
                if screenOf user model.route == ShowPrint then
                    [ Klar.stylesheetFor model.settings, printView model ]

                else
                    [ Klar.stylesheetFor model.settings, shellView model user ]
            }


printView : Model -> Html.Html Msg
printView model =
    RemoteView.view [ RemoteView.id "print-data", RemoteView.settings model.settings ] model.pages.note (\note -> [ Page.Print.view note ])
        |> Html.div []


shellView : Model -> User -> Html.Html Msg
shellView model user =
    let
        ctx =
            context model user

        actor =
            user.actor

        organisation =
            Ui.organisationName actor
    in
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand (AppShell.brandLink { name = Shell.appName, href = Route.href (Route.home actor.org), logo = Just (Icon.sized Icon.Large Icon.layers) })
        , AppShell.userName (actor.name ++ " · " ++ Copy.Admin.roleName ctx.locale actor.role)
        , AppShell.userRole organisation
        , AppShell.userMenu (Ui.userMenu ctx UserMenuMsg model.userMenu { switchTo = SwitchDemoUser, users = SignIn.demoUsersOf model.signIn, logout = Logout, canLogout = canSignOut model ctx })
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model), SideNav.settings model.settings ] model.shell)
        , AppShell.pageTitle (pageTitle model user)
        , AppShell.banner (Text.caption (Shell.signedInAs ctx.locale organisation actor.name (Copy.Admin.roleName ctx.locale actor.role)))
        , AppShell.contentMaxWidth 1600
        , AppShell.actions (Html.map PaletteMsg (Palette.button ctx) :: Live.view ctx LiveMsg model.live ++ Ui.shellActions model.settings ToggleLocale)
        , -- The question comes last: an overlay lies over the ones before it, and it may be asked while a dialog is open.
          AppShell.overlays (orderOverlays model ctx ++ paletteOverlays model ctx ++ [ LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard ])
        , AppShell.onStrayDrop NoOp
        , AppShell.shortcuts (Shortcut.listen ShortcutMsg (shortcuts model) model.shortcuts)
        ]
        [ Layout.stack [ Layout.gap 6 ]
            [ Ui.notice model.settings DismissNotice model.notice
            , screenView model ctx
            ]
        ]


{-| Not while something is typed and not saved. The receiving desk keeps what is counted while the person looks
at another page, so leaving it asks nothing, but another person would not find it.
-}
canSignOut : Model -> Context -> Bool
canSignOut model ctx =
    not (LeaveGuard.isDirty model.guard || Command.isBusy model.command || Page.Receiving.isDirty ctx model.pages.receiving)


{-| The palette and the help list every shortcut that works on this page.
-}
paletteOverlays : Model -> Context -> List (Overlay.Overlay Msg)
paletteOverlays model ctx =
    Palette.overlays
        { ctx = ctx
        , scope = scoped model
        , href = Desk.recordHref ctx
        , canLeave = canSignOut model ctx
        }
        (shortcuts model)
        model.palette
        |> List.map (Overlay.map PaletteMsg)


orderOverlays : Model -> Context -> List (Overlay.Overlay Msg)
orderOverlays model ctx =
    case screenOf ctx.user model.route of
        ShowOrder ->
            Page.Order.overlays ctx OrderMsg model.order ++ deskOverlays model ctx ShowOrder

        ShowOrders ->
            Orders.overlays ctx OrdersMsg model.orders

        ShowReceiving ->
            Page.Receiving.overlays ctx (ReceivingMsg >> PagesMsg) model.pages.receiving

        ShowDeliveryBoard ->
            Page.ShipmentBoard.overlays ctx (DeliveryBoardMsg >> PagesMsg) model.pages.deliveryBoard

        ShowStockLevels ->
            Page.StockLevels.overlays ctx (LevelsMsg >> PagesMsg) model.pages.levels

        ShowReplenishment ->
            Page.Replenishment.overlays ctx (ReplenishmentMsg >> PagesMsg) model.pages.replenishment

        ShowPurchases ->
            Page.Purchases.overlays ctx (PurchasesMsg >> PagesMsg) model.pages.purchases

        other ->
            deskOverlays model ctx other


deskOverlays : Model -> Context -> Screen -> List (Overlay.Overlay Msg)
deskOverlays model ctx screen =
    Desk.overlays ctx screen model.pages.desk |> List.map (Overlay.map (DeskMsg >> PagesMsg))


editor : Model -> Html.Html Msg
editor model =
    model.command.editor
        |> Maybe.map (ActionForm.view model.settings model.command >> Html.map CommandMsg)
        |> Maybe.withDefault (Html.text "")


{-| The lines of a draft purchase are edited in place when the server offers `set-lines`, and not while a form
is open: its action works on the saved lines.
-}
purchaseEditor : Context -> Model -> Maybe (Html.Html Msg)
purchaseEditor ctx model =
    Remote.toMaybe model.pages.purchase
        |> Maybe.andThen
            (\purchase ->
                if List.any (\a -> a.id == "set-lines") purchase.actions && not (Command.isOpen model.command) then
                    Money.currency purchase.currency
                        |> Maybe.map (\currency -> Page.PurchaseLines.view ctx { toMsg = PurchaseLinesMsg >> PagesMsg, currency = currency } model.pages.purchaseLines)

                else
                    Nothing
            )


screenView : Model -> Context -> Html.Html Msg
screenView model ctx =
    let
        discussion =
            Desk.discussion ctx (DeskMsg >> PagesMsg) model.pages.desk
    in
    case screenOf ctx.user model.route of
        ShowNotFound path ->
            Page.NotFound.view ctx model.route.org path

        ShowNoAccess permission ->
            Page.NoAccess.view ctx permission

        ShowSettings ->
            Page.Settings.view ctx { setLocale = SetLocale, setMode = SetMode, setDensity = SetDensity }

        ShowHome ->
            deskView model ctx

        ShowReport _ ->
            deskView model ctx

        ShowSearch ->
            deskView model ctx

        ShowWork ->
            deskView model ctx

        ShowAudit ->
            deskView model ctx

        ShowPeople ->
            deskView model ctx

        ShowProducts ->
            deskView model ctx

        ShowProduct ->
            deskView model ctx

        ShowProductForm ->
            deskView model ctx

        ShowSuppliers ->
            deskView model ctx

        ShowSupplier ->
            deskView model ctx

        ShowSupplierForm ->
            deskView model ctx

        ShowRfqs ->
            deskView model ctx

        ShowRfq ->
            deskView model ctx

        ShowPortalRequest ->
            deskView model ctx

        ShowPortalPurchase ->
            deskView model ctx

        ShowRecovery ->
            deskView model ctx

        ShowRfqForm ->
            deskView model ctx

        ShowReturns ->
            deskView model ctx

        ShowReturn ->
            deskView model ctx

        ShowImportPrices ->
            deskView model ctx

        ShowReturnForm ->
            deskView model ctx

        ShowIncidents ->
            deskView model ctx

        ShowIncident ->
            deskView model ctx

        ShowCounts ->
            deskView model ctx

        ShowCount ->
            deskView model ctx

        ShowPriceList ->
            deskView model ctx

        ShowPriceChange ->
            deskView model ctx

        ShowSchedule ->
            deskView model ctx

        ShowPolicies ->
            deskView model ctx

        ShowIntegrations ->
            deskView model ctx

        ShowCustomers ->
            Customers.view ctx
                { toMsg = CustomersMsg
                , editor = editor model
                , scope = scoped model
                }
                model.customers

        ShowOrders ->
            Orders.view ctx
                { toMsg = OrdersMsg
                , command = CommandMsg
                , editor = editor model
                , blocked = Command.isOpen model.command || Command.isBusy model.command
                , scope = scoped model
                }
                model.orders

        ShowOrder ->
            Page.Order.view ctx
                { toMsg = OrderMsg
                , command = CommandMsg
                , refresh = Refresh
                , editor = editor model
                , blocked = Command.isOpen model.command || Command.isBusy model.command
                , discussion = discussion
                }
                model.order

        ShowQuotations ->
            Quotations.view ctx
                { toMsg = QuotationsMsg
                , command = CommandMsg
                , editor = editor model
                , blocked = Command.isOpen model.command || Command.isBusy model.command
                }
                model.quotations

        ShowQuotation ->
            Page.Quotation.view ctx
                { toMsg = QuotationMsg
                , command = CommandMsg
                , refresh = Refresh
                , editor = editor model
                , blocked = Command.isOpen model.command || Command.isBusy model.command
                , discussion = discussion
                }
                model.quotation

        ShowRequests ->
            Requests.view ctx
                { toMsg = RequestsMsg >> PagesMsg
                , command = CommandMsg
                , editor = editor model
                , blocked = Command.isOpen model.command || Command.isBusy model.command
                }
                model.pages.requests

        ShowRequest ->
            Page.Request.view ctx
                { command = CommandMsg
                , refresh = Refresh
                , editor = editor model
                , blocked = Command.isOpen model.command || Command.isBusy model.command
                }
                model.pages.request

        ShowStockLevels ->
            Page.StockLevels.view ctx { toMsg = LevelsMsg >> PagesMsg, scope = scoped model } model.pages.levels

        ShowLedger ->
            Page.Ledger.view ctx { toMsg = LedgerMsg >> PagesMsg, scope = scoped model } model.pages.ledger

        ShowBatch ->
            Page.Batch.view ctx
                { command = CommandMsg
                , refresh = Refresh
                , editor = editor model
                , blocked = Command.isOpen model.command || Command.isBusy model.command
                , noOp = NoOp
                }
                model.pages.batch

        ShowReceiving ->
            Page.Receiving.view ctx { toMsg = ReceivingMsg >> PagesMsg } model.pages.receiving

        ShowDeliveryBoard ->
            Page.ShipmentBoard.view ctx { toMsg = DeliveryBoardMsg >> PagesMsg } model.pages.deliveryBoard

        ShowReplenishment ->
            Page.Replenishment.view ctx { toMsg = ReplenishmentMsg >> PagesMsg } model.pages.replenishment

        ShowShipment ->
            ctxShipment ctx model

        ShowInvoice ->
            deskView model ctx

        ShowMatching ->
            deskView model ctx

        ShowInvoices ->
            Page.Invoices.view ctx { toMsg = InvoicesMsg >> PagesMsg, command = CommandMsg, editor = editor model, blocked = Command.isOpen model.command || Command.isBusy model.command, scope = scoped model } model.pages.invoices

        ShowShipments ->
            Page.Shipments.view ctx { toMsg = ShipmentsMsg >> PagesMsg } model.pages.shipments

        ShowPurchases ->
            Page.Purchases.view ctx { toMsg = PurchasesMsg >> PagesMsg } model.pages.purchases

        ShowPurchase ->
            Page.Purchase.view ctx
                { command = CommandMsg
                , refresh = Refresh
                , editor = editor model
                , blocked = Command.isOpen model.command || Command.isBusy model.command || LeaveGuard.isDirty model.guard
                , noOp = NoOp
                , tabs = model.pages.purchaseTabs
                , onTabs = PurchaseTabsMsg >> PagesMsg
                , linesEditor = purchaseEditor ctx model
                }
                model.pages.purchase

        ShowPortal ->
            Page.Portal.view ctx { refresh = Refresh } model.route.org model.pages.home

        ShowPortalOffer ->
            Page.PortalOffer.view ctx
                { command = CommandMsg
                , noOp = NoOp
                , refresh = Refresh
                , editor = editor model
                , blocked = Command.isOpen model.command || Command.isBusy model.command
                , discussion = discussion.view
                }
                model.pages.offer

        ShowPortalOrder ->
            Page.PortalOrder.view ctx { refresh = Refresh, noOp = NoOp, discussion = discussion.view } model.pages.order

        ShowCustomer ->
            Page.Customer.view ctx
                { toMsg = CustomerMsg
                , command = CommandMsg
                , refresh = Refresh
                , editor = editor model
                , blocked = Command.isOpen model.command || Command.isBusy model.command
                }
                model.customer
                model.detail

        ShowCustomerForm ->
            case model.customerForm of
                Just form ->
                    Page.CustomerForm.view ctx CustomerFormMsg form

                Nothing ->
                    Html.text ""

        ShowPrint ->
            Html.text ""

        ShowRecords ->
            Page.Record.view ctx
                { refresh = Refresh
                , chooseFile = ChooseFile
                , command = CommandMsg
                , table = TableMsg
                , noOp = NoOp
                , scope = scoped model
                , canUpload = not (List.member ctx.user.actor.role [ "auditor", "admin" ])
                , uploading = model.uploading
                , query = model.query
                }
                model.route
                model.command
                model.page
                model.detail
                model.table


ctxShipment : Context -> Model -> Html.Html Msg
ctxShipment ctx model =
    Page.Shipment.view ctx
        { toMsg = ShipmentMsg >> PagesMsg
        , command = CommandMsg
        , refresh = Refresh
        , editor = editor model
        , blocked = Command.isOpen model.command || Command.isBusy model.command
        }
        model.pages.shipment


deskView : Model -> Context -> Html.Html Msg
deskView model ctx =
    Desk.view ctx
        (DeskMsg >> PagesMsg)
        { command = CommandMsg
        , refresh = Refresh
        , editor = editor model
        , blocked = Command.isOpen model.command || Command.isBusy model.command
        , noOp = NoOp
        }
        (shortcuts model)
        (scoped model)
        (screenOf ctx.user model.route)
        model.pages.desk
