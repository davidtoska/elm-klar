module Copy.Counts exposing (..)

{-| The texts of the cycle counts (H38).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


counts : Locale -> String
counts locale =
    pick locale "Cycle counts" "Varetellinger"


loading : Locale -> String
loading locale =
    pick locale "Loading the count" "Henter tellingen"


blind : Locale -> String
blind locale =
    pick locale "The ledger's figures are hidden until the count is posted. Write what you see in the bin." "Tallene fra lagerreskontroen er skjult til tellingen er bokført. Skriv det du ser på plassen."


progress : Locale -> String
progress locale =
    pick locale "Counted lines" "Talte linjer"


differences : Locale -> String
differences locale =
    pick locale "Lines with a difference" "Linjer med avvik"


over : Locale -> String
over locale =
    pick locale "Over the limit" "Over grensen"


warehouse : Locale -> String
warehouse locale =
    pick locale "Warehouse" "Lager"


aisle : Locale -> String
aisle locale =
    pick locale "Aisle or bin" "Gang eller plass"


wholeWarehouse : Locale -> String
wholeWarehouse locale =
    pick locale "The whole warehouse" "Hele lageret"


due : Locale -> String
due locale =
    pick locale "Due" "Frist"


by : Locale -> String
by locale =
    pick locale "Counted by" "Talt av"


approvedBy : Locale -> String
approvedBy locale =
    pick locale "Posted by" "Bokført av"


sheet : Locale -> String
sheet locale =
    pick locale "Count sheet" "Telleliste"


bin : Locale -> String
bin locale =
    pick locale "Bin" "Plass"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


batch : Locale -> String
batch locale =
    pick locale "Batch" "Parti"


counted : Locale -> String
counted locale =
    pick locale "Counted" "Talt"


save : Locale -> String
save locale =
    pick locale "Save the count" "Lagre tellingen"


saved : Locale -> String
saved locale =
    pick locale "The count is saved." "Tellingen er lagret."


unsaved : Locale -> String
unsaved locale =
    pick locale "Not saved yet." "Ikke lagret ennå."


lines : Locale -> String
lines locale =
    pick locale "Counted lines" "Talte linjer"


posted : Locale -> String
posted locale =
    pick locale "Posted differences" "Bokførte avvik"


expected : Locale -> String
expected locale =
    pick locale "Expected" "Forventet"


difference : Locale -> String
difference locale =
    pick locale "Difference" "Avvik"


value : Locale -> String
value locale =
    pick locale "Value" "Verdi"


check : Locale -> String
check locale =
    pick locale "Check" "Kontroll"


overLimit : Locale -> String
overLimit locale =
    pick locale "Over the limit" "Over grensen"


within : Locale -> String
within locale =
    pick locale "Within the limit" "Innenfor grensen"


noDifference : Locale -> String
noDifference locale =
    pick locale "No difference" "Ingen avvik"


limit : Locale -> String
limit locale =
    pick locale "Five units or more, or NOK 2,000 or more, needs quality or a manager who did not count the line." "Fem enheter eller mer, eller 2 000 kroner eller mer, krever kvalitet eller en leder som ikke har talt linjen."


ownCount : Locale -> String
ownCount locale =
    pick locale "You counted a line over the limit. Somebody else must post this count." "Du har talt en linje over grensen. Noen andre må bokføre denne tellingen."


waiting : Locale -> String
waiting locale =
    pick locale "A line is over the limit. Quality or a manager looks at it now." "En linje er over grensen. Kvalitet eller en leder ser på den nå."


ready : Locale -> String
ready locale =
    pick locale "Nothing is over the limit. The count can be posted." "Ingenting er over grensen. Tellingen kan bokføres."


countAgain : Locale -> String
countAgain locale =
    pick locale "To be counted again: " "Skal telles på nytt: "


recountChosen : Locale -> String
recountChosen locale =
    pick locale "Count the chosen lines again" "Tell de valgte linjene på nytt"


whichLines : Locale -> String
whichLines locale =
    pick locale "Lines" "Linjer"


nothingPosted : Locale -> String
nothingPosted locale =
    pick locale "The count found no difference." "Tellingen fant ingen avvik."


history : Locale -> String
history locale =
    pick locale "History" "Historikk"


chosen : Locale -> Int -> String
chosen locale count =
    if count == 1 then
        pick locale "1 chosen line" "1 valgt linje"

    else
        pick locale (String.fromInt count ++ " chosen lines") (String.fromInt count ++ " valgte linjer")


ofLines : Locale -> Int -> Int -> String
ofLines locale done size =
    pick locale (String.fromInt done ++ " of " ++ String.fromInt size) (String.fromInt done ++ " av " ++ String.fromInt size)


lineProblem : Locale -> String -> String -> String
lineProblem locale name message =
    pick locale (name ++ ", counted: " ++ message) (name ++ ", talt: " ++ message)


stateName : Locale -> String -> String
stateName locale name =
    case name of
        "open" ->
            pick locale "Open" "Åpen"

        "counted" ->
            pick locale "Counted" "Talt"

        "approved" ->
            pick locale "Posted" "Bokført"

        "cancelled" ->
            pick locale "Cancelled" "Avbrutt"

        _ ->
            name


intro : Locale -> String
intro locale =
    pick locale "Count what is on the shelf, without the ledger's figure in front of you. A difference is posted when it is approved." "Tell det som er på hylla, uten å se tallet i reskontroen. Et avvik bokføres når det er godkjent."


state : Locale -> String
state locale =
    pick locale "Status" "Status"


anyState : Locale -> String
anyState locale =
    pick locale "All" "Alle"


number : Locale -> String
number locale =
    pick locale "Number" "Nummer"


place : Locale -> String
place locale =
    pick locale "Where" "Hvor"


searchCounts : Locale -> String
searchCounts locale =
    pick locale "Search counts" "Søk i tellinger"


noCounts : Locale -> String
noCounts locale =
    pick locale "No counts here" "Ingen tellinger her"


clearFilters : Locale -> String
clearFilters locale =
    pick locale "Clear filters" "Nullstill filtrene"


binProduct : Locale -> String
binProduct locale =
    pick locale "Bin and SKU" "Plass og varenummer"
