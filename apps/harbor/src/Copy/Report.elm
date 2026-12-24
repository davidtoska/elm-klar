module Copy.Report exposing (..)

{-| The words of the three reports (H23).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


intro : Locale -> String -> String
intro locale report =
    case report of
        "sales" ->
            pick locale "Orders by the day they were placed, net in NOK. A row opens its orders." "Ordrer etter dagen de ble plassert, netto i NOK. En rad åpner ordrene."

        "delivery" ->
            pick locale "Orders by their promised day: complete and in time, or why not." "Ordrer etter lovet dag: komplett og i tide, eller hvorfor ikke."

        _ ->
            pick locale "What customers owe today, VAT included, in NOK. A customer opens the invoices." "Hva kundene skylder i dag, inkl. mva., i NOK. En kunde åpner fakturaene."


period : Locale -> String
period locale =
    pick locale "Period" "Periode"


groupedBy : Locale -> String
groupedBy locale =
    pick locale "Group by" "Grupper etter"


group : Locale -> String -> String
group locale name =
    case name of
        "week" ->
            pick locale "Week" "Uke"

        "category" ->
            pick locale "Category" "Kategori"

        "customer" ->
            pick locale "Customer" "Kunde"

        other ->
            other


revenue : Locale -> String
revenue locale =
    pick locale "Revenue" "Omsetning"


margin : Locale -> String
margin locale =
    pick locale "Margin" "Margin"


marginShare : Locale -> String
marginShare locale =
    pick locale "Margin %" "Margin %"


orders : Locale -> String
orders locale =
    pick locale "Orders" "Ordrer"


salesChart : Locale -> String -> String
salesChart locale name =
    pick locale "Revenue and margin by " "Omsetning og margin per " ++ String.toLower (group locale name)


thousands : Locale -> String
thousands locale =
    pick locale "NOK thousands." "Tusen NOK."


largest : Locale -> String
largest locale =
    pick locale "The largest twelve, NOK thousands. Every row is in the table." "De tolv største, tusen NOK. Alle radene står i tabellen."


conversion : Locale -> String
conversion locale =
    pick locale "Quotations won per month" "Vunne tilbud per måned"


conversionNote : Locale -> String
conversionNote locale =
    pick locale "Percent of the answered quotations, by the month they were made." "Prosent av de besvarte tilbudene, etter måneden de ble laget."


won : Locale -> String
won locale =
    pick locale "Won" "Vunnet"


lost : Locale -> String
lost locale =
    pick locale "Lost value by reason" "Tapt verdi etter årsak"


lostNote : Locale -> String
lostNote locale =
    pick locale "NOK thousands. Press a bar to open the quotations." "Tusen NOK. Trykk på en stolpe for å åpne tilbudene."


lostReason : Locale -> String -> String
lostReason locale reason =
    case reason of
        "price" ->
            pick locale "Price" "Pris"

        "delivery date" ->
            pick locale "Delivery date" "Leveringsdato"

        "chose competitor" ->
            pick locale "Chose a competitor" "Valgte konkurrent"

        "no decision" ->
            pick locale "No decision" "Ingen beslutning"

        "other" ->
            pick locale "Other" "Annet"

        other ->
            other


promised : Locale -> String
promised locale =
    pick locale "Promised" "Lovet"


onTime : Locale -> String
onTime locale =
    pick locale "On time in full" "Komplett og i tide"


late : Locale -> String
late locale =
    pick locale "Late or incomplete" "For sent eller ufullstendig"


share : Locale -> String
share locale =
    pick locale "On time %" "I tide %"


weekly : Locale -> String
weekly locale =
    pick locale "On time in full by week" "Komplett og i tide per uke"


weeklyNote : Locale -> String
weeklyNote locale =
    pick locale "Percent of the orders promised that week." "Prosent av ordrene lovet den uken."


supplier : Locale -> String
supplier locale =
    pick locale "Supplier" "Leverandør"


suppliers : Locale -> String
suppliers locale =
    pick locale "Suppliers by deliveries on time" "Leverandører etter leveranser i tide"


purchases : Locale -> String
purchases locale =
    pick locale "Purchases due" "Innkjøp som skulle komme"


openTotal : Locale -> String
openTotal locale =
    pick locale "Open receivables" "Åpne fordringer"


overdue : Locale -> String
overdue locale =
    pick locale "Overdue" "Forfalt"


invoices : Locale -> String
invoices locale =
    pick locale "Invoices" "Fakturaer"


total : Locale -> String
total locale =
    pick locale "Total" "Sum"


byAge : Locale -> String
byAge locale =
    pick locale "Open receivables by age" "Åpne fordringer etter alder"


nothing : Locale -> String
nothing locale =
    pick locale "Nothing in this period" "Ingenting i denne perioden"


nothingOwed : Locale -> String
nothingOwed locale =
    pick locale "No customer owes anything" "Ingen kunder skylder noe"


sum : Locale -> String
sum locale =
    pick locale "Sum" "Sum"
