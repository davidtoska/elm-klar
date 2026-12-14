module Copy exposing (Key(..), text)

{-| Every text of the application in English and Norwegian. A new key must have both
languages, or the compiler stops.
-}

import Klar.Locale as Locale exposing (Locale)


type Key
    = AppName
    | SignInTitle
    | SignInIntro
    | Email
    | Password
    | SignIn
    | SigningIn
    | SignOut
    | SignInFailed
    | CheckingSession
    | DemoUsersTitle
    | DemoUsersHint
    | RoleAccountant
    | RoleController
    | RoleViewer
    | NavOverview
    | NavAccounting
    | NavSales
    | NavSystem
    | PageDashboard
    | PageAccounts
    | PageJournal
    | PageCustomers
    | PageInvoices
    | PageReconciliation
    | PagePeriods
    | PageReports
    | PageAudit
    | PageSettings
    | PageNotFound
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
    | AccountsIntro
    | JournalIntro
    | ListLabelAccounts
    | ListLabelJournal
    | SettingsLanguage
    | SettingsAppearance
    | SettingsAbout
    | ModeLight
    | ModeDark
    | ModeSystem
    | SignedInAs
    | YourRole
    | YourPermissions
    | NextSliceTitle
    | NextSliceText
    | WelcomeTitle
    | WelcomeText
    | SkipToContent
    | LanguageEnglish
    | LanguageNorwegian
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
    | CustomersIntro
    | InvoicesIntro
    | ListLabelCustomers
    | ListLabelInvoices
    | DashRevenueExpenses
    | DashRevenue
    | DashExpenses
    | DashAged
    | DashCash
    | DashReceivables
    | DashOverdue
    | DashInvoicesWord
    | DashOpenPeriods
    | DashClosingPeriods
    | DashDrafts
    | DashUnmatched
    | AgeCurrent
    | Age1
    | Age31
    | Age61
    | Age90
    | DashAsOf
    | DashNoPeriods
    | DashAllPeriods
    | ChartEmpty
    | DashFigures
    | PeriodsIntro
    | ListLabelPeriods
    | ColEntries
    | ColDrafts
    | ColRequestedBy
    | ColClosedBy
    | ColActions
    | PeriodOpen
    | PeriodClosing
    | PeriodClosed
    | RequestClose
    | ApproveClose
    | RejectClose
    | NoteOptional
    | ReasonLabel
    | DialogRequestTitle
    | DialogRequestText
    | DialogApproveTitle
    | DialogApproveText
    | DialogRejectTitle
    | DialogRejectText
    | OwnRequestHint
    | FilterStatus
    | FilterYear
    | FilterAll
    | PeriodWorking
    | AuditIntro
    | ListLabelAudit
    | ColWhen
    | ColUser
    | ColAction
    | ColEntity
    | ColDetail
    | FilterEntity
    | FilterUser
    | FilterActionLabel
    | DateFrom
    | DateTo
    | AuditDenied
    | FiltersTitle
    | FilterKind
    | FilterCustomer
    | FilterOverdueOnly
    | ClearFilters
    | FilterAnyCustomer
    | FilterApplied


text : Locale -> Key -> String
text locale key =
    Locale.pick locale (words key)


words : Key -> { nb : String, en : String }
words key =
    case key of
        AppName ->
            { nb = "Hovedbok", en = "Ledger" }

        SignInTitle ->
            { nb = "Logg inn", en = "Sign in" }

        SignInIntro ->
            { nb = "Regnskap og fakturering for et lite selskap.", en = "Accounting and invoicing for a small company." }

        Email ->
            { nb = "E-post", en = "Email" }

        Password ->
            { nb = "Passord", en = "Password" }

        SignIn ->
            { nb = "Logg inn", en = "Sign in" }

        SigningIn ->
            { nb = "Logger inn", en = "Signing in" }

        SignOut ->
            { nb = "Logg ut", en = "Sign out" }

        SignInFailed ->
            { nb = "Innloggingen mislyktes", en = "Could not sign in" }

        CheckingSession ->
            { nb = "Sjekker innlogging", en = "Checking your session" }

        DemoUsersTitle ->
            { nb = "Demobrukere", en = "Demo users" }

        DemoUsersHint ->
            { nb = "Passordene står i README.md. Velg en bruker for å fylle ut e-posten.", en = "The passwords are in README.md. Choose a user to fill in the email." }

        RoleAccountant ->
            { nb = "Regnskapsfører", en = "Accountant" }

        RoleController ->
            { nb = "Controller", en = "Controller" }

        RoleViewer ->
            { nb = "Leser", en = "Viewer" }

        NavOverview ->
            { nb = "Oversikt", en = "Overview" }

        NavAccounting ->
            { nb = "Regnskap", en = "Accounting" }

        NavSales ->
            { nb = "Salg", en = "Sales" }

        NavSystem ->
            { nb = "System", en = "System" }

        PageDashboard ->
            { nb = "Dashbord", en = "Dashboard" }

        PageAccounts ->
            { nb = "Kontoplan", en = "Chart of accounts" }

        PageJournal ->
            { nb = "Bilag", en = "Journal" }

        PageCustomers ->
            { nb = "Kunder", en = "Customers" }

        PageInvoices ->
            { nb = "Fakturaer", en = "Invoices" }

        PageReconciliation ->
            { nb = "Bankavstemming", en = "Bank reconciliation" }

        PagePeriods ->
            { nb = "Perioder", en = "Periods" }

        PageReports ->
            { nb = "Rapporter", en = "Reports" }

        PageAudit ->
            { nb = "Revisjonslogg", en = "Audit log" }

        PageSettings ->
            { nb = "Innstillinger", en = "Settings" }

        PageNotFound ->
            { nb = "Siden finnes ikke", en = "Page not found" }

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

        AccountsIntro ->
            { nb = "Kontoer med saldo i NOK. Overskrifter kan ikke føres på.", en = "Accounts with their balance in NOK. Header accounts cannot be posted to." }

        JournalIntro ->
            { nb = "Alle bilag, sortert og filtrert på tjeneren.", en = "Every journal entry, sorted and filtered on the server." }

        ListLabelAccounts ->
            { nb = "Kontoer", en = "Accounts" }

        ListLabelJournal ->
            { nb = "Bilag", en = "Journal entries" }

        SettingsLanguage ->
            { nb = "Språk", en = "Language" }

        SettingsAppearance ->
            { nb = "Utseende", en = "Appearance" }

        SettingsAbout ->
            { nb = "Om deg", en = "About you" }

        ModeLight ->
            { nb = "Lys", en = "Light" }

        ModeDark ->
            { nb = "Mørk", en = "Dark" }

        ModeSystem ->
            { nb = "Følg systemet", en = "Follow the system" }

        SignedInAs ->
            { nb = "Innlogget som", en = "Signed in as" }

        YourRole ->
            { nb = "Rolle", en = "Role" }

        YourPermissions ->
            { nb = "Rettigheter", en = "Permissions" }

        NextSliceTitle ->
            { nb = "Kommer i neste leveranse", en = "Coming in the next slice" }

        NextSliceText ->
            { nb = "Tjeneren har allerede API-et for denne siden; skjermen er ikke bygget ennå.", en = "The server already has the API for this page; the screen is not built yet." }

        WelcomeTitle ->
            { nb = "Velkommen", en = "Welcome" }

        WelcomeText ->
            { nb = "Dashbordet med diagrammer kommer i neste leveranse. Kontoplanen og bilagslisten er klare.", en = "The dashboard with charts comes in the next slice. The chart of accounts and the journal are ready." }

        SkipToContent ->
            { nb = "Hopp til innhold", en = "Skip to content" }

        LanguageEnglish ->
            { nb = "Engelsk", en = "English" }

        LanguageNorwegian ->
            { nb = "Norsk", en = "Norwegian" }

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

        CustomersIntro ->
            { nb = "Kunder med utestående beløp i kroner.", en = "Customers with the outstanding amount in kroner." }

        InvoicesIntro ->
            { nb = "Fakturaer og kreditnotaer.", en = "Invoices and credit notes." }

        ListLabelCustomers ->
            { nb = "Kunder", en = "Customers" }

        ListLabelInvoices ->
            { nb = "Fakturaer og kreditnotaer", en = "Invoices and credit notes" }

        DashRevenueExpenses ->
            { nb = "Inntekter mot kostnader per måned (kroner)", en = "Revenue against expenses by month (kroner)" }

        DashRevenue ->
            { nb = "Inntekter", en = "Revenue" }

        DashExpenses ->
            { nb = "Kostnader", en = "Expenses" }

        DashAged ->
            { nb = "Fordringer etter alder (kroner)", en = "Receivables by age (kroner)" }

        DashCash ->
            { nb = "Bank", en = "Cash at bank" }

        DashReceivables ->
            { nb = "Utestående fordringer", en = "Receivables" }

        DashOverdue ->
            { nb = "Forfalt", en = "Overdue" }

        DashInvoicesWord ->
            { nb = "fakturaer", en = "invoices" }

        DashOpenPeriods ->
            { nb = "Åpne perioder", en = "Open periods" }

        DashClosingPeriods ->
            { nb = "Venter på godkjenning", en = "Waiting for approval" }

        DashDrafts ->
            { nb = "Fakturakladder", en = "Draft invoices" }

        DashUnmatched ->
            { nb = "Innbetalinger uten avstemming", en = "Unmatched bank payments" }

        AgeCurrent ->
            { nb = "Ikke forfalt", en = "Not due" }

        Age1 ->
            { nb = "1-30 dager", en = "1-30 days" }

        Age31 ->
            { nb = "31-60 dager", en = "31-60 days" }

        Age61 ->
            { nb = "61-90 dager", en = "61-90 days" }

        Age90 ->
            { nb = "over 90 dager", en = "over 90 days" }

        DashAsOf ->
            { nb = "Per", en = "As of" }

        DashNoPeriods ->
            { nb = "Ingen åpne perioder.", en = "No open periods." }

        DashAllPeriods ->
            { nb = "Alle perioder", en = "All periods" }

        ChartEmpty ->
            { nb = "Ingen tall å vise.", en = "No figures to show." }

        DashFigures ->
            { nb = "Nøkkeltall", en = "Key figures" }

        PeriodsIntro ->
            { nb = "Månedene i regnskapet. En lukking krever en forespørsel fra en regnskapsfører og godkjenning fra en annen kontrollør.", en = "The months of the books. A close needs a request from an accountant and approval from a different controller." }

        ListLabelPeriods ->
            { nb = "Perioder", en = "Periods" }

        ColEntries ->
            { nb = "Bilag", en = "Entries" }

        ColDrafts ->
            { nb = "Kladder", en = "Drafts" }

        ColRequestedBy ->
            { nb = "Forespurt av", en = "Requested by" }

        ColClosedBy ->
            { nb = "Lukket av", en = "Closed by" }

        ColActions ->
            { nb = "Handlinger", en = "Actions" }

        PeriodOpen ->
            { nb = "Åpen", en = "Open" }

        PeriodClosing ->
            { nb = "Venter på godkjenning", en = "Awaiting approval" }

        PeriodClosed ->
            { nb = "Lukket", en = "Closed" }

        RequestClose ->
            { nb = "Be om lukking", en = "Request close" }

        ApproveClose ->
            { nb = "Godkjenn lukking", en = "Approve close" }

        RejectClose ->
            { nb = "Avvis lukking", en = "Reject close" }

        NoteOptional ->
            { nb = "Merknad (valgfri)", en = "Note (optional)" }

        ReasonLabel ->
            { nb = "Begrunnelse", en = "Reason" }

        DialogRequestTitle ->
            { nb = "Be om lukking av perioden", en = "Request the close of the period" }

        DialogRequestText ->
            { nb = "Kontrolløren får forespørselen. Perioden tar ikke imot nye bilag før den er avvist eller lukket.", en = "A controller gets the request. The period takes no new entries until it is rejected or closed." }

        DialogApproveTitle ->
            { nb = "Godkjenn lukking", en = "Approve the close" }

        DialogApproveText ->
            { nb = "Perioden lukkes for godt. Bilag kan ikke lenger bokføres i den.", en = "The period is closed for good. Entries can no longer be posted in it." }

        DialogRejectTitle ->
            { nb = "Avvis lukking", en = "Reject the close" }

        DialogRejectText ->
            { nb = "Regnskapsføreren ser begrunnelsen og kan be om lukking på nytt.", en = "The accountant sees the reason and can request the close again." }

        OwnRequestHint ->
            { nb = "Du ba selv om lukkingen. En annen kontrollør må godkjenne den.", en = "You requested this close yourself. A different controller must approve it." }

        FilterStatus ->
            { nb = "Status", en = "Status" }

        FilterYear ->
            { nb = "År", en = "Year" }

        FilterAll ->
            { nb = "Alle", en = "All" }

        PeriodWorking ->
            { nb = "Lagrer ...", en = "Saving ..." }

        AuditIntro ->
            { nb = "Hvem gjorde hva og når. Hver endring skrives i samme transaksjon.", en = "Who did what and when. Every change is written in the same transaction." }

        ListLabelAudit ->
            { nb = "Revisjonslogg", en = "Audit log" }

        ColWhen ->
            { nb = "Tidspunkt", en = "When" }

        ColUser ->
            { nb = "Bruker", en = "User" }

        ColAction ->
            { nb = "Handling", en = "Action" }

        ColEntity ->
            { nb = "Objekt", en = "Object" }

        ColDetail ->
            { nb = "Detalj", en = "Detail" }

        FilterEntity ->
            { nb = "Objekttype", en = "Object type" }

        FilterUser ->
            { nb = "Bruker", en = "User" }

        FilterActionLabel ->
            { nb = "Handling", en = "Action" }

        DateFrom ->
            { nb = "Fra dato", en = "From date" }

        DateTo ->
            { nb = "Til dato", en = "To date" }

        AuditDenied ->
            { nb = "Revisjonsloggen er bare for kontrollører.", en = "The audit log is for controllers only." }

        FiltersTitle ->
            { nb = "Filtre", en = "Filters" }

        FilterKind ->
            { nb = "Type", en = "Type" }

        FilterCustomer ->
            { nb = "Kunde", en = "Customer" }

        FilterOverdueOnly ->
            { nb = "Bare forfalte", en = "Overdue only" }

        ClearFilters ->
            { nb = "Nullstill filtre", en = "Clear filters" }

        FilterAnyCustomer ->
            { nb = "Alle kunder", en = "All customers" }

        FilterApplied ->
            { nb = "Filtre er satt", en = "Filters are on" }
