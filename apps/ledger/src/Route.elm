module Route exposing (Route(..), all, href, ids, kind, parse, queryOf, section, title, toString)

{-| The addresses of the application: real paths (`/journal/12`), parsed with `Url.Parser`
(recipe 10). `parse (hrefOf route)` is the route for every route; an address no screen owns is
`NotFound`. Only screens that are built have a route: Reconciliation, Reports and the others
arrive with their slices.
-}

import Copy
import Copy.Admin as A
import Copy.Bank as Bank
import Copy.BankRules as BankRules
import Copy.Bills as Bills
import Copy.Budget as Budgets
import Copy.Credits as Credits
import Copy.PaymentRuns as PaymentRuns
import Copy.Reconcile as Reconcile
import Copy.Reminders as R
import Copy.Setup as Setup
import Copy.Shell as Shell
import Copy.Statements as Statements
import Copy.Suppliers as Suppliers
import Copy.Vat as Vat
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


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
    | Suppliers
    | SupplierNew
    | SupplierDetail Int
    | SupplierEdit Int
    | Bills
    | BillNew
    | BillDetail Int
    | BillEdit Int
    | PaymentRuns
    | PaymentRun Int
    | Invoices
    | InvoiceNew
    | InvoiceDetail Int
    | InvoiceEdit Int
    | InvoiceCredit Int
    | PrintInvoice Int
    | Reminders
    | PrintReminder Int
    | PrintStatement Int
    | Aged
    | TrialBalance
    | ProfitLoss
    | BalanceSheet
    | PrintTrialBalance
    | Budget (Maybe Int)
    | VatTerms
    | VatReturn String
    | PrintVat String
    | Bank
    | BankImport (Maybe Int)
    | BankRules
    | Reconcile Int
    | Periods
    | PeriodDetail Int
    | Audit
    | Users
    | Products
    | Company
    | Rates
    | Roles
    | Settings
    | Profile
    | Search
    | Notifications
    | NotFound


{-| The routes of the side navigation.
-}
all : List Route
all =
    [ Dashboard, Accounts, Journal, Customers, Suppliers, Invoices, Reminders, Bills, Products, Bank, Periods, TrialBalance, ProfitLoss, BalanceSheet, Aged, Budget Nothing, Rates, Audit, Company, Users, Roles, Settings ]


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

        SupplierDetail _ ->
            Suppliers

        SupplierNew ->
            Suppliers

        SupplierEdit _ ->
            Suppliers

        BillNew ->
            Bills

        BillDetail _ ->
            Bills

        BillEdit _ ->
            Bills

        PaymentRuns ->
            Bills

        PaymentRun _ ->
            Bills

        InvoiceNew ->
            Invoices

        InvoiceDetail _ ->
            Invoices

        InvoiceEdit _ ->
            Invoices

        InvoiceCredit _ ->
            Invoices

        PrintInvoice _ ->
            Invoices

        PrintReminder _ ->
            Reminders

        PrintStatement _ ->
            Customers

        PeriodDetail _ ->
            Periods

        Profile ->
            Settings

        BankImport _ ->
            Bank

        BankRules ->
            Bank

        PrintTrialBalance ->
            TrialBalance

        VatReturn _ ->
            VatTerms

        PrintVat _ ->
            VatTerms

        Budget _ ->
            Budget Nothing

        Reconcile _ ->
            Bank

        other ->
            other


{-| The path without its first slash; also the id of a navigation entry.
-}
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

        Suppliers ->
            "suppliers"

        SupplierDetail id ->
            "suppliers/" ++ String.fromInt id

        SupplierNew ->
            "suppliers/new"

        SupplierEdit id ->
            "suppliers/" ++ String.fromInt id ++ "/edit"

        Bills ->
            "bills"

        BillNew ->
            "bills/new"

        BillDetail id ->
            "bills/" ++ String.fromInt id

        BillEdit id ->
            "bills/" ++ String.fromInt id ++ "/edit"

        PaymentRuns ->
            "bills/pay"

        PaymentRun id ->
            "bills/pay/" ++ String.fromInt id

        Invoices ->
            "invoices"

        InvoiceNew ->
            "invoices/new"

        InvoiceDetail id ->
            "invoices/" ++ String.fromInt id

        InvoiceCredit id ->
            "invoices/" ++ String.fromInt id ++ "/credit"

        InvoiceEdit id ->
            "invoices/" ++ String.fromInt id ++ "/edit"

        PrintInvoice id ->
            "print/invoice/" ++ String.fromInt id

        Reminders ->
            "reminders"

        PrintReminder id ->
            "print/reminder/" ++ String.fromInt id

        PrintStatement id ->
            "print/statement/" ++ String.fromInt id

        Aged ->
            "reports/aged"

        TrialBalance ->
            "reports/trial-balance"

        ProfitLoss ->
            "reports/profit-loss"

        BalanceSheet ->
            "reports/balance-sheet"

        PrintTrialBalance ->
            "print/report/trial-balance"

        Budget Nothing ->
            "budget"

        Budget (Just year) ->
            "budget/" ++ String.fromInt year

        VatTerms ->
            "reports/vat"

        VatReturn term ->
            "reports/vat/" ++ term

        PrintVat term ->
            "print/vat/" ++ term

        Bank ->
            "bank"

        BankImport Nothing ->
            "bank/import"

        BankImport (Just id) ->
            "bank/import/" ++ String.fromInt id

        BankRules ->
            "bank/rules"

        Reconcile id ->
            "bank/reconcile/" ++ String.fromInt id

        Periods ->
            "periods"

        PeriodDetail id ->
            "periods/" ++ String.fromInt id

        Audit ->
            "audit"

        Users ->
            "admin/users"

        Products ->
            "products"

        Company ->
            "admin/company"

        Rates ->
            "admin/rates"

        Roles ->
            "admin/roles"

        Profile ->
            "settings/profile"

        Search ->
            "search"

        Notifications ->
            "notifications"

        Settings ->
            "settings"

        NotFound ->
            "not-found"


href : Route -> String
href route =
    "/" ++ toString route


{-| The kind of page, the same for every record: the shell replaces the page's elements when it changes.
-}
kind : Route -> String
kind route =
    toString route
        |> String.split "/"
        |> List.map
            (\part ->
                if String.toInt part == Nothing then
                    part

                else
                    "id"
            )
        |> String.join "/"


{-| The side navigation knows only its own entries.
-}
ids : Ids Route
ids =
    Ids.list toString (NotFound :: all)


{-| The page's own query: what follows the `?`, without the `?`.
-}
queryOf : Url -> String
queryOf url =
    Maybe.withDefault "" url.query


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Dashboard Parser.top
        , Parser.map Accounts (Parser.s "accounts")
        , Parser.map AccountNew (Parser.s "accounts" </> Parser.s "new")
        , Parser.map AccountDetail (Parser.s "accounts" </> Parser.int)
        , Parser.map AccountEdit (Parser.s "accounts" </> Parser.int </> Parser.s "edit")
        , Parser.map Journal (Parser.s "journal")
        , Parser.map JournalNew (Parser.s "journal" </> Parser.s "new")
        , Parser.map JournalDetail (Parser.s "journal" </> Parser.int)
        , Parser.map Customers (Parser.s "customers")
        , Parser.map CustomerNew (Parser.s "customers" </> Parser.s "new")
        , Parser.map CustomerDetail (Parser.s "customers" </> Parser.int)
        , Parser.map CustomerEdit (Parser.s "customers" </> Parser.int </> Parser.s "edit")
        , Parser.map Suppliers (Parser.s "suppliers")
        , Parser.map SupplierNew (Parser.s "suppliers" </> Parser.s "new")
        , Parser.map SupplierDetail (Parser.s "suppliers" </> Parser.int)
        , Parser.map SupplierEdit (Parser.s "suppliers" </> Parser.int </> Parser.s "edit")
        , Parser.map Bills (Parser.s "bills")
        , Parser.map BillNew (Parser.s "bills" </> Parser.s "new")
        , Parser.map BillDetail (Parser.s "bills" </> Parser.int)
        , Parser.map BillEdit (Parser.s "bills" </> Parser.int </> Parser.s "edit")
        , Parser.map PaymentRuns (Parser.s "bills" </> Parser.s "pay")
        , Parser.map PaymentRun (Parser.s "bills" </> Parser.s "pay" </> Parser.int)
        , Parser.map Invoices (Parser.s "invoices")
        , Parser.map InvoiceNew (Parser.s "invoices" </> Parser.s "new")
        , Parser.map InvoiceDetail (Parser.s "invoices" </> Parser.int)
        , Parser.map InvoiceCredit (Parser.s "invoices" </> Parser.int </> Parser.s "credit")
        , Parser.map InvoiceEdit (Parser.s "invoices" </> Parser.int </> Parser.s "edit")
        , Parser.map PrintInvoice (Parser.s "print" </> Parser.s "invoice" </> Parser.int)
        , Parser.map Reminders (Parser.s "reminders")
        , Parser.map PrintReminder (Parser.s "print" </> Parser.s "reminder" </> Parser.int)
        , Parser.map PrintStatement (Parser.s "print" </> Parser.s "statement" </> Parser.int)
        , Parser.map Aged (Parser.s "reports" </> Parser.s "aged")
        , Parser.map TrialBalance (Parser.s "reports" </> Parser.s "trial-balance")
        , Parser.map ProfitLoss (Parser.s "reports" </> Parser.s "profit-loss")
        , Parser.map BalanceSheet (Parser.s "reports" </> Parser.s "balance-sheet")
        , Parser.map PrintTrialBalance (Parser.s "print" </> Parser.s "report" </> Parser.s "trial-balance")
        , Parser.map (Budget Nothing) (Parser.s "budget")
        , Parser.map (\year -> Budget (Just year)) (Parser.s "budget" </> Parser.int)
        , Parser.map VatTerms (Parser.s "reports" </> Parser.s "vat")
        , Parser.map VatReturn (Parser.s "reports" </> Parser.s "vat" </> Parser.string)
        , Parser.map PrintVat (Parser.s "print" </> Parser.s "vat" </> Parser.string)
        , Parser.map Bank (Parser.s "bank")
        , Parser.map (BankImport Nothing) (Parser.s "bank" </> Parser.s "import")
        , Parser.map (\id -> BankImport (Just id)) (Parser.s "bank" </> Parser.s "import" </> Parser.int)
        , Parser.map BankRules (Parser.s "bank" </> Parser.s "rules")
        , Parser.map Reconcile (Parser.s "bank" </> Parser.s "reconcile" </> Parser.int)
        , Parser.map Periods (Parser.s "periods")
        , Parser.map PeriodDetail (Parser.s "periods" </> Parser.int)
        , Parser.map Audit (Parser.s "audit")
        , Parser.map Products (Parser.s "products")
        , Parser.map Company (Parser.s "admin" </> Parser.s "company")
        , Parser.map Rates (Parser.s "admin" </> Parser.s "rates")
        , Parser.map Users (Parser.s "admin" </> Parser.s "users")
        , Parser.map Roles (Parser.s "admin" </> Parser.s "roles")
        , Parser.map Profile (Parser.s "settings" </> Parser.s "profile")
        , Parser.map Settings (Parser.s "settings")
        , Parser.map Search (Parser.s "search")
        , Parser.map Notifications (Parser.s "notifications")
        ]


parse : Url -> Route
parse url =
    Parser.parse parser url |> Maybe.withDefault NotFound


{-| The name of the screen: the heading, the navigation entry and the document title.
-}
title : Locale -> Route -> String
title locale route =
    case route of
        Dashboard ->
            Copy.dashboard locale

        Accounts ->
            Copy.accounts locale

        AccountNew ->
            Copy.newAccount locale

        AccountDetail _ ->
            Copy.account locale

        AccountEdit _ ->
            Copy.editAccount locale

        Journal ->
            Copy.journal locale

        JournalNew ->
            Copy.newEntry locale

        JournalDetail _ ->
            Copy.entry locale

        Customers ->
            Copy.customers locale

        CustomerNew ->
            Copy.newCustomer locale

        CustomerDetail _ ->
            Copy.customer locale

        CustomerEdit _ ->
            Copy.editCustomer locale

        Suppliers ->
            Suppliers.suppliers locale

        SupplierDetail _ ->
            Suppliers.suppliers locale

        SupplierNew ->
            Suppliers.newSupplier locale

        SupplierEdit _ ->
            Suppliers.editSupplier locale

        Bills ->
            Bills.bills locale

        BillNew ->
            Bills.newBill locale

        BillDetail _ ->
            Bills.bill locale

        BillEdit _ ->
            Bills.editBill locale

        PaymentRuns ->
            PaymentRuns.title locale

        PaymentRun _ ->
            PaymentRuns.run locale

        Invoices ->
            Copy.invoices locale

        InvoiceNew ->
            Copy.newInvoice locale

        InvoiceDetail _ ->
            Copy.invoice locale

        InvoiceEdit _ ->
            Copy.editInvoice locale

        InvoiceCredit _ ->
            Credits.title locale

        PrintInvoice _ ->
            Copy.invoice locale

        Reminders ->
            R.title locale

        PrintReminder _ ->
            R.title locale

        PrintStatement _ ->
            R.statement locale

        Aged ->
            R.aged locale

        TrialBalance ->
            Statements.trialBalance locale

        PrintTrialBalance ->
            Statements.trialBalance locale

        Budget _ ->
            Budgets.budget locale

        VatTerms ->
            Vat.vatTerms locale

        VatReturn _ ->
            Vat.vatReturn locale

        PrintVat _ ->
            Vat.vatReturn locale

        ProfitLoss ->
            Statements.profitLoss locale

        BalanceSheet ->
            Statements.balanceSheet locale

        Bank ->
            Bank.bank locale

        BankImport _ ->
            Bank.bankImport locale

        BankRules ->
            BankRules.title locale

        Reconcile _ ->
            Reconcile.reconcile locale

        Periods ->
            Copy.periods locale

        PeriodDetail _ ->
            Copy.periods locale

        Audit ->
            Copy.auditLog locale

        Products ->
            Setup.products locale

        Company ->
            Setup.company locale

        Rates ->
            Setup.rates locale

        Users ->
            A.usersTitle locale

        Roles ->
            A.rolesTitle locale

        Profile ->
            A.profile locale

        Search ->
            Shell.search locale

        Notifications ->
            Shell.notifications locale

        Settings ->
            Copy.settings locale

        NotFound ->
            Copy.notFound locale
