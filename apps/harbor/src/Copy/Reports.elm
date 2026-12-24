module Copy.Reports exposing (..)

{-| The words of the dashboard (H22): the tiles, the charts and the names the server's codes have.
-}

import Copy exposing (pick)
import Copy.Report
import Klar.Locale exposing (Locale)


homeIntro : Locale -> String
homeIntro locale =
    pick locale "What needs you now. Every number opens the list it counts." "Det som trenger deg nå. Hvert tall åpner listen det teller."


noDashboard : Locale -> String
noDashboard locale =
    pick locale "The dashboard" "Oversikten"


noOrdersYet : Locale -> String
noOrdersYet locale =
    pick locale "No orders yet" "Ingen ordrer ennå"


noOrdersBody : Locale -> String
noOrdersBody locale =
    pick locale "Orders, deliveries and invoices show here once the first quotation is accepted." "Ordrer, leveringer og fakturaer vises her når det første tilbudet er akseptert."


tile : Locale -> String -> String
tile locale id =
    case id of
        "open-orders" ->
            pick locale "Open orders" "Åpne ordrer"

        "orders-at-risk" ->
            pick locale "Orders at risk" "Ordrer i fare"

        "quotations-waiting" ->
            pick locale "Quotations waiting for me" "Tilbud som venter på meg"

        "on-time" ->
            pick locale "On time in full" "Komplett og i tide"

        "receipts-today" ->
            pick locale "Receipts expected today" "Mottak ventet i dag"

        "picks-today" ->
            pick locale "Picks due today" "Plukk som skal gjøres i dag"

        "short-week" ->
            pick locale "Short-picked this week" "Manko i plukk denne uken"

        "failed-deliveries" ->
            pick locale "Failed deliveries to rebook" "Mislykkede leveringer å booke om"

        "below-reorder" ->
            pick locale "Below reorder point" "Under bestillingspunkt"

        "purchases-late" ->
            pick locale "Purchases late" "Forsinkede innkjøp"

        "purchases-to-ack" ->
            pick locale "Awaiting acknowledgement" "Venter på bekreftelse"

        "shortage-value" ->
            pick locale "Open shortage at cost" "Åpen mangel til kostpris"

        "invoices-to-match" ->
            pick locale "Supplier invoices to match" "Leverandørfakturaer å avstemme"

        "receivables-late" ->
            pick locale "Receivables overdue" "Forfalte kundefordringer"

        "disputes" ->
            pick locale "Disputed invoices" "Bestridte fakturaer"

        "credit-hold" ->
            pick locale "Orders on credit hold" "Ordrer på kredittstopp"

        "unscheduled" ->
            pick locale "Installations to schedule" "Installasjoner å planlegge"

        "bookings-week" ->
            pick locale "Bookings this week" "Bookinger denne uken"

        "utilisation" ->
            pick locale "Team utilisation" "Teamutnyttelse"

        "stock-on-hold" ->
            pick locale "Stock on quality hold" "Lager på kvalitetssperre"

        "orders-on-hold" ->
            pick locale "Orders affected by holds" "Ordrer rammet av sperrer"

        "returns-open" ->
            pick locale "Open returns" "Åpne returer"

        "returns-to-inspect" ->
            pick locale "Returns to inspect" "Returer å kontrollere"

        "approvals" ->
            pick locale "Approvals waiting for me" "Godkjenninger som venter på meg"

        "approvals-all" ->
            pick locale "Approvals waiting" "Godkjenninger som venter"

        "margin-month" ->
            pick locale "Margin this month" "Margin denne måneden"

        "members-active" ->
            pick locale "Active members" "Aktive medlemmer"

        "members-today" ->
            pick locale "Signed in today" "Logget inn i dag"

        "outbox-failed" ->
            pick locale "Failed outbox messages" "Feilede utboksmeldinger"

        "policies-on" ->
            pick locale "Approval policies in use" "Godkjenningsregler i bruk"

        other ->
            other


{-| What a tile that shows an amount or a share says about its count.
-}
tileCaption : Locale -> String -> Int -> String
tileCaption locale id total =
    let
        count one many =
            String.fromInt total
                ++ " "
                ++ (if total == 1 then
                        one

                    else
                        many
                   )
    in
    case id of
        "open-orders" ->
            count (pick locale "order, net value" "ordre, nettoverdi") (pick locale "orders, net value" "ordrer, nettoverdi")

        "on-time" ->
            count (pick locale "order promised in 30 days" "ordre lovet siste 30 dager") (pick locale "orders promised in 30 days" "ordrer lovet siste 30 dager")

        "shortage-value" ->
            count (pick locale "order" "ordre") (pick locale "orders" "ordrer")

        "receivables-late" ->
            count (pick locale "invoice, VAT included" "faktura, inkl. mva.") (pick locale "invoices, VAT included" "fakturaer, inkl. mva.")

        "utilisation" ->
            count (pick locale "booking this week" "booking denne uken") (pick locale "bookings this week" "bookinger denne uken")

        "margin-month" ->
            count (pick locale "order placed" "ordre plassert") (pick locale "orders placed" "ordrer plassert")

        "stock-on-hold" ->
            pick locale "Products per warehouse" "Produkter per lager"

        "below-reorder" ->
            pick locale "Products per warehouse" "Produkter per lager"

        _ ->
            ""


againstLastMonth : Locale -> String
againstLastMonth locale =
    pick locale "against last month" "mot forrige måned"


nothingToMeasure : Locale -> String
nothingToMeasure locale =
    pick locale "Nothing to measure yet" "Ingenting å måle ennå"


chart : Locale -> String -> String
chart locale id =
    case id of
        "intake-shipped" ->
            pick locale "Order intake and shipped value" "Ordreinngang og levert verdi"

        "on-time" ->
            pick locale "On time in full" "Komplett og i tide"

        "late-reasons" ->
            pick locale "Late or incomplete, by reason" "For sent eller ufullstendig, etter årsak"

        "picks-hour" ->
            pick locale "Picks confirmed per hour today" "Bekreftede plukk per time i dag"

        "receipts-day" ->
            pick locale "Receipts per day" "Mottak per dag"

        "supplier-on-time" ->
            pick locale "Supplier deliveries on time" "Leverandørleveranser i tide"

        "purchases-supplier" ->
            pick locale "Purchases by supplier" "Innkjøp per leverandør"

        "receivables-aged" ->
            pick locale "Open receivables by age" "Åpne fordringer etter alder"

        "cash-in" ->
            pick locale "Cash in per week" "Innbetalt per uke"

        "booked-hours" ->
            pick locale "Booked hours per team" "Bookede timer per team"

        "deliveries-planned" ->
            pick locale "Deliveries planned per day" "Planlagte leveringer per dag"

        "returns-cause" ->
            pick locale "Returns by cause" "Returer etter årsak"

        "holds-week" ->
            pick locale "Quality holds per week" "Kvalitetssperrer per uke"

        "sign-ins" ->
            pick locale "Sign-ins per day" "Innlogginger per dag"

        "changes-day" ->
            pick locale "Changes per day" "Endringer per dag"

        other ->
            other


chartNote : Locale -> String -> Int -> String
chartNote locale id total =
    let
        clickable =
            pick locale " Press a bar to open its list." " Trykk på en stolpe for å åpne listen."
    in
    case id of
        "intake-shipped" ->
            pick locale "Net in NOK thousands, 26 weeks." "Netto i tusen NOK, 26 uker."

        "on-time" ->
            pick locale "Share of the orders promised in the last 30 days." "Andel av ordrene lovet de siste 30 dagene."

        "late-reasons" ->
            pick locale "Orders promised in the last 90 days." "Ordrer lovet de siste 90 dagene." ++ clickable

        "picks-hour" ->
            pick locale (String.fromInt total ++ " still to pick today.") (String.fromInt total ++ " gjenstår å plukke i dag.")

        "receipts-day" ->
            pick locale "Last 14 days." "Siste 14 dager."

        "supplier-on-time" ->
            pick locale "Percent received complete by the promised day, 13 weeks." "Prosent mottatt komplett innen lovet dag, 13 uker."

        "purchases-supplier" ->
            pick locale "The largest eight in 90 days, net in NOK thousands." "De åtte største på 90 dager, netto i tusen NOK." ++ clickable

        "receivables-aged" ->
            pick locale "The largest eight customers, NOK thousands with VAT." "De åtte største kundene, tusen NOK inkl. mva." ++ clickable

        "cash-in" ->
            pick locale "NOK thousands, 12 weeks." "Tusen NOK, 12 uker."

        "booked-hours" ->
            pick locale "This week, of the working hours." "Denne uken, av arbeidstiden."

        "deliveries-planned" ->
            pick locale "The next 14 days." "De neste 14 dagene."

        "returns-cause" ->
            pick locale "Last 90 days." "Siste 90 dager." ++ clickable

        "holds-week" ->
            pick locale "12 weeks." "12 uker."

        _ ->
            pick locale "Last 14 days." "Siste 14 dager."


emptyChart : Locale -> String
emptyChart locale =
    pick locale "Nothing in this period" "Ingenting i denne perioden"


series : Locale -> String -> String
series locale id =
    case id of
        "intake" ->
            pick locale "Order intake" "Ordreinngang"

        "shipped" ->
            pick locale "Shipped" "Levert"

        "on-time" ->
            pick locale "On time" "I tide"

        "orders" ->
            pick locale "Orders" "Ordrer"

        "picks" ->
            pick locale "Picks" "Plukk"

        "receipts" ->
            pick locale "Receipts" "Mottak"

        "purchases" ->
            pick locale "Purchases" "Innkjøp"

        "notDue" ->
            pick locale "Not due" "Ikke forfalt"

        "d30" ->
            pick locale "1-30 days" "1-30 dager"

        "d60" ->
            pick locale "31-60 days" "31-60 dager"

        "d90" ->
            pick locale "61-90 days" "61-90 dager"

        "over90" ->
            pick locale "Over 90 days" "Over 90 dager"

        "cash" ->
            pick locale "Cash in" "Innbetalt"

        "booked" ->
            pick locale "Booked" "Booket"

        "free" ->
            pick locale "Free" "Ledig"

        "deliveries" ->
            pick locale "Deliveries" "Leveringer"

        "returns" ->
            pick locale "Returns" "Returer"

        "opened" ->
            pick locale "Opened" "Åpnet"

        "released" ->
            pick locale "Released" "Frigitt"

        "sign-ins" ->
            pick locale "Sign-ins" "Innlogginger"

        "people" ->
            pick locale "People" "Personer"

        "system" ->
            pick locale "System" "Systemet"

        other ->
            other


{-| The name of a point that is a code: why an order was late, or why goods came back.
-}
code : Locale -> String -> String
code locale id =
    case id of
        "delay" ->
            pick locale "Supplier delay" "Leverandørforsinkelse"

        "shortage" ->
            pick locale "Shortage" "Mangel"

        "hold" ->
            pick locale "Quality hold" "Kvalitetssperre"

        "credit" ->
            pick locale "Credit hold" "Kredittstopp"

        "failed" ->
            pick locale "Failed delivery" "Mislykket levering"

        "transport" ->
            pick locale "Transport" "Transport"

        "open" ->
            pick locale "Not delivered yet" "Ikke levert ennå"

        "any" ->
            pick locale "Any reason" "Alle årsaker"

        "damaged" ->
            pick locale "Damaged" "Skadet"

        "wrong-item" ->
            pick locale "Wrong item" "Feil vare"

        "defect" ->
            pick locale "Defect" "Defekt"

        "not-needed" ->
            pick locale "Not needed" "Ikke behov"

        "other" ->
            pick locale "Other" "Annet"

        other ->
            other


good : Locale -> String
good locale =
    pick locale "On target" "På målet"


close : Locale -> String
close locale =
    pick locale "Close to target" "Nær målet"


below : Locale -> String
below locale =
    pick locale "Below target" "Under målet"



-- The filter a link set on a list


narrowedTo : Locale -> String -> String
narrowedTo locale what =
    pick locale "Showing only: " "Viser bare: " ++ what


showAll : Locale -> String
showAll locale =
    pick locale "Show all" "Vis alle"


{-| The words of a parameter that has no control of its own on the list.
-}
narrow : Locale -> String -> ( String, String ) -> String
narrow locale kind ( name, value ) =
    case ( name, kind, value ) of
        ( "reason", _, _ ) ->
            pick locale "late or incomplete: " "for sent eller ufullstendig: " ++ String.toLower (code locale value)

        ( "cause", _, _ ) ->
            pick locale "cause: " "årsak: " ++ String.toLower (code locale value)

        ( "from", _, _ ) ->
            pick locale "from " "fra " ++ value

        ( "to", _, _ ) ->
            pick locale "to " "til " ++ value

        ( "createdFrom", _, _ ) ->
            pick locale "made from " "laget fra " ++ value

        ( "createdTo", _, _ ) ->
            pick locale "made to " "laget til " ++ value

        ( "lostReason", _, _ ) ->
            pick locale "lost: " "tapt: " ++ String.toLower (Copy.Report.lostReason locale value)

        ( "held", _, _ ) ->
            pick locale "on quality hold" "på kvalitetssperre"

        ( "customer", _, _ ) ->
            pick locale "one customer" "én kunde"

        ( "supplier", _, _ ) ->
            pick locale "one supplier" "én leverandør"

        ( "overdue", _, _ ) ->
            pick locale "overdue" "forfalt"

        ( "quick", _, "open" ) ->
            if kind == "returns" then
                pick locale "not resolved" "ikke avsluttet"

            else if kind == "invoices" then
                pick locale "not paid in full" "ikke fullt betalt"

            else
                pick locale "open orders" "åpne ordrer"

        ( "quick", "purchases", "promised" ) ->
            pick locale "ordered from the supplier" "bestilt hos leverandøren"

        ( "quick", _, "placed" ) ->
            pick locale "placed orders" "plasserte ordrer"

        ( "quick", _, "hold" ) ->
            pick locale "quality hold" "kvalitetssperre"

        ( "quick", _, "promised" ) ->
            pick locale "the promised day has passed" "lovet dag er passert"

        ( "quick", _, "this-month" ) ->
            pick locale "placed this month" "plassert denne måneden"

        ( "quick", _, "waiting" ) ->
            pick locale "waiting for me" "venter på meg"

        ( "quick", "purchases", "today" ) ->
            pick locale "expected today" "ventet i dag"

        ( "quick", _, "today" ) ->
            pick locale "signed in today" "logget inn i dag"

        ( "quick", _, "late" ) ->
            pick locale "late" "forsinket"

        ( "quick", _, "pick-today" ) ->
            pick locale "to pick today" "skal plukkes i dag"

        ( "quick", _, "short-week" ) ->
            pick locale "short-picked this week" "manko i plukk denne uken"

        ( "quick", _, "failed" ) ->
            pick locale "failed, to rebook" "mislykket, skal bookes om"

        ( "quick", _, "unscheduled" ) ->
            pick locale "not scheduled" "ikke planlagt"

        ( "quick", _, "week" ) ->
            pick locale "this week" "denne uken"

        ( "status", _, "received" ) ->
            pick locale "received, to inspect" "mottatt, skal kontrolleres"

        ( "status", _, "active" ) ->
            pick locale "active" "aktive"

        ( "status", _, "failed" ) ->
            pick locale "failed" "feilet"

        _ ->
            value



-- Why an order is at risk


why : Locale -> String
why locale =
    pick locale "Why" "Hvorfor"


shortBy : Locale -> Int -> String -> String
shortBy locale units by =
    pick locale "short " "mangler " ++ String.fromInt units ++ pick locale " by " " til " ++ by


isLate : Locale -> String
isLate locale =
    pick locale "late" "forsinket"
