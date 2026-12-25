module Navigation exposing (entries, mayOpen, requires)

{-| The side navigation: only screens that are built, and only those the role may open.
-}

import Copy
import Copy.Statements as Statements
import Klar.Icon as Icon
import Klar.Icon.Business as Business
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Route exposing (Route)


{-| The permission a screen needs: that of the write for a form, else that of the entry of the side
navigation it belongs to.
-}
requires : Route -> Maybe String
requires route =
    case route of
        Route.BankImport _ ->
            Just "bank.import"

        Route.AccountNew ->
            Just "account.manage"

        Route.AccountEdit _ ->
            Just "account.manage"

        Route.JournalNew ->
            Just "journal.post"

        Route.CustomerNew ->
            Just "customer.manage"

        Route.CustomerEdit _ ->
            Just "customer.manage"

        Route.SupplierNew ->
            Just "supplier.manage"

        Route.SupplierEdit _ ->
            Just "supplier.manage"

        Route.BillNew ->
            Just "bill.enter"

        Route.BillEdit _ ->
            Just "bill.enter"

        Route.InvoiceNew ->
            Just "invoice.draft"

        Route.InvoiceEdit _ ->
            Just "invoice.draft"

        Route.InvoiceCredit _ ->
            Just "invoice.credit"

        _ ->
            requiresSection (Route.section route)


requiresSection : Route -> Maybe String
requiresSection section =
    case section of
        Route.Accounts ->
            Just "ledger.read"

        Route.Journal ->
            Just "ledger.read"

        Route.Bank ->
            Just "bank.read"

        Route.Periods ->
            Just "ledger.read"

        Route.TrialBalance ->
            Just "ledger.read"

        Route.VatTerms ->
            Just "ledger.read"

        Route.ProfitLoss ->
            Just "ledger.read"

        Route.Budget _ ->
            Just "ledger.read"

        Route.BalanceSheet ->
            Just "ledger.read"

        Route.Aged ->
            Just "ledger.read"

        Route.Dashboard ->
            Just "invoice.read"

        Route.Suppliers ->
            Just "supplier.read"

        Route.Bills ->
            Just "bill.read"

        Route.Customers ->
            Just "customer.read"

        Route.Invoices ->
            Just "invoice.read"

        Route.Reminders ->
            Just "invoice.read"

        Route.Audit ->
            Just "audit.read"

        Route.Products ->
            Just "invoice.read"

        Route.Company ->
            Just "company.manage"

        Route.Rates ->
            Just "ledger.read"

        Route.Users ->
            Just "user.manage"

        Route.Roles ->
            Just "user.manage"

        _ ->
            Nothing


mayOpen : List String -> Route -> Bool
mayOpen permissions route =
    requires route |> Maybe.map (\permission -> List.member permission permissions) |> Maybe.withDefault True


entries : Settings -> List String -> List (SideNav.Entry Route msg)
entries settings permissions =
    let
        locale =
            Settings.locale settings

        item ( route, icon ) =
            SideNav.item Route.ids { key = route, label = Route.title locale route, href = Route.href route }
                |> SideNav.withIcon icon

        section label routes =
            case List.filter (Tuple.first >> mayOpen permissions) routes of
                [] ->
                    []

                allowed ->
                    [ SideNav.section label (List.map item allowed) ]
    in
    List.concat
        [ section (Copy.navOverview locale) [ ( Route.Dashboard, Icon.barChart ) ]
        , section (Copy.navAccounting locale) [ ( Route.Accounts, Icon.listTree ), ( Route.Journal, Icon.fileText ), ( Route.Bank, Business.landmark ), ( Route.Periods, Icon.calendar ) ]
        , section (Statements.navReports locale) [ ( Route.TrialBalance, Icon.table ), ( Route.ProfitLoss, Icon.pieChart ), ( Route.BalanceSheet, Icon.barChart ), ( Route.Aged, Icon.clock ), ( Route.VatTerms, Icon.receipt ), ( Route.Budget Nothing, Business.wallet ), ( Route.Rates, Icon.barChart ) ]
        , section (Copy.navSales locale) [ ( Route.Customers, Icon.users ), ( Route.Suppliers, Business.wallet ), ( Route.Invoices, Icon.receipt ), ( Route.Reminders, Icon.send ), ( Route.Bills, Icon.fileText ), ( Route.Products, Icon.table ) ]
        , section (Copy.navSystem locale) [ ( Route.Audit, Icon.shield ), ( Route.Company, Business.landmark ), ( Route.Users, Icon.users ), ( Route.Roles, Icon.shield ), ( Route.Settings, Icon.settings ) ]
        ]
