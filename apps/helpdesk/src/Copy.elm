module Copy exposing (..)

{-| Every text of the application, in English and Norwegian. A text is a function of
the locale, so a missing translation is a compile error, not an empty label.
-}

import Klar.Locale as Locale exposing (Locale)


appName : String
appName =
    "Helpdesk"


p : Locale -> String -> String -> String
p locale nb en =
    Locale.pick locale { nb = nb, en = en }



-- Navigation and pages


dashboardTitle : Locale -> String
dashboardTitle l =
    p l "Oversikt" "Dashboard"


dashboardWord : Locale -> String
dashboardWord =
    dashboardTitle


ticketsTitle : Locale -> String
ticketsTitle l =
    p l "Saker" "Tickets"


settingsTitle : Locale -> String
settingsTitle l =
    p l "Innstillinger" "Settings"


searchTickets : Locale -> String
searchTickets l =
    p l "Søk i saker og kunder" "Search tickets and customers"


welcome : Locale -> String -> String
welcome l name =
    p l ("Hei, " ++ name) ("Hello, " ++ name)


notBuilt : Locale -> String
notBuilt l =
    p l "Kommer i neste runde" "Planned for the next slice"


notBuiltBody : Locale -> String
notBuiltBody l =
    p l "Denne skjermen er beskrevet i SPEC.md, men er ikke bygget ennå." "This screen is described in SPEC.md but is not built yet."


planned : Locale -> String
planned l =
    p l "Planlagt" "Planned"


back : Locale -> String
back l =
    p l "Tilbake til sakene" "Back to tickets"


retry : Locale -> String
retry l =
    p l "Prøv igjen" "Try again"


tryAgainLater : Locale -> String
tryAgainLater l =
    p l "Prøv igjen om litt." "Try again in a moment."


close : Locale -> String
close l =
    p l "Lukk" "Close"



-- Dashboard


openTickets : Locale -> String
openTickets l =
    p l "Åpne saker" "Open tickets"


breachedTickets : Locale -> String
breachedTickets l =
    p l "Brutt SLA" "SLA breached"


atRiskTickets : Locale -> String
atRiskTickets l =
    p l "SLA i faresonen" "SLA at risk"


unassignedTickets : Locale -> String
unassignedTickets l =
    p l "Uten ansvarlig" "Unassigned"


queuesTitle : Locale -> String
queuesTitle l =
    p l "Køer" "Queues"


firstResponseRate : Locale -> String
firstResponseRate l =
    p l "Første svar i tide" "First response on time"


resolutionRate : Locale -> String
resolutionRate l =
    p l "Løsning i tide" "Resolved on time"


csat : Locale -> String
csat l =
    p l "Kundetilfredshet" "Customer satisfaction"


created : Locale -> String
created l =
    p l "Opprettet" "Created"


solved : Locale -> String
solved l =
    p l "Løst" "Solved"



-- Ticket list


filterStatus : Locale -> String
filterStatus l =
    p l "Status" "Status"


filterPriority : Locale -> String
filterPriority l =
    p l "Prioritet" "Priority"


filterSla : Locale -> String
filterSla l =
    p l "SLA" "SLA"


filterQueue : Locale -> String
filterQueue l =
    p l "Kø" "Queue"


filterAssignee : Locale -> String
filterAssignee l =
    p l "Ansvarlig" "Assignee"


mine : Locale -> String
mine l =
    p l "Meg" "Me"


none : Locale -> String
none l =
    p l "Ingen" "None"


unassigned : Locale -> String
unassigned l =
    p l "Uten ansvarlig" "Unassigned"


ticketList : Locale -> String
ticketList l =
    p l "Saksliste" "Ticket list"


loadingTickets : Locale -> String
loadingTickets l =
    p l "Laster saker" "Loading tickets"


statusName : Locale -> String -> String
statusName l status =
    case status of
        "new" ->
            p l "Ny" "New"

        "open" ->
            p l "Åpen" "Open"

        "pending" ->
            p l "Venter på kunde" "Pending"

        "solved" ->
            p l "Løst" "Solved"

        "closed" ->
            p l "Lukket" "Closed"

        other ->
            other


priorityName : Locale -> String -> String
priorityName l value =
    case value of
        "low" ->
            p l "Lav" "Low"

        "normal" ->
            p l "Normal" "Normal"

        "high" ->
            p l "Høy" "High"

        "urgent" ->
            p l "Haster" "Urgent"

        other ->
            other


slaName : Locale -> String -> String
slaName l value =
    case value of
        "ok" ->
            p l "I rute" "On track"

        "atRisk" ->
            p l "I faresonen" "At risk"

        "breached" ->
            p l "Brutt" "Breached"

        "paused" ->
            p l "Pauset: venter på kunden" "Paused: waiting on customer"

        "met" ->
            p l "Overholdt" "Met"

        "missed" ->
            p l "Ikke overholdt" "Missed"

        other ->
            other


priority : Locale -> String
priority l =
    p l "Prioritet" "Priority"


queue : Locale -> String
queue l =
    p l "Kø" "Queue"


customer : Locale -> String
customer l =
    p l "Kunde" "Customer"


org : Locale -> String
org l =
    p l "Organisasjon" "Organisation"


channel : Locale -> String
channel l =
    p l "Kanal" "Channel"


firstResponse : Locale -> String
firstResponse l =
    p l "Første svar" "First response"


resolution : Locale -> String
resolution l =
    p l "Løsning" "Resolution"


createdAt : Locale -> String
createdAt l =
    p l "Opprettet" "Created"


updatedAt : Locale -> String
updatedAt l =
    p l "Oppdatert" "Updated"


phone : Locale -> String
phone l =
    p l "Telefon" "Phone"



-- Ticket detail


loadingTicket : Locale -> String
loadingTicket l =
    p l "Laster sak" "Loading ticket"


thread : Locale -> String
thread l =
    p l "Samtale" "Conversation"


details : Locale -> String
details l =
    p l "Detaljer" "Details"


tags : Locale -> String
tags l =
    p l "Etiketter" "Tags"


related : Locale -> String
related l =
    p l "Andre saker fra kunden" "Other tickets from this customer"


noRelated : Locale -> String
noRelated l =
    p l "Ingen andre saker." "No other tickets."


customerTickets : Locale -> Int -> Int -> String
customerTickets l total open =
    p l (String.fromInt total ++ " saker, " ++ String.fromInt open ++ " åpne") (String.fromInt total ++ " tickets, " ++ String.fromInt open ++ " open")


history : Locale -> String
history l =
    p l "Historikk" "History"


noMessages : Locale -> String
noMessages l =
    p l "Ingen meldinger." "No messages."


internalNote : Locale -> String
internalNote l =
    p l "Internt notat" "Internal note"


addNote : Locale -> String
addNote l =
    p l "Internt notat (synlig kun for ansatte)" "Internal note (staff only)"


reply : Locale -> String
reply l =
    p l "Svar" "Reply"


replyLabel : Locale -> String
replyLabel l =
    p l "Melding (Markdown støttes)" "Message (Markdown is supported)"


replyPlaceholder : Locale -> String
replyPlaceholder l =
    p l "Skriv et svar til kunden ..." "Write a reply to the customer ..."


replyHint : Locale -> String
replyHint l =
    p l "Ctrl+Enter sender." "Ctrl+Enter sends."


send : Locale -> String
send l =
    p l "Send" "Send"


sending : Locale -> String
sending l =
    p l "Sender ..." "Sending ..."


assignToMe : Locale -> String
assignToMe l =
    p l "Ta saken" "Assign to me"


solve : Locale -> String
solve l =
    p l "Merk som løst" "Mark as solved"


reopen : Locale -> String
reopen l =
    p l "Åpne igjen" "Reopen"


macroMenu : Locale -> String
macroMenu l =
    p l "Makroer" "Macros"


conflict : Locale -> String
conflict l =
    p l "Noen andre endret saken. Siste versjon er hentet." "Someone else changed the ticket. The latest version is loaded."



-- Settings


language : Locale -> String
language l =
    p l "Språk" "Language"


theme : Locale -> String
theme l =
    p l "Utseende" "Appearance"


density : Locale -> String
density l =
    p l "Tetthet" "Density"


compact : Locale -> String
compact l =
    p l "Kompakt" "Compact"


normalDensity : Locale -> String
normalDensity l =
    p l "Normal" "Normal"


comfortable : Locale -> String
comfortable l =
    p l "Romslig" "Comfortable"


light : Locale -> String
light l =
    p l "Lyst" "Light"


dark : Locale -> String
dark l =
    p l "Mørkt" "Dark"


darkMode : Locale -> String
darkMode =
    dark


system : Locale -> String
system l =
    p l "Som systemet" "Match system"


themeSystem : Locale -> String
themeSystem =
    system


saveSettings : Locale -> String
saveSettings l =
    p l "Lagre innstillinger" "Save settings"


settingsSaved : Locale -> String
settingsSaved l =
    p l "Innstillingene er lagret." "Settings saved."



-- Customers and organisations


subject : Locale -> String
subject l =
    p l "Emne" "Subject"


newTicketAction : Locale -> String
newTicketAction l =
    p l "Ny sak" "New ticket"



-- Ticket edit form and CSAT


editTicket : Locale -> String
editTicket l =
    p l "Rediger sak" "Edit ticket"


saveChanges : Locale -> String
saveChanges l =
    p l "Lagre endringer" "Save changes"


saving : Locale -> String
saving l =
    p l "Lagrer ..." "Saving ..."


ticketSaved : Locale -> String
ticketSaved l =
    p l "Saken er lagret." "Ticket saved."


conflictKept : Locale -> String
conflictKept l =
    p l "Noen andre endret saken. Siste versjon er lastet; dine endringer står i skjemaet. Se over og lagre på nytt." "Someone else changed the ticket. The latest version is loaded; your edits are still in the form. Review them and save again."


assigneeLabel : Locale -> String
assigneeLabel l =
    p l "Tildelt" "Assignee"


statusLabel : Locale -> String
statusLabel l =
    p l "Status" "Status"


loadingChoices : Locale -> String
loadingChoices l =
    p l "Laster valg ..." "Loading choices ..."


loadingFailed : Locale -> String
loadingFailed l =
    p l "Kunne ikke laste valgene." "Could not load the choices."


csatTitle : Locale -> String
csatTitle l =
    p l "Kundetilfredshet" "Customer satisfaction"


csatScore : Locale -> String
csatScore l =
    p l "Vurdering (1 til 5)" "Score (1 to 5)"


csatComment : Locale -> String
csatComment l =
    p l "Kommentar" "Comment"


csatSend : Locale -> String
csatSend l =
    p l "Registrer vurdering" "Record rating"


csatSaved : Locale -> String
csatSaved l =
    p l "Vurderingen er registrert." "Rating recorded."


csatGiven : Locale -> Int -> String
csatGiven l score =
    p l ("Vurdering: " ++ String.fromInt score ++ " av 5") ("Rating: " ++ String.fromInt score ++ " of 5")


csatWhenSolved : Locale -> String
csatWhenSolved l =
    p l "Saken kan vurderes når den er løst." "The ticket can be rated once it is solved."
