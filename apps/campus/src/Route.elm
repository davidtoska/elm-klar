module Route exposing (Route(..), all, allowed, exists, fromPath, home, href, ids, parse, permission, queryOf, section, title, toString)

{-| The addresses of the application: real paths (`/students/12`), parsed with `Url.Parser`
(recipe 10). `parse (href route)` is the route for every route; an address no screen owns is
`NotFound`. Only screens that are built have a route.
-}

import Copy
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale exposing (Locale)
import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser)


type Route
    = Start
    | Students
    | StudentNew
    | StudentDetail Int
    | StudentEdit Int
    | Guardians
    | GuardianDetail Int
    | Courses
    | CourseNew
    | CourseDetail Int
    | CourseEdit Int
    | StaffList
    | StaffDetail Int
    | Rooms
    | Timetable
    | TimetableClashes
    | Registers
    | Register Int
    | Notices
    | AbsenceLog
    | Followups
    | Cover
    | AttendanceReport
    | NoticeNew
    | Sections
    | SectionDetail Int
    | SectionRoster Int
    | Gradebooks
    | GradebookSetup Int
    | Gradebook Int
    | Approvals
    | CloseTerm Int
    | ReportCards
    | ReportCard Int
    | PrintReportCard Int
    | GradesReport
    | Search
    | TermCalendar
    | Admissions
    | AdmissionsRanking
    | ApplicationNew
    | ApplicationEdit Int
    | Portal
    | PortalChild Int
    | PortalAbsence
    | PortalMessages
    | Messages
    | MessageNew
    | MessageDetail Int
    | AdminUsers
    | AdminRoles
    | AuditLog
    | AdminSchool
    | Settings
    | NotFound


{-| The routes of the side navigation.
-}
all : List Route
all =
    [ Start, Students, Guardians, Courses, Sections, StaffList, Rooms, Timetable, TermCalendar, Cover, Registers, Notices, AbsenceLog, Followups, AttendanceReport, Gradebooks, Approvals, ReportCards, GradesReport, Admissions, Search, Portal, PortalAbsence, PortalMessages, Messages, AdminUsers, AdminRoles, AuditLog, AdminSchool, Settings ]


{-| The first page of a person: the portal for a guardian, the start page for staff.
-}
home : Bool -> Route
home isGuardian =
    if isGuardian then
        Portal

    else
        Start


{-| The permission a route needs; `Nothing` for the routes everyone signed in may open.
-}
permission : Route -> Maybe String
permission route =
    case route of
        Start ->
            Just "section.read"

        Students ->
            Just "student.read"

        StudentNew ->
            Just "student.write"

        StudentDetail _ ->
            Just "student.read"

        StudentEdit _ ->
            Just "student.write"

        Guardians ->
            Just "guardian.read"

        GuardianDetail _ ->
            Just "guardian.read"

        Courses ->
            Just "course.read"

        CourseNew ->
            Just "course.write"

        CourseDetail _ ->
            Just "course.read"

        CourseEdit _ ->
            Just "course.write"

        StaffList ->
            Just "staff.read"

        StaffDetail _ ->
            Just "staff.read"

        Rooms ->
            Just "course.read"

        Timetable ->
            Just "timetable.read"

        TimetableClashes ->
            Just "timetable.read"

        Registers ->
            Just "attendance.read"

        Register _ ->
            Just "attendance.read"

        Notices ->
            Just "attendance.read"

        AbsenceLog ->
            Just "attendance.read"

        Followups ->
            Just "attendance.read"

        Cover ->
            Just "timetable.write"

        AttendanceReport ->
            Just "report.read"

        NoticeNew ->
            Just "attendance.amend"

        Sections ->
            Just "section.read"

        SectionDetail _ ->
            Just "section.read"

        SectionRoster _ ->
            Just "enrolment.write"

        Gradebooks ->
            Just "gradebook.read"

        GradebookSetup _ ->
            Just "gradebook.write"

        Gradebook _ ->
            Just "gradebook.read"

        Approvals ->
            Just "grades.approve"

        CloseTerm _ ->
            Just "reportcard.read"

        ReportCards ->
            Just "reportcard.read"

        ReportCard _ ->
            Just "reportcard.read"

        PrintReportCard _ ->
            Just "reportcard.read"

        GradesReport ->
            Just "report.read"

        Search ->
            Just "student.read"

        TermCalendar ->
            Just "calendar.read"

        Admissions ->
            Just "admissions.read"

        AdmissionsRanking ->
            Just "admissions.read"

        ApplicationNew ->
            Just "admissions.write"

        ApplicationEdit _ ->
            Just "admissions.write"

        Portal ->
            Just "portal.read"

        PortalChild _ ->
            Just "portal.read"

        PortalAbsence ->
            Just "portal.reportAbsence"

        PortalMessages ->
            Just "portal.read"

        Messages ->
            Just "message.read"

        MessageNew ->
            Just "message.send"

        MessageDetail _ ->
            Just "message.read"

        AdminUsers ->
            Just "user.admin"

        AdminRoles ->
            Just "user.admin"

        AuditLog ->
            Just "audit.read"

        AdminSchool ->
            Just "school.settings"

        Settings ->
            Nothing

        NotFound ->
            Nothing


allowed : List String -> Route -> Bool
allowed granted route =
    let
        needed =
            permission route |> Maybe.map (\p -> List.member p granted) |> Maybe.withDefault True
    in
    case route of
        -- a guardian prints the published card of a child: the server checks whose it is
        PrintReportCard _ ->
            needed || List.member "portal.read" granted

        _ ->
            needed


{-| The entry of the side navigation a route belongs to.
-}
section : Route -> Route
section route =
    case route of
        StudentDetail _ ->
            Students

        StudentNew ->
            Students

        StudentEdit _ ->
            Students

        GuardianDetail _ ->
            Guardians

        AdmissionsRanking ->
            Admissions

        ApplicationNew ->
            Admissions

        ApplicationEdit _ ->
            Admissions

        CourseNew ->
            Courses

        CourseDetail _ ->
            Courses

        CourseEdit _ ->
            Courses

        StaffDetail _ ->
            StaffList

        TimetableClashes ->
            Timetable

        Register _ ->
            Registers

        NoticeNew ->
            Notices

        SectionDetail _ ->
            Sections

        SectionRoster _ ->
            Sections

        GradebookSetup id ->
            Gradebook id

        Gradebook _ ->
            Gradebooks

        CloseTerm _ ->
            Approvals

        ReportCard _ ->
            ReportCards

        PrintReportCard id ->
            ReportCard id

        PortalChild _ ->
            Portal

        MessageNew ->
            Messages

        MessageDetail _ ->
            Messages

        other ->
            other


{-| The path without its first slash; also the id of a navigation entry.
-}
toString : Route -> String
toString route =
    case route of
        Start ->
            ""

        TermCalendar ->
            "calendar"

        Admissions ->
            "admissions"

        AdmissionsRanking ->
            "admissions/ranking"

        ApplicationNew ->
            "admissions/new"

        ApplicationEdit id ->
            "admissions/" ++ String.fromInt id ++ "/edit"

        Students ->
            "students"

        StudentNew ->
            "students/new"

        StudentDetail id ->
            "students/" ++ String.fromInt id

        StudentEdit id ->
            "students/" ++ String.fromInt id ++ "/edit"

        Guardians ->
            "guardians"

        GuardianDetail id ->
            "guardians/" ++ String.fromInt id

        Courses ->
            "courses"

        CourseNew ->
            "courses/new"

        CourseDetail id ->
            "courses/" ++ String.fromInt id

        CourseEdit id ->
            "courses/" ++ String.fromInt id ++ "/edit"

        StaffList ->
            "staff"

        StaffDetail id ->
            "staff/" ++ String.fromInt id

        Rooms ->
            "rooms"

        Timetable ->
            "timetable"

        TimetableClashes ->
            "timetable/clashes"

        Registers ->
            "attendance"

        Register id ->
            "attendance/lessons/" ++ String.fromInt id

        Notices ->
            "attendance/notices"

        AbsenceLog ->
            "attendance/log"

        Followups ->
            "attendance/follow-up"

        Cover ->
            "timetable/cover"

        AttendanceReport ->
            "reports/attendance"

        NoticeNew ->
            "attendance/notices/new"

        Sections ->
            "sections"

        SectionDetail id ->
            "sections/" ++ String.fromInt id

        SectionRoster id ->
            "sections/" ++ String.fromInt id ++ "/roster"

        Gradebooks ->
            "gradebook"

        GradebookSetup id ->
            "gradebook/" ++ String.fromInt id ++ "/setup"

        Gradebook id ->
            "gradebook/" ++ String.fromInt id

        Approvals ->
            "grades/approvals"

        CloseTerm id ->
            "terms/" ++ String.fromInt id ++ "/close"

        ReportCards ->
            "report-cards"

        ReportCard id ->
            "report-cards/" ++ String.fromInt id

        PrintReportCard id ->
            "print/report-card/" ++ String.fromInt id

        GradesReport ->
            "reports/grades"

        Search ->
            "search"

        Portal ->
            "portal"

        PortalChild id ->
            "portal/children/" ++ String.fromInt id

        PortalAbsence ->
            "portal/absence"

        PortalMessages ->
            "portal/messages"

        Messages ->
            "messages"

        MessageNew ->
            "messages/new"

        MessageDetail id ->
            "messages/" ++ String.fromInt id

        AdminUsers ->
            "admin/users"

        AdminRoles ->
            "admin/roles"

        AuditLog ->
            "audit"

        AdminSchool ->
            "admin/school"

        Settings ->
            "settings"

        NotFound ->
            "not-found"


href : Route -> String
href route =
    "/" ++ toString route


{-| The side navigation knows only its own entries.
-}
ids : Ids Route
ids =
    Ids.list toString (NotFound :: all)


{-| The page's own query: what follows the `?`, without the `?`.
-}
queryOf : Url -> String
queryOf url =
    Maybe.withDefault "" url.query


parser : Parser (Route -> a) a
parser =
    Parser.oneOf
        [ Parser.map Start Parser.top
        , Parser.map Students (Parser.s "students")
        , Parser.map StudentNew (Parser.s "students" </> Parser.s "new")
        , Parser.map StudentDetail (Parser.s "students" </> Parser.int)
        , Parser.map StudentEdit (Parser.s "students" </> Parser.int </> Parser.s "edit")
        , Parser.map Guardians (Parser.s "guardians")
        , Parser.map GuardianDetail (Parser.s "guardians" </> Parser.int)
        , Parser.map TermCalendar (Parser.s "calendar")
        , Parser.map Admissions (Parser.s "admissions")
        , Parser.map AdmissionsRanking (Parser.s "admissions" </> Parser.s "ranking")
        , Parser.map ApplicationNew (Parser.s "admissions" </> Parser.s "new")
        , Parser.map ApplicationEdit (Parser.s "admissions" </> Parser.int </> Parser.s "edit")
        , Parser.map Courses (Parser.s "courses")
        , Parser.map CourseNew (Parser.s "courses" </> Parser.s "new")
        , Parser.map CourseDetail (Parser.s "courses" </> Parser.int)
        , Parser.map CourseEdit (Parser.s "courses" </> Parser.int </> Parser.s "edit")
        , Parser.map StaffList (Parser.s "staff")
        , Parser.map StaffDetail (Parser.s "staff" </> Parser.int)
        , Parser.map Rooms (Parser.s "rooms")
        , Parser.map Timetable (Parser.s "timetable")
        , Parser.map TimetableClashes (Parser.s "timetable" </> Parser.s "clashes")
        , Parser.map Registers (Parser.s "attendance")
        , Parser.map Register (Parser.s "attendance" </> Parser.s "lessons" </> Parser.int)
        , Parser.map Notices (Parser.s "attendance" </> Parser.s "notices")
        , Parser.map AbsenceLog (Parser.s "attendance" </> Parser.s "log")
        , Parser.map Followups (Parser.s "attendance" </> Parser.s "follow-up")
        , Parser.map Cover (Parser.s "timetable" </> Parser.s "cover")
        , Parser.map AttendanceReport (Parser.s "reports" </> Parser.s "attendance")
        , Parser.map NoticeNew (Parser.s "attendance" </> Parser.s "notices" </> Parser.s "new")
        , Parser.map Sections (Parser.s "sections")
        , Parser.map SectionDetail (Parser.s "sections" </> Parser.int)
        , Parser.map SectionRoster (Parser.s "sections" </> Parser.int </> Parser.s "roster")
        , Parser.map Gradebooks (Parser.s "gradebook")
        , Parser.map Approvals (Parser.s "grades" </> Parser.s "approvals")
        , Parser.map CloseTerm (Parser.s "terms" </> Parser.int </> Parser.s "close")
        , Parser.map GradebookSetup (Parser.s "gradebook" </> Parser.int </> Parser.s "setup")
        , Parser.map Gradebook (Parser.s "gradebook" </> Parser.int)
        , Parser.map ReportCards (Parser.s "report-cards")
        , Parser.map ReportCard (Parser.s "report-cards" </> Parser.int)
        , Parser.map PrintReportCard (Parser.s "print" </> Parser.s "report-card" </> Parser.int)
        , Parser.map GradesReport (Parser.s "reports" </> Parser.s "grades")
        , Parser.map Search (Parser.s "search")
        , Parser.map Portal (Parser.s "portal")
        , Parser.map PortalChild (Parser.s "portal" </> Parser.s "children" </> Parser.int)
        , Parser.map PortalAbsence (Parser.s "portal" </> Parser.s "absence")
        , Parser.map PortalMessages (Parser.s "portal" </> Parser.s "messages")
        , Parser.map Messages (Parser.s "messages")
        , Parser.map MessageNew (Parser.s "messages" </> Parser.s "new")
        , Parser.map MessageDetail (Parser.s "messages" </> Parser.int)
        , Parser.map AdminUsers (Parser.s "admin" </> Parser.s "users")
        , Parser.map AdminRoles (Parser.s "admin" </> Parser.s "roles")
        , Parser.map AdminSchool (Parser.s "admin" </> Parser.s "school")
        , Parser.map AuditLog (Parser.s "audit")
        , Parser.map Settings (Parser.s "settings")
        ]


parse : Url -> Route
parse url =
    Parser.parse parser url |> Maybe.withDefault NotFound


{-| Is there a screen at this path (a search hit for a page that is not built yet is left out)?
-}
exists : String -> Bool
exists path =
    fromPath path /= NotFound


{-| The route of a path such as `/students/12`; `NotFound` for one no screen owns.
-}
fromPath : String -> Route
fromPath path =
    case Url.fromString ("http://campus.local" ++ path) of
        Just url ->
            parse url

        Nothing ->
            NotFound


{-| The name of the screen: the heading, the navigation entry and the document title.
-}
title : Locale -> Route -> String
title locale route =
    case route of
        Start ->
            Copy.start locale

        Students ->
            Copy.students locale

        StudentNew ->
            Locale.pick locale { nb = "Ny elev", en = "New student" }

        StudentDetail _ ->
            Copy.student locale

        StudentEdit _ ->
            Locale.pick locale { nb = "Rediger elev", en = "Edit student" }

        Guardians ->
            Copy.guardians locale

        GuardianDetail _ ->
            Copy.guardian locale

        Courses ->
            Locale.pick locale { nb = "Fag", en = "Courses" }

        CourseNew ->
            Locale.pick locale { nb = "Nytt fag", en = "New course" }

        CourseDetail _ ->
            Locale.pick locale { nb = "Fag", en = "Course" }

        CourseEdit _ ->
            Locale.pick locale { nb = "Rediger fag", en = "Edit course" }

        StaffList ->
            Locale.pick locale { nb = "Ansatte", en = "Staff" }

        StaffDetail _ ->
            Locale.pick locale { nb = "Ansatt", en = "Staff member" }

        Rooms ->
            Locale.pick locale { nb = "Rom", en = "Rooms" }

        Timetable ->
            Locale.pick locale { nb = "Timeplan", en = "Timetable" }

        TimetableClashes ->
            Locale.pick locale { nb = "Konfliktrapport", en = "Clash report" }

        Registers ->
            Locale.pick locale { nb = "Fraværslister", en = "Registers" }

        Register _ ->
            Locale.pick locale { nb = "Fravær", en = "Register" }

        Notices ->
            Locale.pick locale { nb = "Fraværsmeldinger", en = "Absence notices" }

        AbsenceLog ->
            Locale.pick locale { nb = "Fraværslogg", en = "Absence log" }

        Followups ->
            Locale.pick locale { nb = "Fraværsoppfølging", en = "Absence follow-up" }

        TermCalendar ->
            Locale.pick locale { nb = "Skolerute", en = "Term calendar" }

        Admissions ->
            Locale.pick locale { nb = "Opptak", en = "Admissions" }

        AdmissionsRanking ->
            Locale.pick locale { nb = "Rangering", en = "Applicant ranking" }

        ApplicationNew ->
            Locale.pick locale { nb = "Ny søknad", en = "New application" }

        ApplicationEdit _ ->
            Locale.pick locale { nb = "Rediger søknaden", en = "Edit application" }

        Cover ->
            Locale.pick locale { nb = "Vikarplan", en = "Cover" }

        AttendanceReport ->
            Locale.pick locale { nb = "Fraværsrapport", en = "Attendance report" }

        NoticeNew ->
            Locale.pick locale { nb = "Registrer fraværsmelding", en = "Record absence notice" }

        Sections ->
            Locale.pick locale { nb = "Undervisningsgrupper", en = "Sections" }

        SectionDetail _ ->
            Locale.pick locale { nb = "Undervisningsgruppe", en = "Section" }

        SectionRoster _ ->
            Locale.pick locale { nb = "Elevliste", en = "Roster editor" }

        Gradebooks ->
            Locale.pick locale { nb = "Karakterbøker", en = "Gradebooks" }

        GradebookSetup _ ->
            Locale.pick locale { nb = "Kategorier og vurderinger", en = "Categories and assessments" }

        Gradebook _ ->
            Locale.pick locale { nb = "Poeng", en = "Scores" }

        Approvals ->
            Locale.pick locale { nb = "Godkjenning av karakterer", en = "Grade approvals" }

        CloseTerm _ ->
            Locale.pick locale { nb = "Avslutt termin", en = "Close term" }

        ReportCards ->
            Locale.pick locale { nb = "Vitnemål", en = "Report cards" }

        ReportCard _ ->
            Locale.pick locale { nb = "Vitnemål", en = "Report card" }

        PrintReportCard _ ->
            Locale.pick locale { nb = "Vitnemål", en = "Report card" }

        GradesReport ->
            Locale.pick locale { nb = "Karakterrapport", en = "Grades report" }

        Search ->
            Locale.pick locale { nb = "Søk", en = "Search" }

        Portal ->
            Copy.portalHome locale

        PortalChild _ ->
            Locale.pick locale { nb = "Barn", en = "Child" }

        PortalAbsence ->
            Locale.pick locale { nb = "Meld fravær", en = "Report absence" }

        PortalMessages ->
            Locale.pick locale { nb = "Meldinger", en = "Messages" }

        Messages ->
            Locale.pick locale { nb = "Meldinger til foresatte", en = "Messages to guardians" }

        MessageNew ->
            Locale.pick locale { nb = "Ny melding", en = "New message" }

        MessageDetail _ ->
            Locale.pick locale { nb = "Melding", en = "Message" }

        AdminUsers ->
            Locale.pick locale { nb = "Brukere", en = "Users" }

        AdminRoles ->
            Locale.pick locale { nb = "Roller", en = "Roles" }

        AuditLog ->
            Locale.pick locale { nb = "Revisjonslogg", en = "Audit log" }

        AdminSchool ->
            Locale.pick locale { nb = "Skoleinnstillinger", en = "School settings" }

        Settings ->
            Copy.settings locale

        NotFound ->
            Copy.notFound locale
