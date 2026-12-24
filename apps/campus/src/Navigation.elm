module Navigation exposing (entries)

{-| The side navigation: only screens that are built, and only those the role may open. A
guardian gets the portal navigation (Home, Settings).
-}

import Copy.Shell as Shell
import Klar.Icon as Icon
import Klar.Icon.People as PeopleIcons
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Route exposing (Route)
import RouteTitle


entries : Settings -> List String -> List (SideNav.Entry Route msg)
entries settings permissions =
    let
        locale =
            Settings.locale settings

        item route icon =
            SideNav.item Route.ids { key = route, label = RouteTitle.title locale route, href = Route.href route }
                |> SideNav.withIcon icon

        staff =
            List.member "student.read" permissions

        portal =
            List.member "portal.read" permissions
    in
    [ SideNav.section (Shell.navigation locale)
        ((if portal then
            [ item Route.Portal Icon.home, item Route.PortalAbsence Icon.fileText, item Route.PortalMessages Icon.mail ]

          else
            [ item Route.Start Icon.home ]
         )
            ++ (if staff then
                    [ item Route.Students Icon.users ]

                else
                    []
               )
            ++ (if List.member "guardian.read" permissions then
                    [ item Route.Guardians Icon.userCircle ]

                else
                    []
               )
            ++ (if List.member "admissions.read" permissions then
                    [ item Route.Admissions Icon.userPlus ]

                else
                    []
               )
            ++ (if List.member "course.read" permissions then
                    [ item Route.Courses Icon.book, item Route.Sections Icon.layers, item Route.Rooms Icon.building ]

                else
                    []
               )
            ++ (if List.member "timetable.read" permissions then
                    [ item Route.Timetable Icon.calendar ]

                else
                    []
               )
            ++ (if List.member "calendar.read" permissions then
                    [ item Route.TermCalendar Icon.calendar ]

                else
                    []
               )
            ++ (if List.member "timetable.write" permissions then
                    [ item Route.Cover Icon.userCheck ]

                else
                    []
               )
            ++ (if List.member "attendance.read" permissions then
                    [ item Route.Registers Icon.check, item Route.Notices Icon.fileText, item Route.AbsenceLog Icon.list, item Route.Followups Icon.users ]

                else
                    []
               )
            ++ (if List.member "message.read" permissions then
                    [ item Route.Messages Icon.mail ]

                else
                    []
               )
            ++ (if List.member "gradebook.read" permissions then
                    [ item Route.Gradebooks Icon.clipboard ]

                else
                    []
               )
            ++ (if List.member "grades.approve" permissions then
                    [ item Route.Approvals Icon.check ]

                else
                    []
               )
            ++ (if List.member "reportcard.read" permissions then
                    [ item Route.ReportCards Icon.fileText ]

                else
                    []
               )
            ++ (if List.member "report.read" permissions then
                    [ item Route.AttendanceReport Icon.barChart, item Route.GradesReport Icon.barChart ]

                else
                    []
               )
            ++ (if List.member "fees.read" permissions then
                    [ item Route.Invoices Icon.creditCard, item Route.Payments Icon.fileText, item Route.FeeItems Icon.list, item Route.FeesReport Icon.barChart ]

                else
                    []
               )
            ++ (if List.member "fees.run" permissions then
                    [ item Route.BillingRun Icon.receipt ]

                else
                    []
               )
            ++ (if List.member "staff.read" permissions then
                    [ item Route.StaffList PeopleIcons.userCog ]

                else
                    []
               )
            ++ (if List.member "user.admin" permissions then
                    [ item Route.AdminUsers Icon.key, item Route.AdminRoles Icon.shieldCheck ]

                else
                    []
               )
            ++ (if List.member "audit.read" permissions then
                    [ item Route.AuditLog Icon.shield ]

                else
                    []
               )
            ++ (if List.member "school.settings" permissions then
                    [ item Route.AdminSchool Icon.settings ]

                else
                    []
               )
            ++ (if staff then
                    [ item Route.Search Icon.search ]

                else
                    []
               )
            ++ [ item Route.Settings Icon.settings ]
        )
    ]
