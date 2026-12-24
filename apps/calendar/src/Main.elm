port module Main exposing (main)

{-| A calendar in the manner of Google Calendar: people sign in, keep several
calendars, share them, invite one another, and import from Google Calendar and
from calendar files and invitations (`.ics`).

This module is the shell: the flags, the session, the side navigation, the route, the
toasts and the two ports. Every screen and dialog is a module of its own that asks the
shell for what it cannot do through `Out`.

-}

import Api exposing (User)
import App exposing (Auth(..), Model, Msg(..), Source(..), anyContext, contextOf, isSignedIn, navEntries, working)
import AppView
import Away
import Browser
import Browser.Navigation as Nav
import Clock
import Context exposing (Context, Out(..))
import Copy.Search
import Dialogs
import Json.Decode as Decode
import Keys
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
import Page.Calendar as Calendar
import Page.Calendar.Choices as Choices
import Page.Event as EventDetailPage
import Page.EventEdit as EventEditPage
import Page.Events as Events
import Page.Import as Import
import Page.Inbox as Inbox
import Page.Rooms.Board as RoomsBoard
import Page.Rooms.Requests as RoomRequests
import Page.Search as SearchPage
import Page.SignIn as SignIn
import Palette
import Preferences
import Route exposing (Page(..), Route(..))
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
                    , Sub.map WorkMsg (Work.subscriptions (working model) model.work)
                    , if working model then
                        Sub.map NoticesMsg (Notices.subscriptions model.notices)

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
    ( { shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (Navigation.entries { invitations = 0, permissions = [], locale = Settings.locale (Preferences.initialSettings flags) }) (Route.navPage page)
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
      , inbox = Inbox.init
      , rooms = RoomsBoard.init
      , roomRequests = RoomRequests.init
      , palette = Palette.init
      , search = SearchPage.init
      , keyHelp = ShortcutHelp.init "key-help"
      , toasts = Toast.init "toasts"
      , work = Work.init 0
      , calendar = Calendar.init route
      , dialogs = Dialogs.init
      , away = Away.init 0
      , notices = Notices.init 0
      , shortcuts = Shortcut.init
      , import_ = Import.init
      , events = Events.init
      , eventsQuery = Route.eventsQuery url
      , eventPage = EventDetailPage.init
      , eventEdit = EventEditPage.init
      , guard = LeaveGuard.initAt "leave-dialog" key (Route.parse >> Route.draft) url
      }
    , Cmd.batch [ Cmd.map ClockMsg clockCmd, Api.me GotMe, Api.config GotConfig ]
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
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
                    -- "Leave": the draft is given up here.
                    ( { model | guard = guard, eventEdit = EventEditPage.giveUp model.eventEdit }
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
                    ( { next | settings = Settings.withNow clock.now model.settings, dialogs = Dialogs.start clock.now model.dialogs, calendar = calendar }
                    , Cmd.batch [ Cmd.map ClockMsg cmd, Cmd.map CalendarMsg calendarCmd, pollNotices model ]
                    )

                Just (Clock.ZoneSet before) ->
                    ( { next | settings = Settings.withZone clock.zone model.settings, calendar = Calendar.clockMoved { before = before, today = clock.today } model.calendar }
                    , Cmd.map ClockMsg cmd
                    )

                Nothing ->
                    ( next, Cmd.map ClockMsg cmd )

        GotConfig result ->
            ( { model | demoUsers = Result.map .demo result |> Result.withDefault model.demoUsers }, Cmd.none )

        WorkMsg inner ->
            Work.update { now = model.clock.now, active = working model } inner model.work
                |> Tuple.mapBoth (\s -> { model | work = s }) (Cmd.map WorkMsg)

        GotMe (Ok user) ->
            signedIn user model

        GotMe (Err _) ->
            ( { model | auth = SignedOut }, Cmd.none )

        SignInMsg inner ->
            let
                ( signIn, cmd, outs ) =
                    SignIn.update { zoneName = model.clock.zoneName } inner model.signIn
            in
            ( { model | signIn = signIn }, Cmd.map SignInMsg cmd )
                |> andThen (applyOuts outs)

        SignOut ->
            -- Busy until signed out: the workplace and connections send nothing more (see `working`).
            ( { model | signingOut = True }, Api.logout SignedOutDone )

        SignedOutDone _ ->
            ( forget { model | auth = SignedOut, signingOut = False, signIn = SignIn.idle model.signIn }, Cmd.none )

        SwitchUser user ->
            if EventEditPage.isDirty model.eventEdit then
                toast Theme.Warning (Copy.Search.leaveDraftFirst (Settings.locale model.settings)) model

            else
                -- Nothing more is sent for the person who leaves (see `working`).
                ( { model | signingOut = True }, Api.demoLogin user.email Switched )

        Switched (Ok user) ->
            signedIn user (forget { model | signingOut = False })

        Switched (Err problem) ->
            toast Theme.Danger (Copy.Search.switchFailed (Settings.locale model.settings) (Api.message problem)) { model | signingOut = False }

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
            SearchPage.update model.key inner model.search |> Tuple.mapBoth (\s -> { model | search = s }) (Cmd.map SearchMsg)

        GotSession (Ok session) ->
            let
                ( settings, cmd ) =
                    Preferences.adopt (prefConfig model) session.preferences model.settings model.preferences
            in
            let
                ( withDemo, demoCmd ) =
                    case session.demoWeek |> Maybe.andThen Date.fromIso of
                        Just week ->
                            Calendar.openDemoWeek model.clock.zoneName week model.calendar

                        Nothing ->
                            ( model.calendar, Cmd.none )

                ( withZone, zoneCmd ) =
                    Calendar.setSecondZone session.secondZone withDemo

                withChoices =
                    Decode.decodeValue Choices.decoder session.settings |> Result.map (\choices -> Calendar.setChoices choices withZone) |> Result.withDefault withZone
            in
            ( withNavigation { model | settings = settings, role = session.role, permissions = session.permissions, calendar = withChoices }
            , Cmd.batch [ cmd, Cmd.map CalendarMsg demoCmd, Cmd.map CalendarMsg zoneCmd ]
            )
                |> andThen
                    (\next ->
                        if next.page == RoomRequestsPage || next.route == Route.RoomsBoard Nothing then
                            enterRoute False next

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

        InboxMsg inner ->
            Inbox.update (anyContext model) inner model.inbox
                |> lift (\s -> withInbox s model) InboxMsg

        App.Reload ->
            reloadAll model

        CalendarMsg inner ->
            Calendar.update (anyContext model) inner model.calendar |> lift (\s -> { model | calendar = s }) CalendarMsg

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
                        |> andThen (followChanges next.changed)
                )

        ShortcutMsg inner ->
            let
                ( shortcuts, fired ) =
                    Shortcut.update (Keys.shortcuts model) inner model.shortcuts
            in
            case fired of
                Just next ->
                    update next { model | shortcuts = shortcuts }

                Nothing ->
                    ( { model | shortcuts = shortcuts }, Cmd.none )

        EventsMsg inner ->
            withContext model
                (\ctx -> Events.update ctx model.key inner model.events |> lift (\s -> { model | events = s }) EventsMsg)

        EventEditMsg inner ->
            withContext model (\ctx -> EventEditPage.update ctx inner model.eventEdit |> lift (\s -> withEditor s model) EventEditMsg)

        EventMsg inner ->
            withContext model
                (\ctx -> EventDetailPage.update ctx inner model.eventPage |> lift (\s -> { model | eventPage = s }) EventMsg)

        ImportMsg inner ->
            withContext model
                (\ctx -> Import.update ctx inner model.import_ |> lift (\s -> { model | import_ = s }) ImportMsg)



-- UPDATE HELPERS


{-| Nothing of the person who left stays on the page.
-}
forget : Model -> Model
forget model =
    let
        session =
            Work.session model.work + 1
    in
    { model
        | calendar = Calendar.signedOut model.calendar
        , inbox = Inbox.init
        , permissions = []
        , rooms = RoomsBoard.init
        , roomRequests = RoomRequests.init
        , away = Away.init session
        , notices = Notices.init session
        , toasts = Toast.dismissAll model.toasts
        , people = []
        , work = Work.init session
        , events = Events.init
        , eventPage = EventDetailPage.init
        , palette = Palette.init
        , search = SearchPage.init
    }


{-| What was picked in the command palette.
-}
act : Palette.Action -> Model -> ( Model, Cmd Msg )
act action model =
    case action of
        Palette.Visit address ->
            ( model, Nav.pushUrl model.key address )

        Palette.OpenAway ->
            update OpenAway model

        Palette.Display settings ->
            choosePreference settings model

        Palette.SwitchUser user ->
            update (SwitchUser user) model


{-| The address changed (and no question is open): show its page and enter it.
-}
addressChanged : Url -> AppShell.State Page -> Cmd Msg -> Model -> ( Model, Cmd Msg )
addressChanged url shell shellCmd model =
    let
        route =
            Route.parse url

        page =
            Route.page route

        calendar =
            case route of
                Dated mode date ->
                    Calendar.openRoute mode date model.calendar

                _ ->
                    model.calendar
    in
    ( { model | calendar = calendar, page = page, route = route, eventsQuery = Route.eventsQuery url, shell = AppShell.setPage (navEntries model) (Route.navPage page) shell }
    , Cmd.batch
        [ shellCmd
        , if not (isSignedIn model) then
            Cmd.none

          else if page == CalendarPage then
            Cmd.map CalendarMsg Calendar.enter

          else if page == InvitationsPage then
            Cmd.none

          else
            Cmd.none
        ]
    )
        |> andThen
            (\next ->
                if isSignedIn next then
                    enterRoute (model.page == page && (page == EventsPage || page == SearchPage || Route.draft model.route == Route.draft route)) next

                else
                    ( next, Cmd.none )
            )


andThen : (Model -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
andThen f ( model, cmd ) =
    let
        ( next, cmd2 ) =
            f model
    in
    ( next, Cmd.batch [ cmd, cmd2 ] )


{-| The state a page or dialog returned, its commands, and what it asked of the shell.
-}
lift : (sub -> Model) -> (inner -> Msg) -> ( sub, Cmd inner, List Out ) -> ( Model, Cmd Msg )
lift set wrap ( sub, cmd, outs ) =
    ( set sub, Cmd.map wrap cmd )
        |> andThen (applyOuts outs)


withContext : Model -> (Context -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withContext model f =
    case contextOf model of
        Just ctx ->
            f ctx

        Nothing ->
            ( model, Cmd.none )


followLink : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
followLink request model =
    AppShell.follow request model.shell
        |> Tuple.mapBoth (\shell -> { model | shell = shell }) (Cmd.map ShellMsg)


{-| The editor's state, and whether leaving the page must ask first.
-}
withEditor : EventEditPage.Model -> Model -> Model
withEditor editor model =
    { model | eventEdit = editor, guard = LeaveGuard.setDirty EditorSource (EventEditPage.isDirty editor) model.guard }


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
            Toast.push [ Toast.tone Theme.Success, Toast.message text, Toast.action "Undo" (CalendarMsg (Calendar.Undo undoable)), Toast.duration 8000 ] model.toasts
                |> Tuple.mapBoth (\t -> { model | toasts = t }) (Cmd.map ToastMsg)

        Context.Reload ->
            reloadAll model

        SignedInAs user ->
            signedIn user model

        Go address ->
            ( model, Nav.pushUrl model.key address )

        SessionLost ->
            -- The sign-in page replaces the view; the page, its address and the draft stay.
            ( { model | auth = SignedOut, signIn = SignIn.idle model.signIn }, Cmd.none )

        EntryChanged entry ->
            ( { model | calendar = Calendar.replaceEntry entry model.calendar }, Cmd.none )

        ModalClosed ->
            Calendar.returnFocus model.calendar
                |> (\( s, cmd ) -> ( { model | calendar = s }, Cmd.map CalendarMsg cmd ))

        _ ->
            ( model, Cmd.none )


signedIn : User -> Model -> ( Model, Cmd Msg )
signedIn user model =
    let
        ( work, workCmd ) =
            Work.load (Work.session model.work + 1)

        ( calendar, calendarCmd ) =
            Calendar.loadCalendars model.calendar
    in
    ( { model | auth = SignedIn user, preferences = Preferences.untouch model.preferences, calendar = calendar, work = work }
    , Cmd.batch
        [ Api.session GotSession
        , Cmd.map CalendarMsg calendarCmd
        , Api.people GotPeople
        , Cmd.map CalendarMsg Calendar.scrollToMorning
        , Cmd.map WorkMsg workCmd
        , Cmd.map NoticesMsg Notices.start
        ]
    )
        |> andThen loadInbox
        |> andThen
            (\next ->
                if next.page == InvitationsPage then
                    ( next, Cmd.none )

                else
                    enterRoute False next
            )


{-| The reminders are asked for with every reading of the clock (30 seconds), while signed in.
-}
pollNotices : Model -> Cmd Msg
pollNotices model =
    if working model then
        Cmd.map NoticesMsg Notices.remind

    else
        Cmd.none


{-| Others changed these kinds of records: the page that shows them reads them again, without dimming,
and the invitations with their number.
-}
followChanges : List String -> Model -> ( Model, Cmd Msg )
followChanges entities model =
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

                    RoomRequestsPage ->
                        RoomRequests.quietly model.roomRequests |> Tuple.mapBoth (\s -> { model | roomRequests = s }) (Cmd.map RoomRequestsMsg)

                    _ ->
                        ( model, Cmd.none )
            )
            |> andThen (\next -> Inbox.quietly next.inbox |> Tuple.mapBoth (\s -> { next | inbox = s }) (Cmd.map InboxMsg))


prefConfig : Model -> Preferences.Config Msg
prefConfig model =
    { save = savePreferences, now = model.clock.now, signedIn = isSignedIn model, toMsg = SavedPreferences }


choosePreference : Settings.Settings -> Model -> ( Model, Cmd Msg )
choosePreference settings model =
    Preferences.choose (prefConfig model) settings model.preferences
        |> Tuple.mapFirst (\p -> { model | settings = settings, preferences = p })


{-| The page of a route that asks the server for its own data was opened by an address, or by
signing in on it: the events list, or one event.
-}
enterRoute : Bool -> Model -> ( Model, Cmd Msg )
enterRoute alreadyThere model =
    case ( model.page, model.route ) of
        ( EventsPage, _ ) ->
            enterEvents alreadyThere model

        ( SearchPage, _ ) ->
            SearchPage.enter alreadyThere model.eventsQuery model.search |> Tuple.mapBoth (\s -> { model | search = s }) (Cmd.map SearchMsg)

        ( EventEditPage, Route.EventEdit target ) ->
            enterEditor alreadyThere False target model

        ( EventEditPage, Route.EventFind target ) ->
            enterEditor alreadyThere True target model

        ( RoomsPage, Route.RoomsBoard target ) ->
            withContext model (\ctx -> RoomsBoard.enter ctx (Calendar.shownDate model.calendar) target model.rooms |> Tuple.mapBoth (\s -> { model | rooms = s }) (Cmd.map RoomsMsg))

        ( RoomRequestsPage, _ ) ->
            if List.member "room.decide" model.permissions then
                RoomRequests.load model.roomRequests |> Tuple.mapBoth (\s -> { model | roomRequests = s }) (Cmd.map RoomRequestsMsg)

            else
                -- Not known yet, or not allowed: `GotSession` asks again.
                ( model, Cmd.none )

        ( InvitationsPage, _ ) ->
            loadInbox model

        ( EventPage, Route.EventDetail target ) ->
            EventDetailPage.enter target model.eventPage
                |> Tuple.mapBoth (\s -> { model | eventPage = s }) (Cmd.map EventMsg)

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


reloadAll : Model -> ( Model, Cmd Msg )
reloadAll model =
    Calendar.refresh model.calendar
        |> (\( s, cmd ) -> ( { model | calendar = s }, Cmd.map CalendarMsg cmd ))
        |> andThen loadInbox


loadInbox : Model -> ( Model, Cmd Msg )
loadInbox model =
    Inbox.load model.inbox |> Tuple.mapBoth (\s -> { model | inbox = s }) (Cmd.map InboxMsg)


{-| The invitations, and their number in the navigation.
-}
withInbox : Inbox.Model -> Model -> Model
withInbox inbox model =
    withNavigation { model | inbox = inbox }


{-| The navigation follows the count, the permissions and the language.
-}
withNavigation : Model -> Model
withNavigation model =
    { model | shell = AppShell.setPage (navEntries model) (Route.navPage model.page) model.shell }
