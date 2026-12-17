module Copy.Suppliers exposing
    ( bankAccount
    , conflict
    , editSupplier
    , iban
    , intro
    , label
    , lastPosting
    , newSupplier
    , postings
    , reload
    , sectionPayment
    , suppliers
    , vatCode
    )

{-| The texts of the supplier screens (S25); what suppliers share with customers (address, e-mail,
organisation number, save) is read from `Copy.Customers`.
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb locale =
    Locale.pick locale { nb = nb, en = en }


suppliers : Locale -> String
suppliers =
    t "Suppliers" "Leverandører"


label : Locale -> String
label =
    t "Suppliers list" "Leverandørliste"


intro : Locale -> String
intro =
    t "Who sends us bills: bank account with check digit, payment terms and the account their bills are coded to." "Hvem som sender oss regninger: bankkonto med kontrollsiffer, betalingsvilkår og kontoen regningene føres på."


newSupplier : Locale -> String
newSupplier =
    t "New supplier" "Ny leverandør"


editSupplier : Locale -> String
editSupplier =
    t "Edit supplier" "Rediger leverandør"


bankAccount : Locale -> String
bankAccount =
    t "Bank account" "Bankkonto"


iban : Locale -> String
iban =
    t "IBAN" "IBAN"


vatCode : Locale -> String
vatCode =
    t "Default VAT code" "Standard mva-kode"


sectionPayment : Locale -> String
sectionPayment =
    t "Payment" "Betaling"


postings : Locale -> String
postings =
    t "Postings" "Posteringer"


lastPosting : Locale -> String
lastPosting =
    t "Last posting" "Siste postering"


conflict : Locale -> String
conflict =
    t "Someone else changed this supplier while you were editing. Reload to see their version; your changes are not saved." "Noen andre endret denne leverandøren mens du redigerte. Last inn på nytt for å se deres versjon; endringene dine er ikke lagret."


reload : Locale -> String
reload =
    t "Reload" "Last inn på nytt"
