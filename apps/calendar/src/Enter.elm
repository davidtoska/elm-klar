module Enter exposing (changed, everything, inbox, newEvent, route, visitor, withBooking, withEditor, withOrganization, withPerson, withRoomEdit, withSettings)

{-| What is read when a page is opened, when others changed something, and when everything is read again.
-}

import App exposing (Model, Msg(..), Source(..), andThen, contextOf, withContext)
import Context exposing (Context)
import Klar.LeaveGuard as LeaveGuard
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
import Page.Calendars as CalendarsPage
import Page.Dashboard as Dashboard
import Page.Event as EventDetailPage
import Page.EventEdit as EventEditPage
import Page.Events as Events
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
import Page.Team as TeamPage
import Route exposing (Page(..))


{-| Others changed these kinds of records: the page that shows them reads them again, without dimming,
and the invitations with their number.
-}
changed : List String -> Model -> ( Model, Cmd Msg )
changed entities model =
    if not (List.member "event" entities) then
        ( model, Cmd.none )

    else
        withContext model
            (\ctx ->
                case model.page of
                    CalendarPage ->
                        Calendar.quietly ctx model.calendar |> Tuple.mapBoth (\s -> { model | calendar = s }) (Cmd.map CalendarMsg)

                    RoomsPage ->
                        RoomsBoard.quietly ctx model.rooms |> Tuple.mapBoth (\s -> { model | rooms = s }) (Cmd.map RoomsMsg)

                    TeamPage ->
                        TeamPage.quietly ctx model.team |> Tuple.mapBoth (\s -> { model | team = s }) (Cmd.map TeamMsg)

                    DashboardPage ->
                        Dashboard.quietly ctx model.dashboard |> Tuple.mapBoth (\s -> { model | dashboard = s }) (Cmd.map DashboardMsg)

                    PersonPage ->
                        PersonPage.quietly ctx model.personPage |> Tuple.mapBoth (\s -> withPerson s model) (Cmd.map PersonMsg)

                    BookingPagePage ->
                        BookingPage.quietly ctx model.bookingPage |> Tuple.mapBoth (\s -> { model | bookingPage = s }) (Cmd.map BookingPageMsg)

                    RoomDisplayPage ->
                        RoomDisplay.quietly model.roomDisplay |> Tuple.mapBoth (\s -> { model | roomDisplay = s }) (Cmd.map RoomDisplayMsg)

                    RoomRequestsPage ->
                        RoomRequests.quietly model.roomRequests |> Tuple.mapBoth (\s -> { model | roomRequests = s }) (Cmd.map RoomRequestsMsg)

                    _ ->
                        ( model, Cmd.none )
            )
            |> andThen (\next -> Inbox.quietly next.inbox |> Tuple.mapBoth (\s -> { next | inbox = s }) (Cmd.map InboxMsg))


{-| The page of a route that asks the server for its own data was opened by an address, or by
signing in on it: the events list, or one event.
-}
route : Bool -> Model -> ( Model, Cmd Msg )
route alreadyThere model =
    case ( model.page, model.route ) of
        ( EventsPage, _ ) ->
            enterEvents alreadyThere model

        ( SearchPage, _ ) ->
            SearchPage.enter alreadyThere model.eventsQuery model.search |> Tuple.mapBoth (\s -> { model | search = s }) (Cmd.map SearchMsg)

        ( DashboardPage, _ ) ->
            withContext model (\ctx -> Dashboard.enter ctx model.dashboard |> Tuple.mapBoth (\s -> { model | dashboard = s }) (Cmd.map DashboardMsg))

        ( PeoplePage, _ ) ->
            withContext model
                (\ctx ->
                    (if alreadyThere then
                        PeopleList.addressChanged

                     else
                        PeopleList.enter
                    )
                        ctx
                        model.key
                        model.eventsQuery
                        model.peopleList
                        |> Tuple.mapBoth (\s -> { model | peopleList = s }) (Cmd.map PeopleMsg)
                )

        ( PersonPage, Route.Person email ) ->
            withContext model (\ctx -> PersonPage.enter ctx email model.personPage |> Tuple.mapBoth (\s -> withPerson s model) (Cmd.map PersonMsg))

        ( SettingsPage, _ ) ->
            withContext model (\ctx -> SettingsPage.enter ctx model.settingsPage |> Tuple.mapBoth (\s -> withSettings s model) (Cmd.map SettingsMsg))

        ( OrganizationPage, _ ) ->
            if List.member "org.manage" model.permissions then
                OrganizationPage.enter model.organization |> Tuple.mapBoth (\s -> withOrganization s model) (Cmd.map OrganizationMsg)

            else
                -- Not known yet, or not allowed: `GotSession` asks again.
                ( model, Cmd.none )

        ( UsersPage, _ ) ->
            permitted "people.manage" model <|
                \ctx ->
                    choose alreadyThere UsersPage.addressChanged UsersPage.enter ctx model.key model.eventsQuery model.users
                        |> Tuple.mapBoth (\s -> { model | users = s }) (Cmd.map UsersMsg)

        ( AuditPage, _ ) ->
            permitted "audit.read" model <|
                \ctx ->
                    choose alreadyThere AuditPage.addressChanged AuditPage.enter ctx model.key model.eventsQuery model.audit
                        |> Tuple.mapBoth (\s -> { model | audit = s }) (Cmd.map AuditMsg)

        ( RoomListPage, _ ) ->
            permitted "room.read" model <|
                \ctx ->
                    choose alreadyThere RoomList.addressChanged RoomList.enter ctx model.key model.eventsQuery model.roomList
                        |> Tuple.mapBoth (\s -> { model | roomList = s }) (Cmd.map RoomListMsg)

        ( RoomPage, Route.RoomDetail id ) ->
            permitted "room.read" model <|
                \_ -> RoomPage.enter id model.room |> Tuple.mapBoth (\s -> { model | room = s }) (Cmd.map RoomMsg)

        ( RoomEditPage, Route.RoomEdit id ) ->
            permitted "room.manage" model <|
                \_ -> RoomEditPage.enter id model.roomEdit |> Tuple.mapBoth (\s -> withRoomEdit s model) (Cmd.map RoomEditMsg)

        ( RoomSignPage, Route.RoomSign id ) ->
            permitted "room.read" model <|
                \_ -> RoomSign.enter id model.eventsQuery |> Tuple.mapBoth (\s -> { model | roomSign = s }) (Cmd.map RoomSignMsg)

        ( RoomDisplayPage, Route.RoomDisplay id ) ->
            permitted "room.read" model <|
                \_ -> RoomDisplay.enter id model.roomDisplay |> Tuple.mapBoth (\s -> { model | roomDisplay = s }) (Cmd.map RoomDisplayMsg)

        ( MeetingsReportPage, _ ) ->
            permitted "report.read" model <|
                \ctx ->
                    choose alreadyThere MeetingsReport.addressChanged MeetingsReport.enter ctx model.key model.eventsQuery model.meetingsReport
                        |> Tuple.mapBoth (\s -> { model | meetingsReport = s }) (Cmd.map MeetingsReportMsg)

        ( RoomsReportPage, _ ) ->
            permitted "report.read" model <|
                \ctx ->
                    choose alreadyThere RoomsReport.addressChanged RoomsReport.enter ctx model.key model.eventsQuery model.roomsReport
                        |> Tuple.mapBoth (\s -> { model | roomsReport = s }) (Cmd.map RoomsReportMsg)

        ( BookingPagesPage, _ ) ->
            permitted "booking.manage" model <|
                \ctx ->
                    choose alreadyThere BookingList.addressChanged BookingList.enter ctx model.key model.eventsQuery model.bookingList
                        |> Tuple.mapBoth (\s -> { model | bookingList = s }) (Cmd.map BookingListMsg)

        ( BookingPagePage, Route.BookingPage id ) ->
            permitted "booking.manage" model <|
                \ctx -> BookingPage.enter ctx id model.bookingPage |> Tuple.mapBoth (\s -> { model | bookingPage = s }) (Cmd.map BookingPageMsg)

        ( BookingEditPage, Route.BookingEdit id ) ->
            permitted "booking.manage" model <|
                \ctx -> BookingWizard.enter ctx id model.bookingWizard |> Tuple.mapBoth (\s -> withBooking s model) (Cmd.map BookingWizardMsg)

        ( CalendarsPage, Route.Calendars id ) ->
            CalendarsPage.enter id model.calendarsPage |> Tuple.mapBoth (\s -> { model | calendarsPage = s }) (Cmd.map CalendarsMsg)

        ( EventEditPage, Route.EventEdit target ) ->
            enterEditor alreadyThere False target model

        ( EventEditPage, Route.EventFind target ) ->
            enterEditor alreadyThere True target model

        ( RoomsPage, Route.RoomsBoard target ) ->
            withContext model (\ctx -> RoomsBoard.enter ctx (CalendarState.shownDate model.calendar) target model.rooms |> Tuple.mapBoth (\s -> { model | rooms = s }) (Cmd.map RoomsMsg))

        ( TeamPage, Route.TeamDay date ) ->
            withContext model (\ctx -> TeamPage.enter ctx date model.eventsQuery model.team |> Tuple.mapBoth (\s -> { model | team = s }) (Cmd.map TeamMsg))

        ( RoomRequestsPage, _ ) ->
            if List.member "room.decide" model.permissions then
                RoomRequests.load model.roomRequests |> Tuple.mapBoth (\s -> { model | roomRequests = s }) (Cmd.map RoomRequestsMsg)

            else
                -- Not known yet, or not allowed: `GotSession` asks again.
                ( model, Cmd.none )

        ( InvitationsPage, _ ) ->
            inbox model

        ( EventPage, Route.EventDetail target ) ->
            EventDetailPage.enter target model.eventPage
                |> Tuple.mapBoth (\s -> { model | eventPage = s }) (Cmd.map EventMsg)

        _ ->
            ( model, Cmd.none )


{-| The pages of a visitor are opened whether somebody is signed in or not.
-}
visitor : Model -> ( Model, Cmd Msg )
visitor model =
    case model.route of
        Route.Book slug ->
            BookPage.enter slug model.book |> Tuple.mapBoth (\s -> { model | book = s }) (Cmd.map BookMsg)

        Route.BookManage token ->
            BookManagePage.enter token model.bookManage |> Tuple.mapBoth (\s -> { model | bookManage = s }) (Cmd.map BookManageMsg)

        _ ->
            ( model, Cmd.none )


{-| The editor or its "Find a time". The draft stays when the page only changed between the two, after a
lost session (C13), and after "Stay".
-}
enterEditor : Bool -> Bool -> EventEditPage.Target -> Model -> ( Model, Cmd Msg )
enterEditor alreadyThere finding target model =
    withContext model
        (\ctx ->
            let
                ( opened, cmd ) =
                    if alreadyThere || EventEditPage.isDirty model.eventEdit then
                        ( model.eventEdit, Cmd.none )

                    else
                        EventEditPage.enter ctx model.eventsQuery target model.eventEdit

                ( editor, more ) =
                    EventEditPage.setFinding ctx finding opened
            in
            ( withEditor editor model, Cmd.map EventEditMsg (Cmd.batch [ cmd, more ]) )
        )


{-| The settings or the zone arrived after the editor of a new event was opened by its address: an
untouched form starts again with them.
-}
newEvent : Model -> ( Model, Cmd Msg )
newEvent model =
    case model.route of
        Route.EventEdit Nothing ->
            enterEditor False False Nothing model

        Route.EventFind Nothing ->
            enterEditor False True Nothing model

        _ ->
            ( model, Cmd.none )


{-| The events list was opened by an address, or by signing in on it.
-}
enterEvents : Bool -> Model -> ( Model, Cmd Msg )
enterEvents alreadyThere model =
    case contextOf model of
        Just ctx ->
            (if alreadyThere then
                Events.addressChanged

             else
                Events.enter
            )
                ctx
                model.key
                model.eventsQuery
                model.events
                |> Tuple.mapBoth (\events -> { model | events = events }) (Cmd.map EventsMsg)

        Nothing ->
            ( model, Cmd.none )


choose : Bool -> a -> a -> a
choose is yes no =
    if is then
        yes

    else
        no


{-| Asks only when the permission is known: `GotSession` asks again.
-}
permitted : String -> Model -> (Context -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
permitted permission model ask =
    if List.member permission model.permissions then
        withContext model ask

    else
        ( model, Cmd.none )


everything : Model -> ( Model, Cmd Msg )
everything model =
    Calendar.refresh model.calendar
        |> (\( s, cmd ) -> ( { model | calendar = s }, Cmd.map CalendarMsg cmd ))
        |> andThen inbox
        |> andThen
            (\next ->
                if next.page == PersonPage then
                    withContext next (\ctx -> PersonPage.quietly ctx next.personPage |> Tuple.mapBoth (\s -> withPerson s next) (Cmd.map PersonMsg))

                else if next.page == CalendarsPage then
                    CalendarsPage.quietly next.calendarsPage |> Tuple.mapBoth (\s -> { next | calendarsPage = s }) (Cmd.map CalendarsMsg)

                else
                    ( next, Cmd.none )
            )


inbox : Model -> ( Model, Cmd Msg )
inbox model =
    Inbox.load model.inbox |> Tuple.mapBoth (\s -> { model | inbox = s }) (Cmd.map InboxMsg)


{-| The person's page, and whether leaving it loses working hours that were typed.
-}
withPerson : PersonPage.Model -> Model -> Model
withPerson person model =
    { model | personPage = person, guard = LeaveGuard.setDirty HoursSource (PersonPage.isDirty person) model.guard }


{-| The settings, and whether leaving them loses something typed.
-}
withSettings : SettingsPage.Model -> Model -> Model
withSettings page model =
    { model | settingsPage = page, guard = LeaveGuard.setDirty SettingsSource (SettingsPage.isDirty page) model.guard }


withRoomEdit : RoomEditPage.Model -> Model -> Model
withRoomEdit page model =
    { model | roomEdit = page, guard = LeaveGuard.setDirty RoomSource (RoomEditPage.isDirty page) model.guard }


withBooking : BookingWizard.Model -> Model -> Model
withBooking page model =
    { model | bookingWizard = page, guard = LeaveGuard.setDirty BookingSource (BookingWizard.isDirty page) model.guard }


withOrganization : OrganizationPage.Model -> Model -> Model
withOrganization page model =
    { model | organization = page, guard = LeaveGuard.setDirty OrganizationSource (OrganizationPage.isDirty page) model.guard }


{-| The editor's state, and whether leaving the page must ask first.
-}
withEditor : EventEditPage.Model -> Model -> Model
withEditor editor model =
    { model | eventEdit = editor, guard = LeaveGuard.setDirty EditorSource (EventEditPage.isDirty editor) model.guard }
