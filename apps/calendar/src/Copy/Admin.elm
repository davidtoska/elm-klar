module Copy.Admin exposing (access, accessHelp, action, actions, add, auditSubtitle, auditTitle, cancelMeetings, cancelMeetingsHelp, change, changeTitle, changed, changedElsewhere, chooseHow, created, csvLink, deactivate, deactivateTitle, deactivated, details, emailHelp, entities, entity, field, filters, held, heldNone, how, listLabel, managerEmail, masked, newPerson, noAudit, noAuditMatch, noChanges, noManager, note, period, permission, reactivate, reactivated, record, save, searchAudit, showSaved, summary, time, transfer, transferHelp, usersSubtitle, usersTitle, value, what, who)

{-| The texts of the audit log and of users and roles, in English and Norwegian (N13b).
-}

import Copy.People
import Copy.RoomRecords
import Copy.Rooms
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    Locale.pick l { en = en, nb = nb }



-- THE AUDIT LOG


auditTitle : Locale -> String
auditTitle l =
    t l "Audit log" "Revisjonslogg"


auditSubtitle : Locale -> String
auditSubtitle l =
    t l "Who changed what, and when" "Hvem endret hva, og når"


time : Locale -> String
time l =
    t l "Time" "Tidspunkt"


who : Locale -> String
who l =
    t l "Who" "Hvem"


what : Locale -> String
what l =
    t l "Action" "Handling"


record : Locale -> String
record l =
    t l "Record" "Post"


summary : Locale -> String
summary l =
    t l "Summary" "Sammendrag"


period : Locale -> String
period l =
    t l "Period" "Periode"


filters : Locale -> String
filters l =
    t l "Filter the log" "Filtrer loggen"


searchAudit : Locale -> String
searchAudit l =
    t l "Search a name or an address" "Søk på navn eller adresse"


noAudit : Locale -> String
noAudit l =
    t l "Nothing has been changed yet" "Ingenting er endret ennå"


noAuditMatch : Locale -> String
noAuditMatch l =
    t l "No changes match" "Ingen endringer passer"


details : Locale -> String
details l =
    t l "Change" "Endring"


masked : Locale -> String
masked l =
    t l "You may not open this event, so what it is called and what was changed are not shown." "Du kan ikke åpne denne hendelsen, så navnet og det som ble endret, vises ikke."


noChanges : Locale -> String
noChanges l =
    t l "No single fields were recorded for this change." "Ingen enkeltfelter er lagret for denne endringen."


entities : List String
entities =
    [ "event", "person", "site", "organisation", "calendar", "task", "user", "savedViews", "request", "room", "booking" ]


entity : Locale -> String -> String
entity l key =
    case key of
        "event" ->
            t l "Event" "Hendelse"

        "person" ->
            t l "Person" "Person"

        "room" ->
            t l "Room" "Rom"

        "booking" ->
            t l "Booking page" "Bestillingsside"

        "site" ->
            t l "Site" "Sted"

        "organisation" ->
            t l "Organisation" "Organisasjon"

        "calendar" ->
            t l "Calendar" "Kalender"

        "task" ->
            t l "Task" "Oppgave"

        "user" ->
            t l "Own settings" "Egne innstillinger"

        "savedViews" ->
            t l "Saved views" "Lagrede visninger"

        "request" ->
            t l "Request" "Forespørsel"

        _ ->
            key


{-| The actions the filter offers; the log can hold more.
-}
actions : List String
actions =
    [ "event.create", "event.update", "event.cancel", "event.respond", "event.undo", "person.create", "person.update", "person.offboard", "person.workingHours", "site.create", "site.update", "organisation.update", "settings.update", "room.create", "room.update", "booking.create", "booking.move", "booking.cancel", "booking.page.create", "booking.page.update", "delegate.add", "delegate.remove", "feed.create", "feed.remove" ]


action : Locale -> String -> String
action l key =
    case key of
        "room.create" ->
            t l "Added a room" "La til et rom"

        "room.update" ->
            t l "Changed a room" "Endret et rom"

        "booking.create" ->
            t l "Booked a time" "Bestilte en tid"

        "booking.move" ->
            t l "Moved a booking" "Flyttet en bestilling"

        "booking.cancel" ->
            t l "Cancelled a booking" "Avlyste en bestilling"

        "booking.page.create" ->
            t l "Made a booking page" "Laget en bestillingsside"

        "booking.page.update" ->
            t l "Changed a booking page" "Endret en bestillingsside"

        "booking.page.open" ->
            t l "Opened a booking page" "Åpnet en bestillingsside"

        "booking.page.close" ->
            t l "Closed a booking page" "Stengte en bestillingsside"

        "booking.page.delete" ->
            t l "Deleted a booking page" "Slettet en bestillingsside"

        "feed.create" ->
            t l "Gave a calendar an address" "Ga en kalender en adresse"

        "feed.remove" ->
            t l "Took away an address" "Fjernet en adresse"

        "delegate.add" ->
            t l "Named a delegate" "Valgte en stedfortreder"

        "delegate.remove" ->
            t l "Ended a delegation" "Avsluttet et stedfortrederskap"

        "event.create" ->
            t l "Created an event" "Opprettet en hendelse"

        "event.update" ->
            t l "Changed an event" "Endret en hendelse"

        "event.cancel" ->
            t l "Cancelled an event" "Avlyste en hendelse"

        "event.delete" ->
            t l "Cancelled a date" "Avlyste en dato"

        "event.respond" ->
            t l "Replied to an invitation" "Svarte på en invitasjon"

        "event.undo" ->
            t l "Undid a change" "Angret en endring"

        "room.accepted" ->
            t l "Approved a room request" "Godkjente en romforespørsel"

        "room.declined" ->
            t l "Declined a room request" "Avslo en romforespørsel"

        "room.checkIn" ->
            t l "Checked in at a room" "Sjekket inn på et rom"

        "room.released" ->
            t l "Gave a room back" "Frigjorde et rom"

        "person.create" ->
            t l "Added a person" "La til en person"

        "person.update" ->
            t l "Changed a person" "Endret en person"

        "person.offboard" ->
            t l "Deactivated a person" "Deaktiverte en person"

        "person.workingHours" ->
            t l "Changed working hours" "Endret arbeidstid"

        "site.create" ->
            t l "Added a site" "La til et kontor"

        "site.update" ->
            t l "Changed a site" "Endret et sted"

        "organisation.update" ->
            t l "Changed the organisation" "Endret organisasjonen"

        "settings.update" ->
            t l "Changed own settings" "Endret egne innstillinger"

        "preferences.update" ->
            t l "Changed own display" "Endret egen visning"

        "savedViews.update" ->
            t l "Changed saved views" "Endret lagrede visninger"

        "legacy.post" ->
            t l "Created in a calendar" "Opprettet i en kalender"

        "legacy.delete" ->
            t l "Deleted in a calendar" "Slettet i en kalender"

        "legacy.patch" ->
            t l "Changed a calendar" "Endret en kalender"

        "legacy.put" ->
            t l "Changed a calendar" "Endret en kalender"

        _ ->
            if String.startsWith "work." key then
                t l "Changed a task" "Endret en oppgave"

            else
                key


{-| The name of a changed field.
-}
field : Locale -> String -> String
field l key =
    case key of
        "name" ->
            Copy.People.name l

        "title" ->
            t l "Title" "Tittel"

        "department" ->
            Copy.People.department l

        "site" ->
            Copy.People.site l

        "role" ->
            Copy.People.role l

        "manager" ->
            Copy.People.manager l

        "active" ->
            Copy.People.active l

        "meetings" ->
            t l "Organises coming meetings" "Arrangerer kommende møter"

        "workingHours" ->
            t l "Working hours (1 is Monday)" "Arbeidstid (1 er mandag)"

        "zone" ->
            t l "Time zone" "Tidssone"

        "city" ->
            t l "City" "By"

        "address" ->
            t l "Address" "Adresse"

        "country" ->
            t l "Holiday country" "Helligdagsland"

        "speedyMeetings" ->
            t l "Speedy meetings" "Korte møter"

        "start" ->
            t l "Start" "Start"

        "end" ->
            t l "End" "Slutt"

        "location" ->
            t l "Location" "Sted"

        "description" ->
            t l "Description" "Beskrivelse"

        "floor" ->
            Copy.Rooms.floor l

        "capacity" ->
            t l "Seats" "Plasser"

        "features" ->
            t l "Equipment" "Utstyr"

        "policy" ->
            t l "Who may book" "Hvem kan booke"

        "departments" ->
            t l "Departments" "Avdelinger"

        "maxMinutes" ->
            t l "Longest booking (minutes)" "Lengste booking (minutter)"

        "minNoticeMinutes" ->
            t l "Shortest notice (minutes)" "Korteste varsel (minutter)"

        "listed" ->
            t l "In the calendar list" "I kalenderlisten"

        _ ->
            key


{-| A stored value as a person reads it: a role by its name, yes and no.
-}
value : Locale -> String -> String -> String
value l key text =
    case ( key, text ) of
        ( "role", _ ) ->
            Copy.People.roleName l text

        ( "policy", _ ) ->
            Copy.RoomRecords.policy l text

        ( "features", _ ) ->
            String.split "," text |> List.map (Copy.Rooms.feature l) |> String.join ", "

        ( "departments", _ ) ->
            String.replace "," ", " text

        ( _, "true" ) ->
            Copy.People.yes l

        ( _, "false" ) ->
            Copy.People.no l

        _ ->
            text



-- USERS AND ROLES


usersTitle : Locale -> String
usersTitle l =
    t l "Users and roles" "Brukere og roller"


usersSubtitle : Locale -> String
usersSubtitle l =
    t l "Who works here, and what each role may do" "Hvem som jobber her, og hva hver rolle kan gjøre"


listLabel : Locale -> String
listLabel l =
    t l "Users" "Brukere"


newPerson : Locale -> String
newPerson l =
    t l "New person" "Ny person"


emailHelp : Locale -> String
emailHelp l =
    t l "They get an account the first time they register with this address." "De får en konto første gang de registrerer seg med denne adressen."


managerEmail : Locale -> String
managerEmail l =
    t l "Manager's email" "E-posten til lederen"


add : Locale -> String
add l =
    t l "Add person" "Legg til person"


created : Locale -> String -> String
created l name =
    t l (name ++ " is added") (name ++ " er lagt til")


change : Locale -> String
change l =
    t l "Change role or manager" "Endre rolle eller leder"


changeTitle : Locale -> String -> String
changeTitle l name =
    t l ("Role of " ++ name) ("Rollen til " ++ name)


changed : Locale -> String -> String
changed l name =
    t l (name ++ " is changed") (name ++ " er endret")


changedElsewhere : Locale -> String
changedElsewhere l =
    t l "Somebody else changed this person while you were here. Save again to use your choice, or show what is saved." "Noen andre endret denne personen mens du var her. Lagre på nytt for å bruke valget ditt, eller vis det som er lagret."


showSaved : Locale -> String
showSaved l =
    t l "Show what is saved" "Vis det som er lagret"


save : Locale -> String
save l =
    t l "Save" "Lagre"


deactivate : Locale -> String
deactivate l =
    t l "Deactivate" "Deaktiver"


deactivateTitle : Locale -> String -> String
deactivateTitle l name =
    t l ("Deactivate " ++ name) ("Deaktiver " ++ name)


deactivated : Locale -> String -> String
deactivated l name =
    t l (name ++ " is deactivated and signed out") (name ++ " er deaktivert og logget ut")


reactivate : Locale -> String
reactivate l =
    t l "Activate again" "Aktiver igjen"


reactivated : Locale -> String -> String
reactivated l name =
    t l (name ++ " is active again") (name ++ " er aktiv igjen")


counted : Locale -> Int -> ( String, String ) -> ( String, String ) -> String
counted l n one other =
    let
        ( en, nb ) =
            if n == 1 then
                one

            else
                other
    in
    Format.int l n ++ " " ++ t l en nb


{-| "3 coming meetings are organised by Bob: 1 repeats and 2 have a room."
-}
held : Locale -> String -> { a | meetings : Int, series : Int, rooms : Int } -> String
held l name n =
    t l
        (name ++ " organises " ++ counted l n.meetings ( "coming meeting", "" ) ( "coming meetings", "" ) ++ " with others: " ++ Format.int l n.series ++ " repeating, " ++ Format.int l n.rooms ++ " with a room.")
        (name ++ " arrangerer " ++ counted l n.meetings ( "", "kommende møte" ) ( "", "kommende møter" ) ++ " med andre: " ++ Format.int l n.series ++ " gjentas, " ++ Format.int l n.rooms ++ " har rom.")


heldNone : Locale -> String -> String
heldNone l name =
    t l (name ++ " organises no coming meetings with others.") (name ++ " arrangerer ingen kommende møter med andre.")


how : Locale -> String
how l =
    t l "What happens to the meetings" "Hva skjer med møtene"


transfer : Locale -> String -> String
transfer l manager =
    t l ("Give them to " ++ manager) ("Gi dem til " ++ manager)


transferHelp : Locale -> String
transferHelp l =
    t l "The replies are kept, and the guests are told." "Svarene beholdes, og gjestene får beskjed."


cancelMeetings : Locale -> String
cancelMeetings l =
    t l "Cancel them" "Avlys dem"


cancelMeetingsHelp : Locale -> String
cancelMeetingsHelp l =
    t l "The rooms are free again, and the guests read the note." "Rommene blir ledige igjen, og gjestene leser meldingen."


note : Locale -> String
note l =
    t l "Note to the guests" "Melding til gjestene"


access : Locale -> String
access l =
    t l "What each role may do" "Hva hver rolle kan gjøre"


accessHelp : Locale -> String
accessHelp l =
    t l "The same table the server checks every request against." "Den samme tabellen som serveren sjekker hver forespørsel mot."


permission : Locale -> String -> String
permission l key =
    case key of
        "calendar.read" ->
            t l "Read calendars" "Lese kalendere"

        "calendar.write" ->
            t l "Create and answer events" "Opprette og svare på hendelser"

        "directory.read" ->
            t l "Read the directory" "Lese personoversikten"

        "room.read" ->
            t l "See the rooms" "Se rommene"

        "room.book" ->
            t l "Book rooms" "Bestille rom"

        "room.manage" ->
            t l "Manage rooms" "Forvalte rom"

        "room.decide" ->
            t l "Decide room requests" "Avgjøre romforespørsler"

        "booking.manage" ->
            t l "Manage own booking pages" "Forvalte egne bestillingssider"

        "booking.manageAny" ->
            t l "Manage every booking page" "Forvalte alle bestillingssider"

        "people.manage" ->
            t l "Manage people and roles" "Forvalte personer og roller"

        "org.manage" ->
            t l "Manage the organisation" "Forvalte organisasjonen"

        "work.assign" ->
            t l "Assign tasks" "Tildele oppgaver"

        "work.approve" ->
            t l "Approve tasks" "Godkjenne oppgaver"

        "report.read" ->
            t l "Read reports" "Lese rapporter"

        "audit.read" ->
            t l "Read the audit log" "Lese revisjonsloggen"

        "export.csv" ->
            t l "Export lists" "Eksportere lister"

        "import.run" ->
            t l "Import calendars" "Importere kalendere"

        _ ->
            key


csvLink : Locale -> String
csvLink l =
    t l "Download audit.csv" "Last ned audit.csv"


chooseHow : Locale -> String
chooseHow l =
    t l "Choose what happens to the meetings" "Velg hva som skal skje med møtene"


noManager : Locale -> String
noManager l =
    t l "There is no active manager with a calendar who can take them over." "Det finnes ingen aktiv leder med kalender som kan overta dem."
