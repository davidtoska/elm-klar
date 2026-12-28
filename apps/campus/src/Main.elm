port module Main exposing (main)

{-| Campus: the school office system. Main owns the session, the shell and which page is open.
-}

import Api
import Api.Session exposing (Session)
import Browser
import Browser.Dom
import Browser.Events
import Browser.Navigation as Nav
import Chrome
import Clock
import Context exposing (Context)
import Copy.Shell as Copy
import Enter exposing (apply, cleanGuard, endSession, enter, signedOut)
import Flags
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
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
import Task
import Time
import Transport
import Types exposing (Auth(..), Mark, Model, Msg(..), Page(..), clockOf, env, isOfPageLeft, isOfWindow, permissions)
import Ui exposing (Effect(..))
import Url exposing (Url)
import View


port savePreferences : String -> Cmd msg


port printPage : () -> Cmd msg


main : Program Decode.Value Model Msg
main =
    Browser.application
        { init = init
        , view = View.view
        , update = update
        , subscriptions = subscriptions
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch [ Time.every 60000 Tick, Browser.Events.onResize (\width _ -> Resized width), Sub.map ChromeMsg (Chrome.subscription (env model) model.chrome) ]


init : Decode.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init raw url key =
    let
        flags =
            Flags.decode raw

        route =
            Route.parse url
    in
    ( { route = route
      , browser = flags.browser
      , settings = flags.settings
      , shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (Navigation.entries flags.settings []) (Route.section route)
      , navKey = key
      , auth = Checking
      , seed = flags.seed
      , counter = 0
      , query = Route.queryOf url
      , browserNow = Time.millisToPosix 0
      , narrow = False
      , demoUsers = []
      , signIn = Page.SignIn.init
      , userMenu = Menu.init "user-menu"
      , chrome = Chrome.init flags.seed
      , students = Page.Students.init
      , guard = LeaveGuard.initAt "leave-guard" key Route.parse url
      , page = NoPage
      , keys = KlarApi.keys flags.seed
      , resume = Nothing
      , leaving = False
      , mark = { person = 0, signIns = 0, opened = 0 }
      }
    , Cmd.batch
        [ Api.get (Context.language flags.settings) "/api/session" Api.Session.sessionDecoder GotSession
        , Api.get (Context.language flags.settings) "/api/demo-users" Api.Session.demoUsersDecoder GotDemoUsers
        , Task.perform GotNow Time.now
        , Task.perform (\viewport -> Resized (round viewport.viewport.width)) Browser.Dom.getViewport
        ]
    )


{-| Every command is marked with the person and the sign-in it was sent in, so that `late` can tell what comes back
after another sign-in. An answer to a page that was left says nothing of the page that is open now: it must not mark
another form as saved, or leave it.
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        ( next, cmd ) =
            step msg model
    in
    ( next, Cmd.map (From next.mark) cmd )


{-| An answer to what was asked before the last sign-in, or before a sign-out. It must be neither shown to the next
person nor saved as theirs, and the end of that session is not the end of this one. A page that was open is gone, also
for the same person, so its answers are dropped. The draft of a student form was kept, and gets its answer.
-}
late : Mark -> Msg -> Model -> ( Model, Cmd Msg )
late mark msg model =
    case msg of
        GotSignOut reply ->
            -- that session was over before this answer came, and somebody may have signed in since
            ( { model | keys = Tuple.first (KlarApi.settle reply model.keys) }, Cmd.none )

        PreferencesSaved reply ->
            ( { model | keys = Tuple.first (KlarApi.settle reply model.keys) }, Cmd.none )

        StudentFormMsg _ ->
            if mark.person == model.mark.person then
                let
                    ( next, cmd ) =
                        step msg model
                in
                case ( model.auth, next.auth ) of
                    ( SignedIn _ _, SignedOut ) ->
                        ( { model | page = next.page }, Cmd.none )

                    _ ->
                        ( next, cmd )

            else
                ( model, Cmd.none )

        _ ->
            if isOfWindow msg then
                step msg model

            else
                ( model, Cmd.none )


{-| The mark of the page of an address. A change of the query alone keeps the page.
-}
opening : Route -> Model -> Mark
opening route model =
    let
        mark =
            model.mark
    in
    if route == model.route then
        mark

    else
        { mark | opened = mark.opened + 1 }


step : Msg -> Model -> ( Model, Cmd Msg )
step msg model =
    case ( msg, model.page ) of
        ( From mark inner, _ ) ->
            if mark.opened /= model.mark.opened && isOfPageLeft inner then
                ( model, Cmd.none )

            else if mark.person == model.mark.person && mark.signIns == model.mark.signIns then
                step inner model

            else
                late mark inner model

        ( LinkClicked request, _ ) ->
            case request of
                Browser.Internal url ->
                    goTo (Route.parse url) (follow request model) model

                Browser.External _ ->
                    follow request model

        ( GuardMsg inner, _ ) ->
            let
                ( guard, cmd, decision ) =
                    LeaveGuard.update inner model.guard

                -- only a decision ("Leave") gives the draft up: the guard's own focus messages (a click on a
                -- link sends `Seen`) must not clear the mark, or the side menu would slip past the question
                clean =
                    case decision of
                        Just _ ->
                            cleanGuard guard

                        Nothing ->
                            guard
            in
            ( { model | guard = clean }
            , Cmd.batch [ Cmd.map GuardMsg cmd, decision |> Maybe.map (\d -> LeaveGuard.follow Route.href d clean) |> Maybe.withDefault Cmd.none ]
            )

        ( ShellMsg inner, _ ) ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell

                ( guard, guardCmd, change ) =
                    address |> Maybe.map (\url -> LeaveGuard.onUrlChange Route.parse url model.guard) |> Maybe.withDefault ( model.guard, Cmd.none, LeaveGuard.Unchanged )

                held =
                    { model | shell = shell, guard = guard }

                both next more =
                    ( next, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd, more ] )
            in
            case ( address, change ) of
                ( Just url, LeaveGuard.Unchanged ) ->
                    both held Cmd.none

                ( Just url, _ ) ->
                    if Route.parse url == model.route && Route.queryOf url == model.query then
                        both held Cmd.none

                    else
                        let
                            ( next, enterCmd ) =
                                enter
                                    { held
                                        | mark = opening (Route.parse url) model
                                        , route = Route.parse url
                                        , query = Route.queryOf url
                                        , guard = cleanGuard guard
                                        , shell = AppShell.setPage (Navigation.entries model.settings (permissions model)) (Route.section (Route.parse url)) shell
                                    }
                        in
                        both next enterCmd

                ( Nothing, _ ) ->
                    both held Cmd.none

        ( UserMenuMsg inner, _ ) ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        ( GotNow now, _ ) ->
            ( { model | browserNow = now }, Cmd.none )

        ( Resized width, _ ) ->
            ( { model | narrow = width < 700 }, Cmd.none )

        ( Tick now, _ ) ->
            ( { model | browserNow = now, settings = Clock.apply (clockOf model.auth) now model.settings }, Cmd.none )

        ( GotSession (Ok session), _ ) ->
            ( model, Task.perform (SessionAt session) Time.now )

        ( GotSession (Err _), _ ) ->
            ( { model | auth = SignedOut }, Cmd.none )

        ( SessionAt session now, _ ) ->
            startSession session now model

        ( GotDemoUsers (Ok users), _ ) ->
            ( { model | demoUsers = users }, Cmd.none )

        ( GotDemoUsers (Err _), _ ) ->
            ( model, Cmd.none )

        ( SignInMsg inner, _ ) ->
            let
                ( form, cmd, session ) =
                    Page.SignIn.update model.settings inner model.signIn
            in
            case session of
                Just signedIn ->
                    ( { model | signIn = form }, Task.perform (SessionAt signedIn) Time.now )

                Nothing ->
                    ( { model | signIn = form }, Cmd.map SignInMsg cmd )

        ( SwitchDemo email, _ ) ->
            Enter.switchDemo email model

        ( GotSwitched (Ok session), _ ) ->
            Enter.switched session model

        ( GotSwitched (Err problem), _ ) ->
            ( model, Cmd.none )
                |> apply (Caution (Copy.notSwitched (Settings.locale model.settings)) (Api.reason (Settings.locale model.settings) problem))

        ( SignOutClicked, _ ) ->
            let
                -- a later sign-out ends another session, so it is another write
                ( keys, sending ) =
                    Api.writeAnew
                        { language = Context.language model.settings
                        , method = "DELETE"
                        , path = "/api/session"
                        , body = Nothing
                        , decoder = Decode.succeed ()
                        , toMsg = GotSignOut
                        }
                        model.keys
            in
            ( { model | keys = keys, leaving = True }, sending )

        ( GotSignOut reply, _ ) ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                next =
                    { model | keys = keys, leaving = False }
            in
            case ( result, Ui.ended result ) of
                ( Err problem, NoEffect ) ->
                    -- the session is still open on the server, so the page stays
                    ( next, Cmd.none )
                        |> apply (Caution (Copy.stillSignedIn (Settings.locale model.settings)) (Api.reason (Settings.locale model.settings) problem))

                _ ->
                    ( signedOut next, Cmd.none )

        ( PreferencesSaved reply, _ ) ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( chrome, cmd ) =
                    Chrome.saved model.settings result model.chrome
            in
            apply (Ui.ended result) ( { model | chrome = chrome, keys = keys }, Cmd.map ChromeMsg cmd )

        ( ChromeMsg inner, _ ) ->
            let
                ( chrome, cmd, command ) =
                    Chrome.update (env model) inner model.chrome

                next =
                    { model | chrome = chrome }
            in
            case command of
                Just (Chrome.Open route) ->
                    goTo route ( next, Cmd.batch [ Cmd.map ChromeMsg cmd, Nav.pushUrl model.navKey (Route.href route) ] ) next

                Just (Chrome.Step n) ->
                    step (TimetableMsg (Page.Timetable.stepKey n)) next
                        |> Tuple.mapSecond (\stepping -> Cmd.batch [ Cmd.map ChromeMsg cmd, stepping ])

                Just Chrome.Changed ->
                    step (StartMsg Page.Start.refresh) next
                        |> Tuple.mapSecond (\refreshing -> Cmd.batch [ Cmd.map ChromeMsg cmd, refreshing ])

                Just Chrome.Undone ->
                    step (AbsenceLogMsg Page.AbsenceLog.refresh) next
                        |> Tuple.mapSecond (\refreshing -> Cmd.batch [ Cmd.map ChromeMsg cmd, refreshing ])

                Just Chrome.SaveForm ->
                    (case model.page of
                        RegisterPage _ ->
                            step (RegisterMsg Page.Register.save) next

                        CourseFormPage _ ->
                            step (CourseFormMsg Page.CourseForm.save) next

                        ApplicationFormPage _ ->
                            step (ApplicationFormMsg Page.ApplicationForm.save) next

                        GradebookPage _ ->
                            step (GradebookMsg Page.Gradebook.save) next

                        FeesPage _ ->
                            step (FeesMsg Page.Fees.save) next

                        GradebookSetupPage _ ->
                            step (GradebookSetupMsg Page.GradebookSetup.save) next

                        _ ->
                            step (StudentFormMsg Page.StudentForm.save) next
                    )
                        |> Tuple.mapSecond (\saving -> Cmd.batch [ Cmd.map ChromeMsg cmd, saving ])

                Just Chrome.Ended ->
                    ( endSession next, Cmd.map ChromeMsg cmd )

                Nothing ->
                    ( next, Cmd.map ChromeMsg cmd )

        ( StudentFormMsg inner, StudentFormPage page ) ->
            withDraftContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.StudentForm.update context inner page
                    in
                    embed StudentFormPage
                        StudentFormMsg
                        ( next, cmd, effect )
                        { model | guard = LeaveGuard.setDirty "student-form" (Page.StudentForm.isDirty next) model.guard }
                )

        ( StartMsg inner, StartPage page ) ->
            withContext model (\context -> embed StartPage StartMsg (Page.Start.update context inner page) model)

        ( AdminMsg inner, AdminPage page ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.Admin.update context inner page
                    in
                    embed AdminPage AdminMsg ( next, cmd, effect ) { model | guard = LeaveGuard.setDirty "school-settings" (Page.Admin.isDirty context next) model.guard }
                )

        ( StudentsMsg inner, _ ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.Students.update context inner model.students
                    in
                    apply effect ( { model | students = next }, Cmd.map StudentsMsg cmd )
                )

        ( StudentMsg inner, StudentPage page ) ->
            withContext model (\context -> embed StudentPage StudentMsg (Page.Student.update context inner page) model)

        ( GuardiansMsg inner, GuardiansPage page ) ->
            withContext model (\context -> embed GuardiansPage GuardiansMsg (Page.Guardians.update context inner page) model)

        ( GuardianMsg inner, GuardianPage page ) ->
            withContext model (\context -> embed GuardianPage GuardianMsg (Page.Guardian.update context inner page) model)

        ( CoursesMsg inner, CoursesPage page ) ->
            withContext model (\context -> embed CoursesPage CoursesMsg (Page.Courses.update context inner page) model)

        ( CourseMsg inner, CoursePage page ) ->
            withContext model (\context -> embed CoursePage CourseMsg (Page.Course.update context inner page) model)

        ( CourseFormMsg inner, CourseFormPage page ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.CourseForm.update context inner page
                    in
                    embed CourseFormPage
                        CourseFormMsg
                        ( next, cmd, effect )
                        { model | guard = LeaveGuard.setDirty "course-form" (Page.CourseForm.isDirty next) model.guard }
                )

        ( StaffMsg inner, StaffPage page ) ->
            withContext model (\context -> embed StaffPage StaffMsg (Page.Staff.update context inner page) model)

        ( StaffMemberMsg inner, StaffMemberPage page ) ->
            withContext model (\context -> embed StaffMemberPage StaffMemberMsg (Page.StaffMember.update context inner page) model)

        ( RoomsMsg inner, RoomsPage page ) ->
            withContext model (\context -> embed RoomsPage RoomsMsg (Page.Rooms.update context inner page) model)

        ( RegistersMsg inner, RegistersPage page ) ->
            withContext model (\context -> embed RegistersPage RegistersMsg (Page.Registers.update context inner page) model)

        ( AbsenceLogMsg inner, AbsenceLogPage page ) ->
            withContext model (\context -> embed AbsenceLogPage AbsenceLogMsg (Page.AbsenceLog.update context inner page) model)

        ( AttendanceReportMsg inner, AttendanceReportPage page ) ->
            withContext model (\context -> embed AttendanceReportPage AttendanceReportMsg (Page.AttendanceReport.update context inner page) model)

        ( CoverMsg inner, CoverPage page ) ->
            withContext model (\context -> embed CoverPage CoverMsg (Page.Cover.update context inner page) model)

        ( TermCalendarMsg inner, TermCalendarPage page ) ->
            withContext model (\context -> embed TermCalendarPage TermCalendarMsg (Page.TermCalendar.update context inner page) model)

        ( AdmissionsMsg inner, AdmissionsPage page ) ->
            withContext model (\context -> embed AdmissionsPage AdmissionsMsg (Page.Admissions.update context inner page) model)

        ( AdmissionsImportMsg inner, AdmissionsImportPage page ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.AdmissionsImport.update context inner page
                    in
                    embed AdmissionsImportPage AdmissionsImportMsg ( next, cmd, effect ) { model | guard = LeaveGuard.setDirty "admissions-import" (Page.AdmissionsImport.isDirty next) model.guard }
                )

        ( ApplicationFormMsg inner, ApplicationFormPage page ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.ApplicationForm.update context inner page
                    in
                    embed ApplicationFormPage
                        ApplicationFormMsg
                        ( next, cmd, effect )
                        { model | guard = LeaveGuard.setDirty "application-form" (Page.ApplicationForm.isDirty next) model.guard }
                )

        ( FeesMsg inner, FeesPage page ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.Fees.update context inner page
                    in
                    embed FeesPage FeesMsg ( next, cmd, effect ) { model | guard = LeaveGuard.setDirty "invoice-form" (Page.Fees.isDirty next) model.guard }
                )

        ( FollowupsMsg inner, FollowupsPage page ) ->
            withContext model (\context -> embed FollowupsPage FollowupsMsg (Page.Followups.update context inner page) model)

        ( ApprovalsMsg inner, ApprovalsPage page ) ->
            withContext model (\context -> embed ApprovalsPage ApprovalsMsg (Page.Approvals.update context inner page) model)

        ( ReportCardsMsg inner, ReportCardsPage page ) ->
            withContext model (\context -> embed ReportCardsPage ReportCardsMsg (Page.ReportCards.update context inner page) model)

        ( ReportCardMsg inner, ReportCardPage page ) ->
            withContext model (\context -> embed ReportCardPage ReportCardMsg (Page.ReportCard.update context inner page) model)

        ( GradesReportMsg inner, GradesReportPage page ) ->
            withContext model (\context -> embed GradesReportPage GradesReportMsg (Page.GradesReport.update context inner page) model)

        ( PrintMsg Page.Print.PrintClicked, _ ) ->
            ( model, printPage () )

        ( PrintMsg inner, PrintPage page ) ->
            withContext model (\context -> embed PrintPage PrintMsg (Page.Print.update context model.route model.query inner page) model)

        ( CloseTermMsg inner, CloseTermPage page ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.CloseTerm.update context inner page
                    in
                    embed CloseTermPage CloseTermMsg ( next, cmd, effect ) { model | guard = LeaveGuard.setDirty "close-term" (Page.CloseTerm.isDirty next) model.guard }
                )

        ( GradebooksMsg inner, GradebooksPage page ) ->
            withContext model (\context -> embed GradebooksPage GradebooksMsg (Page.Gradebooks.update context inner page) model)

        ( GradebookMsg inner, GradebookPage page ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.Gradebook.update context inner page
                    in
                    embed GradebookPage GradebookMsg ( next, cmd, effect ) { model | guard = LeaveGuard.setDirty "gradebook" (Page.Gradebook.isDirty next) model.guard }
                )

        ( GradebookSetupMsg inner, GradebookSetupPage page ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.GradebookSetup.update context inner page
                    in
                    embed GradebookSetupPage GradebookSetupMsg ( next, cmd, effect ) { model | guard = LeaveGuard.setDirty "gradebook-setup" (Page.GradebookSetup.isDirty next) model.guard }
                )

        ( NoticesMsg inner, NoticesPage page ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.Notices.update context inner page

                        ( embedded, embeddedCmd ) =
                            embed NoticesPage NoticesMsg ( next, cmd, effect ) model
                    in
                    -- "/attendance/notices/new" opens the form; when it closes the address is the list again
                    if model.route == Route.NoticeNew && Page.Notices.isOpen page && not (Page.Notices.isOpen next) then
                        ( embedded, Cmd.batch [ embeddedCmd, Nav.replaceUrl model.navKey (Route.href Route.Notices) ] )

                    else
                        ( embedded, embeddedCmd )
                )

        ( RegisterMsg inner, RegisterPage page ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.Register.update context inner page
                    in
                    embed RegisterPage RegisterMsg ( next, cmd, effect ) { model | guard = LeaveGuard.setDirty "register" (Page.Register.isDirty next) model.guard }
                )

        ( ClashesMsg inner, ClashesPage page ) ->
            withContext model (\context -> embed ClashesPage ClashesMsg (Page.Clashes.update context inner page) model)

        ( TimetableMsg inner, TimetablePage page ) ->
            withContext model (\context -> embed TimetablePage TimetableMsg (Page.Timetable.update context inner page) model)

        ( SectionsMsg inner, SectionsPage page ) ->
            withContext model (\context -> embed SectionsPage SectionsMsg (Page.Sections.update context inner page) model)

        ( RosterMsg inner, RosterPage page ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.Roster.update context inner page
                    in
                    embed RosterPage
                        RosterMsg
                        ( next, cmd, effect )
                        { model | guard = LeaveGuard.setDirty "roster-editor" (Page.Roster.isDirty next) model.guard }
                )

        ( SectionMsg inner, SectionPage page ) ->
            withContext model (\context -> embed SectionPage SectionMsg (Page.Section.update context inner page) model)

        ( SearchMsg inner, SearchPage page ) ->
            withContext model (\context -> embed SearchPage SearchMsg (Page.Search.update context inner page) model)

        ( MessagesMsg inner, MessagesPage page ) ->
            withContext model (\context -> embed MessagesPage MessagesMsg (Page.Messages.update context inner page) model)

        ( PortalMsg inner, PortalPage page ) ->
            withContext model (\context -> embed PortalPage PortalMsg (Page.Portal.update context inner page) model)

        ( SettingsMsg inner, _ ) ->
            let
                settings =
                    Page.Settings.update inner model.settings

                ( keys, request ) =
                    KlarApi.savePreferences settings model.keys
            in
            ( { model
                | settings = settings
                , keys = keys
                , shell = AppShell.setPage (Navigation.entries settings (permissions model)) (Route.section model.route) model.shell
              }
            , Cmd.batch
                [ savePreferences (Encode.encode 0 (Settings.encodePreferences settings))
                , Transport.send (Context.language settings) request PreferencesSaved
                ]
            )

        _ ->
            ( model, Cmd.none )


follow : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
follow request model =
    let
        ( shell, cmd ) =
            AppShell.follow request model.shell
    in
    ( { model | shell = shell }, Cmd.map ShellMsg cmd )


{-| Go on with `proceed` unless a student form holds unsaved work: then the guard asks first.
-}
goTo : Route -> ( Model, Cmd Msg ) -> Model -> ( Model, Cmd Msg )
goTo route proceed model =
    case LeaveGuard.request route model.guard of
        LeaveGuard.Proceed _ ->
            proceed

        LeaveGuard.Hold guard cmd ->
            ( { model | guard = guard }, Cmd.map GuardMsg cmd )


{-| A session arrived (the first check or a sign-in): build the school clock and the settings
(the person's stored preferences win over the browser's), then open the page of the address. After a session that
ended, somebody else gets nothing of the one before.
-}
startSession : Session -> Time.Posix -> Model -> ( Model, Cmd Msg )
startSession session now before =
    let
        model =
            if before.resume |> Maybe.map (\ended -> ended.user.id /= session.user.id) |> Maybe.withDefault False then
                signedOut before

            else
                before

        clock =
            Clock.fromSession now session

        stored =
            Clock.startSettings model.browser session model.settings

        settings =
            Clock.apply (Just clock) now stored

        ( entered, cmd ) =
            enter
                { model
                    | auth = SignedIn session clock
                    , settings = settings
                    , browserNow = now
                    , signIn = Page.SignIn.init
                    , resume = Nothing
                    , leaving = False
                    , mark = { person = model.mark.person, signIns = model.mark.signIns + 1, opened = model.mark.opened }
                }
    in
    ( entered
    , Cmd.batch
        [ cmd
        , Cmd.map ChromeMsg Chrome.focusShell
        , Cmd.map ChromeMsg (Chrome.start (env entered) entered.chrome)
        , savePreferences (Encode.encode 0 (Settings.encodePreferences settings))
        ]
    )


withContext : Model -> (Context -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withContext model run =
    case model.auth of
        SignedIn session _ ->
            run (Context.fromSession model.settings session |> Context.withNarrow model.narrow)

        _ ->
            ( model, Cmd.none )


{-| The draft of a student form is kept while the person signs in again, and an answer that comes then is still its own:
a form that never hears of its save stays closed for the next one.
-}
withDraftContext : Model -> (Context -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withDraftContext model run =
    case ( model.auth, model.resume ) of
        ( SignedOut, Just session ) ->
            run (Context.fromSession model.settings session |> Context.withNarrow model.narrow)

        _ ->
            withContext model run


{-| Put the answer of a page's `update` in the model: its model, its command, and what it asked of Main.
-}
embed : (pageModel -> Page) -> (pageMsg -> Msg) -> ( pageModel, Cmd pageMsg, Effect ) -> Model -> ( Model, Cmd Msg )
embed toPage toMsg ( next, cmd, effect ) model =
    apply effect ( { model | page = toPage next }, Cmd.map toMsg cmd )
