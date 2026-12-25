module View exposing (view)

{-| The document of the application: the sign-in page, the frame and the page the route opens.
`Main` does the updating; this module only draws what the model says.
-}

import Api.Session exposing (Session)
import Browser
import Chrome
import Context exposing (Context)
import Copy
import Copy.Shell as Shell
import Frame
import Html exposing (Html)
import Html.Attributes
import Klar
import Klar.LeaveGuard as LeaveGuard
import Klar.Overlay as Overlay
import Klar.Settings as Settings
import Klar.Theme as Theme
import Page.AbsenceLog
import Page.Admin
import Page.Admissions
import Page.AdmissionsImport
import Page.ApplicationForm
import Page.Approvals
import Page.AttendanceReport
import Page.Checking
import Page.Clashes
import Page.CloseTerm
import Page.Course
import Page.CourseForm
import Page.Courses
import Page.Cover
import Page.Fees
import Page.Followups
import Page.Gradebook
import Page.GradebookSetup
import Page.Gradebooks
import Page.GradesReport
import Page.Guardian
import Page.Guardians
import Page.Messages
import Page.NoAccess
import Page.NotFound
import Page.Notices
import Page.Portal
import Page.Print
import Page.Register
import Page.Registers
import Page.ReportCard
import Page.ReportCards
import Page.Rooms
import Page.Roster
import Page.Search
import Page.Section
import Page.Sections
import Page.Settings
import Page.SignIn
import Page.Staff
import Page.StaffMember
import Page.Start
import Page.Student
import Page.StudentForm
import Page.Students
import Page.TermCalendar
import Page.Timetable
import Route
import RouteTitle
import Types exposing (Auth(..), Model, Msg(..), Page(..))


view : Model -> Browser.Document Msg
view model =
    let
        locale =
            Settings.locale model.settings
    in
    { title =
        (case model.auth of
            SignedIn _ _ ->
                RouteTitle.title locale model.route

            _ ->
                Shell.signIn locale
        )
            ++ " - "
            ++ Copy.appName locale
    , body =
        [ Klar.stylesheetFor
            (if isPrint model.route then
                Settings.withMode Theme.Light model.settings

             else
                model.settings
            )
        , case model.auth of
            Checking ->
                Page.Checking.view model.settings locale

            SignedOut ->
                Html.map SignInMsg (Page.SignIn.view model.settings model.demoUsers model.signIn)

            SignedIn session _ ->
                if isPrint model.route then
                    viewPrint model session

                else
                    viewShell model session
        ]
    }


{-| A document with no shell: the print route draws the page alone, in the light theme.
-}
viewPrint : Model -> Session -> Html Msg
viewPrint model session =
    let
        context =
            Context.fromSession model.settings model.seed session
    in
    case model.page of
        PrintPage page ->
            Html.map PrintMsg (Page.Print.view context page)

        _ ->
            -- an address the role may not open has no page: say so, with the way back
            case ( Route.allowed session.permissions model.route, Route.permission model.route ) of
                ( False, Just permission ) ->
                    Page.NoAccess.view context permission

                _ ->
                    Html.text ""


isPrint : Route.Route -> Bool
isPrint route =
    case route of
        Route.PrintReportCard _ ->
            True

        Route.PrintReportCards ->
            True

        Route.PrintTranscript _ ->
            True

        Route.PrintInvoice _ ->
            True

        Route.PrintStatement _ ->
            True

        _ ->
            False


viewShell : Model -> Session -> Html Msg
viewShell model session =
    Frame.view
        { settings = model.settings
        , session = session
        , route = model.route
        , pageKey = pageKey model.route
        , shell = model.shell
        , userMenu = model.userMenu
        , toShell = ShellMsg
        , toUserMenu = UserMenuMsg
        , signOut = SignOutClicked
        , demoUsers = model.demoUsers
        , switchTo = SwitchDemo
        , shortcuts = Html.Attributes.map ChromeMsg (Chrome.listen (Types.env model) model.chrome)
        , bell = Html.map ChromeMsg (Chrome.bell (Types.env model) model.chrome)
        , overlays =
            LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard
                :: (if model.route == Route.Students then
                        List.map (Overlay.map StudentsMsg) (Page.Students.overlays model.settings model.students)

                    else
                        []
                   )
                ++ (case model.page of
                        GuardianPage page ->
                            List.map (Overlay.map GuardianMsg) (Page.Guardian.overlays (Context.fromSession model.settings model.seed session) page)

                        StaffMemberPage page ->
                            List.map (Overlay.map StaffMemberMsg) (Page.StaffMember.overlays (Context.fromSession model.settings model.seed session) page)

                        StaffPage page ->
                            List.map (Overlay.map StaffMsg) (Page.Staff.overlays (Context.fromSession model.settings model.seed session) page)

                        RoomsPage page ->
                            List.map (Overlay.map RoomsMsg) (Page.Rooms.overlays (Context.fromSession model.settings model.seed session) page)

                        AdminPage page ->
                            List.map (Overlay.map AdminMsg) (Page.Admin.overlays (Context.fromSession model.settings model.seed session) page)

                        TimetablePage page ->
                            List.map (Overlay.map TimetableMsg) (Page.Timetable.overlays (Context.fromSession model.settings model.seed session) page)

                        StudentPage page ->
                            List.map (Overlay.map StudentMsg) (Page.Student.overlays (Context.fromSession model.settings model.seed session) page)

                        AbsenceLogPage page ->
                            List.map (Overlay.map AbsenceLogMsg) (Page.AbsenceLog.overlays model.settings page)

                        MessagesPage page ->
                            List.map (Overlay.map MessagesMsg) (Page.Messages.overlays (Context.fromSession model.settings model.seed session) page)

                        CoverPage page ->
                            List.map (Overlay.map CoverMsg) (Page.Cover.overlays (Context.fromSession model.settings model.seed session) page)

                        TermCalendarPage page ->
                            List.map (Overlay.map TermCalendarMsg) (Page.TermCalendar.overlays (Context.fromSession model.settings model.seed session) page)

                        AdmissionsPage page ->
                            List.map (Overlay.map AdmissionsMsg) (Page.Admissions.overlays (Context.fromSession model.settings model.seed session |> Context.withNarrow model.narrow) page)

                        NoticesPage page ->
                            List.map (Overlay.map NoticesMsg) (Page.Notices.overlays (Context.fromSession model.settings model.seed session) page)

                        ReportCardsPage page ->
                            List.map (Overlay.map ReportCardsMsg) (Page.ReportCards.overlays (Context.fromSession model.settings model.seed session) page)

                        FeesPage page ->
                            List.map (Overlay.map FeesMsg) (Page.Fees.overlays (Context.fromSession model.settings model.seed session) page)

                        ReportCardPage page ->
                            List.map (Overlay.map ReportCardMsg) (Page.ReportCard.overlays (Context.fromSession model.settings model.seed session) page)

                        SectionPage page ->
                            List.map (Overlay.map SectionMsg) (Page.Section.overlays (Context.fromSession model.settings model.seed session) page)

                        _ ->
                            []
                   )
                ++ List.map (Overlay.map ChromeMsg) (Chrome.overlays (Types.env model) model.chrome)
        }
        (viewPage model session)


{-| What `AppShell.pageKey` gets: the path of the page, so that a page leaves with its own elements and a
message of its last field never reaches the page after it. Two addresses that are one page have one key.
-}
pageKey : Route.Route -> String
pageKey route =
    case route of
        Route.AdmissionsRanking ->
            Route.href Route.Admissions

        Route.NoticeNew ->
            Route.href Route.Notices

        _ ->
            Route.href route


viewPage : Model -> Session -> Html Msg
viewPage model session =
    let
        context =
            Context.fromSession model.settings model.seed session |> Context.withNarrow model.narrow
    in
    case Route.permission model.route of
        Just permission ->
            if List.member permission session.permissions then
                viewOpen model context

            else
                Page.NoAccess.view context permission

        Nothing ->
            viewOpen model context


viewOpen : Model -> Context -> Html Msg
viewOpen model context =
    case ( model.route, model.page ) of
        ( Route.Students, _ ) ->
            Html.map StudentsMsg (Page.Students.view context model.students)

        ( Route.Settings, _ ) ->
            Html.map SettingsMsg (Page.Settings.view context)

        ( Route.NotFound, _ ) ->
            Page.NotFound.view context

        ( _, StartPage page ) ->
            Html.map StartMsg (Page.Start.view context page)

        ( _, StudentPage page ) ->
            Html.map StudentMsg (Page.Student.view context page)

        ( _, StudentFormPage page ) ->
            Html.map StudentFormMsg (Page.StudentForm.view context page)

        ( _, GuardiansPage page ) ->
            Html.map GuardiansMsg (Page.Guardians.view context page)

        ( _, GuardianPage page ) ->
            Html.map GuardianMsg (Page.Guardian.view context page)

        ( _, CoursesPage page ) ->
            Html.map CoursesMsg (Page.Courses.view context page)

        ( _, CoursePage page ) ->
            Html.map CourseMsg (Page.Course.view context page)

        ( _, CourseFormPage page ) ->
            Html.map CourseFormMsg (Page.CourseForm.view context page)

        ( _, StaffPage page ) ->
            Html.map StaffMsg (Page.Staff.view context page)

        ( _, StaffMemberPage page ) ->
            Html.map StaffMemberMsg (Page.StaffMember.view context page)

        ( _, RoomsPage page ) ->
            Html.map RoomsMsg (Page.Rooms.view context page)

        ( _, AdminPage page ) ->
            Html.map AdminMsg (Page.Admin.view context page)

        ( _, ClashesPage page ) ->
            Html.map ClashesMsg (Page.Clashes.view context page)

        ( _, AbsenceLogPage page ) ->
            Html.map AbsenceLogMsg (Page.AbsenceLog.view context page)

        ( _, AttendanceReportPage page ) ->
            Html.map AttendanceReportMsg (Page.AttendanceReport.view context page)

        ( _, TermCalendarPage page ) ->
            Html.map TermCalendarMsg (Page.TermCalendar.view context page)

        ( _, AdmissionsPage page ) ->
            Html.map AdmissionsMsg (Page.Admissions.view context page)

        ( _, AdmissionsImportPage page ) ->
            Html.map AdmissionsImportMsg (Page.AdmissionsImport.view context page)

        ( _, ApplicationFormPage page ) ->
            Html.map ApplicationFormMsg (Page.ApplicationForm.view context page)

        ( _, CoverPage page ) ->
            Html.map CoverMsg (Page.Cover.view context page)

        ( _, FollowupsPage page ) ->
            Html.map FollowupsMsg (Page.Followups.view context page)

        ( _, ApprovalsPage page ) ->
            Html.map ApprovalsMsg (Page.Approvals.view context page)

        ( _, ReportCardsPage page ) ->
            Html.map ReportCardsMsg (Page.ReportCards.view context page)

        ( _, ReportCardPage page ) ->
            Html.map ReportCardMsg (Page.ReportCard.view context page)

        ( _, GradesReportPage page ) ->
            Html.map GradesReportMsg (Page.GradesReport.view context page)

        ( _, FeesPage page ) ->
            Html.map FeesMsg (Page.Fees.view context page)

        ( _, PrintPage page ) ->
            Html.map PrintMsg (Page.Print.view context page)

        ( _, CloseTermPage page ) ->
            Html.map CloseTermMsg (Page.CloseTerm.view context page)

        ( _, GradebooksPage page ) ->
            Html.map GradebooksMsg (Page.Gradebooks.view context page)

        ( _, GradebookPage page ) ->
            Html.map GradebookMsg (Page.Gradebook.view context page)

        ( _, GradebookSetupPage page ) ->
            Html.map GradebookSetupMsg (Page.GradebookSetup.view context page)

        ( _, NoticesPage page ) ->
            Html.map NoticesMsg (Page.Notices.view context page)

        ( _, RegistersPage page ) ->
            Html.map RegistersMsg (Page.Registers.view context page)

        ( _, RegisterPage page ) ->
            Html.map RegisterMsg (Page.Register.view context page)

        ( _, TimetablePage page ) ->
            Html.map TimetableMsg (Page.Timetable.view context page)

        ( _, SectionsPage page ) ->
            Html.map SectionsMsg (Page.Sections.view context page)

        ( _, SectionPage page ) ->
            Html.map SectionMsg (Page.Section.view context page)

        ( _, RosterPage page ) ->
            Html.map RosterMsg (Page.Roster.view context page)

        ( _, SearchPage page ) ->
            Html.map SearchMsg (Page.Search.view context page)

        ( _, MessagesPage page ) ->
            Html.map MessagesMsg (Page.Messages.view context page)

        ( _, PortalPage page ) ->
            Html.map PortalMsg (Page.Portal.view context page)

        _ ->
            Html.text ""
