module Copy.Journal exposing
    ( account
    , auditTrail
    , authorAll
    , authorFilter
    , bankLine
    , baseTotal
    , copyToNew
    , credit
    , creditBase
    , date
    , debit
    , debitBase
    , details
    , entryTitle
    , exportCsv
    , generated
    , generatedHint
    , lines
    , memo
    , numberFrom
    , numberTo
    , openEntry
    , period
    , rate
    , reason
    , reverseConfirmBody
    , reverseConfirmLabel
    , reverseConfirmTitle
    , reverseEntry
    , reverseHint
    , reversedBy
    , reversesEntry
    , saved
    , source
    , sourceFilter
    , sourceName
    , statusFilter
    , vatCode
    , views
    )

{-| The texts of the journal list and the journal entry page.
-}

import Klar.Locale as Locale exposing (Locale)


copyToNew : Locale -> String
copyToNew locale =
    Locale.pick locale { nb = "Kopier til nytt bilag", en = "Copy to new" }


openEntry : Locale -> String
openEntry locale =
    Locale.pick locale { nb = "Åpne", en = "Open" }


entryTitle : Locale -> String
entryTitle locale =
    Locale.pick locale { nb = "Bilag", en = "Journal entry" }


details : Locale -> String
details locale =
    Locale.pick locale { nb = "Detaljer", en = "Details" }


lines : Locale -> String
lines locale =
    Locale.pick locale { nb = "Linjer", en = "Lines" }


auditTrail : Locale -> String
auditTrail locale =
    Locale.pick locale { nb = "Endringslogg", en = "Audit trail" }


date : Locale -> String
date locale =
    Locale.pick locale { nb = "Dato", en = "Date" }


memo : Locale -> String
memo locale =
    Locale.pick locale { nb = "Tekst", en = "Memo" }


account : Locale -> String
account locale =
    Locale.pick locale { nb = "Konto", en = "Account" }


debit : Locale -> String
debit locale =
    Locale.pick locale { nb = "Debet", en = "Debit" }


credit : Locale -> String
credit locale =
    Locale.pick locale { nb = "Kredit", en = "Credit" }


debitBase : Locale -> String
debitBase locale =
    Locale.pick locale { nb = "Debet NOK", en = "Debit NOK" }


creditBase : Locale -> String
creditBase locale =
    Locale.pick locale { nb = "Kredit NOK", en = "Credit NOK" }


baseTotal : Locale -> String
baseTotal locale =
    Locale.pick locale { nb = "Sum i NOK", en = "Total in NOK" }


period : Locale -> String
period locale =
    Locale.pick locale { nb = "Periode", en = "Period" }


source : Locale -> String
source locale =
    Locale.pick locale { nb = "Kilde", en = "Source" }


rate : Locale -> String
rate locale =
    Locale.pick locale { nb = "Kurs", en = "Rate" }


vatCode : Locale -> String
vatCode locale =
    Locale.pick locale { nb = "Mva-kode", en = "VAT code" }


reason : Locale -> String
reason locale =
    Locale.pick locale { nb = "Begrunnelse", en = "Reason" }


reversesEntry : Locale -> String
reversesEntry locale =
    Locale.pick locale { nb = "Reverserer bilag", en = "Reverses entry" }


reversedBy : Locale -> String
reversedBy locale =
    Locale.pick locale { nb = "Reversert av", en = "Reversed by" }


reverseEntry : Locale -> String
reverseEntry locale =
    Locale.pick locale { nb = "Reverser bilaget", en = "Reverse the entry" }


reverseConfirmTitle : Locale -> String -> String
reverseConfirmTitle locale number =
    Locale.pick locale { nb = "Reversere bilag " ++ number ++ "?", en = "Reverse entry " ++ number ++ "?" }


reverseConfirmBody : Locale -> String
reverseConfirmBody locale =
    Locale.pick locale
        { nb = "Et speilvendt bilag bokføres på datoen du valgte, og dette bilaget merkes som reversert. Det kan ikke angres."
        , en = "A mirror entry is posted on the date you chose and this entry is marked reversed. This cannot be undone."
        }


reverseConfirmLabel : Locale -> String
reverseConfirmLabel locale =
    Locale.pick locale { nb = "Bekreft reversering", en = "Confirm reversal" }


reverseHint : Locale -> String
reverseHint locale =
    Locale.pick locale
        { nb = "Et speilvendt bilag bokføres, og dette bilaget merkes som reversert. Et bilag reverseres av en annen enn den som førte det, med mindre du er administrator."
        , en = "A mirror entry is posted and this entry is marked reversed. An entry is reversed by someone other than its author, unless you are an administrator."
        }


generated : Locale -> String
generated locale =
    Locale.pick locale { nb = "Generert", en = "Generated" }


generatedHint : Locale -> String
generatedHint locale =
    Locale.pick locale
        { nb = "Linjer merket Generert er mva-linjer som serveren la til da bilaget ble bokført."
        , en = "Lines marked Generated are VAT lines the server added when the entry was posted."
        }


saved : Locale -> String
saved locale =
    Locale.pick locale { nb = "Bilaget er reversert.", en = "The entry is reversed." }


exportCsv : Locale -> String
exportCsv locale =
    Locale.pick locale { nb = "Eksporter CSV", en = "Export CSV" }


views : Locale -> String
views locale =
    Locale.pick locale { nb = "Visninger", en = "Views" }


sourceFilter : Locale -> String
sourceFilter locale =
    Locale.pick locale { nb = "Kilde", en = "Source" }


statusFilter : Locale -> String
statusFilter locale =
    Locale.pick locale { nb = "Status", en = "Status" }


sourceName : Locale -> String -> String
sourceName locale key =
    case key of
        "manual" ->
            Locale.pick locale { nb = "Manuelt", en = "Manual" }

        "opening" ->
            Locale.pick locale { nb = "Inngående balanse", en = "Opening balance" }

        "invoice" ->
            Locale.pick locale { nb = "Faktura", en = "Invoice" }

        "credit_note" ->
            Locale.pick locale { nb = "Kreditnota", en = "Credit note" }

        "payment" ->
            Locale.pick locale { nb = "Innbetaling", en = "Payment" }

        "bank" ->
            Locale.pick locale { nb = "Bank", en = "Bank" }

        "vat" ->
            Locale.pick locale { nb = "Mva-oppgjør", en = "VAT settlement" }

        "bill" ->
            Locale.pick locale { nb = "Regning", en = "Bill" }

        "bill_payment" ->
            Locale.pick locale { nb = "Regningsbetaling", en = "Bill payment" }

        "reminder" ->
            Locale.pick locale { nb = "Purregebyr", en = "Reminder fee" }

        "writeoff" ->
            Locale.pick locale { nb = "Avskrivning", en = "Write-off" }

        other ->
            other


bankLine : Locale -> String
bankLine locale =
    Locale.pick locale { nb = "Banklinje", en = "Bank line" }


authorFilter : Locale -> String
authorFilter locale =
    Locale.pick locale { nb = "Opprettet av", en = "Created by" }


authorAll : Locale -> String
authorAll locale =
    Locale.pick locale { nb = "Alle", en = "Everyone" }


numberFrom : Locale -> String
numberFrom locale =
    Locale.pick locale { nb = "Bilagsnr. fra", en = "Number from" }


numberTo : Locale -> String
numberTo locale =
    Locale.pick locale { nb = "Bilagsnr. til", en = "Number to" }
