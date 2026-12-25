module Copy.Invoices exposing
    ( allInvoices
    , attemptLine
    , backLabel
    , balanceLine
    , billingIntro
    , billingTitle
    , buyer
    , changesEmpty
    , changesTitle
    , colAmount
    , colAt
    , colChange
    , colDescription
    , colDue
    , colIssued
    , colMethod
    , colNet
    , colNumber
    , colQuantity
    , colRemaining
    , colStatus
    , colTenant
    , colTotal
    , colUnit
    , colUser
    , colVat
    , creditBalance
    , creditNotesTitle
    , creditsInvoice
    , customPrice
    , documentTitle
    , dueLine
    , dunningFailed
    , dunningOpen
    , dunningPaid
    , dunningRetry
    , dunningStepName
    , dunningTitle
    , emptyText
    , emptyTitle
    , endsOn
    , estimateTitle
    , exportCsv
    , failureText
    , filterBarLabel
    , filterCurrency
    , filterDunning
    , filterIssued
    , filterOverdue
    , filterStatus
    , interval
    , intervalName
    , intro
    , invoiceTitle
    , invoicesTitle
    , kind
    , kindName
    , language
    , languageName
    , linesTitle
    , methodText
    , netLine
    , nextRetry
    , orgNumberLine
    , overdueYes
    , paymentMethod
    , paymentStatus
    , paymentsEmpty
    , paymentsTitle
    , pendingChange
    , pendingText
    , period
    , plan
    , price
    , print
    , quickOverdue
    , reference
    , remainingLine
    , runBilling
    , runResult
    , searchPlaceholder
    , seats
    , seller
    , simLabel
    , simSaved
    , statusName
    , subscriptionStatus
    , subscriptionTitle
    , subtitle1
    , summary
    , tableLabel
    , title
    , title1
    , totalLine
    , totalsLabel
    , totalsNone
    , totalsOf
    , upcomingIntro
    , upcomingTitle
    , vatIdLine
    , vatLine
    , voidQuestion
    )

{-| The texts of the invoice list, one invoice, the printed invoice and the billing screen (S19).
-}

import Copy.Count exposing (counted)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


title : Locale -> String
title locale =
    pick locale "Fakturaer" "Invoices"


intro : Locale -> String
intro locale =
    pick locale "Alle fakturaer og kreditnotaer, med summer per valuta for utvalget." "Every invoice and credit note, with totals per currency for the selection."


invoiceTitle : Locale -> String
invoiceTitle locale =
    pick locale "Faktura" "Invoice"


billingTitle : Locale -> String
billingTitle locale =
    pick locale "Fakturering" "Billing"


billingIntro : Locale -> String
billingIntro locale =
    pick locale "Abonnement, neste faktura og fakturaene til organisasjonen." "The subscription, the next invoice and the invoices of the organisation."


title1 : Locale -> String
title1 locale =
    pick locale "Faktura" "Invoice"


subtitle1 : Locale -> String
subtitle1 locale =
    pick locale "Linjer, MVA, betalinger og purretrinn." "Lines, VAT, payments and dunning steps."


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    pick locale "Søk i nummer eller organisasjon" "Search number or organisation"


tableLabel : Locale -> String
tableLabel locale =
    pick locale "Fakturaer" "Invoices"


filterBarLabel : Locale -> String
filterBarLabel locale =
    pick locale "Filtrer fakturaer" "Filter invoices"


filterStatus : Locale -> String
filterStatus locale =
    pick locale "Status" "Status"


filterCurrency : Locale -> String
filterCurrency locale =
    pick locale "Valuta" "Currency"


filterOverdue : Locale -> String
filterOverdue locale =
    pick locale "Forfalt" "Overdue"


overdueYes : Locale -> String
overdueYes locale =
    pick locale "Forfalt" "Overdue"


filterIssued : Locale -> String
filterIssued locale =
    pick locale "Fakturadato" "Issued"


quickOverdue : Locale -> String
quickOverdue locale =
    pick locale "Forfalt" "Overdue"


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "draft" ->
            pick locale "Utkast" "Draft"

        "open" ->
            pick locale "Åpen" "Open"

        "paid" ->
            pick locale "Betalt" "Paid"

        "void" ->
            pick locale "Annullert" "Void"

        "uncollectible" ->
            pick locale "Uinnkrevbar" "Uncollectible"

        other ->
            other


kind : Locale -> String
kind locale =
    pick locale "Type" "Type"


kindName : Locale -> String -> String -> String
kindName locale kindKey reason =
    case ( kindKey, reason ) of
        ( "creditNote", _ ) ->
            pick locale "Kreditnota" "Credit note"

        ( _, "change" ) ->
            pick locale "Faktura for endring av abonnement" "Invoice for a subscription change"

        ( _, "manual" ) ->
            pick locale "Manuell faktura" "Manual invoice"

        _ ->
            pick locale "Periodefaktura" "Period invoice"


colNumber : Locale -> String
colNumber locale =
    pick locale "Nummer" "Number"


colTenant : Locale -> String
colTenant locale =
    pick locale "Organisasjon" "Organisation"


colStatus : Locale -> String
colStatus locale =
    pick locale "Status" "Status"


colIssued : Locale -> String
colIssued locale =
    pick locale "Fakturadato" "Issued"


colDue : Locale -> String
colDue locale =
    pick locale "Forfall" "Due"


colNet : Locale -> String
colNet locale =
    pick locale "Netto" "Net"


colVat : Locale -> String
colVat locale =
    pick locale "MVA" "VAT"


colTotal : Locale -> String
colTotal locale =
    pick locale "Totalt" "Total"


colRemaining : Locale -> String
colRemaining locale =
    pick locale "Utestående" "Outstanding"


colDescription : Locale -> String
colDescription locale =
    pick locale "Beskrivelse" "Description"


colQuantity : Locale -> String
colQuantity locale =
    pick locale "Antall" "Quantity"


colUnit : Locale -> String
colUnit locale =
    pick locale "Enhetspris" "Unit price"


colAmount : Locale -> String
colAmount locale =
    pick locale "Beløp" "Amount"


colAt : Locale -> String
colAt locale =
    pick locale "Tidspunkt" "Time"


colMethod : Locale -> String
colMethod locale =
    pick locale "Metode" "Method"


colChange : Locale -> String
colChange locale =
    pick locale "Endring" "Change"


colUser : Locale -> String
colUser locale =
    pick locale "Utført av" "Done by"


exportCsv : Locale -> String
exportCsv locale =
    pick locale "Eksporter CSV" "Export CSV"


emptyTitle : Locale -> String
emptyTitle locale =
    pick locale "Ingen fakturaer" "No invoices"


emptyText : Locale -> String
emptyText locale =
    pick locale "Ingen fakturaer passer til filteret." "No invoice matches the filter."


totalsLabel : Locale -> String
totalsLabel locale =
    pick locale "Sum for utvalget:" "Totals for the selection:"


totalsNone : Locale -> String
totalsNone locale =
    pick locale "Ingen fakturaer i utvalget." "No invoices in the selection."


totalsOf : Locale -> { net : String, total : String, remaining : String } -> String
totalsOf locale t =
    pick locale
        ("Netto " ++ t.net ++ ", totalt " ++ t.total ++ ", utestående " ++ t.remaining)
        ("Net " ++ t.net ++ ", total " ++ t.total ++ ", outstanding " ++ t.remaining)


allInvoices : Locale -> String
allInvoices locale =
    pick locale "Alle fakturaer" "All invoices"


backLabel : Locale -> String
backLabel locale =
    pick locale "Tilbake" "Back"


print : Locale -> String
print locale =
    pick locale "Skriv ut" "Print"


summary : Locale -> String
summary locale =
    pick locale "Om fakturaen" "About the invoice"


period : Locale -> String
period locale =
    pick locale "Periode" "Period"


reference : Locale -> String
reference locale =
    pick locale "Betalingsreferanse" "Payment reference"


language : Locale -> String
language locale =
    pick locale "Fakturaspråk" "Invoice language"


languageName : Locale -> String -> String
languageName locale code =
    case code of
        "nb" ->
            pick locale "Norsk" "Norwegian"

        _ ->
            pick locale "Engelsk" "English"


creditsInvoice : Locale -> String
creditsInvoice locale =
    pick locale "Krediterer faktura" "Credits invoice"


nextRetry : Locale -> String
nextRetry locale =
    pick locale "Neste betalingsforsøk" "Next payment attempt"


linesTitle : Locale -> String
linesTitle locale =
    pick locale "Fakturalinjer" "Invoice lines"


netLine : Locale -> String -> String
netLine locale amount =
    pick locale ("Netto: " ++ amount) ("Net: " ++ amount)


vatLine : Locale -> Int -> String -> String
vatLine locale bp amount =
    let
        rate =
            if modBy 100 bp == 0 then
                String.fromInt (bp // 100)

            else
                String.fromFloat (toFloat bp / 100)
    in
    pick locale ("MVA " ++ rate ++ " %: " ++ amount) ("VAT " ++ rate ++ " %: " ++ amount)


balanceLine : Locale -> String -> String
balanceLine locale amount =
    pick locale ("Brukt kreditt: -" ++ amount) ("Credit applied: -" ++ amount)


totalLine : Locale -> String -> String
totalLine locale amount =
    pick locale ("Totalt: " ++ amount) ("Total: " ++ amount)


remainingLine : Locale -> String -> String
remainingLine locale amount =
    pick locale ("Utestående: " ++ amount) ("Outstanding: " ++ amount)


dueLine : Locale -> String -> String
dueLine locale amount =
    pick locale ("Til betaling: " ++ amount) ("Amount due: " ++ amount)


dunningTitle : Locale -> String
dunningTitle locale =
    pick locale "Purring" "Dunning"


dunningOpen : Locale -> String
dunningOpen locale =
    pick locale "Åpen" "Open"


dunningRetry : Locale -> Int -> String
dunningRetry locale n =
    pick locale ("Purret, forsøk " ++ String.fromInt n) ("Reminded, attempt " ++ String.fromInt n)


dunningFailed : Locale -> String
dunningFailed locale =
    pick locale "Betaling feilet" "Payment failed"


dunningPaid : Locale -> String
dunningPaid locale =
    pick locale "Betalt" "Paid"


paymentsTitle : Locale -> String
paymentsTitle locale =
    pick locale "Betalinger" "Payments"


paymentsEmpty : Locale -> String
paymentsEmpty locale =
    pick locale "Ingen betalingsforsøk ennå." "No payment attempts yet."


paymentStatus : Locale -> String -> String
paymentStatus locale status =
    if status == "succeeded" then
        pick locale "Gjennomført" "Succeeded"

    else
        pick locale "Feilet" "Failed"


attemptLine : Locale -> Bool -> String -> String
attemptLine locale succeeded amount =
    if succeeded then
        pick locale ("Betaling på " ++ amount ++ " gjennomført") ("Payment of " ++ amount ++ " succeeded")

    else
        pick locale ("Betaling på " ++ amount ++ " feilet") ("Payment of " ++ amount ++ " failed")


failureText : Locale -> String -> String
failureText locale code =
    case code of
        "card_declined" ->
            pick locale "Kortet ble avvist: be kunden kontakte banken sin." "Card declined: ask the customer to contact their bank."

        "insufficient_funds" ->
            pick locale "Ikke dekning på kontoen: prøv igjen senere." "Insufficient funds: the next attempt may succeed."

        "expired_card" ->
            pick locale "Kortet er utløpt: kunden må oppgi et nytt kort." "Card expired: the customer must give a new card."

        other ->
            other


creditNotesTitle : Locale -> String
creditNotesTitle locale =
    pick locale "Kreditnotaer" "Credit notes"


subscriptionTitle : Locale -> String
subscriptionTitle locale =
    pick locale "Abonnement" "Subscription"


plan : Locale -> String
plan locale =
    pick locale "Plan" "Plan"


interval : Locale -> String
interval locale =
    pick locale "Betalingsperiode" "Billing interval"


intervalName : Locale -> String -> String
intervalName locale key =
    if key == "year" then
        pick locale "Årlig" "Yearly"

    else
        pick locale "Månedlig" "Monthly"


seats : Locale -> String
seats locale =
    pick locale "Seter" "Seats"


price : Locale -> String
price locale =
    pick locale "Pris per periode" "Price per period"


customPrice : Locale -> String -> String
customPrice locale amount =
    pick locale (amount ++ " (avtalt pris)") (amount ++ " (agreed price)")


subscriptionStatus : Locale -> String -> String
subscriptionStatus locale status =
    case status of
        "trialing" ->
            pick locale "Prøveperiode" "Trial"

        "active" ->
            pick locale "Aktivt" "Active"

        "pastDue" ->
            pick locale "Forfalt" "Past due"

        "suspended" ->
            pick locale "Suspendert" "Suspended"

        "cancelled" ->
            pick locale "Avsluttet" "Cancelled"

        other ->
            other


paymentMethod : Locale -> String
paymentMethod locale =
    pick locale "Betalingsmåte" "Payment method"


methodText : Locale -> String -> String -> String
methodText locale method last4 =
    case method of
        "card" ->
            pick locale ("Kort som slutter på " ++ last4) ("Card ending " ++ last4)

        "invoice" ->
            pick locale "Faktura på e-post" "Invoice by email"

        _ ->
            pick locale "Ingen" "None"


creditBalance : Locale -> String
creditBalance locale =
    pick locale "Kreditt" "Credit balance"


pendingChange : Locale -> String
pendingChange locale =
    pick locale "Planlagt endring" "Scheduled change"


pendingText : Locale -> { plan : String, seats : Int, interval : String, from : String } -> String
pendingText locale p =
    pick locale
        ("Går over til " ++ p.plan ++ " med " ++ counted locale p.seats "sete" "seter" ++ " fra " ++ p.from)
        ("Changes to " ++ p.plan ++ " with " ++ counted locale p.seats "seat" "seats" ++ " on " ++ p.from)


endsOn : Locale -> String
endsOn locale =
    pick locale "Avsluttes" "Ends on"


upcomingTitle : Locale -> String
upcomingTitle locale =
    pick locale "Neste faktura" "Upcoming invoice"


upcomingIntro : Locale -> String -> String -> String
upcomingIntro locale issue range =
    pick locale
        ("Utstedes " ++ issue ++ " for perioden " ++ range ++ ". Bruken hittil i måneden er med.")
        ("Issued " ++ issue ++ " for the period " ++ range ++ ". Usage to date this month is included.")


voidQuestion : Locale -> { number : String, amount : String, tenant : String } -> { question : String, message : String, consequences : List String, confirm : String }
voidQuestion locale { number, amount, tenant } =
    { question = pick locale ("Annullere " ++ number ++ "?") ("Void " ++ number ++ "?")
    , message =
        pick locale
            ("Fakturaen på " ++ amount ++ " til " ++ tenant ++ " annulleres. Det kan ikke angres.")
            ("The invoice of " ++ amount ++ " to " ++ tenant ++ " is voided. It cannot be undone.")
    , consequences =
        [ pick locale "Kunden skylder ikke lenger beløpet." "The customer no longer owes the amount."
        , pick locale "Fakturaen kan ikke betales eller krediteres etterpå." "The invoice cannot be paid or credited afterwards."
        ]
    , confirm = pick locale "Annuller fakturaen" "Void the invoice"
    }


invoicesTitle : Locale -> String
invoicesTitle locale =
    pick locale "Fakturaer" "Invoices"


changesTitle : Locale -> String
changesTitle locale =
    pick locale "Endringer i abonnementet" "Subscription changes"


changesEmpty : Locale -> String
changesEmpty locale =
    pick locale "Ingen endringer ennå." "No changes yet."


estimateTitle : Locale -> String
estimateTitle locale =
    pick locale "Første faktura" "First invoice"



-- THE PRINTED DOCUMENT (the locale is the invoice's own)


documentTitle : Locale -> String -> String
documentTitle locale kindKey =
    if kindKey == "creditNote" then
        pick locale "Kreditnota" "Credit note"

    else
        pick locale "Faktura" "Invoice"


seller : Locale -> String
seller locale =
    pick locale "Selger" "Seller"


buyer : Locale -> String
buyer locale =
    pick locale "Kjøper" "Buyer"


orgNumberLine : Locale -> String -> String
orgNumberLine locale number =
    pick locale ("Org.nr. " ++ number ++ " MVA") ("Organisation number " ++ number)


vatIdLine : Locale -> String -> String
vatIdLine locale id =
    pick locale ("MVA-nummer " ++ id) ("VAT ID " ++ id)


{-| The payment demo of a subscription (staff): which outcome the next attempt has.
-}
simLabel : Locale -> String -> String
simLabel locale sim =
    pick locale "Demo: " "Demo: " ++ simName locale sim


simName : Locale -> String -> String
simName locale sim =
    case sim of
        "declined" ->
            pick locale "kort avvist" "card declined"

        "insufficientFunds" ->
            pick locale "ikke dekning" "insufficient funds"

        "expiredCard" ->
            pick locale "utløpt kort" "expired card"

        _ ->
            "OK"


simSaved : Locale -> String -> String
simSaved locale sim =
    pick locale "Betalingsdemoen er satt til " "The payment demo is set to " ++ simName locale sim ++ "."


runBilling : Locale -> String
runBilling locale =
    pick locale "Kjør fakturering" "Run billing"


runResult : Locale -> Int -> Int -> Int -> String
runResult locale created skipped applied =
    pick locale
        (counted locale created "faktura opprettet" "fakturaer opprettet" ++ ", " ++ Format.int locale skipped ++ " hoppet over, " ++ counted locale applied "planlagt endring gjennomført" "planlagte endringer gjennomført" ++ ".")
        (counted locale created "invoice created" "invoices created" ++ ", " ++ Format.int locale skipped ++ " skipped, " ++ counted locale applied "scheduled change applied" "scheduled changes applied" ++ ".")


filterDunning : Locale -> String
filterDunning locale =
    pick locale "Purretrinn" "Dunning step"


dunningStepName : Locale -> Int -> String
dunningStepName locale n =
    if n == 0 then
        pick locale "Ingen purring" "No reminder"

    else
        pick locale ("Trinn " ++ String.fromInt n) ("Step " ++ String.fromInt n)
