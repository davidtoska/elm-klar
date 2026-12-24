module RouteTitle exposing (title)

{-| What a screen is called. Split out of `Route`, which grows with every screen.
-}

import Copy
import Klar.Locale as Locale exposing (Locale)
import Route exposing (Route)


{-| The name of the screen: the heading, the navigation entry and the document title.
-}
title : Locale -> Route -> String
title locale route =
    case route of
        Route.Start ->
            Copy.start locale

        Route.Students ->
            Copy.students locale

        Route.StudentNew ->
            Locale.pick locale { nb = "Ny elev", en = "New student" }

        Route.StudentDetail _ ->
            Copy.student locale

        Route.StudentEdit _ ->
            Locale.pick locale { nb = "Rediger elev", en = "Edit student" }

        Route.Guardians ->
            Copy.guardians locale

        Route.GuardianDetail _ ->
            Copy.guardian locale

        Route.Courses ->
            Locale.pick locale { nb = "Fag", en = "Courses" }

        Route.CourseNew ->
            Locale.pick locale { nb = "Nytt fag", en = "New course" }

        Route.CourseDetail _ ->
            Locale.pick locale { nb = "Fag", en = "Course" }

        Route.CourseEdit _ ->
            Locale.pick locale { nb = "Rediger fag", en = "Edit course" }

        Route.StaffList ->
            Locale.pick locale { nb = "Ansatte", en = "Staff" }

        Route.StaffDetail _ ->
            Locale.pick locale { nb = "Ansatt", en = "Staff member" }

        Route.Rooms ->
            Locale.pick locale { nb = "Rom", en = "Rooms" }

        Route.Timetable ->
            Locale.pick locale { nb = "Timeplan", en = "Timetable" }

        Route.TimetableClashes ->
            Locale.pick locale { nb = "Konfliktrapport", en = "Clash report" }

        Route.Registers ->
            Locale.pick locale { nb = "Fraværslister", en = "Registers" }

        Route.Register _ ->
            Locale.pick locale { nb = "Fravær", en = "Register" }

        Route.Notices ->
            Locale.pick locale { nb = "Fraværsmeldinger", en = "Absence notices" }

        Route.AbsenceLog ->
            Locale.pick locale { nb = "Fraværslogg", en = "Absence log" }

        Route.Followups ->
            Locale.pick locale { nb = "Fraværsoppfølging", en = "Absence follow-up" }

        Route.TermCalendar ->
            Locale.pick locale { nb = "Skolerute", en = "Term calendar" }

        Route.Admissions ->
            Locale.pick locale { nb = "Opptak", en = "Admissions" }

        Route.AdmissionsRanking ->
            Locale.pick locale { nb = "Rangering", en = "Applicant ranking" }

        Route.AdmissionsImport ->
            Locale.pick locale { nb = "Importer søkere", en = "Import applicants" }

        Route.ApplicationNew ->
            Locale.pick locale { nb = "Ny søknad", en = "New application" }

        Route.ApplicationEdit _ ->
            Locale.pick locale { nb = "Rediger søknaden", en = "Edit application" }

        Route.Cover ->
            Locale.pick locale { nb = "Vikarplan", en = "Cover" }

        Route.AttendanceReport ->
            Locale.pick locale { nb = "Fraværsrapport", en = "Attendance report" }

        Route.NoticeNew ->
            Locale.pick locale { nb = "Registrer fraværsmelding", en = "Record absence notice" }

        Route.Sections ->
            Locale.pick locale { nb = "Undervisningsgrupper", en = "Sections" }

        Route.SectionDetail _ ->
            Locale.pick locale { nb = "Undervisningsgruppe", en = "Section" }

        Route.SectionRoster _ ->
            Locale.pick locale { nb = "Elevliste", en = "Roster editor" }

        Route.Gradebooks ->
            Locale.pick locale { nb = "Karakterbøker", en = "Gradebooks" }

        Route.GradebookSetup _ ->
            Locale.pick locale { nb = "Kategorier og vurderinger", en = "Categories and assessments" }

        Route.Gradebook _ ->
            Locale.pick locale { nb = "Poeng", en = "Scores" }

        Route.Approvals ->
            Locale.pick locale { nb = "Godkjenning av karakterer", en = "Grade approvals" }

        Route.CloseTerm _ ->
            Locale.pick locale { nb = "Avslutt termin", en = "Close term" }

        Route.ReportCards ->
            Locale.pick locale { nb = "Vitnemål", en = "Report cards" }

        Route.ReportCard _ ->
            Locale.pick locale { nb = "Vitnemål", en = "Report card" }

        Route.PrintReportCard _ ->
            Locale.pick locale { nb = "Vitnemål", en = "Report card" }

        Route.PrintReportCards ->
            Locale.pick locale { nb = "Vitnemål", en = "Report cards" }

        Route.PrintTranscript _ ->
            Locale.pick locale { nb = "Karakterutskrift", en = "Transcript" }

        Route.Invoices ->
            Locale.pick locale { nb = "Fakturaer", en = "Invoices" }

        Route.InvoiceNew ->
            Locale.pick locale { nb = "Ny faktura", en = "New invoice" }

        Route.InvoiceEdit _ ->
            Locale.pick locale { nb = "Endre faktura", en = "Edit invoice" }

        Route.InvoiceDetail _ ->
            Locale.pick locale { nb = "Faktura", en = "Invoice" }

        Route.Payments ->
            Locale.pick locale { nb = "Betalinger", en = "Payments" }

        Route.FeeItems ->
            Locale.pick locale { nb = "Prisliste", en = "Price list" }

        Route.BillingRun ->
            Locale.pick locale { nb = "Fakturering av termin", en = "Billing run" }

        Route.FeesReport ->
            Locale.pick locale { nb = "Økonomirapport", en = "Fee report" }

        Route.PrintInvoice _ ->
            Locale.pick locale { nb = "Skriv ut faktura", en = "Print invoice" }

        Route.PrintStatement _ ->
            Locale.pick locale { nb = "Kontoutskrift", en = "Statement" }

        Route.GradesReport ->
            Locale.pick locale { nb = "Karakterrapport", en = "Grades report" }

        Route.Search ->
            Locale.pick locale { nb = "Søk", en = "Search" }

        Route.Portal ->
            Copy.portalHome locale

        Route.PortalChild _ ->
            Locale.pick locale { nb = "Barn", en = "Child" }

        Route.PortalAbsence ->
            Locale.pick locale { nb = "Meld fravær", en = "Report absence" }

        Route.PortalMessages ->
            Locale.pick locale { nb = "Meldinger", en = "Messages" }

        Route.Messages ->
            Locale.pick locale { nb = "Meldinger til foresatte", en = "Messages to guardians" }

        Route.MessageNew ->
            Locale.pick locale { nb = "Ny melding", en = "New message" }

        Route.MessageDetail _ ->
            Locale.pick locale { nb = "Melding", en = "Message" }

        Route.AdminUsers ->
            Locale.pick locale { nb = "Brukere", en = "Users" }

        Route.AdminRoles ->
            Locale.pick locale { nb = "Roller", en = "Roles" }

        Route.AuditLog ->
            Locale.pick locale { nb = "Revisjonslogg", en = "Audit log" }

        Route.AdminSchool ->
            Locale.pick locale { nb = "Skoleinnstillinger", en = "School settings" }

        Route.Settings ->
            Copy.settings locale

        Route.NotFound ->
            Copy.notFound locale
