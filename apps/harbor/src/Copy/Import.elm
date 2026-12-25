module Copy.Import exposing (..)

{-| The texts of the price import (H42).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


title : Locale -> String
title locale =
    pick locale "Import prices" "Importer priser"


intro : Locale -> String
intro locale =
    pick locale "New prices for the standard list from a CSV file with one row per product. Nothing changes before the last step." "Nye priser til standardlisten fra en CSV-fil med én rad per produkt. Ingenting endres før siste trinn."


stepFile : Locale -> String
stepFile locale =
    pick locale "File" "Fil"


stepColumns : Locale -> String
stepColumns locale =
    pick locale "Columns" "Kolonner"


stepCheck : Locale -> String
stepCheck locale =
    pick locale "Check" "Kontroll"


stepReview : Locale -> String
stepReview locale =
    pick locale "Review" "Gjennomgang"


stepCommit : Locale -> String
stepCommit locale =
    pick locale "Change prices" "Endre priser"


file : Locale -> String
file locale =
    pick locale "Price file" "Prisfil"


fileHint : Locale -> String
fileHint locale =
    pick locale "CSV with the column names in the first row, at most 20 000 rows and 900 kB." "CSV med kolonnenavnene i første rad, høyst 20 000 rader og 900 kB."


content : Locale -> String
content locale =
    pick locale "Content" "Innhold"


contentHint : Locale -> String
contentHint locale =
    pick locale "Filled in from the file. You can also paste the rows here." "Fylles ut fra filen. Du kan også lime inn radene her."


sku : Locale -> String
sku locale =
    pick locale "Column with the product number" "Kolonne med produktnummer"


price : Locale -> String
price locale =
    pick locale "Column with the new price" "Kolonne med ny pris"


currency : Locale -> String
currency locale =
    pick locale "Column with the currency" "Kolonne med valuta"


currencyHint : Locale -> String
currencyHint locale =
    pick locale "Leave it empty to use the currency of each product." "La den stå tom for å bruke valutaen til hvert produkt."


firstValues : Locale -> List String -> String
firstValues locale values =
    if List.isEmpty values then
        pick locale "The first values are shown here." "De første verdiene vises her."

    else
        pick locale "First values: " "Første verdier: " ++ String.join " | " values


format : Locale -> String
format locale =
    pick locale "Number format" "Tallformat"


formatAuto : Locale -> String
formatAuto locale =
    pick locale "Not sure: refuse prices that can be read in two ways" "Usikker: avvis priser som kan leses på to måter"


formatComma : Locale -> String
formatComma locale =
    pick locale "Decimal comma: 1.234,50" "Desimalkomma: 1.234,50"


formatPoint : Locale -> String
formatPoint locale =
    pick locale "Decimal point: 1,234.50" "Desimalpunkt: 1,234.50"


checking : Locale -> String
checking locale =
    pick locale "Reading the rows" "Leser radene"


ready : Locale -> Int -> String
ready locale count =
    pick locale (String.fromInt count ++ plural count " price can be changed." " prices can be changed.") (String.fromInt count ++ plural count " pris kan endres." " priser kan endres.")


same : Locale -> Int -> String
same locale count =
    pick locale (String.fromInt count ++ plural count " row has the price of today and is skipped." " rows have the price of today and are skipped.") (String.fromInt count ++ plural count " rad har dagens pris og hoppes over." " rader har dagens pris og hoppes over.")


plural : Int -> String -> String -> String
plural count one many =
    if count == 1 then
        one

    else
        many


wrongTitle : Locale -> String
wrongTitle locale =
    pick locale "The file has rows that are wrong" "Filen har rader som er feil"


wrongHint : Locale -> String
wrongHint locale =
    pick locale "Go back and choose other columns or another number format, or correct the file." "Gå tilbake og velg andre kolonner eller et annet tallformat, eller rett filen."


wrongRows : Locale -> String
wrongRows locale =
    pick locale "Rows that are wrong" "Rader som er feil"


row : Locale -> String
row locale =
    pick locale "Row" "Rad"


problem : Locale -> String
problem locale =
    pick locale "What is wrong" "Hva som er feil"


reviewIntro : Locale -> String
reviewIntro locale =
    pick locale "Every ticked row is imported. Take away the tick to leave a row out." "Alle avkryssede rader importeres. Fjern krysset for å utelate en rad."


planRows : Locale -> String
planRows locale =
    pick locale "New prices" "Nye priser"


number : Locale -> String
number locale =
    pick locale "Product number" "Produktnummer"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


before : Locale -> String
before locale =
    pick locale "Before" "Før"


after : Locale -> String
after locale =
    pick locale "After" "Etter"


change : Locale -> String
change locale =
    pick locale "Change" "Endring"


included : Locale -> Int -> Int -> String
included locale taken all =
    pick locale
        (String.fromInt taken ++ " of " ++ String.fromInt all ++ plural all " row" " rows" ++ plural taken " is imported" " are imported")
        (String.fromInt taken ++ " av " ++ String.fromInt all ++ plural all " rad" " rader" ++ " importeres")


noneIncluded : Locale -> String
noneIncluded locale =
    pick locale "Tick at least one row." "Kryss av minst én rad."


up : Locale -> String
up locale =
    pick locale "Prices up" "Priser opp"


down : Locale -> String
down locale =
    pick locale "Prices down" "Priser ned"


leftOut : Locale -> String
leftOut locale =
    pick locale "Rows left out" "Utelatte rader"


atOnce : Locale -> String
atOnce locale =
    pick locale "All prices change together, from today. If a product was changed in the meantime, none of them do. Quotations keep the prices they have." "Alle prisene endres samlet, fra i dag. Er et produkt endret i mellomtiden, endres ingen av dem. Tilbud beholder prisene de har."


approval : Locale -> String
approval locale =
    pick locale "Another person must finish this import" "En annen må fullføre denne importen"


reason : Locale -> String
reason locale =
    pick locale "Why the prices change" "Hvorfor prisene endres"


commit : Locale -> Int -> String
commit locale count =
    pick locale ("Change " ++ String.fromInt count ++ plural count " price" " prices") ("Endre " ++ String.fromInt count ++ plural count " pris" " priser")


openPlan : Locale -> String
openPlan locale =
    pick locale "Open the import" "Åpne importen"


tryAgain : Locale -> String
tryAgain locale =
    pick locale "Try again" "Prøv igjen"


next : Locale -> String
next locale =
    pick locale "Next" "Neste"


back : Locale -> String
back locale =
    pick locale "Back" "Tilbake"


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"
