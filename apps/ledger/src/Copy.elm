module Copy exposing
    ( account
    , accounts
    , appName
    , auditLog
    , customer
    , customers
    , dashboard
    , editAccount
    , editCustomer
    , entry
    , invoice
    , invoices
    , journal
    , navAccounting
    , navOverview
    , navSales
    , navSystem
    , newAccount
    , newCustomer
    , newEntry
    , noAccess
    , notFound
    , periods
    , roleName
    , settings
    )

{-| The texts several pages share, one function per text (COMMON 1.13): the application name,
the names of the screens (navigation, headings and document titles) and the roles. A text with
a missing translation cannot compile. The screens written before slice S3 still read
`Copy.Legacy`; `Copy.Shell` and `Copy.Lists` hold what this slice wrote.
-}

import Klar.Locale as Locale exposing (Locale)


appName : Locale -> String
appName locale =
    Locale.pick locale { nb = "Hovedbok", en = "Ledger" }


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


notFound : Locale -> String
notFound locale =
    Locale.pick locale { nb = "Siden finnes ikke", en = "Not found" }


noAccess : Locale -> String
noAccess locale =
    Locale.pick locale { nb = "Ingen tilgang", en = "No access" }


{-| The name of a role code (`accountant`, `controller`, anything else is a viewer).
-}
roleName : Locale -> String -> String
roleName locale role =
    case role of
        "accountant" ->
            Locale.pick locale { nb = "Regnskapsfører", en = "Accountant" }

        "controller" ->
            Locale.pick locale { nb = "Controller", en = "Controller" }

        _ ->
            Locale.pick locale { nb = "Leser", en = "Viewer" }
