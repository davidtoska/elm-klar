module Types exposing (Auth(..), Model, Msg(..), Page(..), clockOf, env, permissions)

{-| The model and the messages of the application, apart from `Main` so that the update and the
view can be in different modules. Nothing here does anything.
-}

import Api
import Api.Session exposing (DemoUser, Session)
import Browser
import Browser.Navigation as Nav
import Chrome
import Clock exposing (Clock)
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
import Klar.Settings as Settings exposing (Settings)
import Page.AbsenceLog
import Page.Admin
import Page.Admissions
import Page.AdmissionsImport
import Page.ApplicationForm
import Page.Approvals
import Page.AttendanceReport
import Page.Clashes
import Page.CloseTerm
import Page.Course
import Page.CourseForm
import Page.Courses
import Page.Cover
import Page.Fees
import Page.Followups
import Page.GradebookModel
import Page.GradebookSetup
import Page.Gradebooks
import Page.GradesReport
import Page.Guardian
import Page.Guardians
import Page.Messages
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
import Route exposing (Route)
import Time


type Auth
    = Checking
    | SignedOut
    | SignedIn Session Clock


type Page
    = NoPage
    | StartPage Page.Start.Model
    | StudentPage Page.Student.Model
    | StudentFormPage Page.StudentForm.Model
    | PortalPage Page.Portal.Model
    | MessagesPage Page.Messages.Model
    | GuardiansPage Page.Guardians.Model
    | GuardianPage Page.Guardian.Model
    | CoursesPage Page.Courses.Model
    | CoursePage Page.Course.Model
    | CourseFormPage Page.CourseForm.Model
    | StaffPage Page.Staff.Model
    | StaffMemberPage Page.StaffMember.Model
    | RoomsPage Page.Rooms.Model
    | AdminPage Page.Admin.Model
    | TimetablePage Page.Timetable.Model
    | ClashesPage Page.Clashes.Model
    | RegistersPage Page.Registers.Model
    | NoticesPage Page.Notices.Model
    | AbsenceLogPage Page.AbsenceLog.Model
    | AttendanceReportPage Page.AttendanceReport.Model
    | GradebooksPage Page.Gradebooks.Model
    | GradebookSetupPage Page.GradebookSetup.Model
    | GradebookPage Page.GradebookModel.Model
    | ApprovalsPage Page.Approvals.Model
    | FollowupsPage Page.Followups.Model
    | CoverPage Page.Cover.Model
    | TermCalendarPage Page.TermCalendar.Model
    | AdmissionsPage Page.Admissions.Model
    | ApplicationFormPage Page.ApplicationForm.Model
    | AdmissionsImportPage Page.AdmissionsImport.Model
    | CloseTermPage Page.CloseTerm.Model
    | ReportCardsPage Page.ReportCards.Model
    | ReportCardPage Page.ReportCard.Model
    | FeesPage Page.Fees.Model
    | PrintPage Page.Print.Model
    | GradesReportPage Page.GradesReport.Model
    | RegisterPage Page.Register.Model
    | SectionsPage Page.Sections.Model
    | SectionPage Page.Section.Model
    | RosterPage Page.Roster.Model
    | SearchPage Page.Search.Model


type alias Model =
    { route : Route
    , settings : Settings
    , shell : AppShell.State Route
    , navKey : Nav.Key
    , auth : Auth
    , seed : String
    , counter : Int
    , query : String
    , browserNow : Time.Posix
    , narrow : Bool
    , demoUsers : List DemoUser
    , signIn : Page.SignIn.Model
    , userMenu : Menu.State
    , chrome : Chrome.State
    , students : Page.Students.Model
    , guard : LeaveGuard.Guard String Route
    , page : Page
    }


type Msg
    = LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | Navigate String
    | StudentFormMsg Page.StudentForm.Msg
    | ShellMsg AppShell.Msg
    | UserMenuMsg Menu.Msg
    | ChromeMsg Chrome.Msg
    | GotSession (Result Api.Failure Session)
    | SessionAt Session Time.Posix
    | GotDemoUsers (Result Api.Failure (List DemoUser))
    | SignInMsg Page.SignIn.Msg
    | SignOutClicked
    | SwitchDemo String
    | GotSwitched (Result Api.Failure Session)
    | GotSignOut (Result Api.Failure ())
    | PreferencesSaved (Result Api.Failure ())
    | StartMsg Page.Start.Msg
    | StudentsMsg Page.Students.Msg
    | StudentMsg Page.Student.Msg
    | PortalMsg Page.Portal.Msg
    | MessagesMsg Page.Messages.Msg
    | GuardiansMsg Page.Guardians.Msg
    | GuardianMsg Page.Guardian.Msg
    | CoursesMsg Page.Courses.Msg
    | CourseMsg Page.Course.Msg
    | CourseFormMsg Page.CourseForm.Msg
    | StaffMsg Page.Staff.Msg
    | StaffMemberMsg Page.StaffMember.Msg
    | RoomsMsg Page.Rooms.Msg
    | AdminMsg Page.Admin.Msg
    | TimetableMsg Page.Timetable.Msg
    | ClashesMsg Page.Clashes.Msg
    | RegistersMsg Page.Registers.Msg
    | NoticesMsg Page.Notices.Msg
    | AbsenceLogMsg Page.AbsenceLog.Msg
    | AttendanceReportMsg Page.AttendanceReport.Msg
    | GradebooksMsg Page.Gradebooks.Msg
    | GradebookSetupMsg Page.GradebookSetup.Msg
    | GradebookMsg Page.GradebookModel.Msg
    | ApprovalsMsg Page.Approvals.Msg
    | FollowupsMsg Page.Followups.Msg
    | CoverMsg Page.Cover.Msg
    | TermCalendarMsg Page.TermCalendar.Msg
    | AdmissionsMsg Page.Admissions.Msg
    | ApplicationFormMsg Page.ApplicationForm.Msg
    | AdmissionsImportMsg Page.AdmissionsImport.Msg
    | CloseTermMsg Page.CloseTerm.Msg
    | ReportCardsMsg Page.ReportCards.Msg
    | ReportCardMsg Page.ReportCard.Msg
    | FeesMsg Page.Fees.Msg
    | PrintMsg Page.Print.Msg
    | GradesReportMsg Page.GradesReport.Msg
    | RegisterMsg Page.Register.Msg
    | SectionsMsg Page.Sections.Msg
    | SectionMsg Page.Section.Msg
    | RosterMsg Page.Roster.Msg
    | SearchMsg Page.Search.Msg
    | SettingsMsg Page.Settings.Msg
    | Tick Time.Posix
    | GotNow Time.Posix
    | Resized Int


clockOf : Auth -> Maybe Clock
clockOf auth =
    case auth of
        SignedIn _ clock ->
            Just clock

        _ ->
            Nothing


permissions : Model -> List String
permissions model =
    case model.auth of
        SignedIn session _ ->
            session.permissions

        _ ->
            []


{-| What the chrome needs: the settings, the permissions and the page the person is on.
-}
env : Model -> Chrome.Env
env model =
    Chrome.forPerson model.settings model.seed (permissions model) model.route
