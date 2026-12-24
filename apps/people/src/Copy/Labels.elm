module Copy.Labels exposing (employmentLabel, field, leaveKindLabel, leaveStatusLabel, reasonLabel, reviewStatusLabel, statusLabel)

{-| Labels of the codes the server sends: server field names, statuses and kinds.
-}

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


{-| Labels of server field names, for server errors in forms and the history list.
-}
field : Locale -> String -> String
field locale key =
    case key of
        "created" ->
            pick locale "Opprettet" "Created"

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
            pick locale "Nødkontakt, navn" "Emergency contact, name"

        "emergencyPhone" ->
            pick locale "Nødkontakt, telefon" "Emergency contact, phone"

        "emergencyRelation" ->
            pick locale "Nødkontakt, relasjon" "Emergency contact, relation"

        other ->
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
            Locale.pick locale { nb = "Konsulent", en = "Contractor" }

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
