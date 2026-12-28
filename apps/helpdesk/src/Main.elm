module Main exposing (main)

{-| Helpdesk: Main holds the session, the shell and one state per page; the ports are in `Ports`.
-}

import Answer exposing (followLink, following, fromAdmin, fromAudit, fromAutomationRuns, fromCustomer, fromCustomerForm, fromCustomers, fromDashboard, fromGuard, fromInbox, fromKb, fromMacros, fromNewTicket, fromOrganisation, fromOrganisationForm, fromOrganisations, fromPrint, fromReports, fromSearch, fromSettings, fromSla, fromTickets, fromViews, inboxFollows, left, resetSession, setNotificationKind, setSingleKeys, staying, syncGuard, unlessExpired, withExpiry)
import Api
import Api.Session as Session
import Browser
import Browser.Events
import Browser.Navigation as Nav
import Context exposing (Out)
import Copy.Session as Copy
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard exposing (Answer(..), Change(..))
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Theme as Theme
import Live
import Load exposing (enter, refreshed)
import Page.Admin
import Page.Audit
import Page.AutomationRuns
import Page.Customer
import Page.CustomerForm
import Page.CustomerImport
import Page.Customers
import Page.Dashboard
import Page.Help
import Page.Inbox
import Page.Kb
import Page.Macros
import Page.Organisation
import Page.OrganisationForm
import Page.Organisations
import Page.Print
import Page.Reports
import Page.Search
import Page.Settings
import Page.Shifts
import Page.SignIn
import Page.Sla
import Page.Survey
import Page.Ticket
import Page.TicketNew
import Page.Tickets
import Page.Views
import Palette
import Ports exposing (printPage, savePreferences)
import Route exposing (Route(..))
import Task
import Time
import Transport
import Types exposing (Flags, Mark, Model, Msg(..), Session(..), Source(..), densityFromKey, isOfSession, modeFromKey, withPreferences)
import Url exposing (Url)
import View exposing (canDo, context, currentUser, locale, navigation, paletteEnv, shortcuts)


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

        browser =
            Settings.default
                |> Settings.withTheme Theme.plum
                |> Settings.withMode Theme.System
                |> Settings.withLocale (Locale.fromCode flags.language |> Maybe.withDefault Locale.en)

        settings =
            flags.preferences
                |> Maybe.andThen (\text -> D.decodeString (Settings.preferencesDecoder browser) text |> Result.toMaybe)
                |> Maybe.withDefault browser

        l =
            Settings.locale settings

        ( keys, part ) =
            Api.parts (KlarApi.keys ("hd-" ++ flags.seed))

        ( survey, surveyCmd ) =
            case route of
                Survey token ->
                    Page.Survey.open l token (Page.Survey.init (part "survey"))

                _ ->
                    ( Page.Survey.init (part "survey"), Cmd.none )

        ( help, helpCmd ) =
            case route of
                Help token ->
                    Page.Help.open l token Page.Help.init

                _ ->
                    ( Page.Help.init, Cmd.none )
    in
    ( { key = key
      , route = route
      , shell = AppShell.init { id = "helpdesk-shell", key = key, url = url } |> AppShell.setPage (navigation settings (\_ -> True) (Page.Inbox.init (part "inbox"))) (Route.key route)
      , browser = browser
      , settings = settings
      , clockSkew = 0
      , session = Booting
      , draftsOf = Nothing
      , signIn = Page.SignIn.empty
      , userMenu = Menu.init "user-menu"
      , demoMenu = Menu.init "demo-menu"
      , demoUsers = []
      , dashboard = Page.Dashboard.init
      , reports = Page.Reports.init
      , tickets = Page.Tickets.init (part "tickets")
      , ticket = Page.Ticket.init (part "ticket") l
      , customers = Page.Customers.init
      , customer = Page.Customer.init (part "customer")
      , organisations = Page.Organisations.init
      , organisation = Page.Organisation.init
      , organisationForm = Page.OrganisationForm.init (part "org")
      , inbox = Page.Inbox.init (part "inbox")
      , macroPage = Page.Macros.init (part "macro")
      , sla = Page.Sla.init (part "sla")
      , views = Page.Views.init (part "views")
      , audit = Page.Audit.init
      , admin = Page.Admin.init (part "admin") l
      , print = Page.Print.init
      , automationRuns = Page.AutomationRuns.init (part "auto")
      , search = Page.Search.init
      , kb = Page.Kb.init (part "kb") l
      , settingsPage = Page.Settings.init (part "settings")
      , palette = Palette.init
      , shortcuts = Shortcut.init
      , newTicket = Page.TicketNew.init (part "new") l
      , customerForm = Page.CustomerForm.init (part "person") l
      , customerImport = Page.CustomerImport.init (part "import")
      , shifts = Page.Shifts.init (part "shift") l
      , guard = LeaveGuard.initAt "leave-dialog" key Route.fromUrl url
      , survey = survey
      , help = help
      , notice = Nothing
      , live = Live.init (part "live")
      , keys = keys
      , person = 0
      , signIns = 0
      , opened = 0
      , leaving = False
      }
    , Cmd.batch
        [ Api.get l "/api/session" Session.session GotSession
        , Api.get l "/api/demo-users" Session.demoUsers GotDemoUsers
        , Cmd.map SurveyMsg surveyCmd
        , Cmd.map HelpMsg helpCmd
        , Task.map2 Clock Time.here Time.now |> Task.perform identity
        ]
    )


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


{-| This moment on the server's clock. A due time comes from the server, so what is left of it
must be counted from the same clock, also when this machine's clock is wrong.
-}
onServer : Model -> Time.Posix -> Time.Posix
onServer model now =
    Time.millisToPosix (Time.posixToMillis now + model.clockSkew)


{-| Someone is signed in: the sign-in address becomes the dashboard, any other is opened. What
another person was writing when the session ended is not shown to this one.
-}
signedIn : Session.User -> Model -> ( Model, Cmd Msg )
signedIn user before =
    let
        model =
            if before.draftsOf == Nothing || before.draftsOf == Just user.id then
                { before | draftsOf = Nothing }

            else
                resetSession Nothing before

        next =
            -- The page opens on the server's day: `ServerClock` comes only after it has asked.
            { model | session = SignedIn user, signIns = model.signIns + 1, leaving = False, settings = withPreferences model.browser user.preferences model.settings |> Settings.withZone user.zone |> Settings.withNow (Time.millisToPosix user.servedAt) }

        ( entered, cmd ) =
            if model.route == SignIn then
                ( next, Nav.replaceUrl model.key (Route.href Dashboard) )

            else
                enter model.route next
    in
    ( entered, Cmd.batch [ cmd, Task.perform (ServerClock user.servedAt) Time.now, keepLocally entered.settings, Cmd.map LiveMsg (Live.start (locale entered)), Cmd.map InboxMsg (Page.Inbox.badges (locale entered)) ] )


{-| The preferences in `localStorage`: the sign-in page reads them before anyone is known.
-}
keepLocally : Settings.Settings -> Cmd msg
keepLocally settings =
    savePreferences (E.encode 0 (Settings.encodePreferences settings))


{-| The query of the open list.
-}
listQuery : Route -> String
listQuery route =
    case route of
        Customers q ->
            q

        Organisations q ->
            q

        _ ->
            ""


{-| Run a page's update with the context of the signed-in user.
-}
withContext : Model -> (Context.Context -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withContext model run =
    case currentUser model of
        Just user ->
            run (context model user)

        Nothing ->
            ( model, Cmd.none )


{-| Every command says who asked and in which session, so that an answer to somebody else, or to a session
that is over, is known when it comes (`From` in `step`).
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        ( next, cmd ) =
            step msg model
    in
    ( next, Cmd.map (From { person = next.person, signIns = next.signIns, opened = next.opened }) cmd )


{-| An answer to what was asked in an earlier session. Another person never sees it. The same person does
(what they were writing is still open), but it cannot end the session they are in now.
-}
late : Mark -> Msg -> Model -> ( Model, Cmd Msg )
late mark msg model =
    case msg of
        SignedOutDone reply ->
            -- it ended a session that was over: whoever is here has signed in since
            ( { model | keys = Tuple.first (KlarApi.settle reply model.keys) }, Cmd.none )

        SettingsSaved reply ->
            if mark.person /= model.person then
                ( { model | keys = Tuple.first (KlarApi.settle reply model.keys) }, Cmd.none )

            else
                lateToSame msg model

        _ ->
            if mark.person /= model.person && isOfSession msg then
                ( model, Cmd.none )

            else
                lateToSame msg model


{-| The forms begin anew at every address; the other pages keep what they have.
-}
isOfForm : Msg -> Bool
isOfForm msg =
    case msg of
        NewTicketMsg _ ->
            True

        CustomerFormMsg _ ->
            True

        OrganisationFormMsg _ ->
            True

        KbMsg inner ->
            Page.Kb.isForm inner

        SlaMsg inner ->
            Page.Sla.isForm inner

        AutomationRunsMsg inner ->
            Page.AutomationRuns.isForm inner

        MacrosMsg inner ->
            Page.Macros.isForm inner

        _ ->
            False


lateToSame : Msg -> Model -> ( Model, Cmd Msg )
lateToSame msg model =
    let
        ( next, cmd ) =
            step msg { model | leaving = False }
    in
    case ( model.session, next.session ) of
        ( SignedIn _, SignedOut _ ) ->
            -- The 401 of the session before. The form it answers is free again, and the page is read anew.
            { model
                | keys = next.keys
                , ticket = next.ticket
                , newTicket = next.newTicket
                , customerForm = next.customerForm
                , organisationForm = next.organisationForm
                , sla = next.sla
                , kb = next.kb
            }
                |> syncGuard
                |> enter model.route

        _ ->
            ( { next | leaving = model.leaving && next.signIns == model.signIns }, cmd )


step : Msg -> Model -> ( Model, Cmd Msg )
step msg model =
    let
        l =
            locale model
    in
    case msg of
        NoOp ->
            ( model, Cmd.none )

        From mark inner ->
            if mark.opened /= model.opened && isOfForm inner then
                -- The form was left: its answer must not mark the next one as saved, or leave it.
                ( model, Cmd.none )

            else if mark.signIns == model.signIns && mark.person == model.person then
                step inner model

            else
                late mark inner model

        Go route ->
            let
                ( next, cmd ) =
                    goGuarded route model
            in
            ( next, Cmd.batch [ cmd, Cmd.map ShellMsg (AppShell.goToContent model.shell) ] )

        LinkClicked (Browser.Internal url) ->
            case LeaveGuard.request (Route.fromUrl url) model.guard of
                Proceed _ ->
                    followLink (Browser.Internal url) model

                Hold guard cmd ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        LinkClicked request ->
            followLink request model

        GuardMsg inner ->
            fromGuard inner model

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
                                    Load.addressChanged (Route.fromUrl url) held
                            in
                            ( entered, shellCmds more )

                Nothing ->
                    ( next, Cmd.map ShellMsg cmd )

        Clock zone now ->
            case model.session of
                SignedIn _ ->
                    ( { model | settings = Settings.withNow (onServer model now) model.settings }, Cmd.none )

                _ ->
                    ( { model | settings = model.settings |> Settings.withZone zone |> Settings.withNow (onServer model now) }, Cmd.none )

        Tick now ->
            ( { model | settings = Settings.withNow (onServer model now) model.settings }, Cmd.none )

        ServerClock servedAt now ->
            let
                next =
                    { model | clockSkew = servedAt - Time.posixToMillis now }
            in
            ( { next | settings = Settings.withNow (onServer next now) model.settings }, Cmd.none )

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
            Api.writeAnew l { method = "DELETE", url = "/api/session", body = Nothing } Api.empty SignedOutDone { model | leaving = True }

        GotDemoUsers (Ok users) ->
            ( { model | demoUsers = users }, Cmd.none )

        GotDemoUsers (Err _) ->
            ( { model | demoUsers = [] }, Cmd.none )

        SwitchDemo address ->
            ( model, Api.query l "/api/demo-session" (E.object [ ( "email", E.string address ) ]) Session.session Switched )

        Switched (Ok user) ->
            let
                fresh =
                    resetSession Nothing model
            in
            signedIn user { fresh | session = SignedIn user }

        Switched (Err error) ->
            unlessExpired error model (refusedHere (Api.message l error) model)

        SignedOutDone reply ->
            case Api.settle reply model of
                ( next, Ok () ) ->
                    left next

                ( next, Err error ) ->
                    if KlarApi.sessionEnded error then
                        left next

                    else
                        -- The session is still open on the server, so the page stays.
                        refusedHere (Copy.stillSignedIn l ++ " " ++ Api.message l error) { next | leaving = False }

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

        LiveMsg inner ->
            let
                ( live, cmd, out ) =
                    Live.update l inner model.live

                next =
                    { model | live = live }
            in
            case out of
                Live.Quiet ->
                    ( next, Cmd.map LiveMsg cmd )

                Live.Expired ->
                    withExpiry (Cmd.map LiveMsg cmd) next

                Live.Refresh entities ->
                    refreshed entities (Cmd.map LiveMsg cmd) next

                Live.Open route ->
                    step (Go route) next |> Tuple.mapSecond (\go -> Cmd.batch [ Cmd.map LiveMsg cmd, go ])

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
                        |> inboxFollows ctx inner model.ticket
                )

        CustomersMsg inner ->
            fromCustomers (Page.Customers.update l (listQuery model.route) inner model.customers) model

        CustomerMsg inner ->
            fromCustomer (Page.Customer.update l inner model.customer) model

        OrganisationsMsg inner ->
            fromOrganisations (Page.Organisations.update l (listQuery model.route) inner model.organisations) model

        OrganisationMsg inner ->
            withContext model (\ctx -> fromOrganisation (Page.Organisation.update ctx inner model.organisation) model)

        OrganisationFormMsg inner ->
            withContext model (\ctx -> fromOrganisationForm (Page.OrganisationForm.update ctx inner model.organisationForm) model)

        InboxMsg inner ->
            let
                -- The pane shows the answer to a key too, before the queue moves on.
                ( shown, cmd ) =
                    case Page.Inbox.answered inner of
                        Just detail ->
                            step (TicketMsg (Page.Ticket.GotDetail detail.ticket.id (Ok detail))) model

                        Nothing ->
                            ( model, Cmd.none )
            in
            withContext shown (\ctx -> fromInbox (Page.Inbox.update ctx (Page.Ticket.isWriting shown.ticket) inner shown.inbox) shown)
                |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

        MacrosMsg inner ->
            fromMacros (Page.Macros.update model.settings inner model.macroPage) model

        ViewsMsg inner ->
            fromViews (Page.Views.update model.settings inner model.views) model

        SlaMsg inner ->
            withContext model (\ctx -> fromSla (Page.Sla.update ctx inner model.sla) model)

        PrintMsg Page.Print.Retry ->
            withContext model
                (\ctx ->
                    let
                        ( print, cmd ) =
                            Page.Print.open ctx model.print.id model.print
                    in
                    ( { model | print = print }, Cmd.map PrintMsg cmd )
                )

        PrintMsg inner ->
            fromPrint (printPage ()) (Page.Print.update inner model.print) model

        AdminMsg inner ->
            fromAdmin (Page.Admin.update l inner model.admin) model

        AuditMsg inner ->
            fromAudit (Page.Audit.update l inner model.audit) model

        AutomationRunsMsg inner ->
            fromAutomationRuns (Page.AutomationRuns.update l inner model.automationRuns) model

        KbMsg inner ->
            withContext model (\ctx -> fromKb (Page.Kb.update ctx inner model.kb) model)

        SearchMsg inner ->
            fromSearch (Page.Search.update l inner model.search) model

        ReportsMsg inner ->
            withContext model (\ctx -> fromReports (Page.Reports.update ctx (Page.Reports.kindOf model.route) inner model.reports) model)

        PaletteMsg inner ->
            let
                ( palette, cmd, out ) =
                    Palette.update l (paletteEnv model) inner model.palette

                next =
                    { model | palette = palette }
            in
            case out of
                Palette.Stay ->
                    ( next, Cmd.map PaletteMsg cmd )

                Palette.Expired ->
                    withExpiry (Cmd.map PaletteMsg cmd) next

                Palette.Run command ->
                    let
                        ( ran, more ) =
                            runCommand command next
                    in
                    ( ran, Cmd.batch [ Cmd.map PaletteMsg cmd, more ] )

        OpenPalette ->
            let
                ( palette, cmd ) =
                    Palette.open model.palette
            in
            ( { model | palette = palette }, Cmd.map PaletteMsg cmd )

        OpenHelp ->
            let
                ( palette, cmd ) =
                    Palette.openHelp model.palette
            in
            ( { model | palette = palette }, Cmd.map PaletteMsg cmd )

        FocusSearch ->
            case model.route of
                Search _ ->
                    ( model, Cmd.map SearchMsg Page.Search.focusInput )

                _ ->
                    step (Go (Search "")) model

        SetSingleKeys on ->
            setSingleKeys on model

        SetNotificationKind kind on ->
            setNotificationKind kind on model

        SurveyMsg inner ->
            let
                ( survey, cmd ) =
                    Page.Survey.update model.settings inner model.survey
            in
            ( { model | survey = survey }, Cmd.map SurveyMsg cmd )

        HelpMsg inner ->
            let
                ( help, cmd ) =
                    Page.Help.update l inner model.help
            in
            ( { model | help = help }, Cmd.map HelpMsg cmd )

        SettingsMsg inner ->
            fromSettings (Page.Settings.update l inner model.settingsPage) model

        ShortcutMsg inner ->
            let
                ( state, fired ) =
                    Shortcut.update (shortcuts model) inner model.shortcuts

                next =
                    { model | shortcuts = state }
            in
            case fired of
                Just fire ->
                    step fire next

                Nothing ->
                    ( next, Cmd.none )

        NewTicketMsg inner ->
            fromNewTicket (Page.TicketNew.update l inner model.newTicket) model

        CustomerFormMsg inner ->
            fromCustomerForm (Page.CustomerForm.update l inner model.customerForm) model

        ShiftsMsg inner ->
            withContext model
                (\ctx ->
                    let
                        ( shifts, cmd, out ) =
                            Page.Shifts.update ctx inner model.shifts
                    in
                    following out (Cmd.map ShiftsMsg cmd) { model | shifts = shifts }
                )

        CustomerImportMsg inner ->
            withContext model
                (\ctx ->
                    let
                        ( customerImport, cmd, out ) =
                            Page.CustomerImport.update ctx inner model.customerImport
                    in
                    following out (Cmd.map CustomerImportMsg cmd) { model | customerImport = customerImport }
                )

        DashboardMsg inner ->
            case model.session of
                SignedIn user ->
                    fromDashboard (Page.Dashboard.update (context model user) inner model.dashboard) model

                _ ->
                    ( model, Cmd.none )

        SetLanguage code ->
            saveSettings { model | settings = Settings.withLocale (Locale.fromCode code |> Maybe.withDefault Locale.en) model.settings }

        SetMode key ->
            saveSettings { model | settings = Settings.withMode (modeFromKey key) model.settings }

        SetDensity key ->
            saveSettings { model | settings = Settings.withDensity (densityFromKey key) model.settings }

        SettingsSaved reply ->
            case Api.settle reply model of
                ( next, Ok () ) ->
                    ( next, Cmd.none )

                ( next, Err error ) ->
                    unlessExpired error next (refusedHere (Api.message l error) next)

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )


{-| Why something of the frame was refused: on the settings page above the settings, elsewhere in a toast.
-}
refusedHere : String -> Model -> ( Model, Cmd Msg )
refusedHere text model =
    if model.route == Settings then
        ( { model | notice = Just ( Theme.Danger, text ) }, Cmd.none )

    else
        following (Just (Context.Notify Theme.Danger text)) Cmd.none model


{-| What a palette item does, in the terms of the keys and menus that already do it.
-}
runCommand : Palette.Command -> Model -> ( Model, Cmd Msg )
runCommand command model =
    case command of
        Palette.GoTo route ->
            step (Go route) model

        Palette.TakeNext ->
            step (InboxMsg Page.Inbox.TakeNext) model

        Palette.SetLanguage code ->
            step (SetLanguage code) model

        Palette.SetMode key ->
            step (SetMode key) model

        Palette.TicketStatus status ->
            step (TicketMsg (Page.Ticket.SetStatus status)) model

        Palette.AssignMe ->
            step (TicketMsg Page.Ticket.AssignToMe) model


{-| A change of language, mode or density: kept in `localStorage` at once and sent to the
server for the signed-in user (the server's copy wins at the next sign-in).
-}
saveSettings : Model -> ( Model, Cmd Msg )
saveSettings model =
    case currentUser model of
        Just _ ->
            let
                ( keys, request ) =
                    KlarApi.savePreferences model.settings model.keys
            in
            ( { model | keys = keys }
            , Cmd.batch [ keepLocally model.settings, Transport.send (locale model) request SettingsSaved ]
            )

        Nothing ->
            ( model, keepLocally model.settings )


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Time.every 60000 Tick
        , case model.session of
            SignedIn _ ->
                Sub.map LiveMsg (Live.subscriptions model.live)

            _ ->
                Sub.none
        , Shortcut.subscription ShortcutMsg (shortcuts model) model.shortcuts
        , case model.route of
            Ticket _ ->
                ticketSubscriptions model

            TicketAssist _ ->
                ticketSubscriptions model

            NewTicket ->
                Sub.map NewTicketMsg (Page.TicketNew.subscriptions model.newTicket)

            Inbox _ (Just _) ->
                ticketSubscriptions model

            Kb _ ->
                Browser.Events.onResize (\_ _ -> KbMsg Page.Kb.resized)

            _ ->
                Sub.none
        ]


ticketSubscriptions : Model -> Sub Msg
ticketSubscriptions model =
    Sub.batch
        [ Browser.Events.onResize (\_ _ -> TicketMsg Page.Ticket.resized)
        , Sub.map TicketMsg (Page.Ticket.subscriptions model.ticket)
        ]
