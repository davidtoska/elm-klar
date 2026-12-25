module Copy.Vat exposing
    ( basisAndTax
    , blockedText
    , changedBetween
    , changedSince
    , colAccount
    , colBasis
    , colCode
    , colDate
    , colDue
    , colEntry
    , colMemo
    , colName
    , colPayable
    , colPeriod
    , colStatus
    , colTax
    , colTerm
    , confirmBody
    , confirmLabel
    , confirmTitle
    , differenceLabel
    , dueLabel
    , fileReturn
    , filed
    , filedBy
    , filedByWord
    , filedOn
    , groupLabel
    , linesOf
    , movementLabel
    , noChanges
    , noLines
    , notSent
    , nothingToReport
    , open
    , payableLabel
    , printWord
    , reasonWord
    , reconciles
    , reopen
    , reopenReason
    , reopenText
    , reopenedFor
    , returnIntro
    , revisionWord
    , settledWord
    , statusLabel
    , termsIntro
    , uncodedText
    , vatReturn
    , vatTerms
    , versionsTitle
    )

{-| The texts of the VAT screens (S20 and S32).
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb locale =
    Locale.pick locale { nb = nb, en = en }


vatTerms : Locale -> String
vatTerms =
    t "VAT terms" "Mva-terminer"


vatReturn : Locale -> String
vatReturn =
    t "VAT return" "Mva-melding"


termsIntro : Locale -> String
termsIntro =
    t "Six terms a year, computed from the dates. A term is filed once; the return is read from the journal lines by VAT code." "Seks terminer i året, regnet ut fra datoene. En termin sendes inn én gang; meldingen leses fra bilagslinjene etter mva-kode."


returnIntro : Locale -> String
returnIntro =
    t "Basis and tax per VAT code, read from the journal lines of the term." "Grunnlag og avgift per mva-kode, lest fra bilagslinjene i terminen."


notSent : Locale -> String
notSent =
    t "Ledger does not submit anything to the tax authority: filing here settles the VAT accounts in the books, and the return itself is sent by you." "Ledger sender ingenting til Skatteetaten: innsending her gjør opp mva-kontoene i regnskapet, og selve meldingen sender du selv."


colTerm : Locale -> String
colTerm =
    t "Term" "Termin"


colDate : Locale -> String
colDate =
    t "Date" "Dato"


colPeriod : Locale -> String
colPeriod =
    t "Period" "Periode"


colDue : Locale -> String
colDue =
    t "Due" "Frist"


colStatus : Locale -> String
colStatus =
    t "Status" "Status"


colPayable : Locale -> String
colPayable =
    t "To pay (to receive)" "Å betale (til gode)"


colCode : Locale -> String
colCode =
    t "Code" "Kode"


colName : Locale -> String
colName =
    t "Name" "Navn"


colBasis : Locale -> String
colBasis =
    t "Basis" "Grunnlag"


colTax : Locale -> String
colTax =
    t "Tax" "Avgift"


colAccount : Locale -> String
colAccount =
    t "Account" "Konto"


colEntry : Locale -> String
colEntry =
    t "Entry" "Bilag"


colMemo : Locale -> String
colMemo =
    t "Text" "Tekst"


open : Locale -> String
open =
    t "Open" "Åpen"


filed : Locale -> String
filed =
    t "Filed" "Innsendt"


statusLabel : Locale -> String -> String
statusLabel locale status =
    if status == "filed" then
        filed locale

    else
        open locale


groupLabel : Locale -> String -> String
groupLabel locale group =
    case group of
        "sales" ->
            t "Sales" "Salg" locale

        "purchases" ->
            t "Purchases" "Kjøp" locale

        _ ->
            t "Reverse charge" "Omvendt avgiftsplikt" locale


payableLabel : Locale -> String
payableLabel =
    t "Payable for the term" "Mva å betale for terminen"


movementLabel : Locale -> String
movementLabel =
    t "Movement on the VAT accounts" "Bevegelse på mva-kontoene"


differenceLabel : Locale -> String
differenceLabel =
    t "Difference" "Differanse"


dueLabel : Locale -> String -> String
dueLabel locale date =
    t ("Due " ++ date) ("Frist " ++ date) locale


reconciles : Locale -> String
reconciles =
    t "Reconciles" "Stemmer"


uncodedText : Locale -> Int -> String
uncodedText locale n =
    if n == 1 then
        t "1 line on a VAT account carries no VAT code." "1 linje på en mva-konto har ingen mva-kode." locale

    else
        t (String.fromInt n ++ " lines on VAT accounts carry no VAT code.") (String.fromInt n ++ " linjer på mva-kontoer har ingen mva-kode.") locale


nothingToReport : Locale -> String
nothingToReport =
    t "Nothing to report in this term" "Ingenting å melde i denne terminen"


linesOf : Locale -> String -> String
linesOf locale code =
    t ("Lines with VAT code " ++ code) ("Linjer med mva-kode " ++ code) locale


noLines : Locale -> String
noLines =
    t "No lines" "Ingen linjer"


fileReturn : Locale -> String
fileReturn =
    t "File return" "Send inn melding"


confirmTitle : Locale -> String -> String
confirmTitle locale term =
    t ("File the return for " ++ term ++ "?") ("Sende inn meldingen for " ++ term ++ "?") locale


confirmBody : Locale -> String
confirmBody =
    t "A settlement entry dated today moves the VAT of the term to the settlement account, and the term is locked: nothing with a VAT code can be posted in it afterwards. A filed return can be reopened for correction, with a reason, and filed again." "Et oppgjørsbilag datert i dag flytter mva for terminen til oppgjørskontoen, og terminen låses: ingenting med mva-kode kan bokføres i den etterpå. En innsendt melding kan åpnes for rettelse, med en begrunnelse, og sendes inn på nytt."


confirmLabel : Locale -> String
confirmLabel =
    t "File return" "Send inn"


filedBy : Locale -> String -> String
filedBy locale who =
    t ("Filed by " ++ who) ("Sendt inn av " ++ who) locale


blockedText : Locale -> String -> String
blockedText locale reason =
    t ("Cannot be filed yet: " ++ reason) ("Kan ikke sendes inn ennå: " ++ blockedNb reason) locale


{-| The server gives its reasons in English; the Norwegian text is chosen by the sentence, with
the term or period label kept.
-}
blockedNb : String -> String
blockedNb reason =
    if reason == "The term has not ended." then
        "Terminen er ikke avsluttet."

    else if reason == "The return does not equal the movement on the VAT accounts." then
        "Oppgaven stemmer ikke med bevegelsen på mva-kontoene."

    else if String.startsWith "The earlier term " reason then
        "Den tidligere terminen " ++ (reason |> String.dropLeft 17 |> String.replace " is not filed." "") ++ " er ikke sendt inn."

    else if String.startsWith "The period " reason then
        "Perioden " ++ (reason |> String.dropLeft 11 |> String.replace " is not open." "") ++ " er ikke åpen."

    else
        reason


printWord : Locale -> String
printWord =
    t "Print" "Skriv ut"


reopen : Locale -> String
reopen =
    t "Reopen for correction" "Åpne for rettelse"


reopenText : Locale -> String
reopenText =
    t "The term can be posted to again. What you file afterwards is a new revision, and only the difference is settled." "Terminen kan bokføres på igjen. Det du leverer etterpå, er en ny revisjon, og bare forskjellen gjøres opp."


reopenReason : Locale -> String
reopenReason =
    t "What is the correction for?" "Hva gjelder rettelsen?"


reopenedFor : Locale -> String
reopenedFor =
    t "Open for correction" "Åpen for rettelse"


versionsTitle : Locale -> String
versionsTitle =
    t "Filed revisions" "Leverte revisjoner"


revisionWord : Locale -> String
revisionWord =
    t "Revision" "Revisjon"


filedOn : Locale -> String
filedOn =
    t "Filed" "Levert"


filedByWord : Locale -> String
filedByWord =
    t "By" "Av"


reasonWord : Locale -> String
reasonWord =
    t "Reason" "Begrunnelse"


settledWord : Locale -> String
settledWord =
    t "Settled" "Gjort opp"


changedSince : Locale -> String
changedSince =
    t "Changes since the filed return" "Endringer siden den leverte meldingen"


changedBetween : Locale -> String
changedBetween =
    t "What the correction changed" "Hva rettelsen endret"


noChanges : Locale -> String
noChanges =
    t "Nothing has changed yet." "Ingenting er endret ennå."


basisAndTax : Locale -> String -> String -> String
basisAndTax locale basis tax =
    t ("Basis " ++ basis ++ ", tax " ++ tax) ("Grunnlag " ++ basis ++ ", mva " ++ tax) locale
