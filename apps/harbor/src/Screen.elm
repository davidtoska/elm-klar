module Screen exposing (Screen(..), isNoAccess, screenOf, title)

{-| Which screen a route shows for a person: the permission of the route first, then the page.
-}

import Api exposing (User)
import Copy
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
            ShowPortal

        Route.PortalOffer _ ->
            ShowPortalOffer

        Route.PortalOrder _ ->
            ShowPortalOrder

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
            ShowOrders

        Route.Kind "quotations" ->
            ShowQuotations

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

        Route.Kind _ ->
            ShowRecords

        Route.Item "customers" "new" ->
            ShowCustomerForm

        Route.Item "customers" _ ->
            ShowCustomer

        Route.Item "orders" _ ->
            ShowOrder

        Route.Item "quotations" _ ->
            ShowQuotation

        Route.Item "requests" _ ->
            ShowRequest

        Route.Item "policies" _ ->
            ShowPolicies

        Route.Item "stock" _ ->
            ShowBatch

        Route.Item "purchases" _ ->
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

        ( _, Just name ) ->
            if Route.record route /= "" then
                name

            else
                Route.title locale route

        ( _, Nothing ) ->
            Route.title locale route
