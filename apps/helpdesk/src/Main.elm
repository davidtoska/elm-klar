module Main exposing (main)

{-| Helpdesk: customer support tickets with Klar, Elm, Go and SQLite.

This slice: sign-in, the shell, the dashboard counts, the ticket list (server paging,
sorting and filtering through `ServerList`), the ticket detail with its conversation, and
the settings. The other screens are listed in SPEC.md.

-}

import Api
import Browser
import Browser.Navigation as Nav
import Copy
import Detail
import Dict
import Json.Decode as D
import Json.Encode as E
import Klar.AppShell as AppShell
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Theme as Theme
import Page.Audit
import Page.Customers
import Page.Macros
import Page.MyQueue
import Page.NewTicket
import Page.Organisations
import Page.SignIn
import Page.Sla
import Page.Ticket
import Page.TicketEdit
import Page.Tickets
import Page.Views
import Route exposing (Route(..))
import Task
import Time
import Types exposing (Model, Msg(..), Reply, Session(..), SignInForm, freshKey, modeFromKey, seed, withUser)
import Url exposing (Url)
import View exposing (currentUser, locale, navigation, shortcuts)


main : Program () Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = View.view
        , subscriptions = subscriptions
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : () -> Url -> Nav.Key -> ( Model, Cmd Msg )
init _ url key =
    let
        route =
            Route.fromUrl url

        settings =
            Settings.default |> Settings.withTheme Theme.indigo |> Settings.withMode Theme.System
    in
    ( { key = key
      , route = route
      , shell = AppShell.init { id = "helpdesk-shell", key = key, url = url } |> AppShell.setPage (navigation settings) (Route.key route)
      , settings = settings
      , session = Booting
      , signIn = emptySignIn
      , userMenu = Menu.init "user-menu"
      , demoUsers = []
      , macroMenu = Menu.init "macro-menu"
      , tickets = (ServerList.init "tickets" []).state
      , queues = Remote.NotAsked
      , dashboard = Remote.NotAsked
      , detailId = 0
      , detail = Remote.NotAsked
      , macros = Remote.NotAsked
      , reply = emptyReply
      , customers = Page.Customers.init
      , organisations = Page.Organisations.init
      , myQueue = Page.MyQueue.init
      , macroPage = Page.Macros.init
      , sla = Page.Sla.init
      , views = Page.Views.init
      , audit = Page.Audit.init
      , shortcuts = Shortcut.init
      , newTicket = Page.NewTicket.init Locale.en
      , edit = Page.TicketEdit.init Locale.en
      , notice = Nothing
      , started = 0
      , writes = 0
      }
    , Cmd.batch
        [ Api.get "/api/session" Api.session GotSession
        , Api.get "/api/demo-users" Api.demoUsers GotDemoUsers
        , Task.map2 Clock Time.here Time.now |> Task.perform identity
        ]
    )


emptySignIn : SignInForm
emptySignIn =
    Page.SignIn.empty


emptyReply : Reply
emptyReply =
    Page.Ticket.emptyReply


enter : Route -> Model -> ( Model, Cmd Msg )
enter route model0 =
    let
        model =
            { model0
                | route = route
                , shell = AppShell.setPage (navigation model0.settings) (Route.key route) model0.shell
                , notice = Nothing
            }
    in
    case model.session of
        SignedIn _ ->
            loadPage model

        _ ->
            ( model, Cmd.none )


loadPage : Model -> ( Model, Cmd Msg )
loadPage model =
    case model.route of
        Dashboard ->
            ( { model | dashboard = Remote.refresh model.dashboard }, Api.get "/api/dashboard" Api.dashboard GotDashboard )

        MyQueue ->
            fromQueue (Page.MyQueue.open model.myQueue) model

        Macros ->
            fromMacros (Page.Macros.open model.macroPage) model

        Views ->
            fromViews (Page.Views.open (ServerList.toQueryString model.tickets) model.views) model

        Sla ->
            fromSla (Page.Sla.open model.sla) model

        Audit ->
            fromAudit (Page.Audit.open model.audit) model

        Tickets query ->
            let
                plan =
                    if ServerList.toQueryString model.tickets == query && not (Remote.isFailed (ServerList.rows model.tickets)) && Remote.toMaybe (ServerList.rows model.tickets) /= Nothing then
                        ServerList.refresh model.tickets

                    else
                        let
                            fromAddress =
                                ServerList.fromQueryString query model.tickets
                        in
                        if List.isEmpty fromAddress.requests then
                            ServerList.refresh fromAddress.state

                        else
                            fromAddress

                ( withList, listCmd ) =
                    followTickets plan model
            in
            ( { withList | queues = Remote.refresh model.queues }
            , Cmd.batch [ listCmd, Api.get "/api/queues" Api.queue GotQueues ]
            )

        Ticket id ->
            let
                ( edit, editCmd ) =
                    Page.TicketEdit.open (locale model) model.edit
            in
            ( { model | detailId = id, detail = Remote.Loading, macros = Remote.refresh model.macros, reply = emptyReply, edit = edit }
            , Cmd.batch
                [ Api.get ("/api/tickets/" ++ String.fromInt id) Api.detail (GotDetail id)
                , Api.get "/api/macros" Api.macro GotMacros
                , Cmd.map EditMsg editCmd
                ]
            )

        NewTicket ->
            let
                ( newTicket, cmd ) =
                    Page.NewTicket.open (locale model) model.newTicket
            in
            ( { model | newTicket = newTicket }, Cmd.map NewTicketMsg cmd )

        Customers query ->
            fromCustomers (Page.Customers.openList query model.customers) model

        Customer id ->
            fromCustomers (Page.Customers.openDetail id model.customers) model

        Organisations query ->
            fromOrganisations (Page.Organisations.openList (locale model) query model.organisations) model

        Organisation id ->
            fromOrganisations (Page.Organisations.openDetail id model.organisations) model

        _ ->
            ( model, Cmd.none )


{-| The session is gone: sign-in screen, and the page's own command still runs.
-}
withExpiry : Cmd Msg -> Model -> ( Model, Cmd Msg )
withExpiry cmd model =
    let
        ( expired, expireCmd ) =
            expire model
    in
    ( expired, Cmd.batch [ cmd, expireCmd ] )


fromMacros : ( Page.Macros.State, Cmd Page.Macros.Msg, Page.Macros.Out ) -> Model -> ( Model, Cmd Msg )
fromMacros ( state, cmd, out ) model =
    case out of
        Page.Macros.Stay ->
            ( { model | macroPage = state }, Cmd.map MacrosMsg cmd )

        Page.Macros.Expired ->
            withExpiry (Cmd.map MacrosMsg cmd) { model | macroPage = state }


fromViews : ( Page.Views.State, Cmd Page.Views.Msg, Page.Views.Out ) -> Model -> ( Model, Cmd Msg )
fromViews ( state, cmd, out ) model =
    case out of
        Page.Views.Stay ->
            ( { model | views = state }, Cmd.map ViewsMsg cmd )

        Page.Views.Expired ->
            withExpiry (Cmd.map ViewsMsg cmd) { model | views = state }


fromSla : ( Page.Sla.State, Cmd Page.Sla.Msg, Page.Sla.Out ) -> Model -> ( Model, Cmd Msg )
fromSla ( state, cmd, out ) model =
    case out of
        Page.Sla.Stay ->
            ( { model | sla = state }, Cmd.map SlaMsg cmd )

        Page.Sla.Expired ->
            withExpiry (Cmd.map SlaMsg cmd) { model | sla = state }


fromAudit : ( Page.Audit.State, Cmd Page.Audit.Msg, Page.Audit.Out ) -> Model -> ( Model, Cmd Msg )
fromAudit ( state, cmd, out ) model =
    case out of
        Page.Audit.Stay ->
            ( { model | audit = state }, Cmd.map AuditMsg cmd )

        Page.Audit.Expired ->
            withExpiry (Cmd.map AuditMsg cmd) { model | audit = state }


fromQueue : ( Page.MyQueue.State, Cmd Page.MyQueue.Msg, Page.MyQueue.Out ) -> Model -> ( Model, Cmd Msg )
fromQueue ( state, cmd, out ) model =
    let
        next =
            { model | myQueue = state }

        mapped =
            Cmd.map QueueMsg cmd
    in
    case out of
        Page.MyQueue.Stay ->
            ( next, mapped )

        Page.MyQueue.Expired ->
            withExpiry mapped next

        Page.MyQueue.Navigate id ->
            ( next, Cmd.batch [ mapped, Nav.pushUrl model.key (Route.href (Ticket id)) ] )


fromCustomers : ( Page.Customers.State, Cmd Page.Customers.Msg, Page.Customers.Out ) -> Model -> ( Model, Cmd Msg )
fromCustomers ( state, cmd, out ) model =
    let
        next =
            { model | customers = state }

        mapped =
            Cmd.map CustomersMsg cmd
    in
    case out of
        Page.Customers.Stay ->
            ( next, mapped )

        Page.Customers.Expired ->
            withExpiry mapped next

        Page.Customers.Address query ->
            ( next, Cmd.batch [ mapped, Nav.replaceUrl model.key (Route.href (Customers query)) ] )


fromOrganisations : ( Page.Organisations.State, Cmd Page.Organisations.Msg, Page.Organisations.Out ) -> Model -> ( Model, Cmd Msg )
fromOrganisations ( state, cmd, out ) model =
    let
        next =
            { model | organisations = state }

        mapped =
            Cmd.map OrganisationsMsg cmd
    in
    case out of
        Page.Organisations.Stay ->
            ( next, mapped )

        Page.Organisations.Expired ->
            withExpiry mapped next

        Page.Organisations.Address query ->
            ( next, Cmd.batch [ mapped, Nav.replaceUrl model.key (Route.href (Organisations query)) ] )


fromNewTicket : ( Page.NewTicket.State, Cmd Page.NewTicket.Msg, Page.NewTicket.Out ) -> Model -> ( Model, Cmd Msg )
fromNewTicket ( state, cmd, out ) model =
    let
        next =
            { model | newTicket = state }

        mapped =
            Cmd.map NewTicketMsg cmd
    in
    case out of
        Page.NewTicket.Stay ->
            ( next, mapped )

        Page.NewTicket.Expired ->
            withExpiry mapped next

        Page.NewTicket.Created id ->
            ( next, Cmd.batch [ mapped, Nav.pushUrl model.key (Route.href (Ticket id)) ] )


fromEdit : ( Page.TicketEdit.State, Cmd Page.TicketEdit.Msg, Page.TicketEdit.Out ) -> Model -> ( Model, Cmd Msg )
fromEdit ( state, cmd, out ) model =
    let
        next =
            { model | edit = state }

        mapped =
            Cmd.map EditMsg cmd
    in
    case out of
        Page.TicketEdit.Stay ->
            ( next, mapped )

        Page.TicketEdit.Expired ->
            withExpiry mapped next

        Page.TicketEdit.Updated detail ->
            ( { next | detail = Remote.Loaded detail, notice = Nothing, edit = Page.TicketEdit.load (locale model) detail state }, mapped )

        Page.TicketEdit.Conflict ->
            ( { next | notice = Just ( Theme.Warning, Copy.conflictKept (locale model) ) }
            , Cmd.batch [ mapped, Api.get ("/api/tickets/" ++ String.fromInt model.detailId) Api.detail (GotDetail model.detailId) ]
            )


{-| The one place that turns what the ticket list asks for into commands and the address.
-}
followTickets : ServerList.Step Int Api.Ticket -> Model -> ( Model, Cmd Msg )
followTickets plan model =
    let
        query =
            ServerList.toQueryString plan.state

        address =
            case model.route of
                Tickets current ->
                    if current /= query then
                        Nav.replaceUrl model.key (Route.href (Tickets query))

                    else
                        Cmd.none

                _ ->
                    Cmd.none
    in
    ( { model | tickets = plan.state }
    , Cmd.batch (Cmd.map TicketsMsg plan.cmd :: address :: List.map (fetchTickets (locale model) (Remote.withDefault [] model.queues)) plan.requests)
    )


{-| The answer to a list request is looked at before the list sees it: a 401 means the
session is gone (a list cannot send the user to sign in).
-}
fetchTickets : Locale -> List Api.QueueInfo -> ServerList.Request -> Cmd Msg
fetchTickets l queues request =
    Api.get (Api.listUrl "tickets" (Page.Tickets.fields l queues) [ "status", "priority", "sla", "queue", "assignee" ] [] request)
        (D.map2 ServerList.Answer (D.field "items" (D.list Api.ticket)) (D.map Just (D.field "total" D.int)))
        (GotTickets request)



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case ( errorOf msg, model.session ) of
        ( Just error, SignedIn _ ) ->
            if error.status == 401 then
                expire model

            else
                handle msg model

        _ ->
            handle msg model


{-| A reply that says the session is gone sends the user to the sign-in screen.
-}
expire : Model -> ( Model, Cmd Msg )
expire model =
    ( resetSession (Just (Copy.signedOutNotice (locale model))) model, Cmd.none )


resetSession : Maybe String -> Model -> Model
resetSession notice model =
    { model
        | session = SignedOut notice
        , signIn = emptySignIn
        , tickets = (ServerList.init "tickets" []).state
        , queues = Remote.NotAsked
        , dashboard = Remote.NotAsked
        , detail = Remote.NotAsked
        , macros = Remote.NotAsked
        , reply = emptyReply
        , customers = Page.Customers.init
        , myQueue = Page.MyQueue.init
        , macroPage = Page.Macros.init
        , sla = Page.Sla.init
        , views = Page.Views.init
        , audit = Page.Audit.init
        , organisations = Page.Organisations.init
        , writes = model.writes + 1
        , newTicket = Page.NewTicket.init (locale model)
        , edit = Page.TicketEdit.init (locale model)
    }


errorOf : Msg -> Maybe Api.Failure
errorOf msg =
    let
        from result =
            case result of
                Err error ->
                    Just error

                Ok _ ->
                    Nothing
    in
    case msg of
        GotDashboard result ->
            from result

        GotDetail _ result ->
            from result

        Replied _ result ->
            from result

        Changed _ result ->
            from result

        GotQueues result ->
            from result

        GotMacros result ->
            from result

        SettingsSaved result ->
            from result

        _ ->
            Nothing


handle : Msg -> Model -> ( Model, Cmd Msg )
handle msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        Go route ->
            ( model, Nav.pushUrl model.key (Route.href route) )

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
                        ( entered, more ) =
                            enter (Route.fromUrl url) next
                    in
                    ( entered, Cmd.batch [ Cmd.map ShellMsg cmd, more ] )

                Nothing ->
                    ( next, Cmd.map ShellMsg cmd )

        Clock zone now ->
            ( { model | settings = model.settings |> Settings.withZone zone |> Settings.withNow now, started = Time.posixToMillis now }, Cmd.none )

        Tick now ->
            ( { model | settings = Settings.withNow now model.settings }, Cmd.none )

        GotSession (Ok user) ->
            let
                signedIn =
                    { model | session = SignedIn user, settings = withUser user model.settings }
            in
            if model.route == SignIn then
                ( signedIn, Nav.replaceUrl model.key (Route.href Dashboard) )

            else
                enter model.route signedIn

        GotSession (Err _) ->
            ( { model | session = SignedOut Nothing }, Cmd.none )

        EmailInput value ->
            ( updateSignIn (\form -> { form | email = value, errors = Dict.remove "email" form.errors }) model, Cmd.none )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.signIn.password
            in
            ( updateSignIn (\form -> { form | password = password }) model, Cmd.map PasswordMsg cmd )

        SubmitSignIn ->
            if model.signIn.pending then
                ( model, Cmd.none )

            else
                ( updateSignIn (\form -> { form | pending = True, errors = Dict.empty, message = Nothing }) model
                , Api.write "POST" "" "/api/session" (E.object [ ( "email", E.string model.signIn.email ), ( "password", E.string (PasswordInput.value model.signIn.password) ) ]) Api.session SignedInAs
                )

        DemoSignIn address password ->
            ( updateSignIn (\form -> { form | email = address, pending = True, errors = Dict.empty, message = Nothing }) model
            , Api.write "POST" "" "/api/session" (E.object [ ( "email", E.string address ), ( "password", E.string password ) ]) Api.session SignedInAs
            )

        SignedInAs (Ok user) ->
            let
                signedIn =
                    { model | session = SignedIn user, settings = withUser user model.settings, signIn = emptySignIn }
            in
            if model.route == SignIn then
                ( signedIn, Nav.pushUrl model.key (Route.href Dashboard) )

            else
                enter model.route signedIn

        SignedInAs (Err error) ->
            ( updateSignIn (\form -> { form | pending = False, errors = error.fields, message = Just error.message }) model, Cmd.none )

        SignOut ->
            let
                ( key, keyed ) =
                    freshKey model
            in
            ( keyed, Api.write "DELETE" key "/api/session" E.null Api.empty SignedOutDone )

        GotDemoUsers (Ok users) ->
            ( { model | demoUsers = users }, Cmd.none )

        GotDemoUsers (Err _) ->
            ( { model | demoUsers = [] }, Cmd.none )

        SwitchDemo address ->
            ( model, Api.write "POST" "" "/api/demo-session" (E.object [ ( "email", E.string address ) ]) Api.session Switched )

        Switched (Ok user) ->
            let
                fresh =
                    resetSession Nothing model

                signedIn =
                    { fresh | session = SignedIn user, settings = withUser user fresh.settings }
            in
            enter model.route signedIn

        Switched (Err error) ->
            ( { model | notice = Just ( Theme.Danger, error.message ) }, Cmd.none )

        SignedOutDone _ ->
            ( resetSession Nothing model, Nav.replaceUrl model.key (Route.href Dashboard) )

        UserMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        MacroMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.macroMenu
            in
            ( { model | macroMenu = menu }, Cmd.map MacroMenuMsg cmd )

        TicketsMsg inner ->
            followTickets (ServerList.update inner model.tickets) model

        GotTickets request (Ok answer) ->
            followTickets (ServerList.update (ServerList.got request (Ok answer)) model.tickets) model

        GotTickets request (Err error) ->
            if Remote.kind error.problem == Remote.unauthorized then
                expire model

            else
                followTickets (ServerList.update (ServerList.got request (Err error.problem)) model.tickets) model

        CustomersMsg inner ->
            fromCustomers (Page.Customers.update (Route.listQuery model.route) inner model.customers) model

        OrganisationsMsg inner ->
            fromOrganisations (Page.Organisations.update (locale model) (Route.listQuery model.route) inner model.organisations) model

        QueueMsg inner ->
            case currentUser model of
                Just user ->
                    fromQueue (Page.MyQueue.update (locale model) user (seed model) inner model.myQueue) model

                Nothing ->
                    ( model, Cmd.none )

        MacrosMsg inner ->
            fromMacros (Page.Macros.update model.settings (seed model) inner model.macroPage) model

        ViewsMsg inner ->
            fromViews (Page.Views.update model.settings (seed model) inner model.views) model

        SlaMsg inner ->
            fromSla (Page.Sla.update model.settings (seed model) inner model.sla) model

        AuditMsg inner ->
            fromAudit (Page.Audit.update inner model.audit) model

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
            fromNewTicket (Page.NewTicket.update (locale model) (seed model) inner model.newTicket) model

        EditMsg inner ->
            fromEdit (Page.TicketEdit.update (locale model) (seed model) inner model.edit) model

        GotQueues result ->
            ( { model | queues = Remote.settle model.queues (Result.mapError .problem result) }, Cmd.none )

        GotDashboard result ->
            ( { model | dashboard = Remote.settle model.dashboard (Result.mapError .problem result) }, Cmd.none )

        RetryDashboard ->
            loadPage model

        GotDetail _ _ ->
            Detail.update msg model

        GotMacros _ ->
            Detail.update msg model

        ReplyInput _ ->
            Detail.update msg model

        ReplyInternal _ ->
            Detail.update msg model

        SendReply ->
            Detail.update msg model

        Replied _ _ ->
            Detail.update msg model

        AssignToMe ->
            Detail.update msg model

        SetStatus _ ->
            Detail.update msg model

        ApplyMacro _ ->
            Detail.update msg model

        Changed _ _ ->
            Detail.update msg model

        RetryDetail ->
            loadPage model

        SetLanguage code ->
            saveSettings { model | settings = Settings.withLocale (Locale.fromCode code |> Maybe.withDefault Locale.en) model.settings }

        SetMode key ->
            saveSettings { model | settings = Settings.withMode (modeFromKey key) model.settings }

        SettingsSaved (Ok ()) ->
            ( model, Cmd.none )

        SettingsSaved (Err error) ->
            ( { model | notice = Just ( Theme.Danger, error.message ) }, Cmd.none )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )


updateSignIn : (SignInForm -> SignInForm) -> Model -> Model
updateSignIn change model =
    { model | signIn = change model.signIn }


saveSettings : Model -> ( Model, Cmd Msg )
saveSettings model =
    case currentUser model of
        Just _ ->
            let
                ( key, keyed ) =
                    freshKey model

                body =
                    E.object
                        [ ( "locale", E.string (Locale.toCode (locale model)) )
                        , ( "mode", E.string (Theme.modeKey (Settings.mode model.settings)) )
                        , ( "density", E.string "normal" )
                        ]
            in
            ( keyed, Api.write "PUT" key "/api/preferences" body (D.succeed ()) SettingsSaved )

        Nothing ->
            ( model, Cmd.none )



-- SHORTCUTS


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Time.every 60000 Tick
        , Shortcut.subscription ShortcutMsg (shortcuts model) model.shortcuts
        ]
