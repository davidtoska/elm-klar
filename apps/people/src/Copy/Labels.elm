module Copy.Labels exposing (contact, employmentLabel, field, jobFamilies, jobFamily, leaveKindLabel, leaveStatusLabel, reasonLabel, relation, reviewStatusLabel, statusLabel)

{-| Labels of the codes the server sends: server field names, statuses and kinds.
-}

import Copy
import Klar.Locale as Locale exposing (Locale)


{-| Why a job or pay record exists: the reason codes of the records.
-}
reasonLabel : Locale -> String -> String
reasonLabel locale code =
    case code of
        "hire" ->
            pick locale "Ansettelse" "Hire"

        "promotion" ->
            pick locale "Opprykk" "Promotion"

        "transfer" ->
            pick locale "Overføring" "Transfer"

        "reorganisation" ->
            pick locale "Omorganisering" "Reorganisation"

        "contract" ->
            pick locale "Kontraktsendring" "Contract change"

        "correction" ->
            pick locale "Korreksjon" "Correction"

        "termination" ->
            pick locale "Avslutning" "Termination"

        "merit" ->
            pick locale "Lønnsregulering" "Merit increase"

        "market" ->
            pick locale "Markedsjustering" "Market adjustment"

        other ->
            other


{-| The job families the salary bands are made for.
-}
jobFamilies : List String
jobFamilies =
    [ "engineering", "product", "design", "sales", "support", "operations", "finance", "people" ]


jobFamily : Locale -> String -> String
jobFamily locale code =
    case code of
        "engineering" ->
            pick locale "Utvikling" "Engineering"

        "product" ->
            pick locale "Produkt" "Product"

        "design" ->
            pick locale "Design" "Design"

        "sales" ->
            pick locale "Salg" "Sales"

        "support" ->
            pick locale "Kundeservice" "Support"

        "operations" ->
            pick locale "Drift" "Operations"

        "finance" ->
            pick locale "Økonomi" "Finance"

        "people" ->
            pick locale "Personal" "People"

        other ->
            other


{-| A contact with how they are related, which is optional: "Åse Østby (Mother)" or the name.
-}
contact : String -> String -> String
contact name how =
    if String.trim how == "" then
        name

    else
        name ++ " (" ++ how ++ ")"


{-| How an emergency contact is related. The form takes any text; the words the demo and most
people use have a translation.
-}
relation : Locale -> String -> String
relation locale text =
    case text of
        "Spouse" ->
            pick locale "Ektefelle" text

        "Partner" ->
            pick locale "Samboer" text

        "Parent" ->
            pick locale "Forelder" text

        "Sibling" ->
            pick locale "Søsken" text

        "Friend" ->
            pick locale "Venn" text

        _ ->
            text


{-| Labels of server field names, for server errors in forms and the history list.
-}
field : Locale -> String -> String
field locale key =
    case key of
        "created" ->
            pick locale "Opprettet" "Created"

        "locale" ->
            Copy.settingsLanguage locale

        "mode" ->
            Copy.settingsTheme locale

        "density" ->
            Copy.settingsDensity locale

        "firstName" ->
            pick locale "Fornavn" "First name"

        "lastName" ->
            pick locale "Etternavn" "Last name"

        "email" ->
            pick locale "E-post" "Email"

        "phone" ->
            pick locale "Telefon" "Phone"

        "title" ->
            pick locale "Stilling" "Job title"

        "department" ->
            pick locale "Avdeling" "Department"

        "manager" ->
            pick locale "Leder" "Manager"

        "status" ->
            pick locale "Status" "Status"

        "location" ->
            pick locale "Sted" "Location"

        "employmentType" ->
            pick locale "Ansettelsesform" "Employment type"

        "hireDate" ->
            pick locale "Ansatt fra" "Hire date"

        "bankAccount" ->
            pick locale "Bankkonto" "Bank account"

        "jobFamily" ->
            pick locale "Stillingsfamilie" "Job family"

        "ftePercent" ->
            pick locale "Stillingsprosent" "FTE percent"

        "workDays" ->
            pick locale "Arbeidsdager" "Work days"

        "birthDate" ->
            pick locale "Fødselsdato" "Date of birth"

        "address" ->
            pick locale "Adresse" "Address"

        "salary" ->
            pick locale "Årslønn" "Annual salary"

        "currency" ->
            pick locale "Valuta" "Currency"

        "bonusPercent" ->
            pick locale "Bonus (%)" "Bonus (%)"

        "emergencyName" ->
            pick locale "Nærmeste pårørende, navn" "Emergency contact, name"

        "emergencyPhone" ->
            pick locale "Nærmeste pårørende, telefon" "Emergency contact, phone"

        "emergencyRelation" ->
            pick locale "Nærmeste pårørende, relasjon" "Emergency contact, relation"

        "preferredName" ->
            pick locale "Foretrukket navn" "Preferred name"

        "privatePhone" ->
            pick locale "Privat telefon" "Private phone"

        "gender" ->
            pick locale "Kjønn" "Gender"

        "nationalId" ->
            pick locale "Fødselsnummer" "National ID"

        "level" ->
            pick locale "Nivå" "Level"

        "name" ->
            pick locale "Navn" "Name"

        "description" ->
            pick locale "Beskrivelse" "Description"

        "note" ->
            pick locale "Notat" "Note"

        "role" ->
            pick locale "Rolle" "Role"

        "active" ->
            pick locale "Aktiv" "Active"

        "progress" ->
            pick locale "Fremdrift" "Progress"

        "dueDate" ->
            pick locale "Frist" "Due date"

        "costCenter" ->
            pick locale "Kostnadssted" "Cost centre"

        "headId" ->
            pick locale "Avdelingsleder" "Head of department"

        "hrPartnerId" ->
            pick locale "HR-partner" "HR partner"

        "parentId" ->
            pick locale "Overordnet avdeling" "Parent department"

        "minCoveragePercent" ->
            pick locale "Minste bemanning (%)" "Minimum coverage (%)"

        "line" ->
            pick locale "Linje" "Line"

        "annualC" ->
            pick locale "Dager i året" "Days a year"

        "carryCapC" ->
            pick locale "Høyst overført" "Carry-over cap"

        "carryExpiry" ->
            pick locale "Overførte dager utløper" "Carried days expire"

        "extraC" ->
            pick locale "Ekstra dager" "Extra days"

        "extraFromAge" ->
            pick locale "Ekstra dager fra alder" "Extra days from age"

        "halfDays" ->
            pick locale "Halve dager" "Half days"

        "maxDays" ->
            pick locale "Høyst dager om gangen" "Most days at a time"

        "minNoticeDays" ->
            pick locale "Varsel i dager" "Notice in days"

        "negativeLimitC" ->
            pick locale "Tillatt minus" "Allowed below zero"

        "hire" ->
            pick locale "Ansettelse" "Hire"

        other ->
            if String.startsWith "contacts." other then
                pick locale "Nærmeste pårørende" "Emergency contact"

            else
                other


statusLabel : Locale -> String -> String
statusLabel locale value =
    case value of
        "active" ->
            Locale.pick locale { nb = "Aktiv", en = "Active" }

        "on_leave" ->
            Locale.pick locale { nb = "Permisjon", en = "On leave" }

        "terminated" ->
            Locale.pick locale { nb = "Sluttet", en = "Terminated" }

        "starting" ->
            Locale.pick locale { nb = "Skal begynne", en = "Starting" }

        "leaving" ->
            Locale.pick locale { nb = "Slutter snart", en = "Leaving" }

        other ->
            other


employmentLabel : Locale -> String -> String
employmentLabel locale kind =
    case kind of
        "permanent" ->
            Locale.pick locale { nb = "Fast", en = "Permanent" }

        "fixed_term" ->
            Locale.pick locale { nb = "Midlertidig", en = "Fixed term" }

        "contractor" ->
            Locale.pick locale { nb = "Innleid", en = "Contractor" }

        "intern" ->
            Locale.pick locale { nb = "Praktikant", en = "Intern" }

        other ->
            other


leaveKindLabel : Locale -> String -> String
leaveKindLabel locale kind =
    case kind of
        "vacation" ->
            Locale.pick locale { nb = "Ferie", en = "Vacation" }

        "sick" ->
            Locale.pick locale { nb = "Sykefravær", en = "Sick leave" }

        "parental" ->
            Locale.pick locale { nb = "Foreldrepermisjon", en = "Parental leave" }

        "unpaid" ->
            Locale.pick locale { nb = "Ulønnet permisjon", en = "Unpaid leave" }

        "care" ->
            Locale.pick locale { nb = "Omsorgspermisjon", en = "Care leave" }

        other ->
            other


leaveStatusLabel : Locale -> String -> String
leaveStatusLabel locale value =
    case value of
        "pending" ->
            Locale.pick locale { nb = "Til godkjenning", en = "Pending" }

        "approved" ->
            Locale.pick locale { nb = "Godkjent", en = "Approved" }

        "rejected" ->
            Locale.pick locale { nb = "Avslått", en = "Rejected" }

        "cancelled" ->
            Locale.pick locale { nb = "Trukket", en = "Cancelled" }

        other ->
            other


reviewStatusLabel : Locale -> String -> String
reviewStatusLabel locale value =
    case value of
        "draft" ->
            Locale.pick locale { nb = "Utkast", en = "Draft" }

        "submitted" ->
            Locale.pick locale { nb = "Sendt inn", en = "Submitted" }

        other ->
            other


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }
