module PagesMissing exposing (backTo)

{-| Addresses of records that do not exist: every detail and form page answers them with the same
page, `Page.NotFound.record`, instead of a page of empty cards with buttons that cannot work.
-}

import Klar.Remote as Remote exposing (Remote)
import Page.Setup
import PagesTypes exposing (Page(..))
import Route exposing (Route)


{-| The list to go back to when the server has no such record; nothing while the record is there, on
its way, or could not be fetched for another reason.
-}
backTo : Page -> Maybe Route
backTo page =
    case page of
        AccountLedgerPage p ->
            when (isMissing p.account) Route.Accounts

        AccountFormPage p ->
            when (isMissing p.account) Route.Accounts

        CustomerPage p ->
            when (isMissing p.detail) Route.Customers

        CustomerFormPage p ->
            when (isMissing p.customer) Route.Customers

        SupplierPage p ->
            when (isMissing p.supplier) Route.Suppliers

        SupplierFormPage p ->
            when (isMissing p.supplier) Route.Suppliers

        BillPage p ->
            when (isMissing p.bill) Route.Bills

        BillFormPage p ->
            when (isMissing p.bill) Route.Bills

        EntryPage p ->
            when (isMissing p.entry) Route.Journal

        InvoicePage p ->
            when (isMissing p.invoice) Route.Invoices

        InvoiceEditorPage p ->
            when (isMissing p.loaded) Route.Invoices

        InvoicePrintPage p ->
            when (isMissing p.invoice) Route.Invoices

        PeriodPage p ->
            when (isMissing p.detail) Route.Periods

        VatReturnPage p ->
            when (isMissing p.ret) Route.VatTerms

        BankImportPage p ->
            when (isMissing p.left) Route.Bank

        ReconcilePage p ->
            -- the server lists the accounts, and this one is not among them
            when (Remote.toMaybe p.accounts |> Maybe.map (List.all (\a -> a.id /= p.account)) |> Maybe.withDefault False) Route.Bank

        SetupPage (Page.Setup.PaymentRun p) ->
            when (isMissing p.run) Route.PaymentRuns

        SetupPage (Page.Setup.CreditNote p) ->
            when (isMissing p.invoice) Route.Invoices

        _ ->
            Nothing


when : Bool -> Route -> Maybe Route
when missing route =
    if missing then
        Just route

    else
        Nothing


isMissing : Remote a -> Bool
isMissing remote =
    case remote of
        Remote.Failed problem ->
            Remote.kind problem == Remote.notFound

        _ ->
            False
