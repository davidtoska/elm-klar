port module Main exposing (main)

{-| A calendar in the manner of Google Calendar: people sign in, keep several
calendars, share them, invite one another, and import from Google Calendar and
from calendar files and invitations (`.ics`).

This module is the shell: the flags, the session, the side navigation, the route, the
toasts and the two ports. Every screen and dialog is a module of its own that asks the
shell for what it cannot do through `Out`.

-}

import Api
import App exposing (Auth(..), Model, Msg(..), Source(..), andThen, anyContext, isSignedIn, navEntries, withContext, withInbox, withNavigation, working)
import AppView
import Away
import Browser
import Browser.Navigation as Nav
import Clock
import Context exposing (Context, Out(..))
import Copy.Calendar
import Copy.Search
import Dialogs
import Enter
import Json.Decode as Decode
import Keys
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.Date as Date
import Klar.LeaveGuard as LeaveGuard exposing (Answer(..))
import Klar.Menu as Menu
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Theme as Theme
import Klar.Toast as Toast
import Navigation
import Notices
import Page.Admin.Organization as OrganizationPage
import Page.Admin.Users as UsersPage
import Page.Audit as AuditPage
import Page.Book as BookPage
import Page.BookManage as BookManagePage
import Page.Booking.Detail as BookingPage
import Page.Booking.List as BookingList
import Page.Booking.Wizard as BookingWizard
import Page.Calendar as Calendar
import Page.Calendar.Choices as Choices
import Page.Calendar.State as CalendarState
import Page.Calendars as CalendarsPage
import Page.Dashboard as DashboardPage
import Page.Event as EventDetailPage
import Page.EventEdit as EventEditPage
import Page.Events as Events
import Page.Import as Import
import Page.Inbox as Inbox
import Page.People.Detail as PersonPage
import Page.People.List as PeopleList
import Page.Reports.Meetings as MeetingsReport
import Page.Reports.Rooms as RoomsReport
import Page.Rooms.Board as RoomsBoard
import Page.Rooms.Detail as RoomPage
import Page.Rooms.Display as RoomDisplay
import Page.Rooms.Edit as RoomEditPage
import Page.Rooms.List as RoomList
import Page.Rooms.Print as RoomSign
import Page.Rooms.Requests as RoomRequests
import Page.Search as SearchPage
import Page.Settings as SettingsPage
import Page.SignIn as SignIn
import Page.Team as TeamPage
import Palette
import Preferences
import Route exposing (Page(..), Route(..))
import Session
import Url exposing (Url)
import Work


{-| The two ports of COMMON 1.14, drawn by `boot.js` and nothing else: the person's
choices go to `localStorage`, and the print button of a document calls `window.print()`.
-}
port savePreferences : String -> Cmd msg


port printPage : () -> Cmd msg


{-| What `boot.js` passes: a unique seed, the browser's language, and the kept
preferences (text, or null).
-}
type alias Flags =
    { seed : String
    , language : String
    , preferences : Maybe String
    }


main : Program Flags Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = AppView.view
        , subscriptions =
            \model ->
                Sub.batch
                    [ Sub.map ClockMsg Clock.subscriptions
                    , Sub.map CalendarMsg Calendar.subscriptions
                    , Sub.map WorkMsg (Work.subscriptions (working model) model.work)
                    , if working model then
                        Sub.map NoticesMsg (Notices.subscriptions model.notices)

                      else
                        Sub.none
                    , if model.page == RoomDisplayPage && isSignedIn model then
                        Sub.map RoomDisplayMsg RoomDisplay.subscriptions

                      else
                        Sub.none
                    , Shortcut.subscription ShortcutMsg (Keys.shortcuts model) model.shortcuts
                    ]
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : Flags -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        route =
            Route.parse url

        page =
            Route.page route

        ( clock, clockCmd ) =
            Clock.init
    in
    ( { seed = flags.seed
      , round = 0
      , mark = { person = 0, signIns = 0, visit = 0 }
      , person = Nothing
      , shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (Navigation.entries { invitations = 0, permissions = [], locale = Settings.locale (Preferences.initialSettings flags) }) (Navigation.navPage page)
      , page = page
      , route = route
      , key = key
      , clock = clock
      , settings = Preferences.initialSettings flags
      , userMenu = Menu.init "user-menu"
      , preferences = Preferences.init flags.seed
      , auth = Checking
      , signIn = SignIn.init
      , signingOut = False
      , demoUsers = []
      , role = ""
      , permissions = []
      , people = []
      , inbox = Inbox.init flags.seed
      , rooms = RoomsBoard.init flags.seed
      , roomRequests = RoomRequests.init flags.seed
      , team = TeamPage.init flags.seed
      , palette = Palette.init
      , search = SearchPage.init
      , dashboard = DashboardPage.init
      , peopleList = PeopleList.init
      , personPage = PersonPage.init flags.seed
      , eventMinutes = 30
      , settingsPage = SettingsPage.init flags.seed
      , organization = OrganizationPage.init flags.seed
      , users = UsersPage.init flags.seed
      , audit = AuditPage.init
      , roomList = RoomList.init flags.seed
      , room = RoomPage.init flags.seed
      , roomEdit = RoomEditPage.init flags.seed
      , roomSign = RoomSign.init
      , roomDisplay = RoomDisplay.init flags.seed
      , meetingsReport = MeetingsReport.init
      , roomsReport = RoomsReport.init
      , calendarsPage = CalendarsPage.init flags.seed
      , bookingList = BookingList.init flags.seed
      , bookingPage = BookingPage.init flags.seed
      , bookingWizard = BookingWizard.init flags.seed
      , book = BookPage.init flags.seed
      , bookManage = BookManagePage.init flags.seed
      , address = Url.toString { url | fragment = Nothing }
      , keyHelp = ShortcutHelp.init "key-help"
      , toasts = Toast.init "toasts"
      , work = Work.init flags.seed 0
      , calendar = CalendarState.init flags.seed route
      , dialogs = Dialogs.init flags.seed
      , away = Away.init flags.seed
      , notices = Notices.init flags.seed
      , shortcuts = Shortcut.init
      , import_ = Import.init
      , events = Events.init flags.seed
      , eventsQuery = Route.eventsQuery url
      , eventPage = EventDetailPage.init flags.seed
      , eventEdit = EventEditPage.init flags.seed
      , guard = LeaveGuard.initAt "leave-dialog" key (Route.parse >> Route.draft) url
      }
    , Cmd.batch [ Cmd.map ClockMsg clockCmd, Cmd.map CalendarMsg Calendar.measure, Api.me GotMe, Api.config GotConfig ]
    )
        |> andThen Enter.visitor
        |> marked


{-| Every command is marked with the sign-in (`late`) and the visit to a page (`answered`) it was sent in.
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    step msg model |> marked


marked : ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
marked ( model, cmd ) =
    ( model, Cmd.map (From model.mark) cmd )


{-| An answer to what was sent before the last sign-in. What another person asked for is neither shown nor saved. The
same person keeps the page after a session that ended, so the answers still count; only a late "you are not signed in"
says nothing of the session that began since, and what waited for that answer is asked for again.
-}
late : App.Mark -> Msg -> Model -> ( Model, Cmd Msg )
late mark msg model =
    if (mark.person /= model.mark.person && App.isOfSession msg) || isOfSignIn msg then
        ( model, Cmd.none )

    else
        let
            ( next, cmd ) =
                answered mark msg model
        in
        if isSignedIn model && not (isSignedIn next) then
            Enter.route False { next | auth = model.auth, signIn = model.signIn }
                |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

        else
            ( next, cmd )


{-| An answer to what a form asked for. When the person has left that form since, the one on the screen is another:
it must be neither marked as saved, nor left for the page of what was saved.
-}
answered : App.Mark -> Msg -> Model -> ( Model, Cmd Msg )
answered mark msg model =
    if mark.visit == model.mark.visit then
        step msg model

    else
        let
            l =
                Settings.locale model.settings
        in
        case msg of
            EventEditMsg inner ->
                applyOuts (EventEditPage.left l inner) model

            PersonMsg inner ->
                applyOuts (PersonPage.left l inner) model

            RoomEditMsg inner ->
                RoomEditPage.left l inner model.roomEdit |> (\( page, outs ) -> applyOuts outs { model | roomEdit = page })

            BookingWizardMsg inner ->
                BookingWizard.left l inner model.bookingWizard |> (\( page, outs ) -> applyOuts outs { model | bookingWizard = page })

            _ ->
                step msg model


{-| Another page, or another record in the same form, is opened.
-}
opened : Model -> Model
opened model =
    let
        mark =
            model.mark
    in
    { model | mark = { mark | visit = mark.visit + 1 } }


{-| The answers that say who is signed in: a late one says who was.
-}
isOfSignIn : Msg -> Bool
isOfSignIn msg =
    case msg of
        GotMe _ ->
            True

        SignedOutDone _ ->
            True

        _ ->
            False


step : Msg -> Model -> ( Model, Cmd Msg )
step msg model =
    case msg of
        From mark inner ->
            if mark.signIns == model.mark.signIns && mark.person == model.mark.person then
                answered mark inner model

            else
                late mark inner model

        ShellMsg m ->
            let
                ( shell, cmd, address ) =
                    AppShell.update m model.shell
            in
            case address of
                Just url ->
                    let
                        ( guard, guardCmd, _ ) =
                            LeaveGuard.onUrlChange (Route.parse >> Route.draft) url model.guard
                    in
                    if LeaveGuard.isOpen guard then
                        -- Back or Forward with unsaved work: the page stays and the dialog asks.
                        ( { model | guard = guard, shell = shell }, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ] )

                    else
                        addressChanged url shell (Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ]) { model | guard = guard }

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

        LinkClicked request ->
            case request of
                Browser.Internal url ->
                    -- A link to an element of the page (the skip link) never leaves it.
                    if String.startsWith "/" (Maybe.withDefault "" url.fragment) then
                        case LeaveGuard.request (Route.draft (Route.parse url)) model.guard of
                            Proceed _ ->
                                followLink request model

                            Hold guard cmd ->
                                ( { model | guard = guard }, Cmd.map GuardMsg cmd )

                    else
                        followLink request model

                Browser.External _ ->
                    followLink request model

        GuardMsg inner ->
            let
                ( guard, cmd, decision ) =
                    LeaveGuard.update inner model.guard
            in
            case decision of
                Just answer ->
                    -- "Leave": the draft is given up here, and the next one is another wish.
                    let
                        ( seed, next ) =
                            App.freshSeed (opened model)
                    in
                    ( { next | guard = guard, eventEdit = EventEditPage.giveUp model.eventEdit, personPage = PersonPage.init seed, settingsPage = SettingsPage.init seed, organization = OrganizationPage.init seed, roomEdit = RoomEditPage.init seed, bookingWizard = BookingWizard.init seed }
                    , Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow Route.href answer guard ]
                    )

                Nothing ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        ToastMsg m ->
            Toast.update m model.toasts
                |> Tuple.mapBoth (\t -> { model | toasts = t }) (Cmd.map ToastMsg)

        ClockMsg inner ->
            let
                ( clock, cmd, change ) =
                    Clock.update inner model.clock

                next =
                    { model | clock = clock }
            in
            case change of
                Just (Clock.Ticked first) ->
                    let
                        ( calendar, calendarCmd ) =
                            Calendar.tick { today = clock.today, signedIn = isSignedIn model, zoneName = clock.zoneName } first model.calendar
                    in
                    ( { next | settings = Settings.withNow clock.now model.settings, calendar = calendar }
                    , Cmd.batch [ Cmd.map ClockMsg cmd, Cmd.map CalendarMsg calendarCmd, pollNotices model ]
                    )

                Just (Clock.ZoneSet before) ->
                    ( { next | settings = Settings.withZone clock.zone model.settings, calendar = CalendarState.clockMoved { before = before, today = clock.today } model.calendar }
                    , Cmd.map ClockMsg cmd
                    )

                Just (Clock.ZoneChosen before) ->
                    -- Another zone from Settings: the events are asked for again in its days.
                    ( { next | settings = Settings.withZone clock.zone model.settings, calendar = CalendarState.clockMoved { before = before, today = clock.today } model.calendar }
                    , Cmd.map ClockMsg cmd
                    )
                        |> andThen
                            (\m ->
                                if isSignedIn m then
                                    Enter.everything m |> andThen Enter.newEvent

                                else
                                    ( m, Cmd.none )
                            )

                Nothing ->
                    ( next, Cmd.map ClockMsg cmd )

        GotConfig result ->
            ( { model | demoUsers = Result.map .demo result |> Result.withDefault model.demoUsers }, Cmd.none )

        WorkMsg inner ->
            Work.update { active = working model, locale = Settings.locale model.settings } inner model.work
                |> Tuple.mapBoth (\s -> { model | work = s }) (Cmd.map WorkMsg)

        GotMe (Ok user) ->
            Session.signedIn user model

        GotMe (Err _) ->
            ( { model | auth = SignedOut }, Cmd.none )

        SignInMsg inner ->
            let
                ( signIn, cmd, outs ) =
                    SignIn.update { zoneName = model.clock.device.name, locale = Settings.locale model.settings } inner model.signIn
            in
            ( { model | signIn = signIn }, Cmd.map SignInMsg cmd )
                |> andThen (applyOuts outs)

        SignOut ->
            -- Busy until signed out: the workplace and connections send nothing more (see `working`).
            ( { model | signingOut = True }, Api.logout SignedOutDone )

        SignedOutDone result ->
            case result of
                Ok () ->
                    signedOut model

                Err problem ->
                    if KlarApi.sessionEnded problem then
                        signedOut model

                    else
                        -- The session is still open on the server, so the page stays.
                        toast Theme.Danger (Copy.Search.stillSignedIn (Settings.locale model.settings) (Api.message (Settings.locale model.settings) problem)) { model | signingOut = False }

        SwitchUser user ->
            if EventEditPage.isDirty model.eventEdit then
                toast Theme.Warning (Copy.Search.leaveDraftFirst (Settings.locale model.settings)) model

            else
                -- Nothing more is sent for the person who leaves (see `working`).
                ( { model | signingOut = True }, Api.demoLogin user.email Switched )

        Switched (Ok user) ->
            Session.signedIn user (Session.forget { model | signingOut = False })

        Switched (Err problem) ->
            toast Theme.Danger (Copy.Search.switchFailed (Settings.locale model.settings) (Api.message (Settings.locale model.settings) problem)) { model | signingOut = False }

        Visit address ->
            ( model, Nav.pushUrl model.key address )

        OpenPalette opener ->
            Palette.open opener model.palette |> Tuple.mapBoth (\s -> { model | palette = s }) (Cmd.map PaletteMsg)

        PaletteMsg inner ->
            let
                ( palette, cmd, action ) =
                    Palette.update inner model.palette
            in
            ( { model | palette = palette }, Cmd.map PaletteMsg cmd )
                |> andThen (\next -> Maybe.map (\a -> act a next) action |> Maybe.withDefault ( next, Cmd.none ))

        OpenKeys opener ->
            ShortcutHelp.open opener model.keyHelp |> Tuple.mapBoth (\s -> { model | keyHelp = s }) (Cmd.map KeysMsg)

        KeysMsg inner ->
            ShortcutHelp.update inner model.keyHelp |> Tuple.mapBoth (\s -> { model | keyHelp = s }) (Cmd.map KeysMsg)

        SearchMsg inner ->
            SearchPage.update model.key model.page inner model.search |> Tuple.mapBoth (\s -> { model | search = s }) (Cmd.map SearchMsg)

        DashboardMsg inner ->
            withContext model (\ctx -> DashboardPage.update ctx inner model.dashboard |> lift (\s -> { model | dashboard = s }) DashboardMsg)

        PeopleMsg inner ->
            withContext model (\ctx -> PeopleList.update ctx model.key inner model.peopleList |> lift (\s -> { model | peopleList = s }) PeopleMsg)

        PersonMsg inner ->
            withContext model (\ctx -> PersonPage.update ctx inner model.personPage |> lift (\s -> Enter.withPerson s model) PersonMsg)

        SettingsMsg inner ->
            withContext model (\ctx -> SettingsPage.update ctx inner model.settingsPage |> lift (\s -> Enter.withSettings s model) SettingsMsg)

        OrganizationMsg inner ->
            withContext model (\ctx -> OrganizationPage.update ctx inner model.organization |> lift (\s -> Enter.withOrganization s model) OrganizationMsg)

        UsersMsg inner ->
            withContext model (\ctx -> UsersPage.update ctx model.key inner model.users |> lift (\s -> { model | users = s }) UsersMsg)

        AuditMsg inner ->
            withContext model (\ctx -> AuditPage.update ctx model.key inner model.audit |> lift (\s -> { model | audit = s }) AuditMsg)

        RoomListMsg inner ->
            withContext model (\ctx -> RoomList.update ctx model.key inner model.roomList |> lift (\s -> { model | roomList = s }) RoomListMsg)

        RoomMsg inner ->
            withContext model (\ctx -> RoomPage.update ctx inner model.room |> lift (\s -> { model | room = s }) RoomMsg)

        RoomEditMsg inner ->
            withContext model (\ctx -> RoomEditPage.update ctx inner model.roomEdit |> lift (\s -> Enter.withRoomEdit s model) RoomEditMsg)

        RoomSignMsg inner ->
            RoomSign.update inner model.roomSign |> lift (\s -> { model | roomSign = s }) RoomSignMsg

        RoomDisplayMsg inner ->
            withContext model (\ctx -> RoomDisplay.update ctx inner model.roomDisplay |> lift (\s -> { model | roomDisplay = s }) RoomDisplayMsg)

        MeetingsReportMsg inner ->
            MeetingsReport.update model.key inner model.meetingsReport |> Tuple.mapBoth (\s -> { model | meetingsReport = s }) (Cmd.map MeetingsReportMsg)

        RoomsReportMsg inner ->
            RoomsReport.update model.key inner model.roomsReport |> Tuple.mapBoth (\s -> { model | roomsReport = s }) (Cmd.map RoomsReportMsg)

        CalendarsMsg inner ->
            withContext model (\ctx -> CalendarsPage.update ctx inner model.calendarsPage |> lift (\s -> { model | calendarsPage = s }) CalendarsMsg)

        BookingListMsg inner ->
            withContext model (\ctx -> BookingList.update ctx model.key inner model.bookingList |> lift (\s -> { model | bookingList = s }) BookingListMsg)

        BookingPageMsg inner ->
            withContext model (\ctx -> BookingPage.update ctx inner model.bookingPage |> lift (\s -> { model | bookingPage = s }) BookingPageMsg)

        BookingWizardMsg inner ->
            withContext model (\ctx -> BookingWizard.update ctx inner model.bookingWizard |> lift (\s -> Enter.withBooking s model) BookingWizardMsg)

        BookMsg inner ->
            BookPage.update (App.visitor model) inner model.book |> Tuple.mapBoth (\s -> { model | book = s }) (Cmd.map BookMsg)

        BookManageMsg inner ->
            BookManagePage.update (App.visitor model) inner model.bookManage |> Tuple.mapBoth (\s -> { model | bookManage = s }) (Cmd.map BookManageMsg)

        GotSession (Ok session) ->
            let
                ( settings, cmd ) =
                    Preferences.adopt (prefConfig model) session.preferences model.settings model.preferences
            in
            let
                ( withDemo, demoCmd ) =
                    case session.demoWeek |> Maybe.andThen Date.fromIso of
                        Just week ->
                            Calendar.openDemoWeek { zoneName = model.clock.zoneName, today = model.clock.today } week model.calendar

                        Nothing ->
                            ( model.calendar, Cmd.none )

                ( withZone, zoneCmd ) =
                    Calendar.setSecondZone session.secondZone withDemo

                withChoices =
                    Decode.decodeValue Choices.decoder session.settings |> Result.map (\choices -> CalendarState.setChoices choices withZone) |> Result.withDefault withZone
            in
            ( withNavigation { model | settings = settings, role = session.role, permissions = session.permissions, calendar = withChoices }
            , Cmd.batch [ cmd, Cmd.map CalendarMsg demoCmd, Cmd.map CalendarMsg zoneCmd, Cmd.map NoticesMsg Notices.remind ]
            )
                |> andThen (Session.adoptPersonal session.personal)
                |> andThen
                    (\next ->
                        if List.member next.page [ RoomRequestsPage, UsersPage, AuditPage, MeetingsReportPage, RoomsReportPage, RoomListPage, RoomPage, RoomEditPage, RoomSignPage, RoomDisplayPage, BookingPagesPage, BookingPagePage, BookingEditPage ] || (next.page == OrganizationPage && not (Remote.isLoaded next.organization.org)) then
                            Enter.route False next

                        else if next.route == Route.RoomsBoard Nothing then
                            withContext next (\ctx -> RoomsBoard.open ctx (CalendarState.shownDate next.calendar) Nothing next.rooms |> Tuple.mapBoth (\s -> { next | rooms = s }) (Cmd.map RoomsMsg))

                        else if next.page == DashboardPage then
                            withContext next (\ctx -> DashboardPage.permitted ctx next.dashboard |> Tuple.mapBoth (\s -> { next | dashboard = s }) (Cmd.map DashboardMsg))

                        else
                            ( next, Cmd.none )
                    )

        GotSession (Err _) ->
            ( model, Cmd.none )

        UserMenuMsg inner ->
            Menu.update inner model.userMenu
                |> Tuple.mapBoth (\menu -> { model | userMenu = menu }) (Cmd.map UserMenuMsg)

        Choose change ->
            choosePreference (change model.settings) model

        SavedPreferences result ->
            Preferences.saved (prefConfig model) model.settings result model.preferences
                |> Tuple.mapFirst (\p -> { model | preferences = p })

        GotPeople result ->
            ( { model | people = Result.withDefault model.people result }, Cmd.none )

        RoomsMsg inner ->
            withContext model (\ctx -> RoomsBoard.update ctx inner model.rooms |> lift (\s -> { model | rooms = s }) RoomsMsg)

        RoomRequestsMsg inner ->
            withContext model (\ctx -> RoomRequests.update ctx inner model.roomRequests |> lift (\s -> { model | roomRequests = s }) RoomRequestsMsg)

        TeamMsg inner ->
            withContext model (\ctx -> TeamPage.update ctx model.key inner model.team |> lift (\s -> { model | team = s }) TeamMsg)

        InboxMsg inner ->
            Inbox.update (anyContext model) inner model.inbox
                |> lift (\s -> withInbox s model) InboxMsg

        App.Reload ->
            Enter.everything model

        CalendarMsg inner ->
            Calendar.update (anyContext model) inner model.calendar |> lift (\s -> { model | calendar = s }) CalendarMsg |> andThen followCalendar

        DialogsMsg inner ->
            Dialogs.update (anyContext model) inner model.dialogs |> lift (\s -> { model | dialogs = s }) DialogsMsg

        OpenAway ->
            Away.open (Menu.triggerId model.userMenu) model.away |> Tuple.mapBoth (\s -> { model | away = s }) (Cmd.map AwayMsg)

        AwayMsg inner ->
            withContext model (\ctx -> Away.update ctx inner model.away |> lift (\s -> { model | away = s }) AwayMsg)

        NoticesMsg inner ->
            withContext model
                (\ctx ->
                    let
                        next =
                            Notices.update ctx NoticesMsg inner model.notices model.toasts
                    in
                    ( { model | notices = next.model, toasts = next.toasts }, Cmd.batch [ Cmd.map NoticesMsg next.cmd, Cmd.map ToastMsg next.toastCmd ] )
                        |> andThen (applyOuts next.outs)
                        |> andThen (Enter.changed next.changed)
                )

        ShortcutMsg inner ->
            let
                ( shortcuts, fired ) =
                    Shortcut.update (Keys.shortcuts model) inner model.shortcuts
            in
            case fired of
                Just next ->
                    step next { model | shortcuts = shortcuts }

                Nothing ->
                    ( { model | shortcuts = shortcuts }, Cmd.none )

        EventsMsg inner ->
            withContext model
                (\ctx -> Events.update ctx model.key inner model.events |> lift (\s -> { model | events = s }) EventsMsg)

        EventEditMsg inner ->
            withContext model (\ctx -> EventEditPage.update ctx inner model.eventEdit |> lift (\s -> Enter.withEditor s model) EventEditMsg)

        EventMsg inner ->
            withContext model
                (\ctx -> EventDetailPage.update ctx inner model.eventPage |> lift (\s -> { model | eventPage = s }) EventMsg)

        ImportMsg inner ->
            withContext model
                (\ctx -> Import.update ctx inner model.import_ |> lift (\s -> { model | import_ = s }) ImportMsg)



-- UPDATE HELPERS


{-| What was picked in the command palette.
-}
act : Palette.Action -> Model -> ( Model, Cmd Msg )
act action model =
    case action of
        Palette.Visit address ->
            ( model, Nav.pushUrl model.key address )

        Palette.OpenAway ->
            step OpenAway model

        Palette.Display settings ->
            choosePreference settings model

        Palette.SwitchUser user ->
            step (SwitchUser user) model


{-| The address changed (and no question is open): show its page and enter it.
-}
addressChanged : Url -> AppShell.State Page -> Cmd Msg -> Model -> ( Model, Cmd Msg )
addressChanged url shell shellCmd before =
    let
        route =
            Route.parse url

        model =
            if Route.draft before.route == Route.draft route then
                before

            else
                opened before

        page =
            Route.page route

        -- The address was written by `followCalendar`: the page is open and stands there already.
        followed =
            model.page == CalendarPage && CalendarState.shownRoute model.calendar == route

        calendar =
            case ( route, followed ) of
                ( Dated mode date, False ) ->
                    CalendarState.openRoute mode date model.calendar

                _ ->
                    model.calendar
    in
    ( { model | calendar = calendar, work = Work.left model.work, page = page, route = route, eventsQuery = Route.eventsQuery url, shell = AppShell.setPage (navEntries model) (Navigation.navPage page) shell }
    , Cmd.batch
        [ shellCmd
        , if not (isSignedIn model) then
            Cmd.none

          else if page == CalendarPage && not followed then
            Cmd.map CalendarMsg (Calendar.enter model.calendar)

          else if page == InvitationsPage then
            Cmd.none

          else
            Cmd.none
        ]
    )
        |> andThen
            (\next ->
                if isSignedIn next then
                    Enter.route (model.page == page && (List.member page [ EventsPage, SearchPage, PeoplePage, UsersPage, AuditPage, MeetingsReportPage, RoomsReportPage, RoomListPage, BookingPagesPage ] || Route.draft model.route == Route.draft route)) next

                else
                    ( next, Cmd.none )
            )
        |> andThen Enter.visitor


{-| An address with a date follows the calendar to another view or period, so that Back and a reload come to
what the person was looking at. It is replaced: Back does not go through every period. The plain address stays,
and the calendar keeps its place behind it.
-}
followCalendar : Model -> ( Model, Cmd Msg )
followCalendar model =
    case model.route of
        Dated _ _ ->
            if CalendarState.shownRoute model.calendar == model.route then
                ( model, Cmd.none )

            else
                ( model, Nav.replaceUrl model.key (Route.href (CalendarState.shownRoute model.calendar)) )

        _ ->
            ( model, Cmd.none )


{-| The state a page or dialog returned, its commands, and what it asked of the shell.
-}
lift : (sub -> Model) -> (inner -> Msg) -> ( sub, Cmd inner, List Out ) -> ( Model, Cmd Msg )
lift set wrap ( sub, cmd, outs ) =
    ( set sub, Cmd.map wrap cmd )
        |> andThen (applyOuts outs)


followLink : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
followLink request model =
    AppShell.follow request model.shell
        |> Tuple.mapBoth (\shell -> { model | shell = shell }) (Cmd.map ShellMsg)


signedOut : Model -> ( Model, Cmd Msg )
signedOut model =
    ( Session.forget { model | auth = SignedOut, signingOut = False, signIn = SignIn.idle model.signIn }, Cmd.none )


toast : Theme.Tone -> String -> Model -> ( Model, Cmd Msg )
toast tone text model =
    Toast.push [ Toast.tone tone, Toast.message text ] model.toasts
        |> Tuple.mapBoth (\t -> { model | toasts = t }) (Cmd.map ToastMsg)


{-| Does what the pages asked for, in the order they asked. The dialogs take their own
requests first (opening one, asking for a confirmation); the rest is the shell's.
-}
applyOuts : List Out -> Model -> ( Model, Cmd Msg )
applyOuts outs model =
    let
        ( dialogs, cmd, rest ) =
            Dialogs.apply outs model.dialogs
    in
    List.foldl (\out acc -> andThen (applyOut out) acc) ( { model | dialogs = dialogs }, Cmd.map DialogsMsg cmd ) rest


applyOut : Out -> Model -> ( Model, Cmd Msg )
applyOut out model =
    case out of
        Notify tone text ->
            toast tone text model

        OfferUndo text undoable ->
            Toast.push [ Toast.tone Theme.Success, Toast.message text, Toast.action (Copy.Calendar.undo (Settings.locale model.settings)) (CalendarMsg (Calendar.Undo undoable)), Toast.duration 8000 ] model.toasts
                |> Tuple.mapBoth (\t -> { model | toasts = t }) (Cmd.map ToastMsg)

        Context.OpenDaysAway opener ->
            Away.open opener model.away |> Tuple.mapBoth (\s -> { model | away = s }) (Cmd.map AwayMsg)

        Context.Reload ->
            Enter.everything model

        SignedInAs user ->
            Session.signedIn user model

        PrintPage ->
            ( model, printPage () )

        Go address ->
            ( model, Nav.pushUrl model.key address )

        SettingsChanged ->
            ( model, Api.session GotSession )

        Context.Display settings ->
            choosePreference settings model

        CalendarGone id ->
            if model.route == Route.Calendars (Just id) then
                ( model, Nav.replaceUrl model.key (Route.href (Route.Calendars Nothing)) )

            else
                ( model, Cmd.none )

        SessionLost ->
            -- The sign-in page replaces the view; the page, its address and the draft stay.
            -- A second refusal while it is shown changes nothing.
            if isSignedIn model then
                ( { model | auth = SignedOut, signingOut = False, signIn = SignIn.idle model.signIn }, Cmd.none )

            else
                ( model, Cmd.none )

        EntryChanged entry ->
            ( { model | calendar = CalendarState.replaceEntry entry model.calendar }, Cmd.none )

        ShowShare id ->
            Work.showShare id model.work |> Tuple.mapBoth (\s -> { model | work = s }) (Cmd.map WorkMsg)

        EventGone occ ->
            withContext model (\ctx -> Calendar.gone ctx occ model.calendar |> Tuple.mapBoth (\s -> { model | calendar = s }) (Cmd.map CalendarMsg))

        ModalClosed ->
            Calendar.returnFocus model.calendar
                |> (\( s, cmd ) -> ( { model | calendar = s }, Cmd.map CalendarMsg cmd ))

        _ ->
            ( model, Cmd.none )


{-| The reminders are asked for with every reading of the clock (30 seconds), while signed in.
-}
pollNotices : Model -> Cmd Msg
pollNotices model =
    if working model then
        Cmd.map NoticesMsg Notices.remind

    else
        Cmd.none


prefConfig : Model -> Preferences.Config Msg
prefConfig model =
    { save = savePreferences, signedIn = isSignedIn model, toMsg = SavedPreferences }


choosePreference : Settings.Settings -> Model -> ( Model, Cmd Msg )
choosePreference settings model =
    Preferences.choose (prefConfig model) settings model.preferences
        |> Tuple.mapFirst (\p -> { model | settings = settings, preferences = p })
