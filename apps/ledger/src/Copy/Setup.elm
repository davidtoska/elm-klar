module Copy.Setup exposing
    ( account
    , bankAccount
    , changedMark
    , company
    , companyConflict
    , companyIntro
    , editProduct
    , goods
    , iban
    , kind
    , loadTheirs
    , nameEn
    , nameNb
    , newProduct
    , onInvoices
    , orgNo
    , postalCode
    , price
    , priceHint
    , productConflict
    , products
    , productsIntro
    , productsNone
    , rate
    , rateChange
    , rateDate
    , rateTitle
    , rates
    , ratesIntro
    , ratesNone
    , reminderFee
    , reminderFeeHint
    , reminderFeeMax
    , saved
    , search
    , service
    , sku
    , synthetic
    , terms
    , termsSection
    , threshold
    , thresholdHint
    , unit
    , vatCode
    )

{-| The texts of the products, the company and the exchange rates (S31).
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb locale =
    Locale.pick locale { nb = nb, en = en }


products : Locale -> String
products =
    t "Products" "Produkter"


productsIntro : Locale -> String
productsIntro =
    t "What an invoice line can be filled from. A changed price applies to new lines only." "Det en fakturalinje kan fylles fra. En ny pris gjelder bare nye linjer."


productsNone : Locale -> String
productsNone =
    t "No product matches the filters" "Ingen produkter passer til filtrene"


newProduct : Locale -> String
newProduct =
    t "New product" "Nytt produkt"


editProduct : Locale -> String
editProduct =
    t "Edit product" "Rediger produkt"


sku : Locale -> String
sku =
    t "Product number" "Produktnummer"


nameEn : Locale -> String
nameEn =
    t "Name in English" "Navn på engelsk"


nameNb : Locale -> String
nameNb =
    t "Name in Norwegian" "Navn på norsk"


unit : Locale -> String
unit =
    t "Unit" "Enhet"


price : Locale -> String
price =
    t "Unit price" "Enhetspris"


priceHint : Locale -> String
priceHint =
    t "In kroner, without VAT" "I kroner, uten mva"


kind : Locale -> String
kind =
    t "Kind" "Type"


goods : Locale -> String
goods =
    t "Goods" "Vare"


search : Locale -> String
search =
    t "Product number or name" "Produktnummer eller navn"


service : Locale -> String
service =
    t "Service" "Tjeneste"


account : Locale -> String
account =
    t "Revenue account" "Inntektskonto"


vatCode : Locale -> String
vatCode =
    t "VAT code" "Mva-kode"


productConflict : Locale -> String
productConflict =
    t "Someone else changed this product" "Noen andre har endret dette produktet"


loadTheirs : Locale -> String
loadTheirs =
    t "Load their version" "Hent deres versjon"


changedMark : Locale -> String
changedMark =
    t "Nothing was saved. Load their version to continue; what you typed here is then replaced." "Ingenting ble lagret. Hent deres versjon for å fortsette; det du skrev her, blir da erstattet."


saved : Locale -> String
saved =
    t "Saved" "Lagret"


company : Locale -> String
company =
    t "Company" "Selskap"


companyIntro : Locale -> String
companyIntro =
    t "The seller on every invoice, and the rules that apply to the whole company." "Selgeren på hver faktura, og reglene som gjelder hele selskapet."


onInvoices : Locale -> String
onInvoices =
    t "On invoices" "På fakturaer"


orgNo : Locale -> String
orgNo =
    t "Organisation number" "Organisasjonsnummer"


postalCode : Locale -> String
postalCode =
    t "Postal code" "Postnummer"


bankAccount : Locale -> String
bankAccount =
    t "Bank account" "Bankkonto"


iban : Locale -> String
iban =
    t "IBAN" "IBAN"


termsSection : Locale -> String
termsSection =
    t "Terms and approval" "Betingelser og godkjenning"


terms : Locale -> String
terms =
    t "Invoice terms in days" "Betalingsfrist i dager"


threshold : Locale -> String
threshold =
    t "Second approval from" "To godkjenninger fra"


thresholdHint : Locale -> String
thresholdHint =
    t "A bill of this amount or more, VAT included, needs two approvers" "En regning på dette beløpet eller mer, med mva, må godkjennes av to"


reminderFee : Locale -> String
reminderFee =
    t "Reminder fee" "Purregebyr"


reminderFeeHint : Locale -> String
reminderFeeHint =
    t "What a reminder run suggests per invoice" "Det en purrekjøring foreslår per faktura"


reminderFeeMax : Locale -> String
reminderFeeMax =
    t "Highest reminder fee" "Høyeste purregebyr"


companyConflict : Locale -> String
companyConflict =
    t "Someone else changed the company" "Noen andre har endret selskapet"


rates : Locale -> String
rates =
    t "Exchange rates" "Valutakurser"


ratesIntro : Locale -> String
ratesIntro =
    t "Kroner for one unit of the currency, the last 60 days." "Kroner for én enhet av valutaen, de siste 60 dagene."


synthetic : Locale -> String
synthetic =
    t "These rates are made up for the demonstration. Ledger does not fetch rates from anywhere." "Kursene er laget for demonstrasjonen. Ledger henter ikke kurser noe sted fra."


ratesNone : Locale -> String
ratesNone =
    t "No rates for this currency" "Ingen kurser for denne valutaen"


rateDate : Locale -> String
rateDate =
    t "Date" "Dato"


rate : Locale -> String
rate =
    t "Rate" "Kurs"


rateChange : Locale -> String
rateChange =
    t "Change in a day" "Endring på en dag"


rateTitle : Locale -> String -> String
rateTitle locale currency =
    t ("NOK per " ++ currency) ("NOK per " ++ currency) locale
