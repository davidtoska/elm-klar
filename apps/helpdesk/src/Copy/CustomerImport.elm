module Copy.CustomerImport exposing (again, check, checking, confirm, doneBody, doneTitle, emptyRows, example, exampleLabel, fileLabel, intro, line, open, problems, ready, rowProblems, rows, status, toList, withProblems)

{-| The texts of the import of customers (X1).
-}

import Copy exposing (p)
import Klar.Locale exposing (Locale)


open : Locale -> String
open l =
    p l "Importer (CSV)" "Import (CSV)"


intro : Locale -> String
intro l =
    p l
        "Den første linjen i filen navngir kolonnene. Navn, e-post og organisasjon må være med; telefon, språk (en eller nb, ellers engelsk) og notater er valgfrie. En eksport av kunder kan redigeres og leses inn igjen. Høyst 2 000 kunder om gangen."
        "The first line of the file names the columns. Name, email and organisation must be there; phone, language (en or nb, otherwise English) and notes are optional. An export of customers can be edited and read back. At most 2,000 customers at a time."


exampleLabel : Locale -> String
exampleLabel l =
    p l "Eksempel" "Example"


example : Locale -> String
example l =
    p l
        "navn;e-post;organisasjon;språk\nKari Nordmann;kari@eksempel.no;Fjord Systems;nb"
        "name,email,organisation,language\nAda Lund,ada@example.com,Fjord Systems,en"


fileLabel : Locale -> String
fileLabel l =
    p l "CSV-fil" "CSV file"


check : Locale -> String
check l =
    p l "Kontroller filen" "Check the file"


checking : Locale -> String
checking l =
    p l "Kontrollerer ..." "Checking ..."


rows : Locale -> String
rows l =
    p l "Rader i filen" "Rows in the file"


ready : Locale -> String
ready l =
    p l "Klare" "Ready"


withProblems : Locale -> String
withProblems l =
    p l "Med feil" "With problems"


line : Locale -> String
line l =
    p l "Linje" "Line"


status : Locale -> String
status l =
    p l "Resultat" "Result"


problems : Locale -> Int -> String
problems l n =
    if n == 1 then
        p l "1 rad har feil og blir ikke importert. Rett den i filen og last den opp igjen, eller importer resten nå." "1 row has problems and will not be imported. Correct it in the file and upload it again, or import the others now."

    else
        p l
            (String.fromInt n ++ " rader har feil og blir ikke importert. Rett dem i filen og last den opp igjen, eller importer resten nå.")
            (String.fromInt n ++ " rows have problems and will not be imported. Correct them in the file and upload it again, or import the others now.")


rowProblems : Locale -> String -> String
rowProblems l name =
    p l ("Rader i " ++ name) ("Rows in " ++ name)


emptyRows : Locale -> String
emptyRows l =
    p l "Ingen rader passer." "No rows match."


confirm : Locale -> Int -> String
confirm l n =
    if n == 1 then
        p l "Importer 1 kunde" "Import 1 customer"

    else
        p l ("Importer " ++ String.fromInt n ++ " kunder") ("Import " ++ String.fromInt n ++ " customers")


again : Locale -> String
again l =
    p l "Velg en annen fil" "Choose another file"


doneTitle : Locale -> Int -> String
doneTitle l n =
    if n == 1 then
        p l "1 kunde importert" "1 customer imported"

    else
        p l (String.fromInt n ++ " kunder importert") (String.fromInt n ++ " customers imported")


doneBody : Locale -> Int -> String
doneBody l skipped =
    if skipped == 0 then
        p l "Alle radene i filen ble importert." "Every row of the file was imported."

    else if skipped == 1 then
        p l "1 rad med feil ble hoppet over." "1 row with problems was left out."

    else
        p l (String.fromInt skipped ++ " rader med feil ble hoppet over.") (String.fromInt skipped ++ " rows with problems were left out.")


toList : Locale -> String
toList l =
    p l "Gå til kundene" "Go to the customers"
