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
import Dict exposing (Dict)
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Menu as Menu
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Listing
import Page.Audit
import Page.Customers
import Page.Macros
import Page.MyQueue
import Page.NewTicket
import Page.Organisations
import Page.Sla
import Page.TicketEdit
import Page.Views
import Route exposing (Route(..))
import Task
import Time
import Url exposing (Url)
import Url.Builder as Builder



-- MODEL


type Session
    = Booting
    | SignedOut (Maybe String)
    | SignedIn Api.User


type alias SignInForm =
    { email : String
    , password : PasswordInput.State
    , errors : Dict String String
    , message : Maybe String
    , pending : Bool
    }


type alias Reply =
    { body : String
    , internal : Bool
    , key : Maybe String
    , errors : Dict String String
    , pending : Bool
    }


type alias Model =
    { key : Nav.Key
    , route : Route
    , shell : AppShell.State Route
    , settings : Settings
    , session : Session
    , signIn : SignInForm
    , userMenu : Menu.State
    , demoUsers : List Api.DemoUser
    , macroMenu : Menu.State
    , tickets : ServerList.State Int Api.Ticket
    , queues : Remote (List Api.QueueInfo)
    , dashboard : Remote Api.Dashboard
    , detailId : Int
    , detail : Remote Api.Detail
    , macros : Remote (List Api.Macro)
    , reply : Reply
    , customers : Page.Customers.State
    , organisations : Page.Organisations.State
    , myQueue : Page.MyQueue.State
    , macroPage : Page.Macros.State
    , sla : Page.Sla.State
    , views : Page.Views.State
    , audit : Page.Audit.State
    , shortcuts : Shortcut.State
    , newTicket : Page.NewTicket.State
    , edit : Page.TicketEdit.State
    , notice : Maybe ( Theme.Tone, String )
    , started : Int
    , writes : Int
    }


type Msg
    = ShellMsg AppShell.Msg
    | Clock Time.Zone Time.Posix
    | Tick Time.Posix
    | GotSession (Result Api.Error Api.User)
    | EmailInput String
    | PasswordMsg PasswordInput.Msg
    | SubmitSignIn
    | DemoSignIn String String
    | SignedInAs (Result Api.Error Api.User)
    | SignOut
    | GotDemoUsers (Result Api.Error (List Api.DemoUser))
    | SwitchDemo String
    | Switched (Result Api.Error Api.User)
    | SignedOutDone (Result Api.Error ())
    | UserMenuMsg Menu.Msg
    | MacroMenuMsg Menu.Msg
    | TicketsMsg (ServerList.Msg Api.Ticket)
    | GotTickets ServerList.Request (Result Api.Error (ServerList.Answer Api.Ticket))
    | CustomersMsg Page.Customers.Msg
    | OrganisationsMsg Page.Organisations.Msg
    | NewTicketMsg Page.NewTicket.Msg
    | QueueMsg Page.MyQueue.Msg
    | MacrosMsg Page.Macros.Msg
    | SlaMsg Page.Sla.Msg
    | ViewsMsg Page.Views.Msg
    | AuditMsg Page.Audit.Msg
    | ShortcutMsg Shortcut.Msg
    | EditMsg Page.TicketEdit.Msg
    | GotQueues (Result Api.Error (List Api.QueueInfo))
    | GotDashboard (Result Api.Error Api.Dashboard)
    | RetryDashboard
    | GotDetail Int (Result Api.Error Api.Detail)
    | GotMacros (Result Api.Error (List Api.Macro))
    | RetryDetail
    | ReplyInput String
    | ReplyInternal Bool
    | SendReply
    | Replied Int (Result Api.Error Api.Detail)
    | AssignToMe
    | SetStatus String
    | ApplyMacro Int
    | Changed Int (Result Api.Error Api.Detail)
    | SetLanguage String
    | SetMode String
    | SettingsSaved (Result Api.Error ())
    | DismissNotice
    | Go Route
    | NoOp


main : Program () Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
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
    { email = "", password = PasswordInput.init "sign-in-password", errors = Dict.empty, message = Nothing, pending = False }


emptyReply : Reply
emptyReply =
    { body = "", internal = False, key = Nothing, errors = Dict.empty, pending = False }


locale : Model -> Locale
locale model =
    Settings.locale model.settings


currentUser : Model -> Maybe Api.User
currentUser model =
    case model.session of
        SignedIn user ->
            Just user

        _ ->
            Nothing


{-| The key of a write that may be sent again. A fresh one per attempt.
-}
freshKey : Model -> ( String, Model )
freshKey model =
    ( "hd-" ++ String.fromInt model.started ++ "-" ++ String.fromInt (model.writes + 1), { model | writes = model.writes + 1 } )


{-| Take the language and the look from the signed-in user.
-}
withUser : Api.User -> Settings -> Settings
withUser user settings =
    settings
        |> Settings.withLocale (Locale.fromCode user.language |> Maybe.withDefault Locale.en)
        |> Settings.withMode (modeFromKey user.theme)


modeFromKey : String -> Theme.Mode
modeFromKey key =
    Theme.modeFromKey key |> Maybe.withDefault Theme.System



-- ROUTES AND LOADING


navigation : Settings -> List (SideNav.Entry Route msg)
navigation settings =
    let
        l =
            Settings.locale settings
    in
    [ SideNav.section "Helpdesk"
        [ SideNav.item routeIds { key = Dashboard, label = Copy.dashboardTitle l, href = Route.href Dashboard }
            |> SideNav.withIcon Icon.barChart
        , SideNav.item routeIds { key = MyQueue, label = Copy.p l "Min kø" "My queue", href = Route.href MyQueue }
            |> SideNav.withIcon Icon.checkCircle
        , SideNav.item routeIds { key = Tickets "", label = Copy.ticketsTitle l, href = Route.href (Tickets "") }
            |> SideNav.withIcon Icon.inbox
        , SideNav.item routeIds { key = Views, label = Route.title l Views, href = Route.href Views }
            |> SideNav.withIcon Icon.search
        , SideNav.item routeIds { key = Customers "", label = Copy.customersTitle l, href = Route.href (Customers "") }
            |> SideNav.withIcon Icon.users
        , SideNav.item routeIds { key = Organisations "", label = Copy.organisationsTitle l, href = Route.href (Organisations "") }
            |> SideNav.withIcon Icon.building
        , SideNav.item routeIds { key = Settings, label = Copy.settingsTitle l, href = Route.href Settings }
            |> SideNav.withIcon Icon.settings
        ]
    , SideNav.section (Copy.p l "Teamleder" "Team lead")
        [ SideNav.item routeIds { key = Macros, label = Route.title l Macros, href = Route.href Macros }
            |> SideNav.withIcon Icon.messageSquare
        , SideNav.item routeIds { key = Sla, label = Route.title l Sla, href = Route.href Sla }
            |> SideNav.withIcon Icon.shieldCheck
        , SideNav.item routeIds { key = Audit, label = Route.title l Audit, href = Route.href Audit }
            |> SideNav.withIcon Icon.inbox
        ]
    ]


routeIds : Ids Route
routeIds =
    Ids.list Route.href [ Dashboard, MyQueue, Tickets "", Customers "", Organisations "", Settings, Macros, Sla, Audit, Views ]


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


fromMacros : ( Page.Macros.State, Cmd Page.Macros.Msg, Page.Macros.Out ) -> Model -> ( Model, Cmd Msg )
fromMacros ( state, cmd, out ) model =
    case out of
        Page.Macros.Stay ->
            ( { model | macroPage = state }, Cmd.map MacrosMsg cmd )

        Page.Macros.Expired ->
            let
                ( expired, expireCmd ) =
                    expire { model | macroPage = state }
            in
            ( expired, Cmd.batch [ Cmd.map MacrosMsg cmd, expireCmd ] )


fromViews : ( Page.Views.State, Cmd Page.Views.Msg, Page.Views.Out ) -> Model -> ( Model, Cmd Msg )
fromViews ( state, cmd, out ) model =
    case out of
        Page.Views.Stay ->
            ( { model | views = state }, Cmd.map ViewsMsg cmd )

        Page.Views.Expired ->
            let
                ( expired, expireCmd ) =
                    expire { model | views = state }
            in
            ( expired, Cmd.batch [ Cmd.map ViewsMsg cmd, expireCmd ] )


fromSla : ( Page.Sla.State, Cmd Page.Sla.Msg, Page.Sla.Out ) -> Model -> ( Model, Cmd Msg )
fromSla ( state, cmd, out ) model =
    case out of
        Page.Sla.Stay ->
            ( { model | sla = state }, Cmd.map SlaMsg cmd )

        Page.Sla.Expired ->
            let
                ( expired, expireCmd ) =
                    expire { model | sla = state }
            in
            ( expired, Cmd.batch [ Cmd.map SlaMsg cmd, expireCmd ] )


fromAudit : ( Page.Audit.State, Cmd Page.Audit.Msg, Page.Audit.Out ) -> Model -> ( Model, Cmd Msg )
fromAudit ( state, cmd, out ) model =
    case out of
        Page.Audit.Stay ->
            ( { model | audit = state }, Cmd.map AuditMsg cmd )

        Page.Audit.Expired ->
            let
                ( expired, expireCmd ) =
                    expire { model | audit = state }
            in
            ( expired, Cmd.batch [ Cmd.map AuditMsg cmd, expireCmd ] )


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
            let
                ( expired, expireCmd ) =
                    expire next
            in
            ( expired, Cmd.batch [ mapped, expireCmd ] )

        Page.MyQueue.Navigate id ->
            ( next, Cmd.batch [ mapped, Nav.pushUrl model.key (Route.href (Ticket id)) ] )


fromCustomers : ( Page.Customers.State, Cmd Page.Customers.Msg, Page.Customers.Out ) -> Model -> ( Model, Cmd Msg )
fromCustomers ( state, cmd, out ) model =
    let
        next =
            { model | customers = state }
    in
    case out of
        Page.Customers.Stay ->
            ( next, Cmd.map CustomersMsg cmd )

        Page.Customers.Expired ->
            let
                ( expired, expireCmd ) =
                    expire next
            in
            ( expired, Cmd.batch [ Cmd.map CustomersMsg cmd, expireCmd ] )

        Page.Customers.Address query ->
            ( next, Cmd.batch [ Cmd.map CustomersMsg cmd, Nav.replaceUrl model.key (Route.href (Customers query)) ] )


fromOrganisations : ( Page.Organisations.State, Cmd Page.Organisations.Msg, Page.Organisations.Out ) -> Model -> ( Model, Cmd Msg )
fromOrganisations ( state, cmd, out ) model =
    let
        next =
            { model | organisations = state }
    in
    case out of
        Page.Organisations.Stay ->
            ( next, Cmd.map OrganisationsMsg cmd )

        Page.Organisations.Expired ->
            let
                ( expired, expireCmd ) =
                    expire next
            in
            ( expired, Cmd.batch [ Cmd.map OrganisationsMsg cmd, expireCmd ] )

        Page.Organisations.Address query ->
            ( next, Cmd.batch [ Cmd.map OrganisationsMsg cmd, Nav.replaceUrl model.key (Route.href (Organisations query)) ] )


fromNewTicket : ( Page.NewTicket.State, Cmd Page.NewTicket.Msg, Page.NewTicket.Out ) -> Model -> ( Model, Cmd Msg )
fromNewTicket ( state, cmd, out ) model =
    let
        next =
            { model | newTicket = state }
    in
    case out of
        Page.NewTicket.Stay ->
            ( next, Cmd.map NewTicketMsg cmd )

        Page.NewTicket.Expired ->
            let
                ( expired, expireCmd ) =
                    expire next
            in
            ( expired, Cmd.batch [ Cmd.map NewTicketMsg cmd, expireCmd ] )

        Page.NewTicket.Created id ->
            ( next, Cmd.batch [ Cmd.map NewTicketMsg cmd, Nav.pushUrl model.key (Route.href (Ticket id)) ] )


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
            let
                ( expired, expireCmd ) =
                    expire next
            in
            ( expired, Cmd.batch [ mapped, expireCmd ] )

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
    Api.get (Listing.url "tickets" (ticketFields l queues) [ "status", "priority", "sla", "queue", "assignee" ] [] request)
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


errorOf : Msg -> Maybe Api.Error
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
            fromCustomers (Page.Customers.update (routeQuery model.route) inner model.customers) model

        OrganisationsMsg inner ->
            fromOrganisations (Page.Organisations.update (locale model) (routeQuery model.route) inner model.organisations) model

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

        GotDetail id result ->
            if id == model.detailId then
                ( { model
                    | detail = Remote.settle model.detail (Result.mapError .problem result)
                    , edit = result |> Result.map (\detail -> Page.TicketEdit.load (locale model) detail model.edit) |> Result.withDefault model.edit
                  }
                , Cmd.none
                )

            else
                ( model, Cmd.none )

        GotMacros result ->
            ( { model | macros = Remote.settle model.macros (Result.mapError .problem result) }, Cmd.none )

        RetryDetail ->
            loadPage model

        ReplyInput value ->
            ( updateReply (\reply -> { reply | body = value, key = Nothing, errors = Dict.remove "body" reply.errors }) model, Cmd.none )

        ReplyInternal value ->
            ( updateReply (\reply -> { reply | internal = value, key = Nothing }) model, Cmd.none )

        SendReply ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    if model.reply.pending then
                        ( model, Cmd.none )

                    else
                        let
                            ( key, keyed ) =
                                case model.reply.key of
                                    Just existing ->
                                        ( existing, model )

                                    Nothing ->
                                        freshKey model

                            body =
                                E.object
                                    [ ( "body", E.string model.reply.body )
                                    , ( "internal", E.bool model.reply.internal )
                                    , ( "version", E.int detail.ticket.version )
                                    ]
                        in
                        ( updateReply (\reply -> { reply | pending = True, key = Just key, errors = Dict.empty }) keyed
                        , Api.write "POST" key ("/api/tickets/" ++ String.fromInt detail.ticket.id ++ "/messages") body Api.detail (Replied detail.ticket.id)
                        )

                Nothing ->
                    ( model, Cmd.none )

        Replied id (Ok detail) ->
            if id == model.detailId then
                ( { model | detail = Remote.Loaded detail, reply = emptyReply, notice = Nothing, edit = Page.TicketEdit.load (locale model) detail model.edit }, Cmd.none )

            else
                ( model, Cmd.none )

        Replied id (Err error) ->
            if id == model.detailId then
                if error.status == 409 && error.code == "conflict" then
                    ( { model | notice = Just ( Theme.Warning, Copy.conflict (locale model) ), reply = replyAfterFailure model.reply error }
                    , Api.get ("/api/tickets/" ++ String.fromInt id) Api.detail (GotDetail id)
                    )

                else
                    ( { model | reply = replyAfterFailure model.reply error }, Cmd.none )

            else
                ( model, Cmd.none )

        AssignToMe ->
            case ( currentUser model, Remote.toMaybe model.detail ) of
                ( Just user, Just detail ) ->
                    changeTicket model detail.ticket { assignee = Just user.id, status = nextStatus detail.ticket }

                _ ->
                    ( model, Cmd.none )

        SetStatus status ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    changeTicket model detail.ticket { assignee = detail.ticket.assigneeId, status = status }

                Nothing ->
                    ( model, Cmd.none )

        ApplyMacro macroId ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        ( key, keyed ) =
                            freshKey model
                    in
                    ( keyed
                    , Api.write "POST" key ("/api/tickets/" ++ String.fromInt detail.ticket.id ++ "/macros/" ++ String.fromInt macroId) E.null Api.detail (Changed detail.ticket.id)
                    )

                Nothing ->
                    ( model, Cmd.none )

        Changed id (Ok detail) ->
            if id == model.detailId then
                ( { model | detail = Remote.Loaded detail, notice = Nothing, edit = Page.TicketEdit.load (locale model) detail model.edit }, Cmd.none )

            else
                ( model, Cmd.none )

        Changed id (Err error) ->
            if error.status == 409 && error.code == "conflict" then
                ( { model | notice = Just ( Theme.Warning, Copy.conflict (locale model) ) }
                , Api.get ("/api/tickets/" ++ String.fromInt id) Api.detail (GotDetail id)
                )

            else
                ( { model | notice = Just ( Theme.Danger, error.message ) }, Cmd.none )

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


{-| The query part of the address of a list page.
-}
routeQuery : Route -> String
routeQuery route =
    case route of
        Customers query ->
            query

        Organisations query ->
            query

        Tickets query ->
            query

        _ ->
            ""


{-| What makes the Idempotency-Keys of this page load different from every other.
-}
seed : Model -> String
seed model =
    "hd" ++ String.fromInt model.started ++ "-" ++ String.fromInt model.writes


updateSignIn : (SignInForm -> SignInForm) -> Model -> Model
updateSignIn change model =
    { model | signIn = change model.signIn }


updateReply : (Reply -> Reply) -> Model -> Model
updateReply change model =
    { model | reply = change model.reply }


replyAfterFailure : Reply -> Api.Error -> Reply
replyAfterFailure reply error =
    { reply | pending = False, errors = Dict.insert "body" (Maybe.withDefault error.message (Dict.get "body" error.fields)) Dict.empty }


nextStatus : Api.Ticket -> String
nextStatus ticket =
    if ticket.status == "new" then
        "open"

    else
        ticket.status


changeTicket : Model -> Api.Ticket -> { assignee : Maybe Int, status : String } -> ( Model, Cmd Msg )
changeTicket model ticket change =
    let
        ( key, keyed ) =
            freshKey model

        body =
            E.object
                [ ( "subject", E.string ticket.subject )
                , ( "status", E.string change.status )
                , ( "priority", E.string ticket.priority )
                , ( "queueId", E.int ticket.queueId )
                , ( "assigneeId", Maybe.map E.int change.assignee |> Maybe.withDefault E.null )
                , ( "tags", E.list (.id >> E.int) ticket.tags )
                , ( "version", E.int ticket.version )
                ]
    in
    ( keyed, Api.write "PUT" key ("/api/tickets/" ++ String.fromInt ticket.id) body Api.detail (Changed ticket.id) )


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


{-| All keyboard shortcuts of the application. The queue keys exist only on the queue page,
so `a`, `s` and `o` never fire elsewhere.
-}
shortcuts : Model -> List (Shortcut.Shortcut Msg)
shortcuts model =
    let
        l =
            locale model

        group =
            Copy.p l "Min kø" "My queue"

        key c =
            Shortcut.char c
    in
    Shortcut.shortcut (Shortcut.sequence [ key 'g', key 'q' ]) (Copy.p l "Navigasjon" "Navigation") (Copy.p l "Gå til min kø" "Go to my queue") (Go MyQueue)
        :: (if model.route == MyQueue then
                [ Shortcut.shortcut (key 'a') group (Copy.p l "Ta valgt sak" "Take the selected ticket") (QueueMsg Page.MyQueue.Assign)
                , Shortcut.shortcut (key 's') group (Copy.p l "Sett neste status" "Set the next status") (QueueMsg Page.MyQueue.Advance)
                , Shortcut.shortcut (key 'o') group (Copy.p l "Åpne valgt sak" "Open the selected ticket") (QueueMsg Page.MyQueue.OpenSelected)
                ]

            else
                []
           )



-- VIEW


view : Model -> Browser.Document Msg
view model =
    let
        l =
            locale model
    in
    case model.session of
        SignedIn user ->
            { title = Route.title l model.route ++ " · " ++ Copy.appName
            , body = [ Klar.stylesheetFor model.settings, shellView model user ]
            }

        SignedOut notice ->
            { title = Copy.signIn l ++ " · " ++ Copy.appName
            , body = [ Klar.stylesheetFor model.settings, signInPage model notice ]
            }

        Booting ->
            { title = Copy.appName
            , body = [ Klar.stylesheetFor model.settings, Layout.container [ Layout.padding 32 ] [ Text.paragraph "Helpdesk ..." ] ]
            }


signInPage : Model -> Maybe String -> Html Msg
signInPage model notice =
    let
        l =
            locale model

        form =
            model.signIn

        demo role address password =
            Button.view [ Button.secondary, Button.small, Button.id ("demo-" ++ role), Button.onClick (DemoSignIn address password), Button.disabled form.pending, Button.settings model.settings ]
                (Copy.signInAs l role)
    in
    Layout.container [ Layout.maxWidth 440, Layout.padding 32 ]
        [ Layout.stack [ Layout.gap 16 ]
            [ Text.title Copy.appName
            , Text.secondary (Copy.signInLead l)
            , notice |> Maybe.map (Alert.view [ Alert.tone Theme.Info, Alert.settings model.settings ]) |> Maybe.withDefault (Html.text "")
            , form.message |> Maybe.map (Alert.view [ Alert.tone Theme.Danger, Alert.title (Copy.signInFailed l), Alert.settings model.settings ]) |> Maybe.withDefault (Html.text "")
            , Card.view [ Card.title (Copy.signIn l) ]
                [ Html.form [ Attr.novalidate True ]
                    [ Layout.stack [ Layout.gap 12 ]
                        [ TextInput.view
                            [ TextInput.id "sign-in-email"
                            , TextInput.label (Copy.email l)
                            , TextInput.email
                            , TextInput.autocomplete "username"
                            , TextInput.value form.email
                            , TextInput.onInput EmailInput
                            , TextInput.onEnter SubmitSignIn
                            , TextInput.errorMaybe (Dict.get "email" form.errors)
                            , TextInput.autofocus
                            , TextInput.settings model.settings
                            ]
                        , PasswordInput.view PasswordMsg
                            [ PasswordInput.label (Copy.password l)
                            , PasswordInput.onEnter SubmitSignIn
                            , PasswordInput.settings model.settings
                            ]
                            form.password
                        , Button.view
                            [ Button.primary, Button.id "sign-in-submit", Button.onClick SubmitSignIn, Button.loading form.pending, Button.settings model.settings ]
                            (if form.pending then
                                Copy.signingIn l

                             else
                                Copy.signIn l
                            )
                        ]
                    ]
                ]
            , Card.view [ Card.title (Copy.demoHint l), Card.headingLevel 2 ]
                [ Layout.stack [ Layout.gap 8 ]
                    [ demo "agent" "agent@helpdesk.test" "helpdesk-agent-1"
                    , demo "lead" "lead@helpdesk.test" "helpdesk-lead-1"
                    , demo "admin" "admin@helpdesk.test" "helpdesk-admin-1"
                    ]
                ]
            ]
        ]


shellView : Model -> Api.User -> Html Msg
shellView model user =
    let
        l =
            locale model
    in
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand
            (AppShell.brandLink { name = Copy.appName, href = Route.href Dashboard, logo = Just (Icon.sized Icon.Large Icon.inbox) })
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model.settings) ] model.shell)
        , AppShell.searchPlaceholder (Copy.searchTickets l)
        , AppShell.userName user.name
        , AppShell.userRole (Copy.roleName l user.role)
        , AppShell.userMenu
            (Menu.view UserMenuMsg
                [ Menu.kebab (Locale.pick l { nb = "Brukermeny", en = "User menu" })
                , Menu.alignEnd
                , Menu.items
                    ([ Menu.item (Copy.settingsTitle l) (Go Settings) ]
                        ++ (if user.demo then
                                List.map (\d -> Menu.item (Copy.switchDemo l d.name d.role) (SwitchDemo d.email) |> Menu.withIcon Icon.user) (List.filter (\d -> d.email /= user.email) model.demoUsers)

                            else
                                []
                           )
                        ++ [ Menu.item (Copy.signOut l) SignOut |> Menu.withIcon Icon.logOut ]
                    )
                , Menu.settings model.settings
                ]
                model.userMenu
            )
        , AppShell.pageTitle (Route.title l model.route)
        , AppShell.shortcuts (Shortcut.listen ShortcutMsg (shortcuts model) model.shortcuts)
        , AppShell.contentMaxWidth 1400
        ]
        [ page model user ]


page : Model -> Api.User -> Html Msg
page model user =
    let
        l =
            locale model
    in
    case model.route of
        Dashboard ->
            dashboardPage model user

        MyQueue ->
            Page.MyQueue.view model.settings user model.myQueue |> Html.map QueueMsg

        Macros ->
            Page.Macros.view model.settings user model.macroPage |> Html.map MacrosMsg

        Views ->
            Page.Views.view model.settings user model.views |> Html.map ViewsMsg

        Sla ->
            Page.Sla.view model.settings user model.sla |> Html.map SlaMsg

        Audit ->
            Page.Audit.view model.settings user model.audit |> Html.map AuditMsg

        Tickets _ ->
            ticketsPage model

        Ticket _ ->
            ticketPage model

        Settings ->
            settingsPage model

        SignIn ->
            dashboardPage model user

        NewTicket ->
            Page.NewTicket.view model.settings model.newTicket |> Html.map NewTicketMsg

        Customers _ ->
            Page.Customers.viewList model.settings model.customers |> Html.map CustomersMsg

        Customer _ ->
            Page.Customers.viewDetail model.settings model.customers |> Html.map CustomersMsg

        Organisations _ ->
            Page.Organisations.viewList model.settings model.organisations |> Html.map OrganisationsMsg

        Organisation _ ->
            Page.Organisations.viewDetail model.settings model.organisations |> Html.map OrganisationsMsg

        NotFound ->
            Layout.stack [ Layout.gap 16 ]
                [ PageHeader.view [ PageHeader.title (Route.title l NotFound) ]
                , EmptyState.view [ EmptyState.title (Route.title l NotFound), EmptyState.settings model.settings ]
                ]


plannedPage : Model -> Html Msg
plannedPage model =
    let
        l =
            locale model
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view [ PageHeader.title (Route.title l model.route), PageHeader.badges [ Badge.status Theme.Neutral (Copy.planned l) ] ]
        , EmptyState.view [ EmptyState.title (Copy.notBuilt l), EmptyState.description (Copy.notBuiltBody l), EmptyState.settings model.settings ]
        ]



-- Dashboard


dashboardPage : Model -> Api.User -> Html Msg
dashboardPage model user =
    let
        l =
            locale model
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view [ PageHeader.title (Copy.dashboardTitle l), PageHeader.subtitle (Copy.welcome l user.name) ]
        , Layout.stack [ Layout.gap 16, Layout.id "dashboard-body" ]
            (RemoteView.view
                [ RemoteView.onRetry RetryDashboard, RemoteView.id "dashboard-region", RemoteView.loadingLabel (Locale.pick l { nb = "Laster oversikt", en = "Loading dashboard" }), RemoteView.settings model.settings ]
                model.dashboard
                (dashboardBody model)
            )
        ]


dashboardBody : Model -> Api.Dashboard -> List (Html Msg)
dashboardBody model d =
    let
        l =
            locale model

        percent value =
            String.fromInt (round value) ++ " %"
    in
    [ Layout.grid [ Layout.minColumn 200, Layout.gap 16 ]
        [ Stat.view [ Stat.label (Copy.openTickets l), Stat.int d.open, Stat.settings model.settings ]
        , Stat.view [ Stat.label (Copy.breachedTickets l), Stat.int d.breached, Stat.settings model.settings ]
        , Stat.view [ Stat.label (Copy.atRiskTickets l), Stat.int d.atRisk, Stat.settings model.settings ]
        , Stat.view [ Stat.label (Copy.unassignedTickets l), Stat.int d.unassigned, Stat.settings model.settings ]
        , Stat.view [ Stat.label (Copy.firstResponseRate l), Stat.value (percent d.firstResponseCompliance), Stat.settings model.settings ]
        , Stat.view [ Stat.label (Copy.resolutionRate l), Stat.value (percent d.resolutionCompliance), Stat.settings model.settings ]
        ]
    , Card.view [ Card.title (Copy.queuesTitle l) ]
        [ DescriptionList.view [ DescriptionList.settings model.settings, DescriptionList.bordered ]
            (List.map
                (\q ->
                    DescriptionList.html q.name
                        (Layout.row [ Layout.gap 8 ]
                            [ Text.text (String.fromInt q.open ++ " " ++ String.toLower (Copy.openTickets l))
                            , if q.breached > 0 then
                                Badge.status Theme.Danger (String.fromInt q.breached ++ " " ++ String.toLower (Copy.breachedTickets l))

                              else
                                Html.text ""
                            ]
                        )
                )
                d.queues
            )
        ]
    ]



-- Ticket list


ticketsPage : Model -> Html Msg
ticketsPage model =
    let
        l =
            locale model

        queues =
            Remote.withDefault [] model.queues
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.ticketsTitle l)
            , PageHeader.badges
                (ServerList.total model.tickets
                    |> Maybe.map (\total -> [ Badge.status Theme.Neutral (Format.int l total) ])
                    |> Maybe.withDefault []
                )
            , PageHeader.actions
                [ Button.view [ Button.primary, Button.id "new-ticket", Button.icon Icon.plus, Button.href (Link.internal (Route.href NewTicket)), Button.settings model.settings ] (Copy.newTicketAction l) ]
            ]
        , ServerList.viewFilterBar TicketsMsg
            [ FilterBar.fields (ticketFields l queues), FilterBar.settings model.settings, FilterBar.ariaLabel (Copy.ticketList l) ]
            model.tickets
        , ServerList.viewTable TicketsMsg
            [ Table.columns (ticketColumns model.settings)
            , Table.rowId Ids.int .id
            , Table.rowLabel (\t -> "#" ++ String.fromInt t.id ++ " " ++ t.subject)
            , Table.searchable
            , Table.searchPlaceholder (Copy.searchTickets l)
            , Table.ariaLabel (Copy.ticketList l)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.settings model.settings
            , Table.emptyState [ EmptyState.title (Locale.pick l { nb = "Ingen saker passer", en = "No tickets match" }), EmptyState.settings model.settings ]
            ]
            model.tickets
        ]


choices : List ( String, String ) -> List Rule.Choice
choices =
    List.map (\( value, label ) -> { value = value, label = label })


ticketFields : Locale -> List Api.QueueInfo -> List (Rule.Field Api.Ticket)
ticketFields l queues =
    let
        pick label options accessor id =
            Rule.choiceField id label (choices options) accessor
                |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    [ pick (Copy.filterStatus l) (List.map (\s -> ( s, Copy.statusName l s )) [ "new", "open", "pending", "solved", "closed" ]) .status "status"
    , pick (Copy.filterPriority l) (List.map (\s -> ( s, Copy.priorityName l s )) [ "urgent", "high", "normal", "low" ]) .priority "priority"
    , pick (Copy.filterSla l) (List.map (\s -> ( s, Copy.slaName l s )) [ "breached", "atRisk", "ok" ]) .sla "sla"
    , pick (Copy.filterQueue l) (List.map (\q -> ( String.fromInt q.id, q.name )) queues) (.queueId >> String.fromInt) "queue"
    , pick (Copy.filterAssignee l) [ ( "me", Copy.mine l ), ( "none", Copy.unassigned l ) ] (\_ -> "") "assignee"
    ]


ticketColumns : Settings -> List (Table.Column Api.Ticket Msg)
ticketColumns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.custom (id "id")
        "#"
        (\t -> Html.a [ Attr.href (Route.href (Ticket t.id)) ] [ Html.text ("#" ++ String.fromInt t.id) ])
        [ Table.width 90, Table.sortNumber (.id >> toFloat) ]
    , Table.text (id "subject") (Locale.pick l { nb = "Emne", en = "Subject" }) .subject [ Table.minWidth 260 ]
    , Table.status (id "status") (Copy.filterStatus l) (\t -> ( Fmt.statusTone t.status, Copy.statusName l t.status )) [ Table.width 140 ]
    , Table.badge (id "priority") (Copy.priority l) (\t -> ( Fmt.priorityTone t.priority, Copy.priorityName l t.priority )) [ Table.width 110 ]
    , Table.badge (id "sla") (Copy.filterSla l) (\t -> ( Fmt.slaTone t.sla, Copy.slaName l t.sla )) [ Table.width 130, Table.unsortable ]
    , Table.text (id "due") (Locale.pick l { nb = "Frist", en = "Due" }) (Fmt.nextDue settings) [ Table.width 130 ]
    , Table.text (id "queue") (Copy.queue l) .queue [ Table.width 120 ]
    , Table.text (id "assignee") (Copy.filterAssignee l) (\t -> Maybe.withDefault "—" t.assignee) [ Table.width 150 ]
    , Table.text (id "customer") (Copy.customer l) .customer [ Table.width 170 ]
    , Table.text (id "created") (Copy.created l) (.createdAt >> Fmt.dateTime settings) [ Table.width 160 ]
    ]



-- Ticket detail


ticketPage : Model -> Html Msg
ticketPage model =
    let
        l =
            locale model

        title =
            case Remote.toMaybe model.detail of
                Just detail ->
                    "#" ++ String.fromInt detail.ticket.id ++ " " ++ detail.ticket.subject

                Nothing ->
                    Route.title l model.route
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            ([ PageHeader.title title
             , PageHeader.backLink { href = Route.href (Tickets (ServerList.toQueryString model.tickets)), label = Copy.back l }
             ]
                ++ (case Remote.toMaybe model.detail of
                        Just detail ->
                            [ PageHeader.badges (ticketBadges l detail.ticket), PageHeader.actions (ticketActions model detail) ]

                        Nothing ->
                            []
                   )
            )
        , model.notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss DismissNotice, Alert.settings model.settings ] text)
            |> Maybe.withDefault (Html.text "")
        , Layout.stack [ Layout.gap 16, Layout.id "ticket-body" ]
            (RemoteView.view
                [ RemoteView.onRetry RetryDetail, RemoteView.id "ticket-region", RemoteView.loadingLabel (Copy.loadingTicket l), RemoteView.settings model.settings ]
                model.detail
                (ticketBody model)
            )
        ]


ticketBadges : Locale -> Api.Ticket -> List (Html Msg)
ticketBadges l ticket =
    [ Badge.status (Fmt.statusTone ticket.status) (Copy.statusName l ticket.status)
    , Badge.status (Fmt.priorityTone ticket.priority) (Copy.priorityName l ticket.priority)
    , Badge.status (Fmt.slaTone ticket.sla) ("SLA: " ++ Copy.slaName l ticket.sla)
    ]


ticketActions : Model -> Api.Detail -> List (Html Msg)
ticketActions model detail =
    let
        l =
            locale model

        ticket =
            detail.ticket

        mine =
            Maybe.map .id (currentUser model) == ticket.assigneeId

        finished =
            ticket.status == "solved" || ticket.status == "closed"
    in
    [ if mine || finished then
        Html.text ""

      else
        Button.view [ Button.secondary, Button.id "assign-me", Button.icon Icon.users, Button.onClick AssignToMe, Button.settings model.settings ] (Copy.assignToMe l)
    , if finished then
        Button.view [ Button.secondary, Button.id "reopen", Button.onClick (SetStatus "open"), Button.settings model.settings ] (Copy.reopen l)

      else
        Button.view [ Button.primary, Button.id "solve", Button.icon Icon.shieldCheck, Button.onClick (SetStatus "solved"), Button.settings model.settings ] (Copy.solve l)
    , case model.macros of
        Remote.Loaded macros ->
            if List.isEmpty macros || ticket.status == "closed" then
                Html.text ""

            else
                Menu.view MacroMenuMsg
                    [ Menu.label (Copy.macroMenu l)
                    , Menu.items (List.map (\m -> Menu.item m.name (ApplyMacro m.id)) macros)
                    , Menu.settings model.settings
                    ]
                    model.macroMenu

        _ ->
            Html.text ""
    ]


ticketBody : Model -> Api.Detail -> List (Html Msg)
ticketBody model detail =
    let
        l =
            locale model
    in
    [ Layout.row [ Layout.gap 24, Layout.alignStart, Layout.wrap ]
        [ Layout.stack [ Layout.gap 16, Layout.grow, Layout.maxWidth 860 ]
            (Text.headingAt 2 (Copy.thread l)
                :: (if List.isEmpty detail.messages then
                        [ Text.muted (Copy.noMessages l) ]

                    else
                        List.map (messageCard model) detail.messages
                   )
                ++ [ replyForm model detail
                   , Page.TicketEdit.viewEdit model.settings model.edit |> Html.map EditMsg
                   , Page.TicketEdit.viewCsat model.settings model.edit detail.ticket |> Html.map EditMsg
                   ]
            )
        , Layout.stack [ Layout.gap 16, Layout.width 340 ] (sidebar model detail)
        ]
    ]


messageCard : Model -> Api.Message -> Html Msg
messageCard model message =
    let
        l =
            locale model

        who =
            message.authorName
                ++ (if message.authorKind == "customer" then
                        " (" ++ String.toLower (Copy.customer l) ++ ")"

                    else
                        ""
                   )
    in
    Card.view
        ([ Card.title who, Card.headingLevel 3, Card.subtitle (Fmt.dateTime model.settings message.createdAt) ]
            ++ (if message.internal then
                    [ Card.accent Theme.Warning, Card.actions [ Badge.status Theme.Warning (Copy.internalNote l) ] ]

                else
                    []
               )
        )
        [ Markdown.view [ Markdown.settings model.settings, Markdown.headingOffset 3, Markdown.idPrefix ("message-" ++ String.fromInt message.id) ] message.body ]


replyForm : Model -> Api.Detail -> Html Msg
replyForm model detail =
    let
        l =
            locale model

        closed =
            detail.ticket.status == "closed"
    in
    Card.view [ Card.title (Copy.reply l), Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 12 ]
            [ TextArea.view
                [ TextArea.id "reply-body"
                , TextArea.label (Copy.replyLabel l)
                , TextArea.hint (Copy.replyHint l)
                , TextArea.placeholder (Copy.replyPlaceholder l)
                , TextArea.value model.reply.body
                , TextArea.onInput ReplyInput
                , TextArea.onCtrlEnter SendReply
                , TextArea.minRows 4
                , TextArea.disabled closed
                , TextArea.errorMaybe (Dict.get "body" model.reply.errors)
                , TextArea.settings model.settings
                ]
            , Checkbox.view [ Checkbox.label (Copy.addNote l), Checkbox.checked model.reply.internal, Checkbox.onCheck ReplyInternal, Checkbox.id "reply-internal" ]
            , Layout.row [ Layout.gap 8 ]
                [ Button.view
                    [ Button.primary, Button.id "send-reply", Button.icon Icon.messageSquare, Button.onClick SendReply, Button.loading model.reply.pending, Button.disabled closed, Button.settings model.settings ]
                    (if model.reply.pending then
                        Copy.sending l

                     else if model.reply.internal then
                        Copy.addNote l |> String.split " (" |> List.head |> Maybe.withDefault (Copy.send l)

                     else
                        Copy.send l
                    )
                ]
            ]
        ]


sidebar : Model -> Api.Detail -> List (Html Msg)
sidebar model detail =
    let
        l =
            locale model

        ticket =
            detail.ticket

        customer =
            detail.customer
    in
    [ Card.view [ Card.title (Copy.details l), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.settings model.settings ]
            [ DescriptionList.text (Copy.queue l) ticket.queue
            , DescriptionList.maybe (Copy.filterAssignee l) ticket.assignee
            , DescriptionList.text (Copy.channel l) ticket.channel
            , DescriptionList.text (Copy.firstResponse l)
                (case ticket.firstRespondedAt of
                    Just at ->
                        Fmt.dateTime model.settings at

                    Nothing ->
                        Fmt.due model.settings ticket.firstResponseDueAt
                )
            , DescriptionList.text (Copy.resolution l) (Fmt.dateTime model.settings ticket.resolutionDueAt)
            , DescriptionList.text (Copy.createdAt l) (Fmt.dateTime model.settings ticket.createdAt)
            , DescriptionList.text (Copy.updatedAt l) (Fmt.dateTime model.settings ticket.updatedAt)
            , DescriptionList.values (Copy.tags l) (List.map (\tag -> Badge.view [ Badge.settings model.settings ] tag.name) ticket.tags)
            ]
        ]
    , Card.view [ Card.title (Copy.customer l), Card.headingLevel 2, Card.subtitle (Copy.customerTickets l customer.tickets customer.open) ]
        [ DescriptionList.view [ DescriptionList.settings model.settings ]
            [ DescriptionList.text (Locale.pick l { nb = "Navn", en = "Name" }) customer.name
            , DescriptionList.text (Copy.email l) customer.email
            , DescriptionList.text (Copy.phone l) customer.phone
            , DescriptionList.text (Copy.org l) customer.org
            ]
        ]
    , Card.view [ Card.title (Copy.related l), Card.headingLevel 2 ]
        (if List.isEmpty detail.related then
            [ Text.muted (Copy.noRelated l) ]

         else
            [ Layout.stack [ Layout.gap 8 ]
                (List.map
                    (\b ->
                        Layout.row [ Layout.gap 8, Layout.alignBaseline ]
                            [ Html.a [ Attr.href (Route.href (Ticket b.id)) ] [ Html.text ("#" ++ String.fromInt b.id ++ " " ++ b.subject) ]
                            , Badge.status (Fmt.statusTone b.status) (Copy.statusName l b.status)
                            ]
                    )
                    detail.related
                )
            ]
        )
    , Card.view [ Card.title (Copy.history l), Card.headingLevel 2 ]
        (if List.isEmpty detail.history then
            [ Text.muted "—" ]

         else
            [ Layout.stack [ Layout.gap 8 ]
                (List.map
                    (\h ->
                        Layout.stack [ Layout.gap 0 ]
                            [ Text.strong (h.actor ++ " · " ++ h.action)
                            , Text.caption
                                (Fmt.dateTime model.settings h.at
                                    ++ (if String.isEmpty h.detail then
                                            ""

                                        else
                                            " · " ++ h.detail
                                       )
                                )
                            ]
                    )
                    detail.history
                )
            ]
        )
    ]



-- Settings


settingsPage : Model -> Html Msg
settingsPage model =
    let
        l =
            locale model
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view [ PageHeader.title (Copy.settingsTitle l) ]
        , model.notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss DismissNotice, Alert.settings model.settings ] text)
            |> Maybe.withDefault (Html.text "")
        , Card.view [ Card.title (Copy.language l) ]
            [ SegmentedControl.view
                [ SegmentedControl.id "setting-language"
                , SegmentedControl.label (Copy.language l)
                , SegmentedControl.labelHidden
                , SegmentedControl.options [ SegmentedControl.option "en" "English", SegmentedControl.option "nb" "Norsk bokmål" ]
                , SegmentedControl.selected (Locale.toCode l)
                , SegmentedControl.onChange SetLanguage
                ]
            ]
        , Card.view [ Card.title (Copy.theme l) ]
            [ SegmentedControl.view
                [ SegmentedControl.id "setting-mode"
                , SegmentedControl.label (Copy.theme l)
                , SegmentedControl.labelHidden
                , SegmentedControl.options
                    [ SegmentedControl.option "system" (Copy.system l)
                    , SegmentedControl.option "light" (Copy.light l)
                    , SegmentedControl.option "dark" (Copy.dark l)
                    ]
                , SegmentedControl.selected (Theme.modeKey (Settings.mode model.settings))
                , SegmentedControl.onChange SetMode
                ]
            ]
        ]
