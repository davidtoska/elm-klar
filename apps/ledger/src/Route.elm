module Route exposing (Route(..), all, fromUrl, href, ids, toString)

import Klar.Ids as Ids exposing (Ids)
import Url exposing (Url)


type Route
    = Dashboard
    | Accounts
    | Journal
    | Customers
    | Invoices
    | Reconciliation
    | Periods
    | Reports
    | Audit
    | Settings
    | NotFound


all : List Route
all =
    [ Dashboard, Accounts, Journal, Customers, Invoices, Reconciliation, Periods, Reports, Audit, Settings ]


toString : Route -> String
toString route =
    case route of
        Dashboard ->
            ""

        Accounts ->
            "accounts"

        Journal ->
            "journal"

        Customers ->
            "customers"

        Invoices ->
            "invoices"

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


ids : Ids Route
ids =
    Ids.list toString (NotFound :: all)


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
    all
        |> List.filter (\route -> toString route == path)
        |> List.head
        |> Maybe.withDefault NotFound
