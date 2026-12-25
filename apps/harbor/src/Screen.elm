module Screen exposing (Screen(..), isNoAccess, screenOf, title)

{-| Which screen a route shows for a person: the permission of the route first, then the page.
-}

import Api exposing (User)
import Copy
import Copy.Import
import Copy.Recovery
import Copy.Shell as Shell
import Klar.Locale exposing (Locale)
import Route exposing (Route)


{-| What the route shows for this person.
-}
type Screen
    = ShowNotFound String
    | ShowNoAccess String
    | ShowSettings
    | ShowHome
    | ShowWork
    | ShowReport String
    | ShowSearch
    | ShowAudit
    | ShowPeople
    | ShowRecords
    | ShowCustomers
    | ShowCustomer
    | ShowCustomerForm
    | ShowOrders
    | ShowOrder
    | ShowQuotation
    | ShowQuotations
    | ShowRequests
    | ShowRequest
    | ShowPortal
    | ShowPortalOffer
    | ShowPortalOrder
    | ShowPortalRequest
    | ShowPortalPurchase
    | ShowRecovery
    | ShowStockLevels
    | ShowBatch
    | ShowLedger
    | ShowReplenishment
    | ShowReceiving
    | ShowDeliveryBoard
    | ShowShipments
    | ShowInvoices
    | ShowInvoice
    | ShowMatching
    | ShowShipment
    | ShowPrint
    | ShowPurchases
    | ShowPurchase
    | ShowProducts
    | ShowProduct
    | ShowProductForm
    | ShowSuppliers
    | ShowSupplier
    | ShowSupplierForm
    | ShowRfqs
    | ShowRfq
    | ShowRfqForm
    | ShowReturns
    | ShowReturn
    | ShowReturnForm
    | ShowIncidents
    | ShowIncident
    | ShowCounts
    | ShowCount
    | ShowPriceList
    | ShowPriceChange
    | ShowImportPrices
    | ShowSchedule
    | ShowPolicies
    | ShowIntegrations


screenOf : User -> Route -> Screen
screenOf user route =
    case Route.permission route of
        Just permission ->
            if List.member permission user.permissions then
                allowedScreen user route

            else
                ShowNoAccess permission

        Nothing ->
            allowedScreen user route


allowedScreen : User -> Route -> Screen
allowedScreen user route =
    let
        -- The catalogue's counts need sales.read; a customer, a supplier and the administrator keep the plain list.
        catalogue page =
            if List.member "sales.read" user.permissions && not (List.member user.actor.role [ "customer", "supplier" ]) then
                page

            else
                ShowRecords

        -- What an incident holds is not shown to a customer, who keeps the plain records of its own.
        internal page =
            if user.actor.role == "customer" then
                ShowRecords

            else
                page

        -- A supplier keeps the plain records of its own scope; a request and a purchase have pages in its portal (H40).
        sourcing page =
            if user.actor.role == "supplier" then
                ShowRecords

            else
                page

        -- The portal answers customers and suppliers only; staff who follow such a link keep their session.
        -- A customer's own offers and orders have pages in the portal; the staff pages hold what a customer may not see.
        own staff page =
            if user.actor.role == "customer" then
                page

            else
                staff

        portal page =
            if List.member user.actor.role [ "customer", "supplier" ] then
                page

            else
                ShowNoAccess "portal"
    in
    case route.page of
        Route.Home ->
            if List.member user.actor.role [ "customer", "supplier" ] then
                ShowPortal

            else
                ShowHome

        Route.Work ->
            ShowWork

        Route.Portal ->
            portal ShowPortal

        Route.PortalOffer _ ->
            portal ShowPortalOffer

        Route.PortalOrder _ ->
            portal ShowPortalOrder

        Route.Recovery _ ->
            if List.member user.actor.role [ "customer", "supplier" ] then
                ShowNoAccess "sales.read"

            else
                ShowRecovery

        Route.Report "receivables" ->
            if List.member "finance.read" user.permissions then
                ShowReport "receivables"

            else
                ShowNoAccess "finance.read"

        Route.Report name ->
            ShowReport name

        Route.Print _ _ ->
            ShowPrint

        Route.Search ->
            ShowSearch

        Route.Settings ->
            ShowSettings

        Route.Audit ->
            ShowAudit

        Route.Kind "memberships" ->
            ShowPeople

        Route.Kind "customers" ->
            ShowCustomers

        Route.Kind "orders" ->
            own ShowOrders ShowPortal

        Route.Kind "quotations" ->
            own ShowQuotations ShowPortal

        Route.Kind "requests" ->
            ShowRequests

        Route.Kind "stock" ->
            ShowStockLevels

        Route.Kind "movements" ->
            ShowLedger

        Route.Kind "replenishment" ->
            ShowReplenishment

        Route.Kind "receiving" ->
            ShowReceiving

        Route.Kind "delivery-board" ->
            ShowDeliveryBoard

        Route.Kind "policies" ->
            ShowPolicies

        Route.Kind "outbox" ->
            ShowIntegrations

        Route.Kind "schedule" ->
            if user.actor.role == "customer" then
                ShowNoAccess "delivery.read"

            else
                ShowSchedule

        Route.Kind "shipments" ->
            ShowShipments

        Route.Kind "invoices" ->
            ShowInvoices

        Route.Kind "matching" ->
            ShowMatching

        Route.Kind "purchases" ->
            ShowPurchases

        Route.Kind "products" ->
            catalogue ShowProducts

        Route.Kind "suppliers" ->
            sourcing ShowSuppliers

        Route.Kind "rfqs" ->
            sourcing ShowRfqs

        Route.Kind "returns" ->
            ShowReturns

        Route.Kind "counts" ->
            internal ShowCounts

        Route.Kind "incidents" ->
            internal ShowIncidents

        Route.Kind _ ->
            ShowRecords

        Route.Item "suppliers" "new" ->
            ShowSupplierForm

        Route.Item "suppliers" _ ->
            sourcing ShowSupplier

        Route.Item "rfqs" "new" ->
            ShowRfqForm

        Route.Item "rfqs" _ ->
            if user.actor.role == "supplier" then
                ShowPortalRequest

            else
                ShowRfq

        Route.Item "counts" _ ->
            internal ShowCount

        Route.Item "price-lists" _ ->
            internal ShowPriceList

        Route.Item "price-changes" _ ->
            internal ShowPriceChange

        Route.Item "imports" "prices" ->
            ShowImportPrices

        Route.Item "returns" "new" ->
            ShowReturnForm

        Route.Item "returns" _ ->
            ShowReturn

        Route.Item "incidents" _ ->
            internal ShowIncident

        Route.Item "customers" "new" ->
            ShowCustomerForm

        Route.Item "customers" _ ->
            ShowCustomer

        Route.Item "orders" _ ->
            own ShowOrder ShowPortalOrder

        Route.Item "quotations" _ ->
            own ShowQuotation ShowPortalOffer

        Route.Item "requests" _ ->
            ShowRequest

        Route.Item "policies" _ ->
            ShowPolicies

        Route.Item "stock" _ ->
            ShowBatch

        Route.Item "purchases" _ ->
            if user.actor.role == "supplier" then
                ShowPortalPurchase

            else
                ShowPurchase

        Route.Item "invoices" _ ->
            ShowInvoice

        Route.Item "shipments" _ ->
            ShowShipment

        Route.Item "products" "new" ->
            catalogue ShowProductForm

        Route.Item "products" _ ->
            catalogue ShowProduct

        Route.Item _ _ ->
            ShowRecords

        Route.Edit "products" _ ->
            catalogue ShowProductForm

        Route.Edit "suppliers" _ ->
            ShowSupplierForm

        Route.Edit _ _ ->
            ShowCustomerForm

        Route.NotFound path ->
            ShowNotFound path


isNoAccess : Screen -> Bool
isNoAccess screen =
    case screen of
        ShowNoAccess _ ->
            True

        _ ->
            False


{-| The name of the page for the heading and the document title: a record page is named by its
record once it has come.
-}
title : Locale -> Screen -> Route -> Maybe String -> String
title locale screen route recordTitle =
    case ( screen, recordTitle ) of
        ( ShowNotFound _, _ ) ->
            Copy.notFound locale

        ( ShowNoAccess _, _ ) ->
            Shell.noAccessTitle locale

        ( ShowImportPrices, _ ) ->
            Copy.Import.title locale

        ( ShowRecovery, _ ) ->
            Copy.Recovery.title locale

        ( _, Just name ) ->
            if Route.record route /= "" then
                name

            else
                Route.title locale route

        ( _, Nothing ) ->
            Route.title locale route
