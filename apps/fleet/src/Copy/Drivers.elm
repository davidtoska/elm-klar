module Copy.Drivers exposing
    ( absenceSaved
    , confirmQuestion
    , consequences
    , created
    , daysLeft
    , kindName
    , licenceName
    , saved
    , shiftKind
    , shiftStatus
    , word
    )

{-| The texts of the driver screens (plan screens 17-19), in Norwegian and English.
-}

import Api.Drivers exposing (Impact, Saved)
import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "title" ->
            pick locale "Sjåfører" "Drivers"

        "new" ->
            pick locale "Ny sjåfør" "New driver"

        "edit" ->
            pick locale "Rediger sjåfør" "Edit driver"

        "back" ->
            pick locale "Sjåfører" "Drivers"

        "cancel" ->
            pick locale "Avbryt" "Cancel"

        "continue" ->
            pick locale "Fortsett" "Continue"

        "save" ->
            pick locale "Lagre" "Save"

        "create" ->
            pick locale "Opprett" "Create"

        "refresh" ->
            pick locale "Oppdater" "Refresh"

        "search" ->
            pick locale "Søk i sjåfører" "Search drivers"

        "noDrivers" ->
            pick locale "Ingen sjåfører" "No drivers"

        "tryAnother" ->
            pick locale "Prøv et annet søk eller filter." "Try another search or filter."

        "statusFilter" ->
            pick locale "Status" "Status"

        "allStatuses" ->
            pick locale "Alle sjåfører" "All drivers"

        "allLicences" ->
            pick locale "Alle førerkort" "All licences"

        "active" ->
            pick locale "Aktiv" "Active"

        "inactive" ->
            pick locale "Inaktiv" "Inactive"

        "absentToday" ->
            pick locale "Borte i dag" "Absent today"

        "status" ->
            pick locale "Status" "Status"

        "employeeNo" ->
            pick locale "Ansattnummer" "Employee number"

        "name" ->
            pick locale "Navn" "Name"

        "phone" ->
            pick locale "Telefon" "Phone"

        "depot" ->
            pick locale "Depot" "Depot"

        "licence" ->
            pick locale "Førerkort" "Licence"

        "licenceExpires" ->
            pick locale "Førerkort utløper" "Licence expires"

        "expired" ->
            pick locale "utløpt" "expired"

        "coldChain" ->
            pick locale "Kjølekjede" "Cold chain"

        "contract" ->
            pick locale "Kontrakt" "Contract"

        "contractHours" ->
            pick locale "Kontrakt, timer per uke" "Contract, hours a week"

        "hoursUnit" ->
            pick locale "t" "h"

        "hourly" ->
            pick locale "Timesats" "Hourly rate"

        "hourlyMinor" ->
            pick locale "Timesats i øre" "Hourly rate in øre"

        "week" ->
            pick locale "uke" "week"

        "export" ->
            pick locale "Last ned CSV" "Download CSV"

        "facts" ->
            pick locale "Opplysninger" "Details"

        "detailsSection" ->
            pick locale "Sjåføren" "The driver"

        "licenceSection" ->
            pick locale "Førerkort og kontrakt" "Licence and contract"

        "hoursSection" ->
            pick locale "Timer" "Hours"

        "weekHours" ->
            pick locale "Planlagt denne uken" "Planned this week"

        "avg4" ->
            pick locale "Snitt siste fire uker" "Average of the last four weeks"

        "driveWeek" ->
            pick locale "Kjøretid denne uken" "Driving this week"

        "notSubject" ->
            pick locale "Ikke omfattet av kjøretidsreglene" "Not subject to driving-time rules"

        "onTime" ->
            pick locale "I rute, 90 dager" "On time, 90 days"

        "meterFine" ->
            pick locale "Innenfor" "Within"

        "meterFull" ->
            pick locale "Full" "Full"

        "meterOver" ->
            pick locale "Over grensen" "Over the limit"

        "shiftsSection" ->
            pick locale "Skift, to uker" "Shifts, two weeks"

        "routesSection" ->
            pick locale "Ruter" "Routes"

        "absencesSection" ->
            pick locale "Fravær" "Absences"

        "trail" ->
            pick locale "Historikk" "History"

        "starts" ->
            pick locale "Start" "Starts"

        "ends" ->
            pick locale "Slutt" "Ends"

        "kind" ->
            pick locale "Type" "Kind"

        "route" ->
            pick locale "Rute" "Route"

        "day" ->
            pick locale "Dag" "Day"

        "stops" ->
            pick locale "Stopp" "Stops"

        "noShifts" ->
            pick locale "Ingen skift disse ukene" "No shifts in these weeks"

        "noRoutes" ->
            pick locale "Ingen ruter" "No routes"

        "noAbsences" ->
            pick locale "Ingen registrert fravær" "No absences registered"

        "registerAbsence" ->
            pick locale "Registrer fravær" "Register absence"

        "absenceHint" ->
            pick locale "Velg første og siste dag. Før det lagres, får du se hva fraværet rammer." "Choose the first and the last day. Before it is saved, you see what it hits."

        "days" ->
            pick locale "Fraværsdager" "Days of absence"

        "note" ->
            pick locale "Merknad" "Note"

        "chooseDays" ->
            pick locale "Velg første og siste dag i kalenderen." "Choose the first and the last day in the calendar."

        "removeAbsenceTitle" ->
            pick locale "Fjerne fraværet?" "Remove the absence?"

        "removeAbsenceBody" ->
            pick locale "Sjåføren kan settes opp igjen disse dagene. Skift som fraværet avlyste, kommer ikke tilbake." "The driver can be planned again on these days. Shifts the absence cancelled do not come back."

        "removeAbsence" ->
            pick locale "Fjern" "Remove"

        "absenceRemoved" ->
            pick locale "Fraværet er fjernet. Skift det avlyste, planlegges på nytt." "The absence is removed. The shifts it cancelled are planned again by hand."

        "deactivate" ->
            pick locale "Deaktiver" "Deactivate"

        "deactivateTitle" ->
            pick locale "Deaktivere sjåfør?" "Deactivate driver?"

        "deactivateBody" ->
            pick locale "Sjåføren kan ikke settes på nye ruter. En sjåfør med en rute som ikke er fullført, kan ikke deaktiveres." "The driver can no longer be put on routes. A driver with a route that is not completed cannot be deactivated."

        "deactivated" ->
            pick locale "Sjåføren er deaktivert." "The driver is deactivated."

        "conflictTitle" ->
            pick locale "Noen andre har endret sjåføren" "Someone else changed this driver"

        "conflictBody" ->
            pick locale "Ta inn den nyeste versjonen (utkastet ditt erstattes) og gjør endringen på nytt." "Take in the latest version (your draft is replaced) and make the change again."

        "takeLatest" ->
            pick locale "Ta inn nyeste versjon" "Take the latest version"

        "latestTaken" ->
            pick locale "Nyeste versjon er tatt inn." "The latest version is taken in."

        _ ->
            key


kindName : Locale -> String -> String
kindName locale kind =
    case kind of
        "vacation" ->
            pick locale "Ferie" "Vacation"

        "sick" ->
            pick locale "Sykdom" "Sick leave"

        "training" ->
            pick locale "Kurs" "Training"

        _ ->
            kind


licenceName : Locale -> String -> String
licenceName locale licence =
    case licence of
        "B" ->
            pick locale "B (personbil og liten varebil)" "B (car and small van)"

        "C1" ->
            pick locale "C1 (lastebil til 7,5 tonn)" "C1 (truck up to 7.5 t)"

        "C" ->
            pick locale "C (lastebil)" "C (truck)"

        "CE" ->
            pick locale "CE (lastebil med tilhenger)" "CE (truck with trailer)"

        _ ->
            licence


shiftKind : Locale -> String -> String
shiftKind locale kind =
    case kind of
        "regular" ->
            pick locale "Vanlig" "Regular"

        "standby" ->
            pick locale "Vakt" "Standby"

        "overtime" ->
            pick locale "Overtid" "Overtime"

        _ ->
            kind


shiftStatus : Locale -> String -> String
shiftStatus locale status =
    case status of
        "planned" ->
            pick locale "Planlagt" "Planned"

        "confirmed" ->
            pick locale "Bekreftet" "Confirmed"

        "worked" ->
            pick locale "Utført" "Worked"

        "cancelled" ->
            pick locale "Avlyst" "Cancelled"

        _ ->
            status


created : Locale -> String -> String
created locale name =
    pick locale ("Sjåføren " ++ name ++ " er opprettet.") ("Driver " ++ name ++ " is created.")


saved : Locale -> String -> String
saved locale name =
    pick locale ("Sjåføren " ++ name ++ " er lagret.") ("Driver " ++ name ++ " is saved.")


daysLeft : Locale -> Int -> String
daysLeft locale days =
    Copy.count locale days "dag igjen" "dager igjen" "day left" "days left"


plural : Locale -> Int -> ( String, String ) -> ( String, String ) -> String
plural locale n ( nbOne, nbMany ) ( enOne, enMany ) =
    pick locale
        (String.fromInt n
            ++ " "
            ++ (if n == 1 then
                    nbOne

                else
                    nbMany
               )
        )
        (String.fromInt n
            ++ " "
            ++ (if n == 1 then
                    enOne

                else
                    enMany
               )
        )


{-| The lines of the confirmation: what the absence would do. An absence that hits nothing says so.
-}
consequences : Locale -> Impact -> List String
consequences locale impact =
    let
        shifts =
            if List.isEmpty impact.shifts then
                []

            else
                [ plural locale (List.length impact.shifts) ( "skift avlyses", "skift avlyses" ) ( "shift is cancelled", "shifts are cancelled" ) ]

        route r =
            case r.effect of
                "unassign" ->
                    pick locale ("Rute " ++ r.code ++ " mister sjåføren (utkast)") ("Route " ++ r.code ++ " loses its driver (draft)")

                "exception" ->
                    pick locale ("Rute " ++ r.code ++ " mister sjåføren: et avvik \"Sjåfør borte\" åpnes") ("Route " ++ r.code ++ " loses its driver: a driver absent exception is opened")

                _ ->
                    pick locale ("Rute " ++ r.code ++ " er allerede ute og berøres ikke") ("Route " ++ r.code ++ " is already out and is not touched")
    in
    if List.isEmpty impact.shifts && List.isEmpty impact.routes then
        [ pick locale "Fraværet rammer ingen skift eller ruter." "The absence hits no shifts or routes." ]

    else
        shifts ++ List.map route impact.routes


confirmQuestion : Locale -> String -> Maybe ( String, String ) -> String
confirmQuestion locale name range =
    case range of
        Just ( from, to ) ->
            if from == to then
                pick locale ("Registrere fravær for " ++ name ++ ", " ++ from ++ "?") ("Register absence for " ++ name ++ ", " ++ from ++ "?")

            else
                pick locale ("Registrere fravær for " ++ name ++ ", " ++ from ++ " til " ++ to ++ "?") ("Register absence for " ++ name ++ ", " ++ from ++ " to " ++ to ++ "?")

        Nothing ->
            name


{-| What entering an absence answered, as one sentence.
-}
absenceSaved : Locale -> Saved -> String
absenceSaved locale done =
    let
        opened =
            if List.isEmpty done.exceptions then
                ""

            else
                pick locale (" Avvik åpnet: " ++ String.join ", " done.exceptions ++ ".") (" Exceptions opened: " ++ String.join ", " done.exceptions ++ ".")
    in
    pick locale "Fraværet er registrert. " "The absence is registered. "
        ++ Copy.count locale done.cancelledShifts "skift avlyst." "skift avlyst." "shift cancelled." "shifts cancelled."
        ++ opened
