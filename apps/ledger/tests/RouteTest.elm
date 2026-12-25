module RouteTest exposing (suite)

import Expect
import Klar.Locale as Locale
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url exposing (Url)


url : String -> Url
url path =
    Url.fromString ("http://localhost:8801" ++ path)
        |> Maybe.withDefault { protocol = Url.Http, host = "localhost", port_ = Nothing, path = "/", query = Nothing, fragment = Nothing }


everyRoute : List Route
everyRoute =
    [ Dashboard
    , Accounts
    , AccountNew
    , AccountDetail 7
    , AccountEdit 7
    , Journal
    , JournalNew
    , JournalDetail 12
    , Customers
    , CustomerNew
    , CustomerDetail 3
    , CustomerEdit 3
    , Invoices
    , InvoiceNew
    , InvoiceDetail 1042
    , InvoiceEdit 1042
    , InvoiceCredit 1042
    , PrintInvoice 1042
    , Reminders
    , PrintReminder 4
    , PrintStatement 3
    , Aged
    , Bank
    , BankImport Nothing
    , BankImport (Just 5)
    , Periods
    , PeriodDetail 7
    , VatTerms
    , VatReturn "2026-T5"
    , PrintVat "2026-T5"
    , Suppliers
    , SupplierNew
    , SupplierDetail 5
    , SupplierEdit 5
    , Bills
    , BillNew
    , BillDetail 6
    , BillEdit 6
    , PaymentRuns
    , PaymentRun 3
    , Budget Nothing
    , Budget (Just 2026)
    , Audit
    , Users
    , Products
    , Company
    , Rates
    , Roles
    , Settings
    , Profile
    , NotFound
    ]


suite : Test
suite =
    describe "Route"
        [ describe "parse (href route) is the route"
            (everyRoute
                |> List.map (\route -> test (Route.href route) (\_ -> Route.parse (url (Route.href route)) |> Expect.equal route))
            )
        , test "the dashboard is the root address" <|
            \_ -> Route.href Dashboard |> Expect.equal "/"
        , test "a detail address carries the id" <|
            \_ -> Route.href (InvoiceDetail 1042) |> Expect.equal "/invoices/1042"
        , test "a VAT return is the address of its term" <|
            \_ -> Route.href (VatReturn "2026-T5") |> Expect.equal "/reports/vat/2026-T5"
        , test "an address no screen owns is Not found" <|
            \_ -> Route.parse (url "/no-such-page") |> Expect.equal NotFound
        , test "an id that is not a number is Not found" <|
            \_ -> Route.parse (url "/invoices/abc") |> Expect.equal NotFound
        , test "a list's query does not change the route and is read back" <|
            \_ ->
                let
                    address =
                        url "/journal?page=2&sort=date"
                in
                ( Route.parse address, Route.queryOf address )
                    |> Expect.equal ( Journal, "page=2&sort=date" )
        , test "no query is the empty text" <|
            \_ -> Route.queryOf (url "/journal") |> Expect.equal ""
        , test "a detail page belongs to the navigation entry of its list" <|
            \_ ->
                [ Route.section (AccountEdit 1), Route.section (JournalDetail 1), Route.section CustomerNew, Route.section (InvoiceDetail 1), Route.section Audit ]
                    |> Expect.equal [ Accounts, Journal, Customers, Invoices, Audit ]
        , test "every route has a title in both languages" <|
            \_ ->
                everyRoute
                    |> List.filter (\route -> String.isEmpty (Route.title Locale.en route) || String.isEmpty (Route.title Locale.nb route))
                    |> Expect.equal []
        , test "the settings title is Norwegian in Norwegian" <|
            \_ -> Route.title Locale.nb Settings |> Expect.equal "Innstillinger"
        ]
