module Copy.Admin exposing (action, created, deactivateTitle, entity, field, passwordSet, passwordTitle, saved, word)

{-| The texts of the audit log and the administration screens (plan screens 28 and 29), in
Norwegian and English. A code without a text shows as the code itself.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "auditTitle" ->
            pick locale "Endringslogg" "Audit log"

        "usersTitle" ->
            pick locale "Brukere" "Users"

        "rolesTitle" ->
            pick locale "Roller" "Roles"

        "rulesTitle" ->
            pick locale "Regler og depoter" "Rules and depots"

        "section" ->
            pick locale "Administrasjon" "Administration"

        "time" ->
            pick locale "Tidspunkt" "Time"

        "user" ->
            pick locale "Bruker" "User"

        "action" ->
            pick locale "Handling" "Action"

        "entity" ->
            pick locale "Gjelder" "Record type"

        "summary" ->
            pick locale "Sammendrag" "Summary"

        "period" ->
            pick locale "Periode" "Period"

        "today" ->
            pick locale "I dag" "Today"

        "week" ->
            pick locale "Siste 7 dager" "Last 7 days"

        "month" ->
            pick locale "Siste 30 dager" "Last 30 days"

        "allUsers" ->
            pick locale "Alle brukere" "All users"

        "allActions" ->
            pick locale "Alle handlinger" "All actions"

        "allEntities" ->
            pick locale "Alle typer" "All record types"

        "searchAudit" ->
            pick locale "Søk i loggen" "Search the log"

        "noAudit" ->
            pick locale "Ingen hendelser" "No entries"

        "tryAnother" ->
            pick locale "Prøv et annet søk eller filter." "Try another search or filter."

        "details" ->
            pick locale "Vis detaljer" "Show details"

        "changes" ->
            pick locale "Endrede felter" "Changed fields"

        "noChanges" ->
            pick locale "Ingen feltendringer er registrert for denne handlingen." "No field changes were recorded for this action."

        "openRecord" ->
            pick locale "Åpne oppføringen" "Open the record"

        "newUser" ->
            pick locale "Ny bruker" "New user"

        "editUser" ->
            pick locale "Rediger bruker" "Edit user"

        "name" ->
            pick locale "Navn" "Name"

        "email" ->
            pick locale "E-post" "Email"

        "role" ->
            pick locale "Rolle" "Role"

        "depots" ->
            pick locale "Depoter" "Depots"

        "depotsHint" ->
            pick locale "Uten valg planlegger brukeren for alle depoter." "With none chosen the user dispatches for every depot."

        "allDepots" ->
            pick locale "Alle depoter" "All depots"

        "driver" ->
            pick locale "Sjåfør" "Driver"

        "driverHint" ->
            pick locale "Brukeren ser bare rutene til denne sjåføren." "The user sees only this driver's routes."

        "searchDriver" ->
            pick locale "Søk på navn eller ansattnummer" "Search by name or employee number"

        "status" ->
            pick locale "Status" "Status"

        "active" ->
            pick locale "Aktiv" "Active"

        "inactive" ->
            pick locale "Deaktivert" "Deactivated"

        "password" ->
            pick locale "Passord" "Password"

        "newPassword" ->
            pick locale "Nytt passord" "New password"

        "passwordHint" ->
            pick locale "Minst 10 tegn. Gi det til personen, som kan endre det under Innstillinger." "At least 10 characters. Give it to the person, who can change it under Settings."

        "setPassword" ->
            pick locale "Sett passord" "Set password"

        "passwordBody" ->
            pick locale "Personen logges ut overalt og logger inn igjen med det nye passordet." "The person is signed out everywhere and signs in again with the new password."

        "edit" ->
            pick locale "Rediger" "Edit"

        "deactivate" ->
            pick locale "Deaktiver" "Deactivate"

        "reactivate" ->
            pick locale "Aktiver igjen" "Reactivate"

        "deactivateBody" ->
            pick locale "Personen logges ut med en gang og kan ikke logge inn før kontoen aktiveres igjen. Historikken beholdes." "The person is signed out at once and cannot sign in until the account is reactivated. The history is kept."

        "cancel" ->
            pick locale "Avbryt" "Cancel"

        "save" ->
            pick locale "Lagre" "Save"

        "create" ->
            pick locale "Opprett" "Create"

        "searchUsers" ->
            pick locale "Søk i brukere" "Search users"

        "noUsers" ->
            pick locale "Ingen brukere" "No users"

        "takeLatest" ->
            pick locale "Last inn siste versjon" "Load the latest version"

        "you" ->
            pick locale "deg" "you"

        "rolesNote" ->
            pick locale "Rollene er faste i denne versjonen. En bruker får tillatelsene til rollen sin, og serveren håndhever dem." "Roles are fixed in this version. A user gets the permissions of the role, and the server enforces them."

        "rolesDriver" ->
            pick locale "En sjåfør har lesetillatelsene bare for sine egne ruter, og en disponent endrer bare oppføringer i sine egne depoter." "A driver holds the read permissions only for the driver's own routes, and a dispatcher changes only records of the dispatcher's own depots."

        "rulesNote" ->
            pick locale "Planleggingsreglene og depotene er skrivebeskyttet i denne versjonen." "The planning rules and the depots are read-only in this version."

        "drivingRules" ->
            pick locale "Kjøre- og hviletid" "Driving and rest time"

        "planningRules" ->
            pick locale "Planlegging" "Planning"

        "serviceRules" ->
            pick locale "Oppfølging" "Service and follow-up"

        "depotsTitle" ->
            pick locale "Depoter" "Depots"

        "opening" ->
            pick locale "Åpningstid" "Opening hours"

        "cutoff" ->
            pick locale "Bestillingsfrist" "Order cut-off"

        "bays" ->
            pick locale "Lasteramper" "Loading bays"

        "city" ->
            pick locale "Sted" "City"

        "hour" ->
            pick locale "t" "h"

        "minutes" ->
            "min"

        _ ->
            key


saved : Locale -> String -> String
saved locale name =
    pick locale ("Lagret " ++ name) ("Saved " ++ name)


created : Locale -> String -> String
created locale name =
    pick locale ("Opprettet " ++ name) ("Created " ++ name)


deactivateTitle : Locale -> String -> String
deactivateTitle locale name =
    pick locale ("Deaktivere " ++ name ++ "?") ("Deactivate " ++ name ++ "?")


passwordTitle : Locale -> String -> String
passwordTitle locale name =
    pick locale ("Nytt passord for " ++ name) ("New password for " ++ name)


passwordSet : Locale -> String -> String
passwordSet locale name =
    pick locale ("Nytt passord er satt for " ++ name) ("A new password is set for " ++ name)


{-| The kinds of record the trail names.
-}
entity : Locale -> String -> String
entity locale value =
    case value of
        "order" ->
            pick locale "Ordre" "Order"

        "route" ->
            pick locale "Rute" "Route"

        "exception" ->
            pick locale "Avvik" "Exception"

        "shift" ->
            pick locale "Skift" "Shift"

        "customer" ->
            pick locale "Kunde" "Customer"

        "driver" ->
            pick locale "Sjåfør" "Driver"

        "vehicle" ->
            pick locale "Kjøretøy" "Vehicle"

        "plan" ->
            pick locale "Vedlikeholdsplan" "Maintenance plan"

        "workOrder" ->
            pick locale "Verkstedordre" "Work order"

        "stop" ->
            pick locale "Stopp" "Stop"

        "depot" ->
            "Depot"

        "user" ->
            pick locale "Bruker" "User"

        "import" ->
            "Import"

        "notification" ->
            pick locale "Varsel" "Notification"

        "absence" ->
            pick locale "Fravær" "Absence"

        "standing" ->
            pick locale "Fast ordre" "Standing order"

        "note" ->
            pick locale "Notat" "Note"

        "file" ->
            pick locale "Fil" "File"

        "session" ->
            pick locale "Økt" "Session"

        "preferences" ->
            pick locale "Innstillinger" "Settings"

        "savedViews" ->
            pick locale "Lagrede visninger" "Saved views"

        "" ->
            "-"

        other ->
            other


{-| An action is `<entity>.<verb>`; the verbs are shared by the kinds of record.
-}
action : Locale -> String -> String
action locale value =
    case String.split "." value of
        [ "auth", verb ] ->
            case verb of
                "login" ->
                    pick locale "Logget inn" "Signed in"

                "logout" ->
                    pick locale "Logget ut" "Signed out"

                "switch" ->
                    pick locale "Byttet demobruker" "Switched demo user"

                "password" ->
                    pick locale "Endret eget passord" "Changed own password"

                "failed" ->
                    pick locale "Mislykket innlogging" "Failed sign-in"

                _ ->
                    value

        [ "preferences", _ ] ->
            pick locale "Endret innstillinger" "Changed preferences"

        [ "savedViews", _ ] ->
            pick locale "Endret lagrede visninger" "Changed saved views"

        [ "views", _ ] ->
            pick locale "Endret lagrede visninger" "Changed saved views"

        [ "pod", verb ] ->
            if verb == "delete" then
                pick locale "Slettet leveringsbevis" "Deleted proof of delivery"

            else
                pick locale "Lastet opp leveringsbevis" "Uploaded proof of delivery"

        [ kind, verb ] ->
            verbName locale verb
                |> Maybe.map (\name -> entity locale kind ++ ": " ++ name)
                |> Maybe.withDefault value

        _ ->
            value


verbName : Locale -> String -> Maybe String
verbName locale verb =
    case verb of
        "create" ->
            Just (pick locale "opprettet" "created")

        "update" ->
            Just (pick locale "redigert" "edited")

        "delete" ->
            Just (pick locale "slettet" "deleted")

        "bulk" ->
            Just (pick locale "masseendring" "bulk change")

        "hold" ->
            Just (pick locale "satt på vent" "put on hold")

        "release" ->
            Just (pick locale "frigitt" "released")

        "cancel" ->
            Just (pick locale "kansellert" "cancelled")

        "reattempt" ->
            Just (pick locale "nytt forsøk" "new attempt")

        "publish" ->
            Just (pick locale "publisert" "published")

        "status" ->
            Just (pick locale "ny status" "status changed")

        "stops" ->
            Just (pick locale "stopp endret" "stops changed")

        "split" ->
            Just (pick locale "stopp flyttet" "stops moved")

        "suggest" ->
            Just (pick locale "ruteforslag bygget" "draft routes built")

        "confirm" ->
            Just (pick locale "skift bekreftet" "shifts confirmed")

        "acknowledge" ->
            Just (pick locale "bekreftet mottatt" "acknowledged")

        "note" ->
            Just (pick locale "fikk et notat" "given a note")

        "assign" ->
            Just (pick locale "tildelt" "assigned")

        "resolve" ->
            Just (pick locale "løst" "resolved")

        "deactivate" ->
            Just (pick locale "deaktivert" "deactivated")

        "reactivate" ->
            Just (pick locale "aktivert igjen" "reactivated")

        "retire" ->
            Just (pick locale "tatt ut av drift" "retired")

        "arrive" ->
            Just (pick locale "ankommet" "arrived")

        "complete" ->
            Just (pick locale "registrert" "recorded")

        "password" ->
            Just (pick locale "nytt passord" "new password")

        "commit" ->
            Just (pick locale "fullført" "committed")

        "discard" ->
            Just (pick locale "forkastet" "discarded")

        "upload" ->
            Just (pick locale "lastet opp" "uploaded")

        "rows" ->
            Just (pick locale "rader rettet" "rows corrected")

        "read" ->
            Just (pick locale "lest" "read")

        "check" ->
            Just (pick locale "kjøretøy kontrollert" "vehicle checked")

        "closeout" ->
            Just (pick locale "gjort opp" "closed out")

        "problem" ->
            Just (pick locale "problem meldt" "problem reported")

        "seen" ->
            Just (pick locale "endring sett av sjåføren" "change seen by the driver")

        "copyWeek" ->
            Just (pick locale "uke kopiert" "week copied")

        "delivered" ->
            Just (pick locale "levert" "delivered")

        "partial" ->
            Just (pick locale "delvis levert" "partly delivered")

        "failed" ->
            Just (pick locale "ikke levert" "not delivered")

        "held" ->
            Just (pick locale "satt på vent" "put on hold")

        "released" ->
            Just (pick locale "frigitt" "released")

        "cancelled" ->
            Just (pick locale "avlyst" "cancelled")

        "returned" ->
            Just (pick locale "returnert til avsender" "returned to sender")

        _ ->
            Nothing


{-| The names of the fields the trail writes in `detail`.
-}
field : Locale -> String -> String
field locale key =
    case key of
        "name" ->
            pick locale "Navn" "Name"

        "email" ->
            pick locale "E-post" "Email"

        "locale" ->
            Copy.language locale

        "mode" ->
            Copy.themeMode locale

        "density" ->
            Copy.density locale

        "role" ->
            pick locale "Rolle" "Role"

        "driver" ->
            pick locale "Sjåfør" "Driver"

        "driverId" ->
            pick locale "Sjåfør (id)" "Driver (id)"

        "vehicleId" ->
            pick locale "Kjøretøy (id)" "Vehicle (id)"

        "depotId" ->
            "Depot (id)"

        "addressId" ->
            pick locale "Adresse (id)" "Address (id)"

        "customerId" ->
            pick locale "Kunde (id)" "Customer (id)"

        "depots" ->
            pick locale "Depoter" "Depots"

        "phone" ->
            pick locale "Telefon" "Phone"

        "status" ->
            "Status"

        "dueOn" ->
            pick locale "Leveringsdato" "Due date"

        "windowFromMin" ->
            pick locale "Vindu fra (min)" "Window from (min)"

        "windowToMin" ->
            pick locale "Vindu til (min)" "Window to (min)"

        "window" ->
            pick locale "Tidsvindu" "Window"

        "priority" ->
            pick locale "Prioritet" "Priority"

        "weightG" ->
            pick locale "Vekt (g)" "Weight (g)"

        "volumeL" ->
            pick locale "Volum (l)" "Volume (l)"

        "parcels" ->
            pick locale "Kolli" "Parcels"

        "priceMinor" ->
            pick locale "Pris (øre)" "Price (øre)"

        "codMinor" ->
            pick locale "Oppkrav (øre)" "Cash on delivery (øre)"

        "instructions" ->
            pick locale "Instruksjoner" "Instructions"

        "reference" ->
            pick locale "Referanse" "Reference"

        "recipientName" ->
            pick locale "Mottaker" "Recipient"

        "recipientPhone" ->
            pick locale "Mottakers telefon" "Recipient's phone"

        "cooled" ->
            pick locale "Kjølt" "Cooled"

        "needsTailLift" ->
            pick locale "Trenger løftelem" "Needs a tail lift"

        "podRequired" ->
            pick locale "Leveringsbevis kreves" "Proof required"

        "codeRequired" ->
            pick locale "Leveringskode kreves" "Delivery code required"

        "service" ->
            pick locale "Tjeneste" "Service"

        "resolution" ->
            pick locale "Løsning" "Resolution"

        "note" ->
            pick locale "Notat" "Note"

        "reason" ->
            pick locale "Årsak" "Reason"

        "licence" ->
            pick locale "Førerkort" "Licence"

        "licenceExpiresOn" ->
            pick locale "Førerkort utløper" "Licence expires"

        "employeeNo" ->
            pick locale "Ansattnummer" "Employee number"

        "coldChain" ->
            pick locale "Kjølekjede" "Cold chain"

        "contractMinWeek" ->
            pick locale "Avtalt tid (min/uke)" "Contract (min a week)"

        "hourlyMinor" ->
            pick locale "Timesats (øre)" "Hourly rate (øre)"

        "plate" ->
            pick locale "Skilt" "Plate"

        "model" ->
            pick locale "Modell" "Model"

        "kind" ->
            pick locale "Type" "Kind"

        "odometerKm" ->
            pick locale "Kilometerstand" "Odometer"

        "title" ->
            pick locale "Tittel" "Title"

        "workshop" ->
            pick locale "Verksted" "Workshop"

        "fromOn" ->
            pick locale "Fra dato" "From date"

        "toOn" ->
            pick locale "Til dato" "To date"

        "departsAt" ->
            pick locale "Avgang" "Departure"

        "startsAt" ->
            pick locale "Starter" "Starts"

        "endsAt" ->
            pick locale "Slutter" "Ends"

        "addresses" ->
            pick locale "Adresser" "Addresses"

        "from" ->
            pick locale "Fra" "From"

        "to" ->
            pick locale "Til" "To"

        "count" ->
            pick locale "Antall" "Count"

        "changed" ->
            pick locale "Endret" "Changed"

        "skipped" ->
            pick locale "Hoppet over" "Skipped"

        "language" ->
            pick locale "Språk" "Language"

        "orgNo" ->
            pick locale "Organisasjonsnummer" "Organisation number"

        "segment" ->
            pick locale "Segment" "Segment"

        "serviceClass" ->
            pick locale "Tjenesteklasse" "Service class"

        "contact" ->
            pick locale "Kontakt" "Contact"

        "invoiceRef" ->
            pick locale "Fakturareferanse" "Invoice reference"

        "capacityG" ->
            pick locale "Nyttelast (g)" "Capacity (g)"

        "capacityL" ->
            pick locale "Volum (l)" "Volume (l)"

        "minLicence" ->
            pick locale "Krever førerkort" "Licence needed"

        "rangeKm" ->
            pick locale "Rekkevidde (km)" "Range (km)"

        "tailLift" ->
            pick locale "Løftelem" "Tail lift"

        "kmMinor" ->
            pick locale "Pris per km (øre)" "Price per km (øre)"

        "dayMinor" ->
            pick locale "Pris per dag (øre)" "Price per day (øre)"

        "severity" ->
            pick locale "Alvor" "Severity"

        "defects" ->
            pick locale "Feil" "Defects"

        "action" ->
            pick locale "Handling" "Action"

        "value" ->
            pick locale "Verdi" "Value"

        "exceptions" ->
            pick locale "Avvik åpnet" "Exceptions opened"

        "userId" ->
            pick locale "Bruker (id)" "User (id)"

        "orderId" ->
            pick locale "Ordre (id)" "Order (id)"

        "toRouteId" ->
            pick locale "Til rute (id)" "To route (id)"

        "absenceId" ->
            pick locale "Fravær (id)" "Absence (id)"

        "codExpectedMinor" ->
            pick locale "Kontanter forventet (øre)" "Cash expected (øre)"

        "codHandedMinor" ->
            pick locale "Kontanter levert (øre)" "Cash handed in (øre)"

        "returnedParcels" ->
            pick locale "Kolli i retur" "Parcels returned"

        "missingParcels" ->
            pick locale "Kolli som mangler" "Parcels missing"

        other ->
            other
