port module Main exposing (main)

{-| Campus: the school office system. Main owns the session, the shell, the settings and which
page is open; every screen is a module under `Page`. Every request goes through `Api`.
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
import Flags
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
import Klar.Settings as Settings
import Navigation
import Page.AbsenceLog
import Page.AttendanceReport
import Page.Clashes
import Page.Course
import Page.CourseForm
import Page.Courses
import Page.Guardian
import Page.Guardians
import Page.Notices
import Page.Portal
import Page.Register
import Page.Registers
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
import Page.Timetable
import Route exposing (Route)
import Task
import Time
import Types exposing (Auth(..), Model, Msg(..), Page(..), clockOf, env, permissions)
import Ui exposing (Effect(..))
import Url exposing (Url)
import View


port savePreferences : String -> Cmd msg



-- MODEL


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
      , chrome = Chrome.init
      , students = Page.Students.init
      , guard = LeaveGuard.initAt "leave-guard" key Route.parse url
      , page = NoPage
      }
    , Cmd.batch
        [ Api.get (Context.language flags.settings) "/api/session" Api.Session.sessionDecoder GotSession
        , Api.get (Context.language flags.settings) "/api/demo-users" Api.Session.demoUsersDecoder GotDemoUsers
        , Task.perform GotNow Time.now
        , Task.perform (\viewport -> Resized (round viewport.viewport.width)) Browser.Dom.getViewport
        ]
    )


nextKey : Model -> ( String, Model )
nextKey model =
    ( "campus-" ++ model.seed ++ "-" ++ String.fromInt model.counter, { model | counter = model.counter + 1 } )



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case ( msg, model.page ) of
        ( LinkClicked request, _ ) ->
            case request of
                Browser.Internal url ->
                    goTo (Route.parse url) (follow request model) model

                Browser.External _ ->
                    follow request model

        ( Navigate url, _ ) ->
            ( model, Nav.pushUrl model.navKey url )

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
                                        | route = Route.parse url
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
                    Page.SignIn.update model.settings model.seed inner model.signIn
            in
            case session of
                Just signedIn ->
                    ( { model | signIn = form }, Task.perform (SessionAt signedIn) Time.now )

                Nothing ->
                    ( { model | signIn = form }, Cmd.map SignInMsg cmd )

        ( SignOutClicked, _ ) ->
            let
                ( key, keyed ) =
                    nextKey model
            in
            ( keyed
            , Api.signOut (Context.language model.settings) key GotSignOut
            )

        ( GotSignOut _, _ ) ->
            ( signedOut model, Cmd.none )

        ( PreferencesSaved result, _ ) ->
            let
                ( chrome, cmd ) =
                    Chrome.saved model.settings result model.chrome
            in
            ( { model | chrome = chrome }, Cmd.map ChromeMsg cmd )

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
                    update (TimetableMsg (Page.Timetable.stepKey n)) next
                        |> Tuple.mapSecond (\stepping -> Cmd.batch [ Cmd.map ChromeMsg cmd, stepping ])

                Just Chrome.SaveForm ->
                    (case model.page of
                        RegisterPage _ ->
                            update (RegisterMsg Page.Register.save) next

                        CourseFormPage _ ->
                            update (CourseFormMsg Page.CourseForm.save) next

                        _ ->
                            update (StudentFormMsg Page.StudentForm.save) next
                    )
                        |> Tuple.mapSecond (\saving -> Cmd.batch [ Cmd.map ChromeMsg cmd, saving ])

                Nothing ->
                    ( next, Cmd.map ChromeMsg cmd )

        ( StudentFormMsg inner, StudentFormPage page ) ->
            withContext model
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

        ( NoticesMsg inner, NoticesPage page ) ->
            withContext model (\context -> embed NoticesPage NoticesMsg (Page.Notices.update context inner page) model)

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
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.Search.update context inner page
                    in
                    apply effect ( { model | page = SearchPage next }, Cmd.map SearchMsg cmd )
                )

        ( PortalMsg inner, PortalPage page ) ->
            withContext model (\context -> embed PortalPage PortalMsg (Page.Portal.update context inner page) model)

        ( SettingsMsg inner, _ ) ->
            let
                settings =
                    Page.Settings.update inner model.settings

                ( key, keyed ) =
                    nextKey model

                preferences =
                    Settings.encodePreferences settings
            in
            ( { keyed
                | settings = settings
                , shell = AppShell.setPage (Navigation.entries settings (permissions model)) (Route.section model.route) model.shell
              }
            , Cmd.batch
                [ savePreferences (Encode.encode 0 preferences)
                , Api.putPreferences (Context.language settings) key preferences PreferencesSaved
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
(the person's stored preferences win over the browser's), then open the page of the address.
-}
startSession : Session -> Time.Posix -> Model -> ( Model, Cmd Msg )
startSession session now model =
    let
        clock =
            Clock.fromSession now session

        stored =
            Decode.decodeValue (Settings.preferencesDecoder model.settings) session.preferences
                |> Result.withDefault model.settings

        settings =
            Clock.apply (Just clock) now stored

        ( entered, cmd ) =
            enter
                { model
                    | auth = SignedIn session clock
                    , settings = settings
                    , browserNow = now
                    , signIn = Page.SignIn.init
                }
    in
    ( entered
    , Cmd.batch
        [ cmd
        , Cmd.map ChromeMsg Chrome.focusShell
        , if settings /= model.settings && Settings.locale settings /= Settings.locale model.settings then
            savePreferences (Encode.encode 0 (Settings.encodePreferences settings))

          else
            Cmd.none
        ]
    )


withContext : Model -> (Context -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withContext model run =
    case model.auth of
        SignedIn session _ ->
            run (Context.fromSession model.settings model.seed session |> Context.withNarrow model.narrow)

        _ ->
            ( model, Cmd.none )


{-| Put the answer of a page's `update` in the model: its model, its command, and what it asked of Main.
-}
embed : (pageModel -> Page) -> (pageMsg -> Msg) -> ( pageModel, Cmd pageMsg, Effect ) -> Model -> ( Model, Cmd Msg )
embed toPage toMsg ( next, cmd, effect ) model =
    apply effect ( { model | page = toPage next }, Cmd.map toMsg cmd )


{-| What a page asked of Main: leave the session, go to another address, or write the address
it is on (a list's query) without a new history entry.
-}
apply : Effect -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
apply effect ( model, cmd ) =
    case effect of
        NoEffect ->
            ( model, cmd )

        Unauthorized ->
            -- the session ended under the person's hands: a form draft is kept for after sign-in
            let
                out =
                    signedOut model

                draft =
                    case model.page of
                        StudentFormPage _ ->
                            model.page

                        _ ->
                            NoPage
            in
            ( { out | page = draft, signIn = Page.SignIn.ended (Settings.locale model.settings), guard = model.guard }, cmd )

        GoTo url ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.navKey url ] )

        GoToNotice url body ->
            let
                ( chrome, notice ) =
                    Chrome.notify model.settings body model.chrome
            in
            -- KLAR GAP: leaving the form with the focus in a field made a `Klar.Table` message arrive
            -- undefined on the next page (FINDINGS.md); the focus goes to the shell first, then the address changes
            ( { model | chrome = chrome }, Cmd.batch [ cmd, Cmd.map ChromeMsg notice, Klar.focus "app-shell" (Navigate url) ] )

        GoToAnnounce url title body ->
            let
                ( chrome, notice ) =
                    Chrome.announce title body model.chrome
            in
            -- the same focus step as `GoToNotice`
            ( { model | chrome = chrome }, Cmd.batch [ cmd, Cmd.map ChromeMsg notice, Klar.focus "app-shell" (Navigate url) ] )

        Notice title body ->
            let
                ( chrome, notice ) =
                    Chrome.announce title body model.chrome
            in
            ( { model | chrome = chrome }, Cmd.batch [ cmd, Cmd.map ChromeMsg notice ] )

        ReplaceUrl url ->
            ( model, Cmd.batch [ cmd, Nav.replaceUrl model.navKey url ] )


{-| Back to the sign-in screen with nothing of the old session kept. The address stays, so the
person comes back to the page they were on.
-}
signedOut : Model -> Model
signedOut model =
    { model
        | auth = SignedOut
        , signIn = Page.SignIn.init
        , chrome = Chrome.init
        , students = Page.Students.init
        , guard = cleanGuard model.guard
        , page = NoPage
    }


{-| The guard forgets every form: the person gave the drafts up (or the session ended).
-}
cleanGuard : LeaveGuard.Guard String Route -> LeaveGuard.Guard String Route
cleanGuard guard =
    guard |> LeaveGuard.setDirty "student-form" False |> LeaveGuard.setDirty "course-form" False |> LeaveGuard.setDirty "roster-editor" False |> LeaveGuard.setDirty "register" False


{-| Start what the current page needs, when the user is signed in and may open it.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case model.auth of
        SignedIn session _ ->
            let
                context =
                    Context.fromSession model.settings model.seed session |> Context.withNarrow model.narrow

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
                                Page.Students.enter context model.query model.students
                        in
                        apply effect ( { shelled | students = next }, Cmd.map StudentsMsg cmd )

                    Route.StudentDetail id ->
                        Page.Student.init context nonce id |> openWith StudentPage StudentMsg open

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
                        Page.Guardian.init context nonce id |> openWith GuardianPage GuardianMsg open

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
                        Page.Registers.init context |> openWith RegistersPage RegistersMsg open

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
                                        Page.AbsenceLog.init

                            ( next, cmd, effect ) =
                                Page.AbsenceLog.enter context model.query kept
                        in
                        apply effect ( { shelled | page = AbsenceLogPage next }, Cmd.map AbsenceLogMsg cmd )

                    Route.AttendanceReport ->
                        Page.AttendanceReport.init context |> openWith AttendanceReportPage AttendanceReportMsg open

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
                                        Page.Timetable.init context.keySeed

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
                        Page.Section.init context nonce id |> openWith SectionPage SectionMsg open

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
                        Page.Portal.init context |> openWith PortalPage PortalMsg open

                    Route.Settings ->
                        ( shelled, Cmd.none )

                    Route.NotFound ->
                        ( shelled, Cmd.none )

        _ ->
            ( model, Cmd.none )


openWith : (pageModel -> Page) -> (pageMsg -> Msg) -> (Page -> Cmd Msg -> ( Model, Cmd Msg )) -> ( pageModel, Cmd pageMsg ) -> ( Model, Cmd Msg )
openWith toPage toMsg open ( page, cmd ) =
    open (toPage page) (Cmd.map toMsg cmd)
