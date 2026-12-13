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
