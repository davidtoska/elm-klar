module PagesTypes exposing (Model, Msg(..), Page(..))

{-| The open screen, the state and the messages of `Pages`, shared by its update, its view and
`PagesMissing`.
-}

import Ledger.Live as Live
import Page.AccountForm
import Page.AccountLedger
import Page.Accounts
import Page.Audit
import Page.BalanceSheet
import Page.Bank
import Page.BankImport
import Page.Bill
import Page.BillForm
import Page.Bills
import Page.Budget
import Page.Customer
import Page.CustomerForm
import Page.Customers
import Page.Dashboard
import Page.Invoice
import Page.InvoiceEditor
import Page.InvoicePrint
import Page.Invoices
import Page.Journal
import Page.JournalEntry
import Page.JournalNew
import Page.Period
import Page.Periods
import Page.Profile
import Page.ProfitLoss
import Page.Reconcile
import Page.Search
import Page.Setup
import Page.Supplier
import Page.SupplierForm
import Page.Suppliers
import Page.TrialBalance
import Page.VatReturn
import Page.VatTerms
import Route exposing (Route)


{-| The open detail or form page.
-}
type Page
    = NoPage
    | AccountLedgerPage Page.AccountLedger.Model
    | AccountFormPage Page.AccountForm.Model
    | CustomerPage Page.Customer.Model
    | CustomerFormPage Page.CustomerForm.Model
    | SupplierFormPage Page.SupplierForm.Model
    | BillPage Page.Bill.Model
    | BillFormPage Page.BillForm.Model
    | SupplierPage Page.Supplier.Model
    | EntryPage Page.JournalEntry.Model
    | EntryNewPage Page.JournalNew.Model
    | InvoicePage Page.Invoice.Model
    | InvoiceEditorPage Page.InvoiceEditor.Model
    | InvoicePrintPage Page.InvoicePrint.Model
    | DashboardPage Page.Dashboard.Model
    | PeriodsPage Page.Periods.Model
    | PeriodPage Page.Period.Model
    | AuditPage Page.Audit.Model
    | SetupPage Page.Setup.Model
    | ProfilePage Page.Profile.Model
    | BankPage Page.Bank.Model
    | BankImportPage Page.BankImport.Model
    | ReconcilePage Page.Reconcile.Model
    | SearchPage Page.Search.Model
    | TrialBalancePage Page.TrialBalance.Model
    | VatTermsPage Page.VatTerms.Model
    | VatReturnPage Page.VatReturn.Model
    | ProfitLossPage Page.ProfitLoss.Model
    | BudgetPage Page.Budget.Model
    | BalanceSheetPage Page.BalanceSheet.Model


type alias Model =
    { accounts : Page.Accounts.Model
    , journal : Page.Journal.Model
    , customers : Page.Customers.Model
    , suppliers : Page.Suppliers.Model
    , bills : Page.Bills.Model
    , invoices : Page.Invoices.Model
    , page : Page
    , here : Route
    , live : Live.Model
    }


type Msg
    = LiveMsg Live.Msg
    | AccountsMsg Page.Accounts.Msg
    | JournalMsg Page.Journal.Msg
    | CustomersMsg Page.Customers.Msg
    | SuppliersMsg Page.Suppliers.Msg
    | BillsMsg Page.Bills.Msg
    | BillMsg Page.Bill.Msg
    | BillFormMsg Page.BillForm.Msg
    | InvoicesMsg Page.Invoices.Msg
    | AccountLedgerMsg Page.AccountLedger.Msg
    | AccountFormMsg Page.AccountForm.Msg
    | CustomerMsg Page.Customer.Msg
    | CustomerFormMsg Page.CustomerForm.Msg
    | SupplierFormMsg Page.SupplierForm.Msg
    | SupplierMsg Page.Supplier.Msg
    | EntryMsg Page.JournalEntry.Msg
    | EntryNewMsg Page.JournalNew.Msg
    | InvoiceMsg Page.Invoice.Msg
    | InvoiceEditorMsg Page.InvoiceEditor.Msg
    | InvoicePrintMsg Page.InvoicePrint.Msg
    | DashboardMsg Page.Dashboard.Msg
    | PeriodsMsg Page.Periods.Msg
    | PeriodMsg Page.Period.Msg
    | AuditMsg Page.Audit.Msg
    | SetupMsg Page.Setup.Msg
    | ProfileMsg Page.Profile.Msg
    | BankMsg Page.Bank.Msg
    | BankImportMsg Page.BankImport.Msg
    | ReconcileMsg Page.Reconcile.Msg
    | SearchMsg Page.Search.Msg
    | TrialBalanceMsg Page.TrialBalance.Msg
    | VatTermsMsg Page.VatTerms.Msg
    | VatReturnMsg Page.VatReturn.Msg
    | ProfitLossMsg Page.ProfitLoss.Msg
    | BudgetMsg Page.Budget.Msg
    | BalanceSheetMsg Page.BalanceSheet.Msg
