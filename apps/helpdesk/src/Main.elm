port module Main exposing (main)

{-| Helpdesk: customer support tickets with Klar, Elm, Go and SQLite.

Main holds the session, the shell and one state per page. A page answers with what it
wants Main to do (`Context.Out`, or its own `Out`). Every 401 ends in `withExpiry`. The
one port keeps the preferences in `localStorage` (`public/boot.js`).

-}

import Answer exposing (following, fromAudit, fromCustomerForm, fromCustomers, fromMacros, fromNewTicket, fromOrganisations, fromQueue, fromSla, fromTickets, fromViews, resetSession, staying, syncGuard, unlessExpired, withExpiry)
import Api
import Api.Session as Session
import Browser
import Browser.Events
import Browser.Navigation as Nav
import Context exposing (Out)
import Copy.Session as Copy
import Json.Decode as D
import Json.Encode as E
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard exposing (Answer(..), Change(..))
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Theme as Theme
import Page.Audit
import Page.CustomerForm
import Page.Customers
import Page.Macros
import Page.MyQueue
import Page.Organisations
import Page.SignIn
import Page.Sla
import Page.Ticket
import Page.TicketNew
import Page.Tickets
import Page.Views
import Route exposing (Route(..))
import Task
import Time
import Types exposing (Flags, Model, Msg(..), Session(..), Source(..), densityFromKey, freshKey, modeFromKey, seed, withUser)
import Url exposing (Url)
import View exposing (canDo, context, currentUser, locale, navigation, shortcuts)


port savePreferences : String -> Cmd msg


main : Program Flags Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = View.view
        , subscriptions = subscriptions
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : Flags -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        route =
            Route.fromUrl url

        base =
            Settings.default
                |> Settings.withTheme Theme.plum
                |> Settings.withMode Theme.System
                |> Settings.withLocale (Locale.fromCode flags.language |> Maybe.withDefault Locale.en)

        -- What the person chose last time wins over the browser's language.
        settings =
            flags.preferences
                |> Maybe.andThen (\text -> D.decodeString (Settings.preferencesDecoder base) text |> Result.toMaybe)
                |> Maybe.withDefault base
    in
    ( { key = key
      , route = route
      , shell = AppShell.init { id = "helpdesk-shell", key = key, url = url } |> AppShell.setPage (navigation settings (\_ -> True)) (Route.key route)
      , settings = settings
      , session = Booting
      , signIn = Page.SignIn.empty
      , userMenu = Menu.init "user-menu"
      , demoMenu = Menu.init "demo-menu"
      , demoUsers = []
      , dashboard = Remote.NotAsked
      , tickets = Page.Tickets.init
      , ticket = Page.Ticket.init Locale.en
      , customers = Page.Customers.init
      , organisations = Page.Organisations.init
      , myQueue = Page.MyQueue.init
      , macroPage = Page.Macros.init
      , sla = Page.Sla.init
      , views = Page.Views.init
      , audit = Page.Audit.init
      , shortcuts = Shortcut.init
      , newTicket = Page.TicketNew.init Locale.en
      , customerForm = Page.CustomerForm.init Locale.en
      , guard = LeaveGuard.initAt "leave-dialog" key Route.fromUrl url
      , notice = Nothing
      , pageSeed = flags.seed
      , writes = 0
      }
    , Cmd.batch
        [ Api.get (Settings.locale settings) "/api/session" Session.session GotSession
        , Api.get (Settings.locale settings) "/api/demo-users" Session.demoUsers GotDemoUsers
        , Task.map2 Clock Time.here Time.now |> Task.perform identity
        ]
    )


enter : Route -> Model -> ( Model, Cmd Msg )
enter route model0 =
    let
        model =
            { model0
                | route = route
                , shell = AppShell.setPage (navigation model0.settings (canDo model0)) (Route.key route) model0.shell
                , notice = Nothing
            }
    in
    case model.session of
        SignedIn user ->
            loadPage user model

        _ ->
            ( model, Cmd.none )


{-| A page the role may not open is not loaded: it shows No access and asks for nothing.
-}
loadPage : Session.User -> Model -> ( Model, Cmd Msg )
loadPage user model =
    let
        lacking =
            Route.permission model.route
                |> Maybe.map (\permission -> not (List.member permission user.permissions))
                |> Maybe.withDefault False
    in
    if lacking then
        ( model, Cmd.none )

    else
        loadAllowed user model


loadAllowed : Session.User -> Model -> ( Model, Cmd Msg )
loadAllowed user model =
    let
        l =
            locale model

        ctx =
            context model user
    in
    case model.route of
        Dashboard ->
            ( { model | dashboard = Remote.refresh model.dashboard }, Api.get l "/api/dashboard" Api.dashboard GotDashboard )

        MyQueue ->
            fromQueue (Page.MyQueue.open l model.myQueue) model

        Macros ->
            fromMacros (Page.Macros.open model.settings model.macroPage) model

        Views ->
            fromViews (Page.Views.open model.settings (Page.Tickets.query model.tickets) model.views) model

        Sla ->
            fromSla (Page.Sla.open model.settings model.sla) model

        Audit ->
            fromAudit (Page.Audit.open l model.audit) model

        Tickets query ->
            fromTickets (Page.Tickets.open ctx query model.tickets) model

        Ticket id ->
            let
                ( ticket, cmd ) =
                    Page.Ticket.open ctx id model.ticket
            in
            ( { model | ticket = ticket }, Cmd.map TicketMsg cmd )

        NewTicket ->
            let
                ( newTicket, cmd ) =
                    Page.TicketNew.open l model.newTicket
            in
            ( { model | newTicket = newTicket }, Cmd.map NewTicketMsg cmd )

        CustomerNew ->
            openCustomerForm Page.CustomerForm.New model

        CustomerEdit id ->
            openCustomerForm (Page.CustomerForm.Edit id) model

        Customers query ->
            fromCustomers (Page.Customers.openList l query model.customers) model

        Customer id ->
            fromCustomers (Page.Customers.openDetail l id model.customers) model

        Organisations query ->
            fromOrganisations (Page.Organisations.openList l query model.organisations) model

        Organisation id ->
            fromOrganisations (Page.Organisations.openDetail l id model.organisations) model

        _ ->
            ( model, Cmd.none )



-- WHAT A PAGE ANSWERS


openCustomerForm : Page.CustomerForm.Target -> Model -> ( Model, Cmd Msg )
openCustomerForm target model =
    let
        ( customerForm, cmd ) =
            Page.CustomerForm.open (locale model) target model.customerForm
    in
    ( { model | customerForm = customerForm }, Cmd.map CustomerFormMsg cmd )


{-| Go to a page of the application, asking first when a form holds unsaved work.
-}
goGuarded : Route -> Model -> ( Model, Cmd Msg )
goGuarded route model =
    case LeaveGuard.request route model.guard of
        Proceed target ->
            ( model, Nav.pushUrl model.key (Route.href target) )

        Hold guard cmd ->
            ( { model | guard = guard }, Cmd.map GuardMsg cmd )



-- UPDATE


{-| Someone is signed in: the sign-in address becomes the dashboard, any other is opened.
-}
signedIn : Session.User -> Model -> ( Model, Cmd Msg )
signedIn user model =
    let
        next =
            { model | session = SignedIn user, settings = withUser user model.settings |> Settings.withZone user.zone }

        ( entered, cmd ) =
            if model.route == SignIn then
                ( next, Nav.replaceUrl model.key (Route.href Dashboard) )

            else
                enter model.route next
    in
    ( entered, Cmd.batch [ cmd, keepLocally entered.settings ] )


{-| The preferences in `localStorage`: the sign-in page reads them before anyone is known.
-}
keepLocally : Settings.Settings -> Cmd msg
keepLocally settings =
    savePreferences (E.encode 0 (Settings.encodePreferences settings))


{-| Run a page's update with the context of the signed-in user.
-}
withContext : Model -> (Context.Context -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withContext model run =
    case currentUser model of
        Just user ->
            run (context model user)

        Nothing ->
            ( model, Cmd.none )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        l =
            locale model
    in
    case msg of
        NoOp ->
            ( model, Cmd.none )

        Go route ->
            goGuarded route model

        LinkClicked (Browser.Internal url) ->
            case LeaveGuard.request (Route.fromUrl url) model.guard of
                Proceed _ ->
                    followLink (Browser.Internal url) model

                Hold guard cmd ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        LinkClicked request ->
            followLink request model

        GuardMsg inner ->
            let
                givenUp =
                    LeaveGuard.dirtySources model.guard

                ( guard, cmd, decision ) =
                    LeaveGuard.update inner model.guard

                next =
                    { model | guard = guard }
            in
            case decision of
                Just answer ->
                    -- "Leave": the work is given up here, then the page the person chose is shown.
                    ( { next
                        | newTicket =
                            if List.member TicketFormSource givenUp then
                                Page.TicketNew.init l

                            else
                                next.newTicket
                        , customerForm =
                            if List.member CustomerFormSource givenUp then
                                Page.CustomerForm.init l

                            else
                                next.customerForm
                      }
                    , Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow Route.href answer guard ]
                    )

                Nothing ->
                    ( next, Cmd.map GuardMsg cmd )

        ShellMsg inner ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell

                next =
                    { model | shell = shell }
            in
            case address of
                Just url ->
                    let
                        ( guard, guardCmd, change ) =
                            LeaveGuard.onUrlChange Route.fromUrl url model.guard

                        held =
                            { next | guard = guard }

                        shellCmds more =
                            Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd, more ]
                    in
                    case change of
                        Unchanged ->
                            ( held, shellCmds Cmd.none )

                        _ ->
                            let
                                ( entered, more ) =
                                    enter (Route.fromUrl url) held
                            in
                            ( entered, shellCmds more )

                Nothing ->
                    ( next, Cmd.map ShellMsg cmd )

        Clock zone now ->
            -- The desk's zone from the session wins over the browser's once someone is signed in.
            case model.session of
                SignedIn _ ->
                    ( { model | settings = Settings.withNow now model.settings }, Cmd.none )

                _ ->
                    ( { model | settings = model.settings |> Settings.withZone zone |> Settings.withNow now }, Cmd.none )

        Tick now ->
            ( { model | settings = Settings.withNow now model.settings }, Cmd.none )

        GotSession (Ok user) ->
            signedIn user model

        GotSession (Err _) ->
            ( { model | session = SignedOut Nothing }, Cmd.none )

        SignInMsg inner ->
            let
                ( form, cmd, done ) =
                    Page.SignIn.update l inner model.signIn

                next =
                    { model | signIn = form }
            in
            case done of
                Just user ->
                    let
                        ( entered, more ) =
                            signedIn user next
                    in
                    ( entered, Cmd.batch [ Cmd.map SignInMsg cmd, more ] )

                Nothing ->
                    ( next, Cmd.map SignInMsg cmd )

        SignOut ->
            let
                ( key, keyed ) =
                    freshKey model
            in
            ( keyed, Api.write l "DELETE" key "/api/session" E.null Api.empty SignedOutDone )

        GotDemoUsers (Ok users) ->
            ( { model | demoUsers = users }, Cmd.none )

        GotDemoUsers (Err _) ->
            ( { model | demoUsers = [] }, Cmd.none )

        SwitchDemo address ->
            ( model, Api.write l "POST" "" "/api/demo-session" (E.object [ ( "email", E.string address ) ]) Session.session Switched )

        Switched (Ok user) ->
            let
                fresh =
                    resetSession Nothing model
            in
            signedIn user { fresh | session = SignedIn user }

        Switched (Err error) ->
            unlessExpired error model ( { model | notice = Just ( Theme.Danger, error.message ) }, Cmd.none )

        SignedOutDone _ ->
            ( resetSession Nothing model, Nav.replaceUrl model.key (Route.href Dashboard) )

        UserMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        DemoMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.demoMenu
            in
            ( { model | demoMenu = menu }, Cmd.map DemoMenuMsg cmd )

        TicketsMsg inner ->
            withContext model
                (\ctx ->
                    let
                        address =
                            case model.route of
                                Tickets query ->
                                    query

                                _ ->
                                    Page.Tickets.query model.tickets
                    in
                    fromTickets (Page.Tickets.update ctx address inner model.tickets) model
                )

        TicketMsg inner ->
            withContext model
                (\ctx ->
                    let
                        ( ticket, cmd, out ) =
                            Page.Ticket.update ctx inner model.ticket
                    in
                    following out (Cmd.map TicketMsg cmd) { model | ticket = ticket }
                )

        CustomersMsg inner ->
            fromCustomers (Page.Customers.update l (Route.listQuery model.route) inner model.customers) model

        OrganisationsMsg inner ->
            fromOrganisations (Page.Organisations.update l (Route.listQuery model.route) inner model.organisations) model

        QueueMsg inner ->
            case currentUser model of
                Just user ->
                    fromQueue (Page.MyQueue.update l user (seed model) inner model.myQueue) model

                Nothing ->
                    ( model, Cmd.none )

        MacrosMsg inner ->
            fromMacros (Page.Macros.update model.settings (seed model) inner model.macroPage) model

        ViewsMsg inner ->
            fromViews (Page.Views.update model.settings (seed model) inner model.views) model

        SlaMsg inner ->
            fromSla (Page.Sla.update model.settings (seed model) inner model.sla) model

        AuditMsg inner ->
            fromAudit (Page.Audit.update l inner model.audit) model

        ShortcutMsg inner ->
            let
                ( state, fired ) =
                    Shortcut.update (shortcuts model) inner model.shortcuts

                next =
                    { model | shortcuts = state }
            in
            case fired of
                Just fire ->
                    update fire next

                Nothing ->
                    ( next, Cmd.none )

        NewTicketMsg inner ->
            fromNewTicket (Page.TicketNew.update l (seed model) inner model.newTicket) model

        CustomerFormMsg inner ->
            fromCustomerForm (Page.CustomerForm.update l (seed model) inner model.customerForm) model

        GotDashboard result ->
            let
                settled =
                    ( { model | dashboard = Remote.settle model.dashboard (Result.mapError .problem result) }, Cmd.none )
            in
            case result of
                Err error ->
                    unlessExpired error model settled

                Ok _ ->
                    settled

        RetryDashboard ->
            enter model.route model

        SetLanguage code ->
            saveSettings { model | settings = Settings.withLocale (Locale.fromCode code |> Maybe.withDefault Locale.en) model.settings }

        SetMode key ->
            saveSettings { model | settings = Settings.withMode (modeFromKey key) model.settings }

        SetDensity key ->
            saveSettings { model | settings = Settings.withDensity (densityFromKey key) model.settings }

        SettingsSaved (Ok ()) ->
            ( model, Cmd.none )

        SettingsSaved (Err error) ->
            unlessExpired error model ( { model | notice = Just ( Theme.Danger, error.message ) }, Cmd.none )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )


followLink : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
followLink request model =
    let
        ( shell, cmd ) =
            AppShell.follow request model.shell
    in
    ( { model | shell = shell }, Cmd.map ShellMsg cmd )


{-| A change of language, mode or density: kept in `localStorage` at once and sent to the
server for the signed-in user (the server's copy wins at the next sign-in).
-}
saveSettings : Model -> ( Model, Cmd Msg )
saveSettings model =
    case currentUser model of
        Just _ ->
            let
                ( key, keyed ) =
                    freshKey model
            in
            ( keyed
            , Cmd.batch
                [ keepLocally model.settings
                , Api.write (locale model) "PUT" key "/api/preferences" (Settings.encodePreferences model.settings) (D.succeed ()) SettingsSaved
                ]
            )

        Nothing ->
            ( model, keepLocally model.settings )


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Time.every 60000 Tick
        , Shortcut.subscription ShortcutMsg (shortcuts model) model.shortcuts
        , case model.route of
            Ticket _ ->
                Sub.batch
                    [ Browser.Events.onResize (\_ _ -> TicketMsg Page.Ticket.resized)
                    , Sub.map TicketMsg Page.Ticket.subscriptions
                    ]

            _ ->
                Sub.none
        ]
