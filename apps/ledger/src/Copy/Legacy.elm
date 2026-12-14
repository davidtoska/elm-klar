module Copy.Legacy exposing (Key(..), kindName, statusBadge, t, text)

{-| The texts of the screens written before slice S3, as a `Key` union (COMMON 1.13 chose
functions instead: `Copy` and `Copy.*`). Temporary: Page.Account, Page.Customer, Page.Entry,
Page.EntryForm and Page.Invoice are replaced by S7, S9, S10, S11 and S12, and S12 deletes this
module. It also holds the three helpers that name a status or an account kind from these keys. A new key needs both languages.
-}

import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


type Key
    = Email
    | Password
    | PageAccounts
    | PageJournal
    | PageCustomers
    | PageInvoices
    | SearchPlaceholder
    | ColCode
    | ColName
    | ColKind
    | ColParent
    | ColBalance
    | ColPostable
    | ColNumber
    | ColDate
    | ColMemo
    | ColCurrency
    | ColTotal
    | ColLines
    | ColStatus
    | ColCreatedBy
    | KindAsset
    | KindLiability
    | KindEquity
    | KindRevenue
    | KindExpense
    | Header
    | Yes
    | No
    | StatusPosted
    | StatusReversed
    | Cancel
    | Back
    | StatusDraft
    | StatusIssued
    | StatusPaid
    | StatusCredited
    | StatusOverdue
    | KindCreditNote
    | KindInvoice
    | PageAccount
    | PageCustomer
    | PageEntry
    | PageInvoice
    | NewAccount
    | EditAccount
    | NewCustomer
    | EditCustomer
    | NewEntry
    | NewEntryIntro
    | ActionEdit
    | ActionSave
    | ActionIssue
    | TextLoading
    | TextSaved
    | TextPaymentSaved
    | Details
    | RecentPostings
    | NoPostings
    | NoInvoices
    | NoLines
    | NoPayments
    | ColActive
    | ColChildren
    | ColCountry
    | ColVatNo
    | ColPaymentDays
    | ColOutstanding
    | ColDue
    | ColAccount
    | ColDebit
    | ColCredit
    | ColBaseTotal
    | ColPeriod
    | ColSource
    | ColReason
    | ColRate
    | ColCustomer
    | ColIssueDate
    | ColNet
    | ColVat
    | ColGross
    | ColPaid
    | ColNote
    | ColDescription
    | ColQuantity
    | ColUnitPrice
    | ColVatRate
    | ColAmount
    | CodeHint
    | ParentHint
    | PostableHint
    | CountryHint
    | RateHint
    | ConflictTitle
    | ConflictText
    | ReversesEntry
    | ReversedBy
    | ReverseEntry
    | ReverseHint
    | AuditTrail
    | AddLine
    | PostEntry
    | BalanceDebit
    | BalanceCredit
    | BalanceOk
    | BalanceDifference
    | Payments
    | RegisterPayment
    | CreateCreditNote
    | CreditHint
    | IssueFailed
    | CreditOf
    | OriginalInvoice
    | CreditedBy
    | CreditNoteLink
    | JournalEntry
    | OpenEntry


t : Settings -> Key -> String
t settings key =
    text (Settings.locale settings) key


{-| The name of an account kind code (anything unknown is an expense).
-}
kindName : Settings -> String -> String
kindName settings kind =
    t settings
        (case kind of
            "asset" ->
                KindAsset

            "liability" ->
                KindLiability

            "equity" ->
                KindEquity

            "revenue" ->
                KindRevenue

            _ ->
                KindExpense
        )


{-| The badge for an entry or an invoice status (and for the invoice kind).
-}
statusBadge : Settings -> String -> Html msg
statusBadge settings status =
    let
        ( tone, key ) =
            case status of
                "posted" ->
                    ( Theme.Success, StatusPosted )

                "reversed" ->
                    ( Theme.Warning, StatusReversed )

                "draft" ->
                    ( Theme.Neutral, StatusDraft )

                "issued" ->
                    ( Theme.Info, StatusIssued )

                "paid" ->
                    ( Theme.Success, StatusPaid )

                "credited" ->
                    ( Theme.Warning, StatusCredited )

                "credit_note" ->
                    ( Theme.Warning, KindCreditNote )

                _ ->
                    ( Theme.Neutral, KindInvoice )
    in
    Badge.view [ Badge.tone tone, Badge.settings settings ] (t settings key)


text : Locale -> Key -> String
text locale key =
    Locale.pick locale (words key)


words : Key -> { nb : String, en : String }
words key =
    case key of
        Email ->
            { nb = "E-post", en = "Email" }

        Password ->
            { nb = "Passord", en = "Password" }

        PageAccounts ->
            { nb = "Kontoplan", en = "Chart of accounts" }

        PageJournal ->
            { nb = "Bilag", en = "Journal" }

        PageCustomers ->
            { nb = "Kunder", en = "Customers" }

        PageInvoices ->
            { nb = "Fakturaer", en = "Invoices" }

        SearchPlaceholder ->
            { nb = "Søk i regnskapet", en = "Search the books" }

        ColCode ->
            { nb = "Kode", en = "Code" }

        ColName ->
            { nb = "Navn", en = "Name" }

        ColKind ->
            { nb = "Type", en = "Kind" }

        ColParent ->
            { nb = "Overordnet", en = "Parent" }

        ColBalance ->
            { nb = "Saldo (NOK)", en = "Balance (NOK)" }

        ColPostable ->
            { nb = "Kan føres", en = "Postable" }

        ColNumber ->
            { nb = "Nummer", en = "Number" }

        ColDate ->
            { nb = "Dato", en = "Date" }

        ColMemo ->
            { nb = "Tekst", en = "Memo" }

        ColCurrency ->
            { nb = "Valuta", en = "Currency" }

        ColTotal ->
            { nb = "Beløp (NOK)", en = "Amount (NOK)" }

        ColLines ->
            { nb = "Linjer", en = "Lines" }

        ColStatus ->
            { nb = "Status", en = "Status" }

        ColCreatedBy ->
            { nb = "Ført av", en = "Posted by" }

        KindAsset ->
            { nb = "Eiendel", en = "Asset" }

        KindLiability ->
            { nb = "Gjeld", en = "Liability" }

        KindEquity ->
            { nb = "Egenkapital", en = "Equity" }

        KindRevenue ->
            { nb = "Inntekt", en = "Revenue" }

        KindExpense ->
            { nb = "Kostnad", en = "Expense" }

        Header ->
            { nb = "Overskrift", en = "Header" }

        Yes ->
            { nb = "Ja", en = "Yes" }

        No ->
            { nb = "Nei", en = "No" }

        StatusPosted ->
            { nb = "Ført", en = "Posted" }

        StatusReversed ->
            { nb = "Reversert", en = "Reversed" }

        Cancel ->
            { nb = "Avbryt", en = "Cancel" }

        Back ->
            { nb = "Tilbake", en = "Back" }

        StatusDraft ->
            { nb = "Kladd", en = "Draft" }

        StatusIssued ->
            { nb = "Utstedt", en = "Issued" }

        StatusPaid ->
            { nb = "Betalt", en = "Paid" }

        StatusCredited ->
            { nb = "Kreditert", en = "Credited" }

        StatusOverdue ->
            { nb = "Forfalt", en = "Overdue" }

        KindCreditNote ->
            { nb = "Kreditnota", en = "Credit note" }

        KindInvoice ->
            { nb = "Faktura", en = "Invoice" }

        PageAccount ->
            { nb = "Konto", en = "Account" }

        PageCustomer ->
            { nb = "Kunde", en = "Customer" }

        PageEntry ->
            { nb = "Bilag", en = "Journal entry" }

        PageInvoice ->
            { nb = "Faktura", en = "Invoice" }

        NewAccount ->
            { nb = "Ny konto", en = "New account" }

        EditAccount ->
            { nb = "Rediger konto", en = "Edit account" }

        NewCustomer ->
            { nb = "Ny kunde", en = "New customer" }

        EditCustomer ->
            { nb = "Rediger kunde", en = "Edit customer" }

        NewEntry ->
            { nb = "Nytt bilag", en = "New journal entry" }

        NewEntryIntro ->
            { nb = "Minst to linjer. Debet og kredit må være like store før bilaget kan bokføres.", en = "At least two lines. Debits and credits must be equal before the entry can be posted." }

        ActionEdit ->
            { nb = "Rediger", en = "Edit" }

        ActionSave ->
            { nb = "Lagre", en = "Save" }

        ActionIssue ->
            { nb = "Utsted faktura", en = "Issue invoice" }

        TextLoading ->
            { nb = "Laster", en = "Loading" }

        TextSaved ->
            { nb = "Lagret.", en = "Saved." }

        TextPaymentSaved ->
            { nb = "Betalingen er registrert.", en = "The payment is registered." }

        Details ->
            { nb = "Detaljer", en = "Details" }

        RecentPostings ->
            { nb = "Siste bilag på kontoen", en = "Latest entries on the account" }

        NoPostings ->
            { nb = "Ingen posteringer ennå", en = "No postings yet" }

        NoInvoices ->
            { nb = "Ingen fakturaer ennå", en = "No invoices yet" }

        NoLines ->
            { nb = "Ingen linjer", en = "No lines" }

        NoPayments ->
            { nb = "Ingen betalinger ennå", en = "No payments yet" }

        ColActive ->
            { nb = "Aktiv", en = "Active" }

        ColChildren ->
            { nb = "Underkontoer", en = "Child accounts" }

        ColCountry ->
            { nb = "Land", en = "Country" }

        ColVatNo ->
            { nb = "MVA-nummer", en = "VAT number" }

        ColPaymentDays ->
            { nb = "Betalingsfrist (dager)", en = "Payment days" }

        ColOutstanding ->
            { nb = "Utestående", en = "Outstanding" }

        ColDue ->
            { nb = "Forfall", en = "Due" }

        ColAccount ->
            { nb = "Konto", en = "Account" }

        ColDebit ->
            { nb = "Debet", en = "Debit" }

        ColCredit ->
            { nb = "Kredit", en = "Credit" }

        ColBaseTotal ->
            { nb = "Sum i NOK", en = "Total in NOK" }

        ColPeriod ->
            { nb = "Periode", en = "Period" }

        ColSource ->
            { nb = "Kilde", en = "Source" }

        ColReason ->
            { nb = "Begrunnelse", en = "Reason" }

        ColRate ->
            { nb = "Kurs (NOK per enhet)", en = "Rate (NOK per unit)" }

        ColCustomer ->
            { nb = "Kunde", en = "Customer" }

        ColIssueDate ->
            { nb = "Fakturadato", en = "Issue date" }

        ColNet ->
            { nb = "Netto", en = "Net" }

        ColVat ->
            { nb = "MVA", en = "VAT" }

        ColGross ->
            { nb = "Brutto", en = "Gross" }

        ColPaid ->
            { nb = "Betalt", en = "Paid" }

        ColNote ->
            { nb = "Merknad", en = "Note" }

        ColDescription ->
            { nb = "Beskrivelse", en = "Description" }

        ColQuantity ->
            { nb = "Antall", en = "Quantity" }

        ColUnitPrice ->
            { nb = "Enhetspris", en = "Unit price" }

        ColVatRate ->
            { nb = "MVA-sats", en = "VAT rate" }

        ColAmount ->
            { nb = "Beløp", en = "Amount" }

        CodeHint ->
            { nb = "Fire til seks siffer.", en = "Four to six digits." }

        ParentHint ->
            { nb = "Valgfri. Bare overordnede kontoer kan velges.", en = "Optional. Only header accounts can be chosen." }

        PostableHint ->
            { nb = "Av for overordnede kontoer, som ikke kan bokføres på.", en = "Off for header accounts, which cannot be posted to." }

        CountryHint ->
            { nb = "To bokstaver, for eksempel NO.", en = "Two letters, for example NO." }

        RateHint ->
            { nb = "Hvor mange kroner en enhet av valutaen koster.", en = "How many kroner one unit of the currency costs." }

        ConflictTitle ->
            { nb = "Noen andre endret dette først", en = "Someone else changed this first" }

        ConflictText ->
            { nb = "Velg for hvert felt om du vil beholde din versjon eller ta deres, og bruk valget. Deretter lagrer du på nytt.", en = "Choose for each field whether to keep yours or take theirs, and apply the choice. Then save again." }

        ReversesEntry ->
            { nb = "Reverserer bilag", en = "Reverses entry" }

        ReversedBy ->
            { nb = "Reversert av", en = "Reversed by" }

        ReverseEntry ->
            { nb = "Reverser bilaget", en = "Reverse the entry" }

        ReverseHint ->
            { nb = "Et speilvendt bilag bokføres, og dette bilaget merkes som reversert. Bare kontrollere kan gjøre dette.", en = "A mirror entry is posted and this entry is marked reversed. Only a controller can do this." }

        AuditTrail ->
            { nb = "Endringslogg", en = "Audit trail" }

        AddLine ->
            { nb = "Legg til linje", en = "Add line" }

        PostEntry ->
            { nb = "Bokfør bilag", en = "Post entry" }

        BalanceDebit ->
            { nb = "Debet", en = "Debit" }

        BalanceCredit ->
            { nb = "Kredit", en = "Credit" }

        BalanceOk ->
            { nb = "Bilaget balanserer", en = "The entry balances" }

        BalanceDifference ->
            { nb = "Differanse", en = "Difference" }

        Payments ->
            { nb = "Betalinger", en = "Payments" }

        RegisterPayment ->
            { nb = "Registrer betaling", en = "Register payment" }

        CreateCreditNote ->
            { nb = "Lag kreditnota", en = "Create credit note" }

        CreditHint ->
            { nb = "En kreditnota reverserer hele fakturaen. Den kan bare lages før noe er betalt.", en = "A credit note reverses the whole invoice. It can only be made before anything is paid." }

        IssueFailed ->
            { nb = "Fakturaen kunne ikke utstedes", en = "The invoice could not be issued" }

        CreditOf ->
            { nb = "Krediterer", en = "Credit for" }

        OriginalInvoice ->
            { nb = "Opprinnelig faktura", en = "Original invoice" }

        CreditedBy ->
            { nb = "Kreditert av", en = "Credited by" }

        CreditNoteLink ->
            { nb = "Kreditnota", en = "Credit note" }

        JournalEntry ->
            { nb = "Bilag", en = "Journal entry" }

        OpenEntry ->
            { nb = "Åpne bilaget", en = "Open the entry" }
