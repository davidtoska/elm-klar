module Copy.WorkOrders exposing (created, kindName, opened, saved, statusName, word)

{-| The texts of the work order screens (plan screen 24), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "title" ->
            pick locale "Arbeidsordre" "Work order"

        "tabWorkOrders" ->
            pick locale "Arbeidsordrer" "Work orders"

        "new" ->
            pick locale "Ny arbeidsordre" "New work order"

        "edit" ->
            pick locale "Rediger" "Edit"

        "number" ->
            pick locale "Nummer" "Number"

        "vehicle" ->
            pick locale "Kjøretøy" "Vehicle"

        "kind" ->
            pick locale "Type" "Kind"

        "workOrderTitle" ->
            pick locale "Tittel" "Title"

        "status" ->
            pick locale "Status" "Status"

        "dueOn" ->
            pick locale "Forfaller" "Due"

        "fromOn" ->
            pick locale "Fra (på verksted)" "From (in the workshop)"

        "toOn" ->
            pick locale "Til (på verksted)" "To (in the workshop)"

        "workshop" ->
            pick locale "Verksted" "Workshop"

        "total" ->
            pick locale "Sum" "Total"

        "note" ->
            pick locale "Merknad" "Note"

        "plan" ->
            pick locale "Plan" "Plan"

        "odometer" ->
            pick locale "Kilometerstand ved ferdig" "Odometer when done"

        "completedAt" ->
            pick locale "Ferdig" "Completed"

        "linesSection" ->
            pick locale "Linjer" "Lines"

        "linesHint" ->
            pick locale "Arbeid og deler. Antall og pris gir linjesummen; sum av alle linjer vises under." "Labour and parts. Quantity and price give the line total; the sum of all lines is shown below."

        "line" ->
            pick locale "Linje" "Line"

        "addLine" ->
            pick locale "Legg til linje" "Add line"

        "description" ->
            pick locale "Beskrivelse" "Description"

        "qty" ->
            pick locale "Antall" "Quantity"

        "unit" ->
            pick locale "Enhetspris" "Unit price"

        "lineTotal" ->
            pick locale "Linjesum" "Line total"

        "labour" ->
            pick locale "Arbeid" "Labour"

        "parts" ->
            pick locale "Deler" "Parts"

        "detailsSection" ->
            pick locale "Om ordren" "About the order"

        "scheduleSection" ->
            pick locale "Dager på verksted" "Days in the workshop"

        "cancel" ->
            pick locale "Avbryt" "Cancel"

        "save" ->
            pick locale "Lagre" "Save"

        "create" ->
            pick locale "Opprett" "Create"

        "back" ->
            pick locale "Tilbake til vedlikehold" "Back to maintenance"

        "bookWorkshop" ->
            pick locale "Bestill verksted" "Book workshop"

        "doAction" ->
            pick locale "Handlinger" "Actions"

        "scheduled" ->
            pick locale "Planlegg" "Schedule"

        "in_progress" ->
            pick locale "Start arbeid" "Start work"

        "done" ->
            pick locale "Ferdigmeld" "Mark done"

        "cancelled" ->
            pick locale "Avlys" "Cancel order"

        "scheduleTitle" ->
            pick locale "Planlegg verkstedopphold" "Schedule the workshop visit"

        "needsDays" ->
            pick locale "Legg inn dagene på verksted (Rediger) før du planlegger." "Enter the days in the workshop (Edit) before scheduling."

        "closed" ->
            pick locale "Ordren er lukket." "The order is closed."

        "noLines" ->
            pick locale "Ingen linjer ennå." "No lines yet."

        "cancelTitle" ->
            pick locale "Avlyse arbeidsordren?" "Cancel this work order?"

        "cancelBody" ->
            pick locale "En avlyst arbeidsordre kan ikke åpnes igjen." "A cancelled work order cannot be opened again."

        "keep" ->
            pick locale "Behold den" "Keep it"

        "noOrders" ->
            pick locale "Ingen arbeidsordrer." "No work orders."

        "showActive" ->
            pick locale "Åpne" "Open"

        "showWorkshop" ->
            pick locale "På verksted i dag" "In the workshop today"

        "showInProgress" ->
            pick locale "I arbeid" "In progress"

        "showAllOrders" ->
            pick locale "Alle" "All"

        "conflictTitle" ->
            pick locale "Ordren er endret av noen andre" "Someone else changed the order"

        "conflictBody" ->
            pick locale "Last inn siste versjon og gjør endringen på nytt." "Load the latest version and make the change again."

        "takeLatest" ->
            pick locale "Last inn siste" "Take the latest"

        "history" ->
            pick locale "Historikk" "History"

        _ ->
            key


kindName : Locale -> String -> String
kindName locale kind =
    case kind of
        "planned" ->
            pick locale "Planlagt" "Planned"

        "repair" ->
            pick locale "Reparasjon" "Repair"

        "inspection" ->
            pick locale "Kontroll" "Inspection"

        _ ->
            kind


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "open" ->
            pick locale "Åpen" "Open"

        "scheduled" ->
            pick locale "Planlagt" "Scheduled"

        "in_progress" ->
            pick locale "I arbeid" "In progress"

        "done" ->
            pick locale "Ferdig" "Done"

        "cancelled" ->
            pick locale "Avlyst" "Cancelled"

        _ ->
            status


created : Locale -> String -> String
created locale number =
    pick locale ("Arbeidsordre " ++ number ++ " er opprettet.") ("Work order " ++ number ++ " created.")


saved : Locale -> String -> String
saved locale number =
    pick locale ("Arbeidsordre " ++ number ++ " er lagret.") ("Work order " ++ number ++ " saved.")


opened : Locale -> List String -> String
opened locale numbers =
    pick locale
        ("Avvik åpnet for publiserte ruter: " ++ String.join ", " numbers ++ ".")
        ("Exceptions opened for published routes: " ++ String.join ", " numbers ++ ".")
