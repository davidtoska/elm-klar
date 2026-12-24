module RouteTest exposing (suite)

import Expect
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


parse : String -> Route
parse path =
    case Url.fromString ("http://localhost:8807" ++ path) of
        Just url ->
            Route.parse url

        Nothing ->
            NotFound


everyRoute : List Route
everyRoute =
    [ Start, Students, StudentNew, StudentDetail 12, StudentEdit 12, Guardians, GuardianDetail 4, Courses, CourseNew, CourseDetail 5, CourseEdit 5, StaffList, StaffDetail 2, Rooms, Timetable, TimetableClashes, TermCalendar, Cover, Registers, Register 5, Notices, NoticeNew, AbsenceLog, Followups, AttendanceReport, Sections, SectionDetail 9, SectionRoster 9, Gradebooks, GradebookSetup 9, Gradebook 9, Approvals, CloseTerm 3, Admissions, AdmissionsRanking, ApplicationNew, AdmissionsImport, ApplicationEdit 6, Search, Portal, PortalChild 4, PortalAbsence, PortalMessages, Messages, MessageNew, MessageDetail 7, Invoices, InvoiceNew, InvoiceEdit 3, InvoiceDetail 3, Payments, FeeItems, BillingRun, FeesReport, PrintInvoice 3, PrintStatement 3, Settings, NotFound ]


suite : Test
suite =
    describe "Route"
        [ test "parse is the inverse of href for every route" <|
            \_ -> Expect.equal everyRoute (List.map (Route.href >> parse) everyRoute)
        , test "a student's edit address is not its detail address" <|
            \_ -> Expect.notEqual (parse "/students/7") (parse "/students/7/edit")
        , test "the list's query does not change the route" <|
            \_ -> Expect.equal Students (parse "/students?year=10&page=2")
        , test "new is not read as an id" <|
            \_ -> Expect.equal StudentNew (parse "/students/new")
        , test "an unknown path is not found" <|
            \_ -> Expect.equal NotFound (parse "/students/x/edit")
        , test "writing a student needs student.write" <|
            \_ ->
                Expect.equal [ Just "student.write", Just "student.write", Just "student.read" ]
                    (List.map Route.permission [ StudentNew, StudentEdit 1, StudentDetail 1 ])
        , test "a guardian's page needs guardian.read and belongs to the Guardians entry" <|
            \_ ->
                Expect.equal ( Just "guardian.read", Guardians ) ( Route.permission (GuardianDetail 4), Route.section (GuardianDetail 4) )
        , test "the catalogue routes need course.read, course.write and staff.read" <|
            \_ ->
                Expect.equal [ Just "course.read", Just "course.write", Just "course.write", Just "staff.read", Just "staff.read" ]
                    (List.map Route.permission [ Courses, CourseNew, CourseEdit 1, StaffList, StaffDetail 1 ])
        , test "the course pages belong to the Courses entry, a staff page to the Staff entry" <|
            \_ -> Expect.equal [ Courses, Courses, Courses, StaffList ] (List.map Route.section [ CourseNew, CourseDetail 2, CourseEdit 2, StaffDetail 3 ])
        , test "a search hit is only a link when its page is built" <|
            \_ -> Expect.equal [ True, True, True, True, False ] (List.map Route.exists [ "/students/3", "/staff/2", "/courses/9", "/sections/4", "/registers/4" ])
        , test "the section pages need section.read and belong to the Sections entry; the term query keeps the route" <|
            \_ ->
                Expect.equal ( [ Just "section.read", Just "section.read" ], Sections, Sections )
                    ( List.map Route.permission [ Sections, SectionDetail 4 ], Route.section (SectionDetail 4), parse "/sections?term=4&full=true" )
        , test "the fee pages are read with fees.read and written with fees.write; one invoice belongs to the Invoices entry" <|
            \_ ->
                Expect.equal ( [ Just "fees.read", Just "fees.read", Just "fees.read", Just "fees.read", Just "fees.write", Just "fees.write" ], [ Invoices, Invoices ] )
                    ( List.map Route.permission [ Invoices, InvoiceDetail 1, Payments, FeeItems, InvoiceNew, InvoiceEdit 1 ], List.map Route.section [ InvoiceDetail 1, InvoiceNew ] )
        , test "the billing run needs fees.run; a guardian prints an invoice, not a statement" <|
            \_ ->
                Expect.equal ( Just "fees.run", [ True, False, False ] )
                    ( Route.permission BillingRun, List.map (Route.allowed [ "portal.read" ]) [ PrintInvoice 1, PrintStatement 1, FeesReport ] )
        , test "the notice routes: the list needs attendance.read, recording needs attendance.amend, both are the Notices entry" <|
            \_ ->
                Expect.equal ( [ Just "attendance.read", Just "attendance.amend" ], [ Notices, Notices ], NoticeNew )
                    ( List.map Route.permission [ Notices, NoticeNew ], List.map Route.section [ Notices, NoticeNew ], parse "/attendance/notices/new" )
        , test "the log needs attendance.read, the report report.read; they are their own entries and parse apart from the registers" <|
            \_ ->
                Expect.equal ( [ Just "attendance.read", Just "report.read" ], [ AbsenceLog, AttendanceReport ] )
                    ( List.map Route.permission [ AbsenceLog, AttendanceReport ], List.map parse [ "/attendance/log?from=2026-12-01&to=2026-12-14", "/reports/attendance" ] )
        , test "admissions: reading needs admissions.read, the forms admissions.write, all are one entry" <|
            \_ ->
                Expect.equal ( [ Just "admissions.read", Just "admissions.read", Just "admissions.write", Just "admissions.write" ], [ Admissions, Admissions, Admissions ], AdmissionsRanking )
                    ( List.map Route.permission [ Admissions, AdmissionsRanking, ApplicationNew, ApplicationEdit 1 ], List.map Route.section [ AdmissionsRanking, ApplicationNew, ApplicationEdit 1 ], parse "/admissions/ranking?intake=3&yearLevel=8" )
        , test "a notice address is not a register address" <|
            \_ -> Expect.equal [ Notices, Register 5, Registers ] (List.map parse [ "/attendance/notices", "/attendance/lessons/5", "/attendance" ])
        , test "the portal pages need portal permissions; a child page belongs to the portal home" <|
            \_ ->
                Expect.equal ( [ Just "portal.read", Just "portal.read", Just "portal.reportAbsence" ], Portal )
                    ( List.map Route.permission [ Portal, PortalChild 2, PortalAbsence ], Route.section (PortalChild 2) )
        , test "a guardian may open the print page of a card, a teacher without reportcard.read may not" <|
            \_ -> Expect.equal [ True, False ] [ Route.allowed [ "portal.read" ] (PrintReportCard 3), Route.allowed [ "student.read" ] (PrintReportCard 3) ]
        , test "the batch print and the transcript need reportcard.read; a guardian does not have them" <|
            \_ ->
                Expect.equal ( [ PrintReportCards, PrintTranscript 7 ], [ False, False ], [ True, True ] )
                    ( List.map parse [ "/print/report-cards?term=2&group=4", "/print/transcript/7" ]
                    , List.map (Route.allowed [ "portal.read" ]) [ PrintReportCards, PrintTranscript 7 ]
                    , List.map (Route.allowed [ "reportcard.read" ]) [ PrintReportCards, PrintTranscript 7 ]
                    )
        , test "the form routes belong to the Students entry" <|
            \_ -> Expect.equal [ Students, Students ] (List.map Route.section [ StudentNew, StudentEdit 3 ])
        ]
