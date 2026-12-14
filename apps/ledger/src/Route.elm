module Route exposing (Route(..), all, fromUrl, href, ids, queryOf, section, toString)

import Klar.Ids as Ids exposing (Ids)
import Url exposing (Url)


type Route
    = Dashboard
    | Accounts
    | AccountNew
    | AccountDetail Int
    | AccountEdit Int
    | Journal
    | JournalNew
    | JournalDetail Int
    | Customers
    | CustomerNew
    | CustomerDetail Int
    | CustomerEdit Int
    | Invoices
    | InvoiceDetail Int
    | Reconciliation
    | Periods
    | Reports
    | Audit
    | Settings
    | NotFound


{-| The routes of the side navigation.
-}
all : List Route
all =
    [ Dashboard, Accounts, Journal, Customers, Invoices, Reconciliation, Periods, Reports, Audit, Settings ]


{-| The entry of the side navigation a route belongs to.
-}
section : Route -> Route
section route =
    case route of
        AccountNew ->
            Accounts

        AccountDetail _ ->
            Accounts

        AccountEdit _ ->
            Accounts

        JournalNew ->
            Journal

        JournalDetail _ ->
            Journal

        CustomerNew ->
            Customers

        CustomerDetail _ ->
            Customers

        CustomerEdit _ ->
            Customers

        InvoiceDetail _ ->
            Invoices

        other ->
            other


toString : Route -> String
toString route =
    case route of
        Dashboard ->
            ""

        Accounts ->
            "accounts"

        AccountNew ->
            "accounts/new"

        AccountDetail id ->
            "accounts/" ++ String.fromInt id

        AccountEdit id ->
            "accounts/" ++ String.fromInt id ++ "/edit"

        Journal ->
            "journal"

        JournalNew ->
            "journal/new"

        JournalDetail id ->
            "journal/" ++ String.fromInt id

        Customers ->
            "customers"

        CustomerNew ->
            "customers/new"

        CustomerDetail id ->
            "customers/" ++ String.fromInt id

        CustomerEdit id ->
            "customers/" ++ String.fromInt id ++ "/edit"

        Invoices ->
            "invoices"

        InvoiceDetail id ->
            "invoices/" ++ String.fromInt id

        Reconciliation ->
            "reconciliation"

        Periods ->
            "periods"

        Reports ->
            "reports"

        Audit ->
            "audit"

        Settings ->
            "settings"

        NotFound ->
            "not-found"


href : Route -> String
href route =
    "#/" ++ toString route


{-| The side navigation knows only its own entries.
-}
ids : Ids Route
ids =
    Ids.list toString (NotFound :: all)


{-| The page's own query: what follows the `?` in the fragment, without the `?`.
-}
queryOf : Url -> String
queryOf url =
    url.fragment
        |> Maybe.withDefault ""
        |> String.split "?"
        |> List.drop 1
        |> String.join "?"


{-| The route lives in the fragment: `#/journal`. Anything after a `?` is the page's own query.
-}
fromUrl : Url -> Route
fromUrl url =
    let
        path =
            url.fragment
                |> Maybe.withDefault "/"
                |> String.split "?"
                |> List.head
                |> Maybe.withDefault "/"
                |> String.dropLeft 1
    in
    case String.split "/" path of
        [ "accounts", "new" ] ->
            AccountNew

        [ "accounts", id ] ->
            String.toInt id |> Maybe.map AccountDetail |> Maybe.withDefault NotFound

        [ "accounts", id, "edit" ] ->
            String.toInt id |> Maybe.map AccountEdit |> Maybe.withDefault NotFound

        [ "journal", "new" ] ->
            JournalNew

        [ "journal", id ] ->
            String.toInt id |> Maybe.map JournalDetail |> Maybe.withDefault NotFound

        [ "customers", "new" ] ->
            CustomerNew

        [ "customers", id ] ->
            String.toInt id |> Maybe.map CustomerDetail |> Maybe.withDefault NotFound

        [ "customers", id, "edit" ] ->
            String.toInt id |> Maybe.map CustomerEdit |> Maybe.withDefault NotFound

        [ "invoices", id ] ->
            String.toInt id |> Maybe.map InvoiceDetail |> Maybe.withDefault NotFound

        _ ->
            all
                |> List.filter (\route -> toString route == path)
                |> List.head
                |> Maybe.withDefault NotFound
