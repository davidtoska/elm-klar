module Copy exposing
    ( absence
    , absenceNotice
    , admissions
    , appName
    , assessment
    , bursar
    , cancel
    , clearFilters
    , course
    , cover
    , documentedAbsence
    , gradebook
    , guardian
    , guardians
    , homeroomGroup
    , homeroomTeacher
    , invoice
    , lesson
    , noAccess
    , notAssessed
    , notFound
    , portalHome
    , register
    , registrar
    , reminder
    , reportCard
    , retry
    , roleName
    , roster
    , section
    , sections
    , settings
    , start
    , statusName
    , student
    , students
    , term
    , termGrade
    , timetable
    , transcript
    , undocumentedAbsence
    , viewsNotSaved
    , waitingList
    )

{-| The words several pages share, and the vocabulary of the plan (section 7) as named
functions that every later slice uses. One function per text, built on `Locale.pick`: a
missing translation cannot compile.
-}

import Klar.Locale as Locale exposing (Locale)


appName : Locale -> String
appName _ =
    "Campus"


start : Locale -> String
start locale =
    Locale.pick locale { nb = "Start", en = "Start" }


students : Locale -> String
students locale =
    Locale.pick locale { nb = "Elever", en = "Students" }


student : Locale -> String
student locale =
    Locale.pick locale { nb = "Elev", en = "Student" }


portalHome : Locale -> String
portalHome locale =
    Locale.pick locale { nb = "Hjem", en = "Home" }


settings : Locale -> String
settings locale =
    Locale.pick locale { nb = "Innstillinger", en = "Settings" }


notFound : Locale -> String
notFound locale =
    Locale.pick locale { nb = "Fant ikke siden", en = "Page not found" }


noAccess : Locale -> String
noAccess locale =
    Locale.pick locale { nb = "Ingen tilgang", en = "No access" }


cancel : Locale -> String
cancel locale =
    Locale.pick locale { nb = "Avbryt", en = "Cancel" }


retry : Locale -> String
retry locale =
    Locale.pick locale { nb = "Prøv igjen", en = "Try again" }


clearFilters : Locale -> String
clearFilters locale =
    Locale.pick locale { nb = "Fjern filtre", en = "Clear filters" }


roleName : Locale -> String -> String
roleName locale role =
    case role of
        "administrator" ->
            Locale.pick locale { nb = "Administrator", en = "Administrator" }

        "registrar" ->
            registrar locale

        "teacher" ->
            Locale.pick locale { nb = "Lærer", en = "Teacher" }

        "guardian" ->
            guardian locale

        "bursar" ->
            bursar locale

        other ->
            other


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "active" ->
            Locale.pick locale { nb = "Aktiv", en = "Active" }

        "leave" ->
            Locale.pick locale { nb = "Permisjon", en = "On leave" }

        "admitted" ->
            Locale.pick locale { nb = "Tatt opp", en = "Admitted" }

        "graduated" ->
            Locale.pick locale { nb = "Ferdig", en = "Graduated" }

        "withdrawn" ->
            Locale.pick locale { nb = "Utmeldt", en = "Withdrawn" }

        other ->
            other



-- THE VOCABULARY (plan section 7)


guardian : Locale -> String
guardian locale =
    Locale.pick locale { nb = "Foresatt", en = "Guardian" }


guardians : Locale -> String
guardians locale =
    Locale.pick locale { nb = "Foresatte", en = "Guardians" }


homeroomGroup : Locale -> String
homeroomGroup locale =
    Locale.pick locale { nb = "Klasse", en = "Homeroom group" }


homeroomTeacher : Locale -> String
homeroomTeacher locale =
    Locale.pick locale { nb = "Kontaktlærer", en = "Homeroom teacher" }


course : Locale -> String
course locale =
    Locale.pick locale { nb = "Fag", en = "Course" }


section : Locale -> String
section locale =
    Locale.pick locale { nb = "Undervisningsgruppe", en = "Section" }


sections : Locale -> String
sections locale =
    Locale.pick locale { nb = "Undervisningsgrupper", en = "Sections" }


roster : Locale -> String
roster locale =
    Locale.pick locale { nb = "Gruppeliste", en = "Roster" }


waitingList : Locale -> String
waitingList locale =
    Locale.pick locale { nb = "Venteliste", en = "Waiting list" }


timetable : Locale -> String
timetable locale =
    Locale.pick locale { nb = "Timeplan", en = "Timetable" }


lesson : Locale -> String
lesson locale =
    Locale.pick locale { nb = "Time", en = "Lesson" }


cover : Locale -> String
cover locale =
    Locale.pick locale { nb = "Vikar", en = "Cover" }


register : Locale -> String
register locale =
    Locale.pick locale { nb = "Fraværsføring", en = "Register" }


absence : Locale -> String
absence locale =
    Locale.pick locale { nb = "Fravær", en = "Absence" }


absenceNotice : Locale -> String
absenceNotice locale =
    Locale.pick locale { nb = "Fraværsmelding", en = "Absence notice" }


undocumentedAbsence : Locale -> String
undocumentedAbsence locale =
    Locale.pick locale { nb = "Udokumentert fravær", en = "Undocumented absence" }


documentedAbsence : Locale -> String
documentedAbsence locale =
    Locale.pick locale { nb = "Dokumentert fravær", en = "Documented absence" }


gradebook : Locale -> String
gradebook locale =
    Locale.pick locale { nb = "Karakterbok", en = "Gradebook" }


assessment : Locale -> String
assessment locale =
    Locale.pick locale { nb = "Vurdering", en = "Assessment" }


termGrade : Locale -> String
termGrade locale =
    Locale.pick locale { nb = "Halvårsvurdering", en = "Term grade" }


notAssessed : Locale -> String
notAssessed locale =
    Locale.pick locale { nb = "Ikke vurdert (IV)", en = "Not assessed (IV)" }


reportCard : Locale -> String
reportCard locale =
    Locale.pick locale { nb = "Karakterutskrift", en = "Report card" }


transcript : Locale -> String
transcript locale =
    Locale.pick locale { nb = "Kompetansebevis", en = "Transcript" }


term : Locale -> String
term locale =
    Locale.pick locale { nb = "Termin", en = "Term" }


registrar : Locale -> String
registrar locale =
    Locale.pick locale { nb = "Skolesekretær", en = "Registrar" }


bursar : Locale -> String
bursar locale =
    Locale.pick locale { nb = "Økonomiansvarlig", en = "Bursar" }


admissions : Locale -> String
admissions locale =
    Locale.pick locale { nb = "Opptak", en = "Admissions" }


invoice : Locale -> String
invoice locale =
    Locale.pick locale { nb = "Faktura", en = "Invoice" }


reminder : Locale -> String
reminder locale =
    Locale.pick locale { nb = "Purring", en = "Reminder" }


viewsNotSaved : Locale -> String
viewsNotSaved locale =
    Locale.pick locale { nb = "Visningene ble ikke lagret", en = "The views were not saved" }
