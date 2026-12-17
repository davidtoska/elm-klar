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
    | ShowRecords
    | ShowCustomers
    | ShowCustomer
    | ShowCustomerForm
    | ShowOrders
    | ShowOrder
    | ShowQuotation
    | ShowQuotations


screenOf : User -> Route -> Screen
screenOf user route =
    case Route.permission route of
        Just permission ->
            if List.member permission user.permissions then
                allowedScreen route

            else
                ShowNoAccess permission

        Nothing ->
            allowedScreen route


allowedScreen : Route -> Screen
allowedScreen route =
    case route.page of
        Route.Work ->
            ShowHome

        Route.Reports ->
            ShowHome

        Route.Settings ->
            ShowSettings

        Route.Audit ->
            -- The audit screen is built in H25; until then the address is not a screen.
            ShowNotFound "audit"

        Route.Kind "customers" ->
            ShowCustomers

        Route.Kind "orders" ->
            ShowOrders

        Route.Kind "quotations" ->
            ShowQuotations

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

        Route.Item _ _ ->
            ShowRecords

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
