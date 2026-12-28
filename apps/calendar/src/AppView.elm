module AppView exposing (view)

{-| The shell's view: the signed-out page, the app shell with its navigation and overlays, and
the page of the route. Moved out of `Main` (N9, B25).

@docs view

-}

import Api exposing (User)
import App exposing (Auth(..), Model, Msg(..), contextFor, missingPermission, navEntries)
import Away
import Browser
import Context
import Copy
import Copy.Away
import Copy.Calendar
import Copy.Search
import Dialogs
import Gcal
import Html exposing (Html)
import Html.Keyed
import Keys
import Klar
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Icon.Calendar as CalendarIcon
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.SideNav as SideNav
import Klar.Spinner as Spinner
import Klar.Theme as Theme
import Klar.Toast as Toast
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
import Page.Calendar.State as CalendarState
import Page.Calendar.View as CalendarView
import Page.Calendars as CalendarsPage
import Page.Dashboard as DashboardPage
import Page.Event as EventDetailPage
import Page.EventEdit as EventEditPage
import Page.Events as Events
import Page.Import as Import
import Page.Inbox as Inbox
import Page.Invitations as Invitations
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
import Page.Status as Status
import Page.Team as TeamPage
import Palette
import Preferences
import Route exposing (Page(..))
import Time
import Work


view : Model -> Browser.Document Msg
view model =
    { title =
        case ( Time.posixToMillis model.clock.now == 0, model.page ) of
            ( True, _ ) ->
                Route.title (Settings.locale model.settings) Route.Home

            ( _, CalendarPage ) ->
                CalendarView.periodTitle (Settings.locale model.settings) model.calendar ++ " · " ++ Route.title (Settings.locale model.settings) Route.Home

            _ ->
                Route.title (Settings.locale model.settings) model.route
    , body =
        [ Klar.stylesheetFor (paper model).settings
        , if Time.posixToMillis model.clock.now == 0 then
            loading model

          else if model.page == BookPage then
            BookPage.view (App.visitor model) model.book |> Html.map BookMsg

          else if model.page == BookManagePage then
            BookManagePage.view (App.visitor model) model.bookManage |> Html.map BookManageMsg

          else
            viewMember model
        ]
    }


loading : Model -> Html msg
loading model =
    Layout.container [ Layout.padding 8 ] [ Spinner.view [ Spinner.label (Copy.Calendar.loading (Settings.locale model.settings)) ] ]


{-| The pages of the company: they need a session.
-}
viewMember : Model -> Html Msg
viewMember model =
    case model.auth of
        Checking ->
            loading model

        SignedOut ->
            SignIn.view model.settings model.demoUsers model.signIn |> Html.map SignInMsg

        SignedIn user ->
            if model.page == RoomSignPage && App.missingPermission model == Nothing then
                RoomSign.view (contextFor user (paper model)) model.roomSign |> Html.map RoomSignMsg

            else if model.page == RoomDisplayPage && App.missingPermission model == Nothing then
                RoomDisplay.view (contextFor user (paper model)) model.roomDisplay |> Html.map RoomDisplayMsg

            else
                viewShell user model


{-| A page for paper is light, whatever the person's mode is, and a display on a wall has high contrast.
-}
paper : Model -> Model
paper model =
    if model.page == RoomSignPage then
        { model | settings = Settings.withMode Theme.Light model.settings }

    else if model.page == RoomDisplayPage then
        { model | settings = Settings.withTheme Theme.contrast model.settings }

    else
        model


viewShell : User -> Model -> Html Msg
viewShell user model =
    let
        ctx =
            contextFor user model

        -- The dialogs of a page are listed only while it is shown: twelve closed dialogs at the most
        -- remember where the focus was, and the calendar, the rooms and the team day have the same one.
        dialogsOf page overlays =
            if model.page == page then
                overlays

            else
                []
    in
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand (AppShell.brandLink { name = Copy.appName, href = "#/workplace", logo = Just (Icon.sized Icon.Large Icon.calendar) })
        , AppShell.sidebar (viewSidebar ctx model)
        , AppShell.userName user.name
        , AppShell.userRole user.email
        , AppShell.userMenu
            (Menu.view UserMenuMsg
                [ Menu.kebab (Copy.Calendar.accountMenu (Settings.locale model.settings))
                , Menu.alignEnd
                , Menu.settings model.settings
                , Menu.items (keysItem model :: demoItems user model ++ awayItem model ++ Menu.separator :: Preferences.menuItems Choose model.settings)
                ]
                model.userMenu
            )
        , AppShell.actions [ Notices.viewLive ctx model.notices |> Html.map NoticesMsg, Button.view [ Button.ghost, Button.small, Button.icon Icon.logOut, Button.onClick SignOut, Button.settings model.settings ] (Copy.Calendar.signOut (Settings.locale model.settings)), Notices.viewBell ctx model.notices |> Html.map NoticesMsg ]
        , AppShell.onSearch (OpenPalette "")
        , AppShell.searchPlaceholder (Copy.Search.paletteHint (Settings.locale model.settings))
        , AppShell.shortcuts (Shortcut.listen ShortcutMsg (Keys.shortcuts model) model.shortcuts)
        , AppShell.overlays (CalendarView.listsDrawer ctx (listsConfig model) model.calendar :: List.map (Overlay.map DialogsMsg) (Dialogs.overlays ctx model.dialogs) ++ dialogsOf CalendarPage (List.map (Overlay.map CalendarMsg) (Calendar.overlays ctx model.calendar)) ++ dialogsOf RoomsPage (List.map (Overlay.map RoomsMsg) (RoomsBoard.overlays ctx model.rooms)) ++ dialogsOf TeamPage (List.map (Overlay.map TeamMsg) (TeamPage.overlays ctx model.team)) ++ dialogsOf OrganizationPage (List.map (Overlay.map OrganizationMsg) (OrganizationPage.overlays ctx model.organization)) ++ dialogsOf UsersPage (List.map (Overlay.map UsersMsg) (UsersPage.overlays ctx model.users)) ++ dialogsOf AuditPage (List.map (Overlay.map AuditMsg) (AuditPage.overlays ctx model.audit)) ++ dialogsOf RoomListPage (List.map (Overlay.map RoomListMsg) (RoomList.overlays ctx model.roomList)) ++ dialogsOf BookingPagePage (List.map (Overlay.map BookingPageMsg) (BookingPage.overlays ctx model.bookingPage)) ++ dialogsOf CalendarsPage (List.map (Overlay.map CalendarsMsg) (CalendarsPage.overlays ctx model.calendarsPage)) ++ dialogsOf ImportPage (List.map (Overlay.map WorkMsg) (Work.googleOverlays ctx model.work)) ++ dialogsOf SettingsPage (List.map (Overlay.map SettingsMsg) (SettingsPage.overlays ctx model.settingsPage)) ++ dialogsOf EventsPage (List.map (Overlay.map EventsMsg) (Events.overlays ctx model.events)) ++ List.map (Overlay.map AwayMsg) (Away.view ctx model.away) ++ [ Palette.view ctx { mode = model.calendar.mode, shown = CalendarState.shownDate model.calendar, demoUsers = model.demoUsers } model.palette |> Overlay.map PaletteMsg, ShortcutHelp.view KeysMsg [ ShortcutHelp.title (Copy.Search.showKeys (Settings.locale model.settings)), ShortcutHelp.settings model.settings ] (Keys.shortcuts model) model.keyHelp, LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard, Toast.view ToastMsg [ Toast.settings model.settings ] model.toasts ])
        ]
        [ case ( missingPermission model, model.page ) of
            ( Just permission, _ ) ->
                Status.noAccess ctx permission

            ( Nothing, NotFoundPage ) ->
                Status.notFound ctx

            ( Nothing, EventEditPage ) ->
                -- A keyed node: when the event page replaces the editor (after a save), the whole
                -- subtree is replaced, so no editor message is mapped through `EventMsg`. A save
                -- after a resolved 409 crashed in Page.Event.update without it (B25, C6).
                Html.Keyed.node "div" [] [ ( "event-editor", EventEditPage.view ctx model.eventEdit |> Html.map EventEditMsg ) ]

            ( Nothing, EventPage ) ->
                EventDetailPage.view ctx model.eventPage |> Html.map EventMsg

            ( Nothing, CalendarPage ) ->
                CalendarView.view ctx model.calendar |> Html.map CalendarMsg

            ( Nothing, WorkplacePage ) ->
                Work.viewWorkplace ctx model.work |> Html.map WorkMsg

            ( Nothing, InvitationsPage ) ->
                Invitations.view ctx
                    { meetings = Inbox.view ctx model.inbox |> Html.map InboxMsg
                    , sharing = Work.viewInbox ctx model.work |> Html.map WorkMsg
                    }

            ( Nothing, EventsPage ) ->
                Events.view ctx model.events |> Html.map EventsMsg

            ( Nothing, RoomsPage ) ->
                RoomsBoard.view ctx model.rooms |> Html.map RoomsMsg

            ( Nothing, TeamPage ) ->
                TeamPage.view ctx model.team |> Html.map TeamMsg

            ( Nothing, SearchPage ) ->
                SearchPage.view ctx model.search |> Html.map SearchMsg

            ( Nothing, DashboardPage ) ->
                DashboardPage.view ctx model.dashboard |> Html.map DashboardMsg

            ( Nothing, PeoplePage ) ->
                PeopleList.view ctx model.peopleList |> Html.map PeopleMsg

            ( Nothing, PersonPage ) ->
                PersonPage.view ctx model.personPage |> Html.map PersonMsg

            ( Nothing, SettingsPage ) ->
                SettingsPage.view ctx model.settingsPage |> Html.map SettingsMsg

            ( Nothing, OrganizationPage ) ->
                OrganizationPage.view ctx model.organization |> Html.map OrganizationMsg

            ( Nothing, UsersPage ) ->
                UsersPage.view ctx model.users |> Html.map UsersMsg

            ( Nothing, AuditPage ) ->
                AuditPage.view ctx model.audit |> Html.map AuditMsg

            ( Nothing, RoomListPage ) ->
                RoomList.view ctx model.roomList |> Html.map RoomListMsg

            ( Nothing, RoomPage ) ->
                RoomPage.view ctx model.room |> Html.map RoomMsg

            ( Nothing, RoomEditPage ) ->
                RoomEditPage.view ctx model.roomEdit |> Html.map RoomEditMsg

            ( Nothing, RoomSignPage ) ->
                RoomSign.view ctx model.roomSign |> Html.map RoomSignMsg

            ( Nothing, RoomDisplayPage ) ->
                RoomDisplay.view ctx model.roomDisplay |> Html.map RoomDisplayMsg

            ( Nothing, MeetingsReportPage ) ->
                MeetingsReport.view ctx model.meetingsReport |> Html.map MeetingsReportMsg

            ( Nothing, RoomsReportPage ) ->
                RoomsReport.view ctx model.roomsReport |> Html.map RoomsReportMsg

            ( Nothing, CalendarsPage ) ->
                CalendarsPage.view ctx model.calendarsPage |> Html.map CalendarsMsg

            ( Nothing, BookingPagesPage ) ->
                BookingList.view ctx model.bookingList |> Html.map BookingListMsg

            ( Nothing, BookingPagePage ) ->
                BookingPage.view ctx model.bookingPage |> Html.map BookingPageMsg

            ( Nothing, BookingEditPage ) ->
                BookingWizard.view ctx model.bookingWizard |> Html.map BookingWizardMsg

            ( Nothing, BookPage ) ->
                BookPage.view (App.visitor model) model.book |> Html.map BookMsg

            ( Nothing, BookManagePage ) ->
                BookManagePage.view (App.visitor model) model.bookManage |> Html.map BookManageMsg

            ( Nothing, RoomRequestsPage ) ->
                RoomRequests.view ctx model.roomRequests |> Html.map RoomRequestsMsg

            ( Nothing, ImportPage ) ->
                Import.viewPage ctx
                    { google = Work.viewGoogle ctx model.work |> Html.map WorkMsg
                    , import_ = model.import_
                    , toMsg = ImportMsg
                    }
        ]


{-| Days away are the person's own to set, for those who may write in a calendar. The permissions
arrive after the page is drawn: until then the item is there and disabled. It stands below the
submenu of the demo users, because the menu knows an open submenu by its place, and an item that
comes or goes above it would close it.
-}
awayItem : Model -> List (Menu.Item Msg)
awayItem model =
    let
        item =
            Menu.item (Copy.Away.menuItem (Settings.locale model.settings)) OpenAway |> Menu.withIcon CalendarIcon.calendarX
    in
    if List.isEmpty model.permissions then
        [ Menu.disabledItem item ]

    else if List.member "calendar.write" model.permissions then
        [ item ]

    else
        []


keysItem : Model -> Menu.Item Msg
keysItem model =
    Menu.item (Copy.Search.showKeys (Settings.locale model.settings)) (OpenKeys (Menu.triggerId model.userMenu))
        |> Menu.withIcon Icon.keyboard
        |> Menu.withShortcut (Shortcut.char '?')


{-| The demo company: another person with one click. Without `--demo` the server names nobody.
-}
demoItems : User -> Model -> List (Menu.Item Msg)
demoItems user model =
    if List.isEmpty model.demoUsers then
        []

    else
        [ Menu.submenu (Copy.Search.demoUsers (Settings.locale model.settings))
            (List.map (\other -> Menu.radioItem other.name (other.email == user.email) (SwitchUser other)) model.demoUsers)
        ]


viewSidebar : Context.Context -> Model -> Html Msg
viewSidebar ctx model =
    Layout.stack [ Layout.gap 4, Layout.padding 1 ]
        (AppShell.sideNav ShellMsg [ SideNav.entries (navEntries model), SideNav.ariaLabel (Copy.Calendar.pages (Settings.locale model.settings)), SideNav.settings model.settings ] model.shell
            :: (if CalendarView.inSidebar model.calendar then
                    CalendarView.viewSidebar ctx (listsConfig model) model.calendar

                else
                    []
               )
        )


listsConfig : Model -> { toMsg : Calendar.Msg -> Msg, onNewCalendar : Msg, onSettings : Gcal.CalendarEntry -> Msg, mayCreate : Bool }
listsConfig model =
    { toMsg = CalendarMsg, onNewCalendar = DialogsMsg Dialogs.newCalendar, onSettings = DialogsMsg << Dialogs.settingsOf, mayCreate = List.member "calendar.write" model.permissions }
