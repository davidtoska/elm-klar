port module Main exposing (main)

{-| A calendar in the manner of Google Calendar: people sign in, keep several
calendars, share them, invite one another, and import from Google Calendar and
from calendar files and invitations (`.ics`).

This module is the shell: the flags, the session, the side navigation, the route, the
toasts and the two ports. Every screen and dialog is a module of its own that asks the
shell for what it cannot do through `Out`.

-}

import Api exposing (User)
import App exposing (Auth(..), Model, Msg(..), anyContext, calendarShortcuts, contextOf, inviteCount, isSignedIn, working)
import AppView
import Browser
import Browser.Navigation as Nav
import Clock
import Context exposing (Context, Out(..))
import Dialogs
import Klar.AppShell as AppShell
import Klar.Date as Date
import Klar.Menu as Menu
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Theme as Theme
import Klar.Toast as Toast
import Navigation
import Page.Calendar as Calendar
import Page.Event as EventDetailPage
import Page.EventEdit as EventEditPage
import Page.Events as Events
import Page.Import as Import
import Page.SignIn as SignIn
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
                    , Shortcut.subscription ShortcutMsg (calendarShortcuts model) model.shortcuts
                    ]
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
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
      , eventEdit = EventEditPage.init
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

        App.Reload ->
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

        EventEditMsg inner ->
            withContext model (\ctx -> EventEditPage.update ctx inner model.eventEdit |> lift (\s -> { model | eventEdit = s }) EventEditMsg)

        EventMsg inner ->
            EventDetailPage.update inner model.eventPage
                |> Tuple.mapBoth (\s -> { model | eventPage = s }) (Cmd.map EventMsg)

        ImportMsg inner ->
            withContext model
                (\ctx -> Import.update ctx inner model.import_ |> lift (\s -> { model | import_ = s }) ImportMsg)



-- UPDATE HELPERS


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

        ( EventEditPage, Route.EventEdit target ) ->
            withContext model (\ctx -> EventEditPage.enter ctx model.eventsQuery target model.eventEdit |> Tuple.mapBoth (\s -> { model | eventEdit = s }) (Cmd.map EventEditMsg))

        ( EventPage, Route.EventDetail target ) ->
            EventDetailPage.enter target model.eventPage
                |> Tuple.mapBoth (\s -> { model | eventPage = s }) (Cmd.map EventMsg)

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


reloadAll : Model -> ( Model, Cmd Msg )
reloadAll model =
    Calendar.refresh model.calendar
        |> (\( s, cmd ) -> ( { model | calendar = s }, Cmd.batch [ Cmd.map CalendarMsg cmd, loadInvites model ] ))


loadInvites : Model -> Cmd Msg
loadInvites model =
    Api.events { calendarId = "primary", from = model.clock.today, to = Date.addDays 366 model.clock.today, zone = model.clock.zoneName } GotInvites
