module Copy exposing
    ( account
    , accounts
    , appName
    , auditLog
    , cancel
    , customer
    , customers
    , dashboard
    , editAccount
    , editCustomer
    , editInvoice
    , entry
    , invoice
    , invoices
    , journal
    , loading
    , navAccounting
    , navOverview
    , navSales
    , navSystem
    , newAccount
    , newCustomer
    , newEntry
    , newInvoice
    , noAccess
    , noAnswer
    , notFound
    , periods
    , roleName
    , settings
    , wentWrong
    , wholeNumber
    )

{-| The texts several pages share, one function per text (COMMON 1.13): the application name,
the names of the screens (navigation, headings and document titles) and the roles. A text with
a missing translation cannot compile. The five screens of run B3 still read the old key
union (see the module `Legacy` in this folder); `Copy.Shell`, `Copy.Lists` and
`Copy.Reports` hold the newer texts.
-}

import Klar.Locale as Locale exposing (Locale)


appName : Locale -> String
appName locale =
    Locale.pick locale { nb = "Hovedbok", en = "Ledger" }


noAnswer : Locale -> String
noAnswer locale =
    Locale.pick locale { nb = "Tjeneren svarte ikke. Sjekk forbindelsen og prøv igjen.", en = "The server did not answer. Check the connection and try again." }


wentWrong : Locale -> String
wentWrong locale =
    Locale.pick locale { nb = "Noe gikk galt på tjeneren. Prøv igjen.", en = "Something went wrong on the server. Try again." }


wholeNumber : Locale -> String
wholeNumber locale =
    Locale.pick locale { nb = "Bruk et helt tall.", en = "Use a whole number." }


navOverview : Locale -> String
navOverview locale =
    Locale.pick locale { nb = "Oversikt", en = "Overview" }


navAccounting : Locale -> String
navAccounting locale =
    Locale.pick locale { nb = "Regnskap", en = "Accounting" }


navSales : Locale -> String
navSales locale =
    Locale.pick locale { nb = "Salg", en = "Sales" }


navSystem : Locale -> String
navSystem locale =
    Locale.pick locale { nb = "System", en = "System" }


dashboard : Locale -> String
dashboard locale =
    Locale.pick locale { nb = "Dashbord", en = "Dashboard" }


accounts : Locale -> String
accounts locale =
    Locale.pick locale { nb = "Kontoplan", en = "Chart of accounts" }


newAccount : Locale -> String
newAccount locale =
    Locale.pick locale { nb = "Ny konto", en = "New account" }


account : Locale -> String
account locale =
    Locale.pick locale { nb = "Konto", en = "Account" }


editAccount : Locale -> String
editAccount locale =
    Locale.pick locale { nb = "Rediger konto", en = "Edit account" }


journal : Locale -> String
journal locale =
    Locale.pick locale { nb = "Bilag", en = "Journal" }


newEntry : Locale -> String
newEntry locale =
    Locale.pick locale { nb = "Nytt bilag", en = "New journal entry" }


entry : Locale -> String
entry locale =
    Locale.pick locale { nb = "Bilag", en = "Journal entry" }


customers : Locale -> String
customers locale =
    Locale.pick locale { nb = "Kunder", en = "Customers" }


newCustomer : Locale -> String
newCustomer locale =
    Locale.pick locale { nb = "Ny kunde", en = "New customer" }


customer : Locale -> String
customer locale =
    Locale.pick locale { nb = "Kunde", en = "Customer" }


editCustomer : Locale -> String
editCustomer locale =
    Locale.pick locale { nb = "Rediger kunde", en = "Edit customer" }


newInvoice : Locale -> String
newInvoice locale =
    Locale.pick locale { nb = "Ny faktura", en = "New invoice" }


editInvoice : Locale -> String
editInvoice locale =
    Locale.pick locale { nb = "Rediger faktura", en = "Edit invoice" }


invoices : Locale -> String
invoices locale =
    Locale.pick locale { nb = "Fakturaer", en = "Invoices" }


invoice : Locale -> String
invoice locale =
    Locale.pick locale { nb = "Faktura", en = "Invoice" }


periods : Locale -> String
periods locale =
    Locale.pick locale { nb = "Perioder", en = "Periods" }


auditLog : Locale -> String
auditLog locale =
    Locale.pick locale { nb = "Revisjonslogg", en = "Audit log" }


settings : Locale -> String
settings locale =
    Locale.pick locale { nb = "Innstillinger", en = "Settings" }


cancel : Locale -> String
cancel locale =
    Locale.pick locale { nb = "Avbryt", en = "Cancel" }


loading : Locale -> String
loading locale =
    Locale.pick locale { nb = "Laster", en = "Loading" }


notFound : Locale -> String
notFound locale =
    Locale.pick locale { nb = "Siden finnes ikke", en = "Not found" }


noAccess : Locale -> String
noAccess locale =
    Locale.pick locale { nb = "Ingen tilgang", en = "No access" }


{-| The name of a role code (`admin`, `controller`, `accountant`, `sales`, anything else is an auditor).
-}
roleName : Locale -> String -> String
roleName locale role =
    case role of
        "admin" ->
            Locale.pick locale { nb = "Administrator", en = "Administrator" }

        "sales" ->
            Locale.pick locale { nb = "Salg", en = "Sales" }

        "accountant" ->
            Locale.pick locale { nb = "Regnskapsfører", en = "Accountant" }

        "controller" ->
            Locale.pick locale { nb = "Controller", en = "Controller" }

        _ ->
            Locale.pick locale { nb = "Revisor", en = "Auditor" }
