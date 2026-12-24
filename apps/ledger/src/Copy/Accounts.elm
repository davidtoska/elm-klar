module Copy.Accounts exposing
    ( activeLabel
    , addressLabel
    , back
    , balanceToday
    , chartLabel
    , chartPane
    , clearCounterparty
    , closing
    , codeHint
    , conflictText
    , conflictTitle
    , counterparty
    , counterpartyHint
    , counterpartyPlaceholder
    , credit
    , credits
    , debit
    , debits
    , defaultVat
    , defaultVatHint
    , detailPane
    , digitsOnly
    , edit
    , emptyRange
    , emptyRangeText
    , entryCol
    , exportCsv
    , filterTree
    , filteredTotals
    , formIntro
    , headerAccount
    , inactive
    , kindLockedWhy
    , lastTen
    , ledgerIntro
    , ledgerLabel
    , locked
    , lockedCode
    , lockedKind
    , lockedParent
    , lockedTitle
    , memoCol
    , nameEnglish
    , nameNorwegian
    , newSub
    , noMatch
    , noPostings
    , noVatCode
    , openLedger
    , opening
    , order
    , orderNewest
    , orderOldest
    , parentHint
    , parentLabel
    , parentNone
    , pickAccount
    , postableHint
    , runningBalance
    , runningHidden
    , saveLabel
    , saved
    , sectionAccount
    , sectionPlacement
    , sectionPosting
    , systemBadge
    , trendLabel
    , vatLabel
    )

{-| The texts of the chart of accounts, the account ledger and the account form (S9), one
function per text.
-}

import Klar.Locale as Locale exposing (Locale)


chartLabel : Locale -> String
chartLabel locale =
    Locale.pick locale { nb = "Kontoplan", en = "Chart of accounts" }


chartPane : Locale -> String
chartPane locale =
    Locale.pick locale { nb = "Kontoer", en = "Accounts" }


detailPane : Locale -> String
detailPane locale =
    Locale.pick locale { nb = "Valgt konto", en = "Selected account" }


filterTree : Locale -> String
filterTree locale =
    Locale.pick locale { nb = "Filtrer kontoer: kode eller navn", en = "Filter accounts: code or name" }


noMatch : Locale -> String
noMatch locale =
    Locale.pick locale { nb = "Ingen konto passer", en = "No account matches" }


pickAccount : Locale -> String
pickAccount locale =
    Locale.pick locale { nb = "Velg en konto i kontoplanen for å se detaljene.", en = "Choose an account in the chart to see its details." }


balanceToday : Locale -> String
balanceToday locale =
    Locale.pick locale { nb = "Saldo i dag", en = "Balance today" }


trendLabel : Locale -> String
trendLabel locale =
    Locale.pick locale { nb = "Saldo, siste 12 måneder", en = "Balance, last 12 months" }


lastTen : Locale -> String
lastTen locale =
    Locale.pick locale { nb = "Siste ti posteringer", en = "Last ten postings" }


noPostings : Locale -> String
noPostings locale =
    Locale.pick locale { nb = "Ingen posteringer", en = "No postings" }


openLedger : Locale -> String
openLedger locale =
    Locale.pick locale { nb = "Åpne kontospesifikasjon", en = "Open ledger" }


edit : Locale -> String
edit locale =
    Locale.pick locale { nb = "Rediger", en = "Edit" }


newSub : Locale -> String
newSub locale =
    Locale.pick locale { nb = "Ny underkonto", en = "New sub-account" }


inactive : Locale -> String
inactive locale =
    Locale.pick locale { nb = "Inaktiv", en = "Inactive" }


systemBadge : Locale -> String
systemBadge locale =
    Locale.pick locale { nb = "System", en = "System" }


headerAccount : Locale -> String
headerAccount locale =
    Locale.pick locale { nb = "Overskrift", en = "Header" }


defaultVat : Locale -> String
defaultVat locale =
    Locale.pick locale { nb = "Standard mva-kode", en = "Default VAT code" }


vatLabel : Locale -> String
vatLabel locale =
    defaultVat locale


noVatCode : Locale -> String
noVatCode locale =
    Locale.pick locale { nb = "Ingen", en = "None" }



-- LEDGER


ledgerLabel : Locale -> String
ledgerLabel locale =
    Locale.pick locale { nb = "Kontospesifikasjon", en = "Account ledger" }


ledgerIntro : Locale -> String
ledgerIntro locale =
    Locale.pick locale
        { nb = "Posteringene på kontoen i fast rekkefølge: dato, deretter bilag."
        , en = "The postings on the account in a fixed order: date, then entry."
        }


opening : Locale -> String
opening locale =
    Locale.pick locale { nb = "Inngående saldo", en = "Opening balance" }


closing : Locale -> String
closing locale =
    Locale.pick locale { nb = "Utgående saldo", en = "Closing balance" }


debits : Locale -> String
debits locale =
    Locale.pick locale { nb = "Sum debet", en = "Total debit" }


credits : Locale -> String
credits locale =
    Locale.pick locale { nb = "Sum kredit", en = "Total credit" }


filteredTotals : Locale -> String
filteredTotals locale =
    Locale.pick locale { nb = "Gjelder valgt motpart", en = "For the chosen counterparty" }


entryCol : Locale -> String
entryCol locale =
    Locale.pick locale { nb = "Bilag", en = "Entry" }


memoCol : Locale -> String
memoCol locale =
    Locale.pick locale { nb = "Tekst", en = "Memo" }


debit : Locale -> String
debit locale =
    Locale.pick locale { nb = "Debet", en = "Debit" }


credit : Locale -> String
credit locale =
    Locale.pick locale { nb = "Kredit", en = "Credit" }


runningBalance : Locale -> String
runningBalance locale =
    Locale.pick locale { nb = "Løpende saldo", en = "Running balance" }


runningHidden : Locale -> String
runningHidden locale =
    Locale.pick locale
        { nb = "Løpende saldo vises ikke når en motpart er valgt."
        , en = "The running balance is not shown while a counterparty is set."
        }


counterparty : Locale -> String
counterparty locale =
    Locale.pick locale { nb = "Motpart", en = "Counterparty" }


counterpartyPlaceholder : Locale -> String
counterpartyPlaceholder locale =
    Locale.pick locale { nb = "Alle motparter", en = "All counterparties" }


counterpartyHint : Locale -> String
counterpartyHint locale =
    Locale.pick locale { nb = "Skriv kundenummer eller navn", en = "Type a customer number or name" }


clearCounterparty : Locale -> String
clearCounterparty locale =
    Locale.pick locale { nb = "Fjern motpart", en = "Clear counterparty" }


order : Locale -> String
order locale =
    Locale.pick locale { nb = "Rekkefølge", en = "Order" }


orderOldest : Locale -> String
orderOldest locale =
    Locale.pick locale { nb = "Eldste først", en = "Oldest first" }


orderNewest : Locale -> String
orderNewest locale =
    Locale.pick locale { nb = "Nyeste først", en = "Newest first" }


emptyRange : Locale -> String
emptyRange locale =
    Locale.pick locale { nb = "Ingen posteringer i denne perioden", en = "No postings in this range" }


emptyRangeText : Locale -> String -> String
emptyRangeText locale range =
    if String.isEmpty range then
        Locale.pick locale { nb = "Kontoen har ingen posteringer ennå.", en = "The account has no postings yet." }

    else
        Locale.pick locale { nb = "Ingen posteringer for " ++ range ++ ".", en = "No postings for " ++ range ++ "." }



-- FORM


formIntro : Locale -> String
formIntro locale =
    Locale.pick locale
        { nb = "Fire til seks sifre. Kontoen arver typen fra overordnet konto."
        , en = "Four to six digits. The account takes its kind from its parent."
        }


codeHint : Locale -> String
codeHint locale =
    Locale.pick locale { nb = "Fire til seks sifre, unik i kontoplanen", en = "Four to six digits, unique in the chart" }


nameEnglish : Locale -> String
nameEnglish locale =
    Locale.pick locale { nb = "Navn (engelsk)", en = "Name (English)" }


nameNorwegian : Locale -> String
nameNorwegian locale =
    Locale.pick locale { nb = "Navn (norsk)", en = "Name (Norwegian)" }


parentLabel : Locale -> String
parentLabel locale =
    Locale.pick locale { nb = "Overordnet konto", en = "Parent account" }


parentHint : Locale -> String
parentHint locale =
    Locale.pick locale { nb = "Må være en overskriftskonto", en = "Must be a header account" }


parentNone : Locale -> String
parentNone locale =
    Locale.pick locale { nb = "Ingen (øverste nivå)", en = "None (top level)" }


postableHint : Locale -> String
postableHint locale =
    Locale.pick locale { nb = "Av: kontoen er en overskrift og kan ikke føres på", en = "Off: the account is a header and cannot be posted to" }


defaultVatHint : Locale -> String
defaultVatHint locale =
    Locale.pick locale { nb = "En ny bilagslinje på kontoen starter med denne koden", en = "A new entry line on the account starts with this code" }


addressLabel : Locale -> String
addressLabel locale =
    Locale.pick locale { nb = "Kontoer", en = "Accounts" }


lockedTitle : Locale -> String
lockedTitle locale =
    Locale.pick locale { nb = "Systemkonto: noen felt er låst", en = "System account: some fields are locked" }


locked : Locale -> String
locked locale =
    Locale.pick locale
        { nb = "Hovedboken finner denne kontoen på kode og type, så de kan ikke endres. Navnene og standard mva-kode kan endres."
        , en = "The ledger finds this account by its code and kind, so they cannot change. The names and the default VAT code can."
        }


lockedCode : Locale -> String
lockedCode locale =
    Locale.pick locale { nb = "Låst: systemkonto", en = "Locked: system account" }


lockedKind : Locale -> String
lockedKind locale =
    Locale.pick locale { nb = "Låst: systemkonto", en = "Locked: system account" }


lockedParent : Locale -> String
lockedParent locale =
    Locale.pick locale { nb = "Låst: systemkonto", en = "Locked: system account" }


kindLockedWhy : Locale -> String
kindLockedWhy locale =
    Locale.pick locale { nb = "Typen følger overordnet konto", en = "The kind follows the parent account" }


activeLabel : Locale -> String
activeLabel locale =
    Locale.pick locale { nb = "Aktiv", en = "Active" }


back : Locale -> String
back locale =
    Locale.pick locale { nb = "Tilbake", en = "Back" }


exportCsv : Locale -> String
exportCsv locale =
    Locale.pick locale { nb = "Last ned CSV", en = "Download CSV" }


saveLabel : Locale -> String
saveLabel locale =
    Locale.pick locale { nb = "Lagre", en = "Save" }


saved : Locale -> String
saved locale =
    Locale.pick locale { nb = "Lagret.", en = "Saved." }


conflictTitle : Locale -> String
conflictTitle locale =
    Locale.pick locale { nb = "Noen andre endret kontoen først", en = "Someone else changed the account first" }


conflictText : Locale -> String
conflictText locale =
    Locale.pick locale
        { nb = "Velg for hvert felt om du vil beholde din versjon eller ta deres, og bruk valget. Deretter lagrer du på nytt."
        , en = "Choose for each field whether to keep yours or take theirs, and apply the choice. Then save again."
        }


sectionAccount : Locale -> String
sectionAccount locale =
    Locale.pick locale { nb = "Konto", en = "Account" }


sectionPlacement : Locale -> String
sectionPlacement locale =
    Locale.pick locale { nb = "Plassering", en = "Placement" }


sectionPosting : Locale -> String
sectionPosting locale =
    Locale.pick locale { nb = "Føring", en = "Posting" }


digitsOnly : Locale -> String
digitsOnly locale =
    Locale.pick locale { nb = "Bruk bare siffer.", en = "Use digits only." }
