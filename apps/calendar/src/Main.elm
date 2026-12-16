port module Main exposing (main)

{-| A calendar in the manner of Google Calendar: people sign in, keep several
calendars, share them, invite one another, and import from Google Calendar and
from calendar files and invitations (`.ics`).

This module is the shell: the flags, the session, the side navigation, the route, the
toasts and the two ports. Every screen and dialog is a module of its own that asks the
shell for what it cannot do through `Out`.

-}

import Api exposing (User)
import Browser
import Browser.Navigation as Nav
import Clock
import Context exposing (Context, Out(..))
import Dialogs
import Gcal exposing (Event)
import Html exposing (Html)
import Klar
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Date as Date
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Spinner as Spinner
import Klar.Theme as Theme
import Klar.Toast as Toast
import Navigation
import Page.Calendar as Calendar
import Page.Calendar.View as CalendarView
import Page.Event as EventDetailPage
import Page.Events as Events
import Page.Import as Import
import Page.Invitations as Invitations
import Page.SignIn as SignIn
import Page.Status as Status
import Preferences
import Route exposing (Page(..), Route(..))
import Time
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
        , view = view
        , subscriptions =
            \model ->
                Sub.batch
                    [ Sub.map ClockMsg Clock.subscriptions
                    , Sub.map WorkMsg (Work.subscriptions (working model) model.work)
                    , Shortcut.subscription ShortcutMsg (calendarShortcuts model) model.shortcuts
                    ]
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }



-- MODEL


type Auth
    = Checking
    | SignedOut
    | SignedIn User


type alias Model =
    { shell : AppShell.State Page
    , page : Page
    , route : Route
    , key : Nav.Key
    , clock : Clock.Model
    , settings : Settings.Settings
    , userMenu : Menu.State
    , preferences : Preferences.Model
    , auth : Auth
    , signIn : SignIn.Model
    , signingOut : Bool
    , demoUsers : List User
    , role : String
    , permissions : List String
    , people : List User
    , invites : Remote (List Event)
    , toasts : Toast.State Msg
    , work : Work.Model
    , calendar : Calendar.Model
    , dialogs : Dialogs.Model
    , shortcuts : Shortcut.State
    , import_ : Import.Model
    , events : Events.Model
    , eventsQuery : String
    , eventPage : EventDetailPage.Model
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
    ( { shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (Navigation.entries 0) (Route.navPage page)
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
      , invites = Remote.Loading
      , toasts = Toast.init "toasts"
      , work = Work.init 0
      , calendar = Calendar.init route
      , dialogs = Dialogs.init
      , shortcuts = Shortcut.init
      , import_ = Import.init
      , events = Events.init
      , eventsQuery = Route.eventsQuery url
      , eventPage = EventDetailPage.init
      }
    , Cmd.batch [ Cmd.map ClockMsg clockCmd, Api.me GotMe, Api.config GotConfig ]
    )



-- MESSAGES


type Msg
    = ShellMsg AppShell.Msg
    | ToastMsg Toast.Msg
    | ClockMsg Clock.Msg
    | GotConfig (Result Problem { googleClientId : String, demo : List User })
      -- signing in and out
    | GotMe (Result Problem User)
    | SignInMsg SignIn.Msg
    | SignOut
    | SignedOutDone (Result Problem ())
      -- the session and the person's choices
    | GotSession (Result Api.Failure Api.Session)
    | UserMenuMsg Menu.Msg
    | Choose (Settings.Settings -> Settings.Settings)
    | SavedPreferences (Result Api.Failure ())
    | GotPeople (Result Problem (List User))
    | GotInvites (Result Problem (List Event))
    | Reload
    | WorkMsg Work.Msg
    | CalendarMsg Calendar.Msg
    | DialogsMsg Dialogs.Msg
    | ImportMsg Import.Msg
    | EventsMsg Events.Msg
    | EventMsg EventDetailPage.Msg
    | ShortcutMsg Shortcut.Msg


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
                    ( { model | calendar = calendar, page = page, route = route, eventsQuery = Route.eventsQuery url, shell = AppShell.setPage (Navigation.entries (inviteCount model)) (Route.navPage page) shell }
                    , Cmd.batch
                        [ Cmd.map ShellMsg cmd
                        , if not (isSignedIn model) then
                            Cmd.none

                          else if page == CalendarPage then
                            Cmd.map CalendarMsg Calendar.enter

                          else if page == InvitationsPage then
                            loadInvites model

                          else
                            Cmd.none
                        ]
                    )
                        |> andThen
                            (\next ->
                                if isSignedIn next then
                                    enterRoute (model.page == EventsPage) next

                                else
                                    ( next, Cmd.none )
                            )

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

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
                    , Cmd.batch [ Cmd.map ClockMsg cmd, Cmd.map CalendarMsg calendarCmd ]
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
            ( { model
                | auth = SignedOut
                , signingOut = False
                , signIn = SignIn.idle model.signIn
                , calendar = Calendar.signedOut model.calendar
                , invites = Remote.Loading
                , people = []
                , work = Work.init (Work.session model.work + 1)
                , events = Events.init
                , eventPage = EventDetailPage.init
              }
            , Cmd.none
            )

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
            in
            ( { model | settings = settings, role = session.role, permissions = session.permissions, calendar = withZone }
            , Cmd.batch [ cmd, Cmd.map CalendarMsg demoCmd, Cmd.map CalendarMsg zoneCmd ]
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

        GotInvites result ->
            let
                next =
                    { model | invites = Remote.fromResult result }
            in
            ( { next | shell = AppShell.setPage (Navigation.entries (inviteCount next)) (Route.navPage model.page) model.shell }, Cmd.none )

        Reload ->
            reloadAll model

        CalendarMsg inner ->
            Calendar.update (anyContext model) inner model.calendar |> lift (\s -> { model | calendar = s }) CalendarMsg

        DialogsMsg inner ->
            Dialogs.update (anyContext model) inner model.dialogs |> lift (\s -> { model | dialogs = s }) DialogsMsg

        ShortcutMsg inner ->
            let
                ( shortcuts, fired ) =
                    Shortcut.update (calendarShortcuts model) inner model.shortcuts
            in
            case fired of
                Just next ->
                    update next { model | shortcuts = shortcuts }

                Nothing ->
                    ( { model | shortcuts = shortcuts }, Cmd.none )

        EventsMsg inner ->
            withContext model
                (\ctx -> Events.update ctx model.key inner model.events |> lift (\s -> { model | events = s }) EventsMsg)

        EventMsg inner ->
            EventDetailPage.update inner model.eventPage
                |> Tuple.mapBoth (\s -> { model | eventPage = s }) (Cmd.map EventMsg)

        ImportMsg inner ->
            withContext model
                (\ctx -> Import.update ctx inner model.import_ |> lift (\s -> { model | import_ = s }) ImportMsg)



-- UPDATE HELPERS


{-| The keys of the calendar page (plan section 7): only while it is shown and someone is
signed in. `Shortcut` does not fire them in a field or while a dialog is open.
-}
calendarShortcuts : Model -> List (Shortcut.Shortcut Msg)
calendarShortcuts model =
    if model.page == CalendarPage && isSignedIn model then
        let
            on key label msg =
                Shortcut.shortcut (Shortcut.char key) "Calendar" label (CalendarMsg msg)
        in
        [ on 'c' "Create event" Calendar.OpenNew
        , on 't' "Today" Calendar.GoToday
        , on 'j' "Next period" Calendar.GoNext
        , on 'n' "Next period" Calendar.GoNext
        , on 'k' "Previous period" Calendar.GoPrevious
        , on 'p' "Previous period" Calendar.GoPrevious
        , on 'd' "Day" (Calendar.SetMode "day")
        , on 'x' "Work week" (Calendar.SetMode "workweek")
        , on 'w' "Week" (Calendar.SetMode "week")
        , on 'm' "Month" (Calendar.SetMode "month")
        , on 'a' "Agenda" (Calendar.SetMode "agenda")
        , Shortcut.shortcut (Shortcut.char 'r') "Calendar" "Refresh" Reload
        ]

    else
        []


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


{-| Answers reach the calendar and the dialogs whoever is signed in, as before the split.
-}
anyContext : Model -> Context
anyContext model =
    contextOf model |> Maybe.withDefault (contextFor { name = "", email = "" } model)


withContext : Model -> (Context -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withContext model f =
    case contextOf model of
        Just ctx ->
            f ctx

        Nothing ->
            ( model, Cmd.none )


toast : Theme.Tone -> String -> Model -> ( Model, Cmd Msg )
toast tone text model =
    Toast.push [ Toast.tone tone, Toast.message text ] model.toasts
        |> Tuple.mapBoth (\t -> { model | toasts = t }) (Cmd.map ToastMsg)


{-| What every page is given, once someone is signed in.
-}
contextOf : Model -> Maybe Context
contextOf model =
    case model.auth of
        SignedIn user ->
            Just (contextFor user model)

        _ ->
            Nothing


contextFor : User -> Model -> Context
contextFor user model =
    { settings = model.settings
    , user = user
    , zone = model.clock.zone
    , zoneName = model.clock.zoneName
    , now = model.clock.now
    , today = model.clock.today
    , calendars = Calendar.entries model.calendar
    , people = model.people
    , permissions = model.permissions
    }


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

        OfferUndo text id ->
            Toast.push [ Toast.tone Theme.Success, Toast.message text, Toast.action "Undo" (CalendarMsg (Calendar.UndoMove id)) ] model.toasts
                |> Tuple.mapBoth (\t -> { model | toasts = t }) (Cmd.map ToastMsg)

        Context.Reload ->
            reloadAll model

        SignedInAs user ->
            signedIn user model

        Go address ->
            ( model, Nav.pushUrl model.key address )

        EntryChanged entry ->
            ( { model | calendar = Calendar.replaceEntry entry model.calendar }, Cmd.none )

        ModalClosed ->
            Calendar.returnFocus model.calendar
                |> (\( s, cmd ) -> ( { model | calendar = s }, Cmd.map CalendarMsg cmd ))

        _ ->
            ( model, Cmd.none )


isSignedIn : Model -> Bool
isSignedIn model =
    Maybe.map (\_ -> True) (contextOf model) |> Maybe.withDefault False


{-| Signed in and not signing out: a request sent while the sign-out is on its way
would be refused (401).
-}
working : Model -> Bool
working model =
    isSignedIn model && not model.signingOut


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
        , loadInvites model
        , Cmd.map CalendarMsg Calendar.scrollToMorning
        , Cmd.map WorkMsg workCmd
        ]
    )
        |> andThen
            (\next ->
                enterRoute False next
            )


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

        ( EventPage, Route.EventDetail target ) ->
            EventDetailPage.enter target model.eventPage
                |> Tuple.mapBoth (\s -> { model | eventPage = s }) (Cmd.map EventMsg)

        _ ->
            ( model, Cmd.none )


{-| The permission a page needs that the person lacks, once the session has said what they have.
-}
missingPermission : Model -> Maybe String
missingPermission model =
    case model.page of
        EventsPage ->
            lacking "calendar.read" model

        EventPage ->
            lacking "calendar.read" model

        _ ->
            Nothing


lacking : String -> Model -> Maybe String
lacking permission model =
    if List.isEmpty model.permissions || List.member permission model.permissions then
        Nothing

    else
        Just permission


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
        |> (\( s, cmd ) -> ( { model | calendar = s }, Cmd.batch [ Cmd.map CalendarMsg cmd, loadInvites model ] ))


loadInvites : Model -> Cmd Msg
loadInvites model =
    Api.events { calendarId = "primary", from = model.clock.today, to = Date.addDays 366 model.clock.today, zone = model.clock.zoneName } GotInvites


inviteCount : Model -> Int
inviteCount model =
    List.length (Invitations.pending model.invites) + Work.unread model.work



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title =
        case ( Time.posixToMillis model.clock.now == 0, model.page ) of
            ( True, _ ) ->
                Route.title (Settings.locale model.settings) Route.Home

            ( _, CalendarPage ) ->
                CalendarView.periodTitle model.calendar ++ " · " ++ Route.title (Settings.locale model.settings) Route.Home

            _ ->
                Route.title (Settings.locale model.settings) model.route
    , body =
        [ Klar.stylesheetFor model.settings
        , case ( Time.posixToMillis model.clock.now == 0, model.auth ) of
            ( True, _ ) ->
                Layout.container [ Layout.padding 8 ] [ Spinner.view [ Spinner.label "Loading" ] ]

            ( _, Checking ) ->
                Layout.container [ Layout.padding 8 ] [ Spinner.view [ Spinner.label "Loading" ] ]

            ( _, SignedOut ) ->
                SignIn.view model.settings model.demoUsers model.signIn |> Html.map SignInMsg

            ( _, SignedIn user ) ->
                viewShell user model
        ]
    }


viewShell : User -> Model -> Html Msg
viewShell user model =
    let
        ctx =
            contextFor user model
    in
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand (AppShell.brandLink { name = "Northstar", href = "#/workplace", logo = Nothing })
        , AppShell.sidebar (viewSidebar model)
        , AppShell.userName user.name
        , AppShell.userRole user.email
        , AppShell.userMenu
            (Menu.view UserMenuMsg
                [ Menu.kebab "Account menu"
                , Menu.alignEnd
                , Menu.settings model.settings
                , Menu.items (Preferences.menuItems Choose model.settings)
                ]
                model.userMenu
            )
        , AppShell.actions [ Button.view [ Button.ghost, Button.small, Button.icon Icon.logOut, Button.onClick SignOut ] "Sign out" ]
        , AppShell.shortcuts (Shortcut.listen ShortcutMsg (calendarShortcuts model) model.shortcuts)
        , AppShell.overlays (List.map (Overlay.map DialogsMsg) (Dialogs.overlays ctx model.dialogs) ++ [ Toast.view ToastMsg [] model.toasts ])
        ]
        [ case ( missingPermission model, model.page ) of
            ( Just permission, _ ) ->
                Status.noAccess ctx permission

            ( Nothing, NotFoundPage ) ->
                Status.notFound ctx

            ( Nothing, EventPage ) ->
                EventDetailPage.view ctx model.eventPage |> Html.map EventMsg

            ( Nothing, CalendarPage ) ->
                CalendarView.view ctx model.calendar |> Html.map CalendarMsg

            ( Nothing, WorkplacePage ) ->
                Work.viewWorkplace model.work |> Html.map WorkMsg

            ( Nothing, InvitationsPage ) ->
                Invitations.view ctx
                    { invites = model.invites
                    , inbox = Work.viewInbox model.work |> Html.map WorkMsg
                    , onAnswer = \event status -> DialogsMsg (Dialogs.respond event status)
                    , onRetry = Reload
                    }

            ( Nothing, EventsPage ) ->
                Events.view ctx model.events |> Html.map EventsMsg

            ( Nothing, ImportPage ) ->
                Import.viewPage ctx
                    { google = Work.viewGoogle model.work |> Html.map WorkMsg
                    , import_ = model.import_
                    , toMsg = ImportMsg
                    }
        ]


viewSidebar : Model -> Html Msg
viewSidebar model =
    Layout.stack [ Layout.gap 4, Layout.padding 3 ]
        (AppShell.sideNav ShellMsg [ SideNav.entries (Navigation.entries (inviteCount model)), SideNav.ariaLabel "Pages" ] model.shell
            :: CalendarView.viewSidebar
                { toMsg = CalendarMsg, onNewCalendar = DialogsMsg Dialogs.newCalendar, onSettings = DialogsMsg << Dialogs.settingsOf }
                model.clock.today
                model.clock.zone
                model.calendar
        )
