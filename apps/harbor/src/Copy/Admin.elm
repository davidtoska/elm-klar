module Copy.Admin exposing (..)

{-| The words of People, Roles and permissions and the Audit log (H25).
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


{-| Fill in the name of a person: "Deactivate Kari Nordmann?"
-}
deactivatePerson : Locale -> String -> String
deactivatePerson locale who =
    pick locale ("Deactivate " ++ who ++ "?") ("Deaktivere " ++ who ++ "?")


reactivatePerson : Locale -> String -> String
reactivatePerson locale who =
    pick locale ("Reactivate " ++ who ++ "?") ("Aktivere " ++ who ++ " igjen?")


roleName : Locale -> String -> String
roleName locale value =
    case value of
        "sales" ->
            pick locale "Sales" "Salg"

        "commercial" ->
            pick locale "Commercial manager" "Kommersiell leder"

        "procurement" ->
            pick locale "Procurement" "Innkjøp"

        "warehouse" ->
            pick locale "Warehouse" "Lager"

        "planner" ->
            pick locale "Delivery planner" "Leveringsplanlegger"

        "quality" ->
            pick locale "Quality" "Kvalitet"

        "finance" ->
            pick locale "Finance" "Økonomi"

        "manager" ->
            pick locale "Operations manager" "Driftsleder"

        "auditor" ->
            pick locale "Auditor" "Revisor"

        "admin" ->
            pick locale "Administrator" "Administrator"

        "customer" ->
            pick locale "Customer contact" "Kundekontakt"

        "supplier" ->
            pick locale "Supplier contact" "Leverandørkontakt"

        _ ->
            value


originName : Locale -> String -> String
originName locale value =
    case value of
        "human" ->
            pick locale "A person" "En person"

        "system" ->
            pick locale "The system" "Systemet"

        _ ->
            value


{-| The name of a changed field: the ones people meet, and else its own word.
-}
fieldName : Locale -> String -> String
fieldName locale path =
    case String.split "." path of
        [ only ] ->
            oneField locale only

        parts ->
            String.join " · " (List.map (oneField locale) parts)


{-| "reviewDueAt" as "review due at", for a field without a name of its own.
-}
inWords : String -> String
inWords word =
    String.toList word
        |> List.concatMap
            (\c ->
                if Char.isUpper c then
                    [ ' ', Char.toLower c ]

                else
                    [ c ]
            )
        |> String.fromList


oneField : Locale -> String -> String
oneField locale word =
    case word of
        "status" ->
            state locale

        "role" ->
            role locale

        "email" ->
            email locale

        "scope" ->
            scope locale

        "approvalLimit" ->
            limit locale

        "warehouses" ->
            warehouses locale

        "title" ->
            pick locale "Title" "Tittel"

        "lines" ->
            pick locale "Lines" "Linjer"

        "sites" ->
            pick locale "Sites" "Leveringssteder"

        "contact" ->
            pick locale "Contact" "Kontakt"

        "access" ->
            pick locale "Access" "Adkomst"

        "address" ->
            pick locale "Address" "Adresse"

        "owner" ->
            pick locale "Owner" "Ansvarlig"

        "date" ->
            pick locale "Date" "Dato"

        "quantity" ->
            pick locale "Quantity" "Antall"

        "price" ->
            pick locale "Price" "Pris"

        "creditLimit" ->
            pick locale "Credit limit" "Kredittgrense"

        "hold" ->
            pick locale "Hold" "Sperre"

        "holdReason" ->
            pick locale "Reason for the hold" "Årsak til sperren"

        "notes" ->
            pick locale "Notes" "Notater"

        "amount" ->
            pick locale "Amount" "Beløp"

        "total" ->
            pick locale "Total" "Sum"

        "approval" ->
            pick locale "Approval" "Godkjenning"

        "reason" ->
            pick locale "Reason" "Begrunnelse"

        "reviewReason" ->
            pick locale "Reason it came back" "Hvorfor den kom tilbake"

        "returnedBy" ->
            pick locale "Returned by" "Returnert av"

        "returnedAt" ->
            pick locale "Returned at" "Returnert"

        "due" ->
            pick locale "Delivery day" "Leveringsdag"

        "requested" ->
            pick locale "Requested day" "Ønsket dag"

        "requestedDate" ->
            pick locale "Requested day" "Ønsket dag"

        "proposedDate" ->
            pick locale "New delivery day" "Ny leveringsdag"

        "revisedDue" ->
            pick locale "New delivery day" "Ny leveringsdag"

        "lateQuantity" ->
            pick locale "Units with a new day" "Enheter med ny dag"

        "validUntil" ->
            pick locale "Valid until" "Gyldig til"

        "currency" ->
            pick locale "Currency" "Valuta"

        "customer" ->
            pick locale "Customer" "Kunde"

        "supplier" ->
            pick locale "Supplier" "Leverandør"

        "product" ->
            pick locale "Product" "Produkt"

        "warehouse" ->
            pick locale "Warehouse" "Lager"

        "invoice" ->
            pick locale "Invoice" "Faktura"

        "order" ->
            pick locale "Order" "Ordre"

        "purchase" ->
            pick locale "Purchase" "Innkjøp"

        "quotation" ->
            pick locale "Quotation" "Tilbud"

        "request" ->
            pick locale "Request" "Forespørsel"

        "batch" ->
            pick locale "Batch" "Parti"

        "received" ->
            pick locale "Received" "Mottatt"

        "reserved" ->
            pick locale "Reserved" "Reservert"

        "delivered" ->
            pick locale "Delivered" "Levert"

        "picked" ->
            pick locale "Picked" "Plukket"

        "picks" ->
            pick locale "Picked by batch" "Plukket per parti"

        "damaged" ->
            pick locale "Damaged" "Skadet"

        "cost" ->
            pick locale "Cost" "Kostpris"

        "discount" ->
            pick locale "Discount" "Rabatt"

        "discountBp" ->
            pick locale "Discount" "Rabatt"

        "paid" ->
            pick locale "Paid" "Betalt"

        "net" ->
            pick locale "Net" "Netto"

        "gross" ->
            pick locale "Gross" "Brutto"

        "vatTotal" ->
            pick locale "VAT" "Mva."

        "shipping" ->
            pick locale "Freight" "Frakt"

        "exception" ->
            pick locale "Exception" "Avvik"

        "financial" ->
            pick locale "Financial" "Økonomi"

        "requestedBy" ->
            pick locale "Requested by" "Bedt om av"

        "submittedBy" ->
            pick locale "Sent for review by" "Sendt til kontroll av"

        "approvedBy" ->
            pick locale "Approved by" "Godkjent av"

        "approvedAt" ->
            pick locale "Approved at" "Godkjent"

        "accountManager" ->
            pick locale "Account manager" "Kundeansvarlig"

        "severity" ->
            pick locale "Severity" "Alvorlighet"

        "resource" ->
            pick locale "Team" "Lag"

        "start" ->
            pick locale "Start" "Start"

        "end" ->
            pick locale "End" "Slutt"

        "evidence" ->
            pick locale "Evidence" "Dokumentasjon"

        "name" ->
            pick locale "Name" "Navn"

        "phone" ->
            pick locale "Phone" "Telefon"

        "segment" ->
            pick locale "Segment" "Segment"

        "terms" ->
            pick locale "Payment terms" "Betalingsbetingelser"

        "bin" ->
            pick locale "Bin" "Plass"

        "disposition" ->
            pick locale "Decision on the goods" "Avgjørelse om varene"

        "decision" ->
            pick locale "Decision" "Avgjørelse"

        "issued" ->
            pick locale "Issued" "Utstedt"

        "note" ->
            pick locale "Note" "Merknad"

        "mentions" ->
            pick locale "Mentioned" "Nevnt"

        "target" ->
            pick locale "Applies to" "Gjelder"

        "enabled" ->
            pick locale "In use" "I bruk"

        "description" ->
            pick locale "Description" "Beskrivelse"

        "line" ->
            pick locale "Line" "Linje"

        "progress" ->
            pick locale "Progress" "Framdrift"

        "dependencies" ->
            pick locale "Depends on" "Avhenger av"

        "files" ->
            pick locale "Files" "Filer"

        _ ->
            inWords word


people : Locale -> String
people locale =
    pick locale "People" "Personer"


peopleIntro : Locale -> String
peopleIntro locale =
    pick locale "Who has access, in which role, and what they may approve." "Hvem som har tilgang, i hvilken rolle, og hva de kan godkjenne."


matrix : Locale -> String
matrix locale =
    pick locale "Roles and permissions" "Roller og rettigheter"


matrixIntro : Locale -> String
matrixIntro locale =
    pick locale "What each role may do. The server checks every request against this table." "Hva hver rolle kan gjøre. Serveren sjekker hver forespørsel mot denne tabellen."


{-| Why no role can be changed here.
-}
matrixLocked : Locale -> String
matrixLocked locale =
    pick locale "Roles are defined by the application." "Rollene er definert av applikasjonen."


areas : Locale -> String
areas locale =
    pick locale "Areas" "Områder"


add : Locale -> String
add locale =
    pick locale "Add person" "Legg til person"


name : Locale -> String
name locale =
    pick locale "Name" "Navn"


email : Locale -> String
email locale =
    pick locale "Email" "E-post"


role : Locale -> String
role locale =
    pick locale "Role" "Rolle"


scope : Locale -> String
scope locale =
    pick locale "Works for" "Jobber for"


limit : Locale -> String
limit locale =
    pick locale "Approval limit" "Godkjenningsgrense"


state : Locale -> String
state locale =
    pick locale "State" "Status"


lastSeen : Locale -> String
lastSeen locale =
    pick locale "Last sign-in" "Siste innlogging"


never : Locale -> String
never locale =
    pick locale "Never" "Aldri"


warehouses : Locale -> String
warehouses locale =
    pick locale "Warehouses" "Lagre"


allWarehouses : Locale -> String
allWarehouses locale =
    pick locale "All warehouses" "Alle lagre"


active : Locale -> String
active locale =
    pick locale "Active" "Aktiv"


inactive : Locale -> String
inactive locale =
    pick locale "Deactivated" "Deaktivert"


everyone : Locale -> String
everyone locale =
    pick locale "Everyone" "Alle"


allRoles : Locale -> String
allRoles locale =
    pick locale "All roles" "Alle roller"


noLimit : Locale -> String
noLimit locale =
    pick locale "No limit" "Ingen grense"


noApprovals : Locale -> String
noApprovals locale =
    pick locale "May not approve" "Kan ikke godkjenne"


searchPeople : Locale -> String
searchPeople locale =
    pick locale "Name or email" "Navn eller e-post"


noPeople : Locale -> String
noPeople locale =
    pick locale "No people match" "Ingen personer passer"


clearFilters : Locale -> String
clearFilters locale =
    pick locale "Clear filters" "Nullstill filtrene"


changeRole : Locale -> String
changeRole locale =
    pick locale "Change role" "Endre rolle"


changeLimit : Locale -> String
changeLimit locale =
    pick locale "Change approval limit" "Endre godkjenningsgrense"


changeWarehouses : Locale -> String
changeWarehouses locale =
    pick locale "Choose warehouses" "Velg lagre"


deactivate : Locale -> String
deactivate locale =
    pick locale "Deactivate" "Deaktiver"


reactivate : Locale -> String
reactivate locale =
    pick locale "Reactivate" "Aktiver igjen"


history : Locale -> String
history locale =
    pick locale "History" "Historikk"


password : Locale -> String
password locale =
    pick locale "First password" "Første passord"


passwordHint : Locale -> String
passwordHint locale =
    pick locale "At least 12 characters. Give it to the person yourself: no email is sent." "Minst 12 tegn. Gi det til personen selv: det sendes ingen e-post."


customer : Locale -> String
customer locale =
    pick locale "Customer" "Kunde"


supplier : Locale -> String
supplier locale =
    pick locale "Supplier" "Leverandør"


unlimited : Locale -> String
unlimited locale =
    pick locale "May approve any amount" "Kan godkjenne alle beløp"


amount : Locale -> String
amount locale =
    pick locale "Largest total to approve" "Største sum å godkjenne"


amountHint : Locale -> String
amountHint locale =
    pick locale "0 means that the person may not approve." "0 betyr at personen ikke kan godkjenne."


reason : Locale -> String
reason locale =
    pick locale "Reason" "Årsak"


reasonHint : Locale -> String
reasonHint locale =
    pick locale "Kept in the audit log." "Lagres i revisjonsloggen."


save : Locale -> String
save locale =
    pick locale "Save" "Lagre"


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"


saved : Locale -> String
saved locale =
    pick locale "Saved" "Lagret"


roleNote : Locale -> String
roleNote locale =
    pick locale "A new role applies to the next request. A new approver starts without a limit to approve within: set it afterwards. Chosen warehouses are cleared." "En ny rolle gjelder fra neste forespørsel. En ny godkjenner starter uten en grense å godkjenne innenfor: sett den etterpå. Valgte lagre nullstilles."


warehousesNote : Locale -> String
warehousesNote locale =
    pick locale "Where the person may post stock. Choose none for all warehouses." "Hvor personen kan føre lager. Velg ingen for alle lagre."


deactivateNote : Locale -> String
deactivateNote locale =
    pick locale "The person is signed out everywhere at once and cannot sign in again. History and records are kept." "Personen logges ut overalt med en gang og kan ikke logge inn igjen. Historikk og poster beholdes."


reactivateNote : Locale -> String
reactivateNote locale =
    pick locale "The person gets the same role back and must sign in again." "Personen får tilbake den samme rollen og må logge inn på nytt."


ownRow : Locale -> String
ownRow locale =
    pick locale "This is you: another administrator must change your access." "Dette er deg: en annen administrator må endre tilgangen din."


auditIntro : Locale -> String
auditIntro locale =
    pick locale "Who did what, when, and what changed." "Hvem som gjorde hva, når, og hva som ble endret."


time : Locale -> String
time locale =
    pick locale "Time" "Tidspunkt"


person : Locale -> String
person locale =
    pick locale "Person" "Person"


action : Locale -> String
action locale =
    pick locale "Action" "Handling"


kind : Locale -> String
kind locale =
    pick locale "Type" "Type"


record : Locale -> String
record locale =
    pick locale "Record" "Post"


summary : Locale -> String
summary locale =
    pick locale "Summary" "Sammendrag"


origin : Locale -> String
origin locale =
    pick locale "Origin" "Opphav"


anyone : Locale -> String
anyone locale =
    pick locale "Anyone" "Alle"


anyAction : Locale -> String
anyAction locale =
    pick locale "Any action" "Alle handlinger"


anyKind : Locale -> String
anyKind locale =
    pick locale "Any type" "Alle typer"


anyOrigin : Locale -> String
anyOrigin locale =
    pick locale "Any origin" "Alle opphav"


period : Locale -> String
period locale =
    pick locale "Period" "Periode"


searchAudit : Locale -> String
searchAudit locale =
    pick locale "Number, person or summary" "Nummer, person eller sammendrag"


noEntries : Locale -> String
noEntries locale =
    pick locale "No entries match" "Ingen hendelser passer"


exportCsv : Locale -> String
exportCsv locale =
    pick locale "Export CSV" "Eksporter CSV"


changes : Locale -> String
changes locale =
    pick locale "What changed" "Hva som ble endret"


noChanges : Locale -> String
noChanges locale =
    pick locale "This entry changed no fields." "Denne hendelsen endret ingen felter."


hiddenChanges : Locale -> String
hiddenChanges locale =
    pick locale "Your role may not read this type of record, so the changed values are left out." "Rollen din kan ikke lese denne typen post, så de endrede verdiene er utelatt."


openRecord : Locale -> String
openRecord locale =
    pick locale "Open the record" "Åpne posten"


actorLabel : Locale -> String
actorLabel locale =
    pick locale "Done by" "Utført av"


revision : Locale -> String
revision locale =
    pick locale "Revision" "Revisjon"


{-| The rule of a new password.
-}
passwordProblem : Locale -> String
passwordProblem locale =
    pick locale "Use at least 12 characters" "Bruk minst 12 tegn"
