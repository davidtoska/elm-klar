module Copy.Admin exposing
    ( actionName
    , actionWord
    , active
    , areaName
    , auditAria
    , auditFilterBar
    , auditIntro
    , auditTitle
    , colAction
    , colEmail
    , colName
    , colRole
    , colStatus
    , colSummary
    , colUser
    , colWhen
    , deactivated
    , entityName
    , event
    , fieldName
    , filterAction
    , filterEntity
    , filterFrom
    , filterTo
    , filterUser
    , newUser
    , noEvents
    , noUsers
    , preference
    , revertBatch
    , revertHint
    , reverted
    , rolesAria
    , rolesCaption
    , rolesSubtitle
    , rolesTitle
    , save
    , searchAudit
    , searchUsers
    , userSaved
    , usersIntro
    , usersTitle
    )

{-| The texts of the administration screens: users, roles and the audit log. The vocabulary of the
school (bruker, rolle, revisjonslogg) is fixed by the plan; a record of what was done is a "hendelse".
-}

import Copy.People as People
import Copy.Shell as Shell
import Klar.Locale as Locale exposing (Locale)
import Klar.Theme as Theme
import Plural


say : Locale -> String -> String -> String
say locale nb en =
    Locale.pick locale { nb = nb, en = en }


usersTitle : Locale -> String
usersTitle locale =
    say locale "Brukere" "Users"


usersIntro : Locale -> String
usersIntro locale =
    say locale "Kontoene som kan logge inn. Roller er kode: de kan ikke redigeres her." "The accounts that can sign in. Roles are code: they cannot be edited here."


newUser : Locale -> String
newUser locale =
    say locale "Ny bruker" "New user"


userSaved : Locale -> String
userSaved locale =
    say locale "Brukeren er lagret" "User saved"


searchUsers : Locale -> String
searchUsers locale =
    say locale "Søk etter navn eller e-post" "Search by name or email"


noUsers : Locale -> String
noUsers locale =
    say locale "Ingen brukere funnet" "No users found"


colName : Locale -> String
colName locale =
    say locale "Navn" "Name"


colEmail : Locale -> String
colEmail locale =
    say locale "E-post" "Email"


colRole : Locale -> String
colRole locale =
    say locale "Rolle" "Role"


colStatus : Locale -> String
colStatus locale =
    say locale "Status" "Status"


active : Locale -> String
active locale =
    say locale "Aktiv" "Active"


deactivated : Locale -> String
deactivated locale =
    say locale "Deaktivert" "Deactivated"


save : Locale -> String
save locale =
    say locale "Lagre" "Save"


rolesTitle : Locale -> String
rolesTitle locale =
    say locale "Roller" "Roles"


rolesSubtitle : Locale -> String
rolesSubtitle locale =
    say locale "Hvem som kan hva." "Who may do what."


rolesCaption : Locale -> String
rolesCaption locale =
    say locale "Roller er kode og kan ikke endres her. Matrisen viser hva hver rolle har." "Roles are code and cannot be changed here. The matrix shows what each role holds."


rolesAria : Locale -> String
rolesAria locale =
    say locale "Roller og tillatelser" "Roles and permissions"


areaName : Locale -> String -> String
areaName locale area =
    case area of
        "student" ->
            say locale "Elever" "Students"

        "guardian" ->
            say locale "Foresatte" "Guardians"

        "staff" ->
            say locale "Ansatte" "Staff"

        "course" ->
            say locale "Fag" "Courses"

        "section" ->
            say locale "Grupper" "Sections"

        "enrolment" ->
            say locale "Påmelding" "Enrolment"

        "timetable" ->
            say locale "Timeplan" "Timetable"

        "calendar" ->
            say locale "Kalender" "Calendar"

        "attendance" ->
            say locale "Fravær" "Attendance"

        "gradebook" ->
            say locale "Vurdering" "Gradebook"

        "grades" ->
            say locale "Karakterer" "Grades"

        "billing" ->
            say locale "Fakturering av termin" "Billing run"

        "payment" ->
            say locale "Betaling" "Payment"

        "feeItem" ->
            entityName locale "fee_item"

        "reportcard" ->
            say locale "Vitnemål" "Report cards"

        "report" ->
            say locale "Rapporter" "Reports"

        "portal" ->
            say locale "Foresattportal" "Guardian portal"

        _ ->
            say locale "Administrasjon" "Administration"


auditTitle : Locale -> String
auditTitle locale =
    say locale "Revisjonslogg" "Audit log"


auditAria : Locale -> String
auditAria =
    auditTitle


auditIntro : Locale -> String
auditIntro locale =
    say locale "Alt som er gjort, nyeste først." "Everything that was done, newest first."


auditFilterBar : Locale -> String
auditFilterBar locale =
    say locale "Filtre for revisjonsloggen" "Audit log filters"


event : Locale -> String
event locale =
    say locale "Hendelse" "Event"


colWhen : Locale -> String
colWhen locale =
    say locale "Tidspunkt" "When"


colUser : Locale -> String
colUser locale =
    say locale "Bruker" "User"


colAction : Locale -> String
colAction locale =
    say locale "Handling" "Action"


colSummary : Locale -> String
colSummary locale =
    say locale "Sammendrag" "Summary"


searchAudit : Locale -> String
searchAudit locale =
    say locale "Søk i sammendrag eller bruker" "Search the summary or the user"


noEvents : Locale -> String
noEvents locale =
    say locale "Ingen hendelser funnet" "No events found"


filterEntity : Locale -> String
filterEntity locale =
    say locale "Gjelder" "Concerns"


filterAction : Locale -> String
filterAction locale =
    say locale "Handling" "Action"


filterUser : Locale -> String
filterUser locale =
    say locale "Utført av" "Done by"


filterFrom : Locale -> String
filterFrom locale =
    say locale "Fra og med" "On or after"


filterTo : Locale -> String
filterTo locale =
    say locale "Til og med" "On or before"


{-| The label of a field an entry changed; the fields of a person are named in `Copy.People`.
-}
fieldName : Locale -> String -> String
fieldName locale field =
    case field of
        "name" ->
            say locale "Navn" "Name"

        "role" ->
            say locale "Rolle" "Role"

        "active" ->
            say locale "Aktiv" "Active"

        "staffId" ->
            say locale "Ansatt" "Staff member"

        "password" ->
            say locale "Passord" "Password"

        "code" ->
            say locale "Kode" "Code"

        "title" ->
            say locale "Tittel" "Title"

        "departmentId" ->
            say locale "Avdeling" "Department"

        "kind" ->
            say locale "Type" "Kind"

        "type" ->
            say locale "Type" "Type"

        "credits" ->
            say locale "Fagpoeng" "Credits"

        "weeklyLessons" ->
            say locale "Timer per uke" "Lessons per week"

        "maxWeeklyLessons" ->
            say locale "Høyst timer per uke" "Most lessons per week"

        "doubleLesson" ->
            say locale "Dobbelttime" "Double lesson"

        "requiresRoomType" ->
            say locale "Krever romtype" "Needs room type"

        "description" ->
            say locale "Beskrivelse" "Description"

        "building" ->
            say locale "Bygg" "Building"

        "floor" ->
            say locale "Etasje" "Floor"

        "capacity" ->
            say locale "Plasser" "Capacity"

        "amountMinor" ->
            say locale "Beløp i øre" "Amount in cents"

        "startsOn" ->
            say locale "Første dag" "First day"

        "endsOn" ->
            say locale "Siste dag" "Last day"

        "date" ->
            say locale "Dato" "Date"

        "period" ->
            say locale "Time på dagen" "Period"

        "length" ->
            say locale "Lengde" "Length"

        "room" ->
            say locale "Rom" "Room"

        "substitute" ->
            say locale "Vikar" "Substitute"

        "note" ->
            say locale "Merknad" "Note"

        other ->
            People.fieldName locale other


{-| One changed preference in the words of the settings page: the server keeps the codes. Nothing for any other field.
-}
preference : Locale -> { field : String, from : String, to : String } -> Maybe { label : String, from : String, to : String }
preference locale { field, from, to } =
    let
        told label word =
            Just { label = label, from = word from, to = word to }
    in
    case field of
        "locale" ->
            told (Shell.language locale)
                (\code ->
                    case code of
                        "nb" ->
                            Shell.norwegian locale

                        "en" ->
                            Shell.english locale

                        _ ->
                            code
                )

        "mode" ->
            told (Shell.appearance locale)
                (\code ->
                    case code of
                        "light" ->
                            Shell.modeLight locale

                        "dark" ->
                            Shell.modeDark locale

                        "system" ->
                            Shell.modeSystem locale

                        _ ->
                            code
                )

        "density" ->
            told (Shell.density locale)
                (\code ->
                    case code of
                        "compact" ->
                            Shell.densityName locale Theme.Compact

                        "normal" ->
                            Shell.densityName locale Theme.Normal

                        "comfortable" ->
                            Shell.densityName locale Theme.Comfortable

                        _ ->
                            code
                )

        _ ->
            Nothing


{-| What an entry is about, by the name of its `entity` column.
-}
entityName : Locale -> String -> String
entityName locale entity =
    case entity of
        "student" ->
            say locale "Elev" "Student"

        "guardian" ->
            say locale "Foresatt" "Guardian"

        "staff" ->
            say locale "Ansatt" "Staff member"

        "course" ->
            say locale "Fag" "Course"

        "section" ->
            say locale "Gruppe" "Section"

        "lesson" ->
            say locale "Time" "Lesson"

        "meeting" ->
            say locale "Møte" "Meeting"

        "room" ->
            say locale "Rom" "Room"

        "term" ->
            say locale "Termin" "Term"

        "user" ->
            say locale "Bruker" "User"

        "school" ->
            say locale "Skoleinnstillinger" "School settings"

        "attendance" ->
            say locale "Fravær" "Attendance"

        "absence_notice" ->
            say locale "Fraværsmelding" "Absence notice"

        "invoice" ->
            say locale "Faktura" "Invoice"

        "fee_item" ->
            say locale "Pris i prislisten" "Price list item"

        "report_card" ->
            say locale "Vitnemål" "Report card"

        "report" ->
            say locale "Rapport" "Report"

        "staff_absence" ->
            say locale "Lærerfravær" "Teacher absence"

        "application" ->
            say locale "Søknad" "Application"

        "intake" ->
            say locale "Opptak" "Intake"

        "calendar_event" ->
            say locale "Skolerute" "Term calendar"

        "message" ->
            say locale "Melding" "Message"

        "followup" ->
            say locale "Fraværsoppfølging" "Absence follow-up"

        "savedViews" ->
            say locale "Lagrede visninger" "Saved views"

        "saved_views" ->
            -- what the lines before migration 19 are kept under
            say locale "Lagrede visninger (eldre)" "Saved views (older)"

        "preferences" ->
            say locale "Innstillinger" "Preferences"

        _ ->
            entity


{-| The word for the thing an action is done to ("student" of `student.update`).
-}
actionWord : Locale -> String -> String
actionWord locale word =
    case word of
        "gradebook" ->
            say locale "Vurdering" "Gradebook"

        "enrolment" ->
            say locale "Påmelding" "Enrolment"

        "register" ->
            say locale "Fraværsliste" "Register"

        "reportcard" ->
            say locale "Vitnemål" "Report card"

        "export" ->
            say locale "Eksport" "Export"

        "auth" ->
            say locale "Innlogging" "Sign-in"

        "preferences" ->
            say locale "Innstillinger" "Preferences"

        "notice" ->
            say locale "Fraværsmelding" "Absence notice"

        "absence" ->
            say locale "Lærerfravær" "Teacher absence"

        "calendar" ->
            say locale "Skolerute" "Term calendar"

        "note" ->
            say locale "Elevnotat" "Student note"

        "views" ->
            entityName locale "saved_views"

        "payment" ->
            say locale "Betaling" "Payment"

        "billing" ->
            say locale "Fakturering av termin" "Billing run"

        "feeItem" ->
            entityName locale "fee_item"

        other ->
            entityName locale other


verbName : Locale -> String -> String
verbName locale verb =
    case verb of
        "create" ->
            say locale "opprettet" "created"

        "update" ->
            say locale "endret" "changed"

        "delete" ->
            say locale "slettet" "deleted"

        "import" ->
            say locale "importert" "imported"

        "withdraw" ->
            say locale "avsluttet" "withdrawn"

        "bulk" ->
            say locale "samlet endring" "bulk change"

        "drop" ->
            say locale "meldt av" "dropped"

        "move" ->
            say locale "flyttet" "moved"

        "roster" ->
            say locale "klasseliste endret" "roster changed"

        "waitlist" ->
            say locale "venteliste endret" "waiting list changed"

        "scores" ->
            say locale "poeng lagret" "scores saved"

        "setup" ->
            say locale "oppsett endret" "setup changed"

        "submit" ->
            say locale "sendt til godkjenning" "submitted"

        "finals" ->
            say locale "standpunkt lagret" "final grades saved"

        "approve" ->
            say locale "godkjent" "approved"

        "reject" ->
            say locale "avvist" "rejected"

        "excuse" ->
            say locale "dokumentert fravær" "excused"

        "csv" ->
            say locale "CSV" "CSV"

        "switch" ->
            say locale "byttet bruker" "switched user"

        "remind" ->
            say locale "påminnelse sendt" "reminder sent"

        "save" ->
            say locale "lagret" "saved"

        "end" ->
            say locale "avsluttet" "ended"

        "comment" ->
            say locale "kommentar lagret" "comment saved"

        "publish" ->
            say locale "publisert" "published"

        "close" ->
            say locale "avsluttet" "closed"

        "dates" ->
            say locale "datoer endret" "dates changed"

        "status" ->
            say locale "status endret" "status changed"

        "send" ->
            say locale "sendt" "sent"

        "documents" ->
            say locale "dokumenter endret" "documents changed"

        "reorder" ->
            say locale "rekkefølge endret" "order changed"

        "reissue" ->
            say locale "utstedt på nytt" "reissued"

        "issue" ->
            say locale "utstedt" "issued"

        "credit" ->
            say locale "kreditert" "credited"

        "run" ->
            say locale "kjørt" "run"

        "void" ->
            say locale "annullert" "voided"

        "reverse" ->
            say locale "tilbakeført" "reversed"

        "revert" ->
            say locale "angret" "undone"

        "login" ->
            say locale "logget inn" "signed in"

        "logout" ->
            say locale "logget ut" "signed out"

        "failed" ->
            say locale "mislykket forsøk" "failed attempt"

        "sso" ->
            say locale "logget inn med skolens konto" "signed in with the school's account"

        "return" ->
            say locale "sendt tilbake" "returned"

        "contacted" ->
            say locale "foresatte kontaktet" "guardians contacted"

        "resolved" ->
            say locale "løst" "resolved"

        "promote" ->
            say locale "flyttet opp fra ventelisten" "moved up from the waiting list"

        other ->
            other


revertBatch : Locale -> String
revertBatch locale =
    say locale "Angre masseendringen" "Undo the bulk change"


revertHint : Locale -> String
revertHint locale =
    say locale "I 24 timer kan fraværet settes tilbake til det var. Det noen har endret siden, beholdes." "For 24 hours the marks can be set back to what they were. What somebody has changed since stays."


reverted : Locale -> Int -> String
reverted locale count =
    Plural.count locale count { nb = ( "fravær er slik det var.", "fravær er slik de var." ), en = ( "mark is what it was.", "marks are what they were." ) }


{-| "Elev: endret" for `student.update`.
-}
actionName : Locale -> String -> String
actionName locale action =
    case String.split "." action of
        [ word, verb ] ->
            actionWord locale word ++ ": " ++ verbName locale verb

        _ ->
            action
