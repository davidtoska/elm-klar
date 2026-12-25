module Copy.Bank exposing
    ( acceptedText
    , accountNo
    , accountsLabel
    , alreadyDiscarded
    , alreadyImported
    , amountColumn
    , back
    , bank
    , bankAccountLabel
    , bankImport
    , cannotImport
    , colAccount
    , colAmount
    , colBy
    , colCounterparty
    , colDate
    , colDuplicates
    , colFile
    , colLines
    , colNew
    , colPeriod
    , colProblems
    , colReference
    , colRow
    , colStatus
    , colText
    , colUploaded
    , continueImport
    , continueImportOf
    , continueToReview
    , counterpartyColumn
    , dateColumn
    , dateFormatLabel
    , dateFormatName
    , decimalLabel
    , decimalName
    , discard
    , discardImportOf
    , discardShort
    , discardText
    , discardTitle
    , doneText
    , doneTitle
    , duplicateLines
    , encodingLabel
    , encodingName
    , exactLabel
    , exactOf
    , fileHelp
    , goToBank
    , headerRowLabel
    , headerRowName
    , ignoredLines
    , ignoredSum
    , importAccept
    , importAnother
    , importButton
    , importIntro
    , importsHeading
    , inColumn
    , inLedgerNotOnStatement
    , introText
    , keepImport
    , kidColumn
    , lastImport
    , ledgerBalance
    , linesToReconcile
    , newLines
    , noImportYet
    , noImportsText
    , none
    , notReconciles
    , onStatementNotInLedger
    , outColumn
    , postedText
    , previewHeading
    , problemsAlert
    , progressLabel
    , progressText
    , readingAgain
    , reconciles
    , referenceColumn
    , reviewHeading
    , rowDuplicate
    , rowNew
    , rowProblem
    , sampleHeading
    , sampleName
    , saveFailed
    , separatorLabel
    , separatorName
    , statementBalance
    , statusName
    , stepColumns
    , stepFile
    , stepLabel
    , stepReview
    , textColumn
    , uploadFailed
    , uploadLabel
    , withProblems
    )

{-| The texts of the bank pages (S14): the accounts with their figures and the statement import.
-}

import Klar.Locale as Locale exposing (Locale)


bank : Locale -> String
bank locale =
    Locale.pick locale { nb = "Bankkontoer", en = "Bank accounts" }


bankImport : Locale -> String
bankImport locale =
    Locale.pick locale { nb = "Importer kontoutskrift", en = "Import statement" }


introText : Locale -> String
introText locale =
    Locale.pick locale
        { nb = "Bankkontoene, kontoutskriftene og det som gjenstår å avstemme."
        , en = "The bank accounts, their statements and what is left to reconcile."
        }


accountsLabel : Locale -> String
accountsLabel locale =
    Locale.pick locale { nb = "Bankkontoer", en = "Bank accounts" }


accountNo : Locale -> String
accountNo locale =
    Locale.pick locale { nb = "Kontonummer", en = "Account no." }


ledgerBalance : Locale -> String
ledgerBalance locale =
    Locale.pick locale { nb = "I regnskapet", en = "In the ledger" }


statementBalance : Locale -> String
statementBalance locale =
    Locale.pick locale { nb = "På kontoutskriften", en = "On the statement" }


onStatementNotInLedger : Locale -> String
onStatementNotInLedger locale =
    Locale.pick locale { nb = "På utskriften, ikke i regnskapet", en = "On statement, not in ledger" }


inLedgerNotOnStatement : Locale -> String
inLedgerNotOnStatement locale =
    Locale.pick locale { nb = "I regnskapet, ikke på utskriften", en = "In ledger, not on statement" }


ignoredSum : Locale -> String
ignoredSum locale =
    Locale.pick locale { nb = "Ignorert på utskriften", en = "Ignored on statement" }


ignoredLines : Locale -> Int -> String
ignoredLines locale n =
    if n == 1 then
        Locale.pick locale { nb = "1 linje holdt utenfor regnskapet", en = "1 line kept out of the ledger" }

    else
        Locale.pick locale { nb = String.fromInt n ++ " linjer holdt utenfor regnskapet", en = String.fromInt n ++ " lines kept out of the ledger" }


linesToReconcile : Locale -> Int -> String
linesToReconcile locale n =
    Locale.pick locale
        { nb = String.fromInt n ++ " linjer å avstemme"
        , en =
            String.fromInt n
                ++ (if n == 1 then
                        " line to reconcile"

                    else
                        " lines to reconcile"
                   )
        }


reconciles : Locale -> String
reconciles locale =
    Locale.pick locale { nb = "Stemmer", en = "Reconciles" }


notReconciles : Locale -> String
notReconciles locale =
    Locale.pick locale { nb = "Stemmer ikke ennå", en = "Does not reconcile yet" }


progressLabel : Locale -> String
progressLabel locale =
    Locale.pick locale { nb = "Avstemt", en = "Reconciled" }


progressText : Locale -> Int -> Int -> String
progressText locale matched total =
    Locale.pick locale
        { nb = String.fromInt matched ++ " av " ++ String.fromInt total ++ " linjer avstemt"
        , en = String.fromInt matched ++ " of " ++ String.fromInt total ++ " lines reconciled"
        }


lastImport : Locale -> String -> String -> String -> String
lastImport locale file by on =
    Locale.pick locale
        { nb = "Siste import: " ++ file ++ ", " ++ by ++ ", " ++ on
        , en = "Last import: " ++ file ++ ", " ++ by ++ ", " ++ on
        }


noImportYet : Locale -> String
noImportYet locale =
    Locale.pick locale { nb = "Ingen kontoutskrift er importert ennå", en = "No statement imported yet" }


importsHeading : Locale -> String
importsHeading locale =
    Locale.pick locale { nb = "Importer", en = "Imports" }


noImportsText : Locale -> String
noImportsText locale =
    Locale.pick locale
        { nb = "Importer en kontoutskrift som CSV for å få linjene inn til avstemming."
        , en = "Import a statement as CSV to bring its lines in for reconciliation."
        }


importButton : Locale -> String
importButton locale =
    Locale.pick locale { nb = "Importer kontoutskrift", en = "Import statement" }


colFile : Locale -> String
colFile locale =
    Locale.pick locale { nb = "Fil", en = "File" }


colAccount : Locale -> String
colAccount locale =
    Locale.pick locale { nb = "Konto", en = "Account" }


colUploaded : Locale -> String
colUploaded locale =
    Locale.pick locale { nb = "Lastet opp", en = "Uploaded" }


colBy : Locale -> String
colBy locale =
    Locale.pick locale { nb = "Av", en = "By" }


colPeriod : Locale -> String
colPeriod locale =
    Locale.pick locale { nb = "Periode", en = "Period" }


colLines : Locale -> String
colLines locale =
    Locale.pick locale { nb = "Linjer", en = "Lines" }


colNew : Locale -> String
colNew locale =
    Locale.pick locale { nb = "Nye", en = "New" }


colDuplicates : Locale -> String
colDuplicates locale =
    Locale.pick locale { nb = "Dubletter", en = "Duplicates" }


colProblems : Locale -> String
colProblems locale =
    Locale.pick locale { nb = "Feil", en = "Problems" }


colStatus : Locale -> String
colStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


colRow : Locale -> String
colRow locale =
    Locale.pick locale { nb = "Rad", en = "Row" }


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "staged" ->
            Locale.pick locale { nb = "Venter", en = "Waiting" }

        "committed" ->
            Locale.pick locale { nb = "Importert", en = "Imported" }

        _ ->
            Locale.pick locale { nb = "Forkastet", en = "Discarded" }



-- THE IMPORT


importIntro : Locale -> String
importIntro locale =
    Locale.pick locale
        { nb = "Velg bankkonto og en CSV-fil. Kolonnene gjettes fra filen, og du kan rette dem før noe lagres."
        , en = "Choose the bank account and a CSV file. The columns are guessed from the file, and you can correct them before anything is saved."
        }


stepLabel : Locale -> String
stepLabel locale =
    Locale.pick locale { nb = "Trinn i importen", en = "Import steps" }


stepFile : Locale -> String
stepFile locale =
    Locale.pick locale { nb = "Velg fil", en = "Choose file" }


stepColumns : Locale -> String
stepColumns locale =
    Locale.pick locale { nb = "Kontroller kolonner", en = "Check columns" }


stepReview : Locale -> String
stepReview locale =
    Locale.pick locale { nb = "Gjennomgå og importer", en = "Review and import" }


bankAccountLabel : Locale -> String
bankAccountLabel locale =
    Locale.pick locale { nb = "Bankkonto", en = "Bank account" }


uploadLabel : Locale -> String
uploadLabel locale =
    Locale.pick locale { nb = "Kontoutskrift (CSV)", en = "Statement file (CSV)" }


fileHelp : Locale -> String
fileHelp locale =
    Locale.pick locale
        { nb = "Tekstfil, opptil 5 MB og 20 000 rader. UTF-8 og Windows-1252 kjennes igjen."
        , en = "A text file of up to 5 MB and 20 000 rows. UTF-8 and Windows-1252 are recognised."
        }


uploadFailed : Locale -> String
uploadFailed locale =
    Locale.pick locale { nb = "Filen ble ikke lastet opp", en = "The file was not uploaded" }


sampleHeading : Locale -> String
sampleHeading locale =
    Locale.pick locale { nb = "Prøv en eksempelutskrift", en = "Try a sample statement" }


sampleName : Locale -> String -> String
sampleName locale variant =
    case variant of
        "cp1252" ->
            Locale.pick locale { nb = "Bankeksport med Windows-1252 og innledning", en = "Bank export in Windows-1252 with a preamble" }

        "iso" ->
            Locale.pick locale { nb = "ISO-datoer, kommaseparert", en = "ISO dates, comma separated" }

        _ ->
            Locale.pick locale { nb = "Norsk CSV (UTF-8)", en = "Norwegian CSV (UTF-8)" }


readingAgain : Locale -> String
readingAgain locale =
    Locale.pick locale { nb = "Leser filen på nytt", en = "Reading the file again" }


encodingLabel : Locale -> String
encodingLabel locale =
    Locale.pick locale { nb = "Tegnsett", en = "Character set" }


encodingName : String -> String
encodingName encoding =
    if encoding == "cp1252" then
        "Windows-1252"

    else
        "UTF-8"


separatorLabel : Locale -> String
separatorLabel locale =
    Locale.pick locale { nb = "Skilletegn", en = "Separator" }


separatorName : Locale -> String -> String
separatorName locale separator =
    case separator of
        ";" ->
            Locale.pick locale { nb = "Semikolon ;", en = "Semicolon ;" }

        "," ->
            Locale.pick locale { nb = "Komma ,", en = "Comma ," }

        _ ->
            Locale.pick locale { nb = "Tabulator", en = "Tab" }


headerRowLabel : Locale -> String
headerRowLabel locale =
    Locale.pick locale { nb = "Overskriftsrad", en = "Header row" }


headerRowName : Locale -> Int -> String
headerRowName locale index =
    Locale.pick locale { nb = "Rad " ++ String.fromInt (index + 1), en = "Row " ++ String.fromInt (index + 1) }


dateFormatLabel : Locale -> String
dateFormatLabel locale =
    Locale.pick locale { nb = "Datoformat", en = "Date format" }


dateFormatName : String -> String
dateFormatName format =
    if format == "iso" then
        "2026-12-31"

    else
        "31.12.2026"


decimalLabel : Locale -> String
decimalLabel locale =
    Locale.pick locale { nb = "Desimaltegn", en = "Decimal mark" }


decimalName : Locale -> String -> String
decimalName locale decimal =
    if decimal == "dot" then
        Locale.pick locale { nb = "Punktum (1,250.50)", en = "Dot (1,250.50)" }

    else
        Locale.pick locale { nb = "Komma (1 250,50)", en = "Comma (1 250,50)" }


none : Locale -> String
none locale =
    Locale.pick locale { nb = "(ingen)", en = "(none)" }


dateColumn : Locale -> String
dateColumn locale =
    Locale.pick locale { nb = "Kolonne for dato", en = "Date column" }


textColumn : Locale -> String
textColumn locale =
    Locale.pick locale { nb = "Kolonne for tekst", en = "Text column" }


amountColumn : Locale -> String
amountColumn locale =
    Locale.pick locale { nb = "Kolonne for beløp", en = "Amount column" }


inColumn : Locale -> String
inColumn locale =
    Locale.pick locale { nb = "Kolonne for inn", en = "In column" }


outColumn : Locale -> String
outColumn locale =
    Locale.pick locale { nb = "Kolonne for ut", en = "Out column" }


referenceColumn : Locale -> String
referenceColumn locale =
    Locale.pick locale { nb = "Kolonne for referanse", en = "Reference column" }


kidColumn : Locale -> String
kidColumn locale =
    Locale.pick locale { nb = "Kolonne for KID", en = "KID column" }


counterpartyColumn : Locale -> String
counterpartyColumn locale =
    Locale.pick locale { nb = "Kolonne for motpart", en = "Counterparty column" }


previewHeading : Locale -> String
previewHeading locale =
    Locale.pick locale { nb = "De første radene slik de leses", en = "The first rows as they are read" }


rowNew : Locale -> String
rowNew locale =
    Locale.pick locale { nb = "Ny", en = "New" }


rowDuplicate : Locale -> String
rowDuplicate locale =
    Locale.pick locale { nb = "Allerede importert", en = "Already imported" }


rowProblem : Locale -> String
rowProblem locale =
    Locale.pick locale { nb = "Feil", en = "Problem" }


problemsAlert : Locale -> Int -> String
problemsAlert locale n =
    if n == 1 then
        Locale.pick locale
            { nb = "1 rad har feil og blir ikke importert. Rett kolonnene over, eller importer resten."
            , en = "1 row has a problem and will not be imported. Correct the columns above, or import the rest."
            }

    else
        Locale.pick locale
            { nb = String.fromInt n ++ " rader har feil og blir ikke importert. Rett kolonnene over, eller importer resten."
            , en = String.fromInt n ++ " rows have problems and will not be imported. Correct the columns above, or import the rest."
            }


continueToReview : Locale -> String
continueToReview locale =
    Locale.pick locale { nb = "Fortsett til gjennomgang", en = "Continue to review" }


back : Locale -> String
back locale =
    Locale.pick locale { nb = "Tilbake til kolonnene", en = "Back to the columns" }


discard : Locale -> String
discard locale =
    Locale.pick locale { nb = "Forkast importen", en = "Discard import" }


continueImport : Locale -> String
continueImport locale =
    Locale.pick locale { nb = "Fortsett", en = "Continue" }


continueImportOf : Locale -> String -> String
continueImportOf locale filename =
    Locale.pick locale { nb = "Fortsett importen av " ++ filename, en = "Continue the import of " ++ filename }


discardShort : Locale -> String
discardShort locale =
    Locale.pick locale { nb = "Forkast", en = "Discard" }


discardImportOf : Locale -> String -> String
discardImportOf locale filename =
    Locale.pick locale { nb = "Forkast importen av " ++ filename, en = "Discard the import of " ++ filename }


discardTitle : Locale -> String
discardTitle locale =
    Locale.pick locale { nb = "Forkaste importen?", en = "Discard the import?" }


discardText : Locale -> String -> String
discardText locale filename =
    Locale.pick locale
        { nb = filename ++ ": ingen av linjene er importert, og filen må lastes opp på nytt om du trenger den."
        , en = filename ++ ": none of its lines are imported, and the file has to be uploaded again if you need it."
        }


keepImport : Locale -> String
keepImport locale =
    Locale.pick locale { nb = "Behold", en = "Keep" }


alreadyImported : Locale -> String
alreadyImported locale =
    Locale.pick locale { nb = "Filen er importert allerede.", en = "This file is imported already." }


alreadyDiscarded : Locale -> String
alreadyDiscarded locale =
    Locale.pick locale { nb = "Importen er forkastet. Last opp filen på nytt om du trenger den.", en = "This import was discarded. Upload the file again if you need it." }


reviewHeading : Locale -> String
reviewHeading locale =
    Locale.pick locale { nb = "Gjennomgang", en = "Review" }


newLines : Locale -> String
newLines locale =
    Locale.pick locale { nb = "Nye linjer", en = "New lines" }


duplicateLines : Locale -> String
duplicateLines locale =
    Locale.pick locale { nb = "Allerede importert", en = "Already imported" }


withProblems : Locale -> String
withProblems locale =
    Locale.pick locale { nb = "Rader med feil", en = "Rows with problems" }


cannotImport : Locale -> String
cannotImport locale =
    Locale.pick locale { nb = "Ingen nye linjer å importere", en = "No new lines to import" }


doneTitle : Locale -> String
doneTitle locale =
    Locale.pick locale { nb = "Kontoutskriften er importert", en = "The statement is imported" }


doneText : Locale -> Int -> Int -> String -> String
doneText locale new duplicates account =
    Locale.pick locale
        (if new == 1 then
            { nb = "1 ny linje ble lagt til " ++ account ++ ". " ++ String.fromInt duplicates ++ " var importert fra før."
            , en = "1 new line was added to " ++ account ++ ". Already imported: " ++ String.fromInt duplicates ++ "."
            }

         else
            { nb = String.fromInt new ++ " nye linjer ble lagt til " ++ account ++ ". " ++ String.fromInt duplicates ++ " var importert fra før."
            , en = String.fromInt new ++ " new lines were added to " ++ account ++ ". Already imported: " ++ String.fromInt duplicates ++ "."
            }
        )


goToBank : Locale -> String
goToBank locale =
    Locale.pick locale { nb = "Til banksiden", en = "Go to the bank page" }


importAnother : Locale -> String
importAnother locale =
    Locale.pick locale { nb = "Importer en til", en = "Import another" }


colDate : Locale -> String
colDate locale =
    Locale.pick locale { nb = "Dato", en = "Date" }


colText : Locale -> String
colText locale =
    Locale.pick locale { nb = "Tekst", en = "Text" }


colAmount : Locale -> String
colAmount locale =
    Locale.pick locale { nb = "Beløp", en = "Amount" }


colReference : Locale -> String
colReference locale =
    Locale.pick locale { nb = "Referanse", en = "Reference" }


colCounterparty : Locale -> String
colCounterparty locale =
    Locale.pick locale { nb = "Motpart", en = "Counterparty" }


saveFailed : Locale -> String
saveFailed locale =
    Locale.pick locale { nb = "Endringen ble ikke lagret", en = "The change was not saved" }


exactLabel : Locale -> String
exactLabel locale =
    Locale.pick locale { nb = "Eksakte treff", en = "Exact matches" }


exactOf : Locale -> Int -> Int -> String
exactOf locale exact total =
    Locale.pick locale
        { nb = String.fromInt exact ++ " av " ++ String.fromInt total ++ " linjer har et eksakt treff"
        , en = String.fromInt exact ++ " of " ++ String.fromInt total ++ " lines have an exact match"
        }


importAccept : Locale -> Int -> String
importAccept locale exact =
    Locale.pick locale
        { nb = "Importer og godta " ++ String.fromInt exact ++ " eksakte treff"
        , en =
            if exact == 1 then
                "Import and accept 1 exact match"

            else
                "Import and accept " ++ String.fromInt exact ++ " exact matches"
        }


{-| What the commit of an import posted: the exact matches, and the bank rules that post by themselves.
-}
postedText : Locale -> Maybe Int -> Int -> String
postedText locale exact rules =
    (exact |> Maybe.map (\n -> " " ++ acceptedText locale n) |> Maybe.withDefault "")
        ++ (if rules == 0 then
                ""

            else if rules == 1 then
                Locale.pick locale { nb = " 1 linje ble ført av en bankregel.", en = " 1 line was posted by a bank rule." }

            else
                Locale.pick locale
                    { nb = " " ++ String.fromInt rules ++ " linjer ble ført av bankregler."
                    , en = " " ++ String.fromInt rules ++ " lines were posted by bank rules."
                    }
           )


acceptedText : Locale -> Int -> String
acceptedText locale n =
    Locale.pick locale
        { nb = String.fromInt n ++ " eksakte treff ble avstemt."
        , en =
            if n == 1 then
                "1 exact match was reconciled."

            else
                String.fromInt n ++ " exact matches were reconciled."
        }
