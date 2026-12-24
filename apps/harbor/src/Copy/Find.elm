module Copy.Find exposing (allIn, clear, compact, create, dark, editRecord, emptySearch, focusSearch, goTo, groupCreate, groupGo, groupHere, groupMain, groupSettings, help, hint, intro, light, newHere, noHits, normal, open, placeholder, recent, results, searchFor, searchLabel, sharedView, shortHint, switchLanguage, unsaved)

{-| Texts of the command palette, the keyboard shortcuts, the search page and the saved views.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


open : Locale -> String
open locale =
    pick locale "Search and commands" "Søk og kommandoer"


help : Locale -> String
help locale =
    pick locale "Keyboard shortcuts" "Hurtigtaster"


placeholder : Locale -> String
placeholder locale =
    pick locale "Find a record, a page or a command" "Finn en post, en side eller en kommando"


groupMain : Locale -> String
groupMain locale =
    pick locale "Anywhere" "Overalt"


groupGo : Locale -> String
groupGo locale =
    pick locale "Go to" "Gå til"


groupHere : Locale -> String
groupHere locale =
    pick locale "On this page" "På denne siden"


groupCreate : Locale -> String
groupCreate locale =
    pick locale "Create" "Opprett"


groupSettings : Locale -> String
groupSettings locale =
    pick locale "Settings and account" "Innstillinger og konto"


recent : Locale -> String
recent locale =
    pick locale "Recent" "Nylig"


results : Locale -> String
results locale =
    pick locale "Records" "Poster"


goTo : Locale -> String -> String
goTo locale page =
    pick locale ("Go to " ++ page) ("Gå til " ++ page)


newHere : Locale -> String
newHere locale =
    pick locale "New record in this list" "Ny post i denne listen"


focusSearch : Locale -> String
focusSearch locale =
    pick locale "Search this list" "Søk i denne listen"


editRecord : Locale -> String
editRecord locale =
    pick locale "Edit this record" "Rediger denne posten"


switchLanguage : Locale -> String
switchLanguage locale =
    pick locale "Switch to Norwegian" "Bytt til engelsk"


dark : Locale -> String
dark locale =
    pick locale "Switch to dark mode" "Bytt til mørk modus"


light : Locale -> String
light locale =
    pick locale "Switch to light mode" "Bytt til lys modus"


compact : Locale -> String
compact locale =
    pick locale "Switch to compact rows" "Bytt til kompakte rader"


normal : Locale -> String
normal locale =
    pick locale "Switch to normal rows" "Bytt til vanlige rader"


{-| The command that opens the new form of a kind.
-}
create : Locale -> String -> String
create locale kind =
    case kind of
        "quotations" ->
            pick locale "New quotation" "Nytt tilbud"

        "orders" ->
            pick locale "New order" "Ny ordre"

        "customers" ->
            pick locale "New customer" "Ny kunde"

        "requests" ->
            pick locale "New request" "Ny forespørsel"

        "products" ->
            pick locale "New product" "Nytt produkt"

        "suppliers" ->
            pick locale "New supplier" "Ny leverandør"

        "rfqs" ->
            pick locale "New request for offers" "Ny tilbudsforespørsel"

        "invoices" ->
            pick locale "Register supplier invoice" "Registrer leverandørfaktura"

        "work-items" ->
            pick locale "New task" "Ny oppgave"

        "incidents" ->
            pick locale "Report incident" "Meld avvik"

        "returns" ->
            pick locale "New return" "Ny retur"

        _ ->
            pick locale "New document" "Nytt dokument"


searchFor : Locale -> String -> String
searchFor locale text =
    pick locale ("Show all results for \"" ++ text ++ "\"") ("Vis alle treff på «" ++ text ++ "»")


searchLabel : Locale -> String
searchLabel locale =
    pick locale "Search all records" "Søk i alle poster"


intro : Locale -> String
intro locale =
    pick locale "Customers, sales, supply, deliveries and invoices you have access to." "Kunder, salg, forsyning, leveranser og fakturaer du har tilgang til."


hint : Locale -> String
hint locale =
    pick locale "A name or a number, such as ORD-10012. At least two characters." "Et navn eller et nummer, for eksempel ORD-10012. Minst to tegn."


shortHint : Locale -> String
shortHint locale =
    pick locale "Type at least two characters" "Skriv minst to tegn"


emptySearch : Locale -> String
emptySearch locale =
    pick locale "Search for a name or a number" "Søk etter et navn eller et nummer"


noHits : Locale -> String -> String
noHits locale text =
    pick locale ("Nothing found for \"" ++ text ++ "\"") ("Ingen treff på «" ++ text ++ "»")


clear : Locale -> String
clear locale =
    pick locale "Clear the search" "Tøm søket"


allIn : Locale -> Int -> String -> String
allIn locale total kind =
    pick locale ("Show all " ++ String.fromInt total ++ " in " ++ kind) ("Vis alle " ++ String.fromInt total ++ " i " ++ kind)


unsaved : Locale -> String
unsaved locale =
    pick locale "Save or discard what you are editing first" "Lagre eller forkast det du redigerer først"


sharedView : Locale -> String
sharedView locale =
    pick locale "Shared by the organisation" "Delt av organisasjonen"
