module Enter exposing (apply, cleanGuard, endSession, enter, signedOut, switchDemo, switched)

{-| What Main does around a page: opening the page of the current route, carrying out what a
page asked of Main, and the reset when the session ends. Split out of Main (the page list grows
with every slice); no behaviour of its own.
-}

import Api
import Api.Session exposing (Session)
import Browser.Navigation as Nav
import Chrome
import Context
import Json.Encode as Encode
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Settings as Settings
import Navigation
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
import Page.Gradebook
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
import Task
import Time
import Types exposing (Auth(..), Model, Msg(..), Page(..))
import Ui exposing (Effect(..))


nextKey : Model -> ( String, Model )
nextKey model =
    ( "campus-" ++ model.seed ++ "-" ++ String.fromInt model.counter, { model | counter = model.counter + 1 } )


{-| What a page asked of Main: leave the session, go to another address, or write the address
it is on (a list's query) without a new history entry.
-}
apply : Effect -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
apply effect ( model, cmd ) =
    case effect of
        NoEffect ->
            ( model, cmd )

        Unauthorized ->
            ( endSession model, cmd )

        GoTo url ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.navKey url ] )

        GoToAnnounce url title body ->
            let
                ( chrome, notice ) =
                    Chrome.announce title body model.chrome
            in
            ( { model | chrome = chrome }
            , Cmd.batch
                [ cmd
                , Cmd.map ChromeMsg notice
                , if url == Route.href model.route then
                    -- already there: the page changed under the person, so the focus starts over in it
                    Cmd.map ChromeMsg Chrome.focusShell

                  else
                    Nav.pushUrl model.navKey url
                ]
            )

        Notice title body ->
            let
                ( chrome, notice ) =
                    Chrome.announce title body model.chrome
            in
            ( { model | chrome = chrome }, Cmd.batch [ cmd, Cmd.map ChromeMsg notice ] )

        Caution title body ->
            let
                ( chrome, notice ) =
                    Chrome.caution title body model.chrome
            in
            ( { model | chrome = chrome }, Cmd.batch [ cmd, Cmd.map ChromeMsg notice ] )

        ClearNotices ->
            ( { model | chrome = Chrome.clearToasts model.chrome }, cmd )

        UndoNotice title body batch ->
            let
                ( chrome, notice ) =
                    Chrome.announceExcused model.settings title body batch model.chrome
            in
            ( { model | chrome = chrome }, Cmd.batch [ cmd, Cmd.map ChromeMsg notice ] )

        ReplaceUrl url ->
            ( model, Cmd.batch [ cmd, Nav.replaceUrl model.navKey url ] )


{-| The server ended the session under the person's hands: the sign-in page says so, and the draft of a student form is
kept for the same person. A page that asks for several things hears it several times, and the later ones change nothing.
After a press on "Sign out" it is what the person asked for.
-}
endSession : Model -> Model
endSession model =
    case model.auth of
        SignedIn session _ ->
            if model.leaving then
                signedOut model

            else
                let
                    out =
                        cleared model
                in
                { out
                    | page =
                        case model.page of
                            StudentFormPage _ ->
                                model.page

                            _ ->
                                NoPage
                    , signIn = Page.SignIn.ended (Settings.locale model.settings)
                    , guard = model.guard
                    , resume = Just session
                }

        _ ->
            model


{-| Back to the sign-in screen with nothing of the old session kept: what comes next is another person's, for all the
window knows. The address stays, so the person comes back to the page they were on.
-}
signedOut : Model -> Model
signedOut model =
    let
        out =
            cleared model
    in
    { out | resume = Nothing, mark = { person = model.mark.person + 1, signIns = model.mark.signIns, opened = model.mark.opened } }


cleared : Model -> Model
cleared model =
    { model
        | auth = SignedOut
        , signIn = Page.SignIn.init
        , chrome = Chrome.reset model.chrome
        , students = Page.Students.init
        , guard = cleanGuard model.guard
        , page = NoPage
        , leaving = False
    }


{-| "Switch demo user" in the user menu: ask the server for a session as another demo user.
-}
switchDemo : String -> Model -> ( Model, Cmd Msg )
switchDemo email model =
    ( model
    , Api.query
        { language = Context.language model.settings
        , path = "/api/demo-session"
        , body = Encode.object [ ( "email", Encode.string email ) ]
        , decoder = Api.Session.sessionDecoder
        , toMsg = GotSwitched
        }
    )


{-| The server switched the session: start over as a sign-in does. The address stays when the new
role may open it, else the person goes to their home page.
-}
switched : Session -> Model -> ( Model, Cmd Msg )
switched session model =
    let
        route =
            if Route.allowed session.permissions model.route then
                model.route

            else
                Route.home (session.guardianId /= Nothing)
    in
    ( signedOut { model | route = route }
    , Cmd.batch
        [ Task.perform (SessionAt session) Time.now
        , if route /= model.route then
            Nav.replaceUrl model.navKey (Route.href route)

          else
            Cmd.none
        ]
    )


{-| The guard forgets every form: the person gave the drafts up (or the session ended).
-}
cleanGuard : LeaveGuard.Guard String Route -> LeaveGuard.Guard String Route
cleanGuard guard =
    guard |> LeaveGuard.setDirty "student-form" False |> LeaveGuard.setDirty "course-form" False |> LeaveGuard.setDirty "application-form" False |> LeaveGuard.setDirty "roster-editor" False |> LeaveGuard.setDirty "register" False |> LeaveGuard.setDirty "admissions-import" False |> LeaveGuard.setDirty "gradebook-setup" False |> LeaveGuard.setDirty "gradebook" False |> LeaveGuard.setDirty "close-term" False |> LeaveGuard.setDirty "invoice-form" False |> LeaveGuard.setDirty "school-settings" False


{-| Start what the current page needs, when the user is signed in and may open it.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case model.auth of
        SignedIn session _ ->
            let
                context =
                    Context.fromSession model.settings session |> Context.withNarrow model.narrow

                ( nonce, counted ) =
                    nextKey model

                formPage id =
                    case model.page of
                        StudentFormPage kept ->
                            if Page.StudentForm.isFor id kept then
                                ( { shelled | page = model.page }, Cmd.none )

                            else
                                Page.StudentForm.init context nonce id |> openWith StudentFormPage StudentFormMsg open

                        _ ->
                            Page.StudentForm.init context nonce id |> openWith StudentFormPage StudentFormMsg open

                shelled =
                    { counted
                        | shell = AppShell.setPage (Navigation.entries model.settings session.permissions) (Route.section model.route) model.shell
                        , page = NoPage
                    }

                open page cmd =
                    ( { shelled | page = page }, cmd )

                printed =
                    Page.Print.init context model.route model.query |> openWith PrintPage PrintMsg open

                fees =
                    let
                        ( next, cmd, effect ) =
                            Page.Fees.enter context
                                nonce
                                model.route
                                model.query
                                (case model.page of
                                    FeesPage page ->
                                        Just page

                                    _ ->
                                        Nothing
                                )
                    in
                    apply effect ( { shelled | page = FeesPage next }, Cmd.map FeesMsg cmd )

                adminPage =
                    let
                        kept =
                            case model.page of
                                AdminPage page ->
                                    Just page

                                _ ->
                                    Nothing

                        ( next, cmd, effect ) =
                            Page.Admin.enter context nonce model.route model.query kept
                    in
                    apply effect ( { shelled | page = AdminPage next }, Cmd.map AdminMsg cmd )

                portalPage =
                    Page.Portal.enter context
                        nonce
                        model.route
                        model.query
                        (case model.page of
                            PortalPage page ->
                                Just page

                            _ ->
                                Nothing
                        )
                        |> openWith PortalPage PortalMsg open

                messagesPage =
                    let
                        kept =
                            case model.page of
                                MessagesPage page ->
                                    Just page

                                _ ->
                                    Nothing

                        ( next, cmd, effect ) =
                            Page.Messages.enter context nonce model.route model.query kept
                    in
                    apply effect ( { shelled | page = MessagesPage next }, Cmd.map MessagesMsg cmd )
            in
            if model.route == Route.Start && session.guardianId /= Nothing then
                -- a guardian has no start page: the portal is the home
                enter { model | route = Route.Portal }
                    |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Nav.replaceUrl model.navKey (Route.href Route.Portal) ])

            else if not (Route.allowed session.permissions model.route) then
                ( shelled, Cmd.none )

            else
                case model.route of
                    Route.Start ->
                        Page.Start.init context |> openWith StartPage StartMsg open

                    Route.Students ->
                        let
                            ( next, cmd, effect ) =
                                Page.Students.enter context nonce model.query model.students
                        in
                        apply effect ( { shelled | students = next }, Cmd.map StudentsMsg cmd )

                    Route.StudentDetail id ->
                        (case model.page of
                            StudentPage kept ->
                                if kept.id == id then
                                    Page.Student.openTab context model.query kept

                                else
                                    Page.Student.init context nonce model.query id

                            _ ->
                                Page.Student.init context nonce model.query id
                        )
                            |> openWith StudentPage StudentMsg open

                    Route.StudentNew ->
                        formPage Nothing

                    Route.StudentEdit id ->
                        formPage (Just id)

                    Route.Guardians ->
                        -- a changed query of the open list keeps the list; any other page starts one
                        let
                            kept =
                                case model.page of
                                    GuardiansPage page ->
                                        page

                                    _ ->
                                        Page.Guardians.init

                            ( next, cmd, effect ) =
                                Page.Guardians.enter context model.query kept
                        in
                        apply effect ( { shelled | page = GuardiansPage next }, Cmd.map GuardiansMsg cmd )

                    Route.GuardianDetail id ->
                        (case model.page of
                            GuardianPage kept ->
                                if kept.id == id then
                                    Page.Guardian.openTab context model.query kept

                                else
                                    Page.Guardian.init context nonce model.query id

                            _ ->
                                Page.Guardian.init context nonce model.query id
                        )
                            |> openWith GuardianPage GuardianMsg open

                    Route.Courses ->
                        let
                            kept =
                                case model.page of
                                    CoursesPage page ->
                                        page

                                    _ ->
                                        Page.Courses.init

                            ( next, cmd, effect ) =
                                Page.Courses.enter context model.query kept
                        in
                        apply effect ( { shelled | page = CoursesPage next }, Cmd.map CoursesMsg cmd )

                    Route.CourseDetail id ->
                        Page.Course.init context id |> openWith CoursePage CourseMsg open

                    Route.CourseNew ->
                        Page.CourseForm.init context nonce Nothing |> openWith CourseFormPage CourseFormMsg open

                    Route.CourseEdit id ->
                        Page.CourseForm.init context nonce (Just id) |> openWith CourseFormPage CourseFormMsg open

                    Route.StaffList ->
                        let
                            kept =
                                case model.page of
                                    StaffPage page ->
                                        page

                                    _ ->
                                        Page.Staff.init nonce

                            ( next, cmd, effect ) =
                                Page.Staff.enter context model.query kept
                        in
                        apply effect ( { shelled | page = StaffPage next }, Cmd.map StaffMsg cmd )

                    Route.StaffDetail id ->
                        Page.StaffMember.init context nonce id |> openWith StaffMemberPage StaffMemberMsg open

                    Route.Rooms ->
                        Page.Rooms.init context nonce |> openWith RoomsPage RoomsMsg open

                    Route.Registers ->
                        Page.Registers.init context nonce |> openWith RegistersPage RegistersMsg open

                    Route.Register id ->
                        Page.Register.init context nonce id |> openWith RegisterPage RegisterMsg open

                    Route.Notices ->
                        Page.Notices.init context nonce model.query False |> openWith NoticesPage NoticesMsg open

                    Route.AbsenceLog ->
                        let
                            kept =
                                case model.page of
                                    AbsenceLogPage previous ->
                                        previous

                                    _ ->
                                        Page.AbsenceLog.init nonce

                            ( next, cmd, effect ) =
                                Page.AbsenceLog.enter context nonce model.query kept
                        in
                        apply effect ( { shelled | page = AbsenceLogPage next }, Cmd.map AbsenceLogMsg cmd )

                    Route.AttendanceReport ->
                        Page.AttendanceReport.init context |> openWith AttendanceReportPage AttendanceReportMsg open

                    Route.Gradebooks ->
                        Page.Gradebooks.init context |> openWith GradebooksPage GradebooksMsg open

                    Route.Cover ->
                        Page.Cover.init context nonce |> openWith CoverPage CoverMsg open

                    Route.TermCalendar ->
                        Page.TermCalendar.init context nonce |> openWith TermCalendarPage TermCalendarMsg open

                    Route.Admissions ->
                        admissions context nonce False model |> openWith AdmissionsPage AdmissionsMsg open

                    Route.AdmissionsRanking ->
                        admissions context nonce True model |> openWith AdmissionsPage AdmissionsMsg open

                    Route.AdmissionsImport ->
                        Page.AdmissionsImport.init context nonce |> openWith AdmissionsImportPage AdmissionsImportMsg open

                    Route.ApplicationNew ->
                        Page.ApplicationForm.init context nonce Nothing |> openWith ApplicationFormPage ApplicationFormMsg open

                    Route.ApplicationEdit id ->
                        Page.ApplicationForm.init context nonce (Just id) |> openWith ApplicationFormPage ApplicationFormMsg open

                    Route.Invoices ->
                        fees

                    Route.InvoiceNew ->
                        fees

                    Route.InvoiceEdit _ ->
                        fees

                    Route.InvoiceDetail _ ->
                        fees

                    Route.Payments ->
                        fees

                    Route.FeeItems ->
                        fees

                    Route.BillingRun ->
                        fees

                    Route.FeesReport ->
                        fees

                    Route.Followups ->
                        Page.Followups.init context nonce |> openWith FollowupsPage FollowupsMsg open

                    Route.Approvals ->
                        Page.Approvals.init context nonce |> openWith ApprovalsPage ApprovalsMsg open

                    Route.ReportCards ->
                        Page.ReportCards.init context nonce |> openWith ReportCardsPage ReportCardsMsg open

                    Route.ReportCard id ->
                        Page.ReportCard.init context nonce id |> openWith ReportCardPage ReportCardMsg open

                    Route.PrintReportCard _ ->
                        printed

                    Route.PrintReportCards ->
                        printed

                    Route.PrintTranscript _ ->
                        printed

                    Route.PrintInvoice _ ->
                        printed

                    Route.PrintStatement _ ->
                        printed

                    Route.GradesReport ->
                        Page.GradesReport.init context |> openWith GradesReportPage GradesReportMsg open

                    Route.CloseTerm id ->
                        Page.CloseTerm.init context nonce id |> openWith CloseTermPage CloseTermMsg open

                    Route.Gradebook id ->
                        Page.Gradebook.init context nonce id |> openWith GradebookPage GradebookMsg open

                    Route.GradebookSetup id ->
                        Page.GradebookSetup.init context nonce id |> openWith GradebookSetupPage GradebookSetupMsg open

                    Route.NoticeNew ->
                        Page.Notices.init context nonce model.query True |> openWith NoticesPage NoticesMsg open

                    Route.TimetableClashes ->
                        Page.Clashes.init context |> openWith ClashesPage ClashesMsg open

                    Route.Timetable ->
                        let
                            kept =
                                case model.page of
                                    TimetablePage page ->
                                        page

                                    _ ->
                                        Page.Timetable.init nonce

                            ( next, cmd, effect ) =
                                Page.Timetable.enter context model.query kept
                        in
                        apply effect ( { shelled | page = TimetablePage next }, Cmd.map TimetableMsg cmd )

                    Route.Sections ->
                        let
                            kept =
                                case model.page of
                                    SectionsPage page ->
                                        page

                                    _ ->
                                        Page.Sections.init

                            ( next, cmd, effect ) =
                                Page.Sections.enter context model.query kept
                        in
                        apply effect ( { shelled | page = SectionsPage next }, Cmd.map SectionsMsg cmd )

                    Route.SectionDetail id ->
                        (case model.page of
                            SectionPage kept ->
                                if kept.id == id then
                                    Page.Section.openTab model.query kept

                                else
                                    Page.Section.init context nonce model.query id

                            _ ->
                                Page.Section.init context nonce model.query id
                        )
                            |> openWith SectionPage SectionMsg open

                    Route.SectionRoster id ->
                        Page.Roster.init context nonce id |> openWith RosterPage RosterMsg open

                    Route.Search ->
                        let
                            kept =
                                case model.page of
                                    SearchPage page ->
                                        page

                                    _ ->
                                        Page.Search.init
                        in
                        Page.Search.enter context model.query kept |> openWith SearchPage SearchMsg open

                    Route.Portal ->
                        portalPage

                    Route.PortalChild _ ->
                        portalPage

                    Route.PortalAbsence ->
                        portalPage

                    Route.PortalMessages ->
                        messagesPage

                    Route.Messages ->
                        messagesPage

                    Route.MessageNew ->
                        messagesPage

                    Route.MessageDetail _ ->
                        messagesPage

                    Route.AdminUsers ->
                        adminPage

                    Route.AdminRoles ->
                        adminPage

                    Route.AuditLog ->
                        adminPage

                    Route.AdminSchool ->
                        adminPage

                    Route.Settings ->
                        ( shelled, Cmd.none )

                    Route.NotFound ->
                        ( shelled, Cmd.none )

        _ ->
            ( model, Cmd.none )


openWith : (pageModel -> Page) -> (pageMsg -> Msg) -> (Page -> Cmd Msg -> ( Model, Cmd Msg )) -> ( pageModel, Cmd pageMsg ) -> ( Model, Cmd Msg )
openWith toPage toMsg open ( page, cmd ) =
    open (toPage page) (Cmd.map toMsg cmd)


{-| The board and the ranking are one page: going from one to the other keeps what is read.
-}
admissions : Context.Context -> String -> Bool -> Model -> ( Page.Admissions.Model, Cmd Page.Admissions.Msg )
admissions context nonce ranking model =
    Page.Admissions.enter context
        ranking
        model.query
        (case model.page of
            AdmissionsPage page ->
                page

            _ ->
                Page.Admissions.init nonce
        )
