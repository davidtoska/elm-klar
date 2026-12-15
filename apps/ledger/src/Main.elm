port module Main exposing (main)

{-| Ledger: accounting and invoicing. Main owns the session, the shell, the settings and which
page is open; every screen is a module under `Page`. Every request goes through `Api`.
-}

import Api
import Api.Session
import Browser
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Copy.Shell as Shell
import Demo
import Flags
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Navigation
import Page.Account
import Page.Accounts
import Page.Audit
import Page.Customer
import Page.Customers
import Page.Dashboard
import Page.Entry
import Page.EntryForm
import Page.Invoice
import Page.Invoices
import Page.Journal
import Page.NoAccess
import Page.NotFound
import Page.Periods
import Page.Settings
import Page.SignIn
import Route exposing (Route)
import Task
import Time
import Ui exposing (Effect(..))
import Url exposing (Url)


port saveSettings : Encode.Value -> Cmd msg



-- MODEL


type Auth
    = Checking
    | SignedOut
    | SignedIn Api.Session.Session


{-| The open detail or form page. It is made fresh every time its route is entered.
-}
type Page
    = NoPage
    | AccountPage Page.Account.Model
    | CustomerPage Page.Customer.Model
    | EntryPage Page.Entry.Model
    | EntryFormPage Page.EntryForm.Model
    | InvoicePage Page.Invoice.Model
    | DashboardPage Page.Dashboard.Model
    | PeriodsPage Page.Periods.Model
    | AuditPage Page.Audit.Model


type alias Model =
    { route : Route
    , settings : Settings
    , shell : AppShell.State Route
    , navKey : Nav.Key
    , auth : Auth
    , seed : String
    , counter : Int
    , query : String
    , signIn : Page.SignIn.Model
    , userMenu : Menu.State
    , demoUsers : List Demo.User
    , accounts : Page.Accounts.Model
    , journal : Page.Journal.Model
    , customers : Page.Customers.Model
    , invoices : Page.Invoices.Model
    , page : Page
    }


type Msg
    = ShellMsg AppShell.Msg
    | UserMenuMsg Menu.Msg
    | GotSession (Result Api.Failure Api.Session.Session)
    | GotDemoUsers (Result Api.Failure (List Demo.User))
    | SwitchDemoUser String
    | GotSwitched (Result Api.Failure Api.Session.Session)
    | SignInMsg Page.SignIn.Msg
    | SignOutClicked
    | GotSignOut (Result Api.Failure ())
    | SavedPreferences (Result Api.Failure ())
    | AccountsMsg Page.Accounts.Msg
    | JournalMsg Page.Journal.Msg
    | CustomersMsg Page.Customers.Msg
    | InvoicesMsg Page.Invoices.Msg
    | AccountMsg Page.Account.Msg
    | CustomerMsg Page.Customer.Msg
    | EntryMsg Page.Entry.Msg
    | EntryFormMsg Page.EntryForm.Msg
    | InvoiceMsg Page.Invoice.Msg
    | DashboardMsg Page.Dashboard.Msg
    | PeriodsMsg Page.Periods.Msg
    | AuditMsg Page.Audit.Msg
    | SettingsMsg Page.Settings.Msg
    | GotTime ( Time.Zone, Time.Posix )


main : Program Decode.Value Model Msg
main =
    Browser.application
        { init = init
        , view = view
        , update = update
        , subscriptions = \_ -> Sub.none
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : Decode.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init raw url key =
    let
        flags =
            Flags.decode raw

        route =
            Route.parse url
    in
    ( { route = route
      , settings = flags.settings
      , shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (Navigation.entries flags.settings []) (Route.section route)
      , navKey = key
      , auth = Checking
      , seed = flags.seed
      , counter = 0
      , query = Route.queryOf url
      , signIn = Page.SignIn.init
      , userMenu = Menu.init "user-menu"
      , demoUsers = []
      , accounts = Page.Accounts.init
      , journal = Page.Journal.init
      , customers = Page.Customers.init
      , invoices = Page.Invoices.init
      , page = NoPage
      }
    , Cmd.batch
        [ Api.request
            { method = "GET"
            , path = "/api/session"
            , key = ""
            , body = Nothing
            , decoder = Api.Session.sessionDecoder
            , toMsg = GotSession
            }
        , Task.map2 Tuple.pair Time.here Time.now |> Task.perform GotTime
        ]
    )


permissions : Model -> List String
permissions model =
    case model.auth of
        SignedIn session ->
            session.permissions

        _ ->
            []


nextKey : Model -> ( String, Model )
nextKey model =
    ( "ledger-" ++ model.seed ++ "-" ++ String.fromInt model.counter, { model | counter = model.counter + 1 } )


title : Model -> String
title model =
    Route.title (Settings.locale model.settings) model.route



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case ( msg, model.page ) of
        ( ShellMsg inner, _ ) ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell
            in
            case address of
                Just url ->
                    let
                        route =
                            Route.parse url

                        ( next, enterCmd ) =
                            enter
                                { model
                                    | route = route
                                    , query = Route.queryOf url
                                    , shell = AppShell.setPage (Navigation.entries model.settings (permissions model)) (Route.section route) shell
                                }
                    in
                    ( next, Cmd.batch [ Cmd.map ShellMsg cmd, enterCmd ] )

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

        ( UserMenuMsg inner, _ ) ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        ( GotTime ( zone, now ), _ ) ->
            ( { model | settings = model.settings |> Settings.withZone zone |> Settings.withNow now }, Cmd.none )

        ( GotSession (Ok session), _ ) ->
            signedIn session model

        ( GotDemoUsers result, _ ) ->
            ( { model | demoUsers = Result.withDefault [] result }, Cmd.none )

        ( SwitchDemoUser email, _ ) ->
            ( model, Demo.switch email GotSwitched )

        ( GotSwitched (Ok session), _ ) ->
            -- Reset as a sign-in does; the address stays when the new role may open it.
            let
                ( next, cmd ) =
                    signedIn session (signedOut model)

                home =
                    if List.member "ledger.read" session.permissions then
                        Route.Dashboard

                    else
                        Route.Customers
            in
            if Navigation.mayOpen session.permissions model.route then
                ( next, cmd )

            else
                ( next, Cmd.batch [ cmd, Nav.pushUrl model.navKey (Route.href home) ] )

        ( GotSwitched (Err _), _ ) ->
            ( model, Cmd.none )

        ( GotSession (Err _), _ ) ->
            ( { model | auth = SignedOut }, Cmd.none )

        ( SignInMsg inner, _ ) ->
            let
                ( form, cmd, started ) =
                    Page.SignIn.update model.seed inner model.signIn
            in
            case started of
                Just opened ->
                    signedIn opened { model | signIn = form }

                Nothing ->
                    ( { model | signIn = form }, Cmd.map SignInMsg cmd )

        ( SignOutClicked, _ ) ->
            let
                ( key, keyed ) =
                    nextKey model
            in
            ( keyed
            , Api.requestIn (Settings.locale model.settings) { method = "DELETE", path = "/api/session", key = key, body = Nothing, decoder = Decode.succeed (), toMsg = GotSignOut }
            )

        ( GotSignOut _, _ ) ->
            ( signedOut model, Cmd.none )

        ( AccountsMsg inner, _ ) ->
            Page.Accounts.update inner model.accounts |> listed (\next -> { model | accounts = next }) AccountsMsg

        ( JournalMsg inner, _ ) ->
            Page.Journal.update inner model.journal |> listed (\next -> { model | journal = next }) JournalMsg

        ( CustomersMsg inner, _ ) ->
            Page.Customers.update inner model.customers |> listed (\next -> { model | customers = next }) CustomersMsg

        ( InvoicesMsg inner, _ ) ->
            Page.Invoices.update inner model.invoices |> listed (\next -> { model | invoices = next }) InvoicesMsg

        ( AccountMsg inner, AccountPage page ) ->
            embed AccountPage AccountMsg (Page.Account.update model.settings inner page) model

        ( CustomerMsg inner, CustomerPage page ) ->
            embed CustomerPage CustomerMsg (Page.Customer.update model.settings inner page) model

        ( EntryMsg inner, EntryPage page ) ->
            embed EntryPage EntryMsg (Page.Entry.update model.settings inner page) model

        ( EntryFormMsg inner, EntryFormPage page ) ->
            embed EntryFormPage EntryFormMsg (Page.EntryForm.update model.settings inner page) model

        ( InvoiceMsg inner, InvoicePage page ) ->
            embed InvoicePage InvoiceMsg (Page.Invoice.update model.settings inner page) model

        ( DashboardMsg inner, DashboardPage page ) ->
            embed DashboardPage DashboardMsg (Page.Dashboard.update inner page) model

        ( PeriodsMsg inner, PeriodsPage page ) ->
            embed PeriodsPage PeriodsMsg (Page.Periods.update model.settings inner page) model

        ( AuditMsg inner, AuditPage page ) ->
            embed AuditPage AuditMsg (Page.Audit.update inner page) model

        ( SettingsMsg inner, _ ) ->
            let
                settings =
                    Page.Settings.update inner model.settings

                ( key, keyed ) =
                    nextKey model
            in
            ( { keyed
                | settings = settings
                , shell = AppShell.setPage (Navigation.entries settings (permissions model)) (Route.section model.route) model.shell
              }
            , Cmd.batch
                [ saveSettings (Settings.encodePreferences settings)
                , Api.requestIn (Settings.locale settings)
                    { method = "PUT"
                    , path = "/api/preferences"
                    , key = key
                    , body = Just (Settings.encodePreferences settings)
                    , decoder = Decode.succeed ()
                    , toMsg = SavedPreferences
                    }
                ]
            )

        ( SavedPreferences _, _ ) ->
            -- The preferences are already applied and kept in the browser; a failed save to the
            -- server only means the next sign-in elsewhere starts from the browser's choice.
            ( model, Cmd.none )

        _ ->
            ( model, Cmd.none )


{-| Put the answer of a list page in the model: its model, its command, and what it asked of Main.
-}
listed : (pageModel -> Model) -> (pageMsg -> Msg) -> ( pageModel, Cmd pageMsg, Effect ) -> ( Model, Cmd Msg )
listed set toMsg ( next, cmd, effect ) =
    apply effect ( set next, Cmd.map toMsg cmd )


{-| Put the answer of a page's `update` in the model: its model, its command, and what it asked of Main.
-}
embed : (pageModel -> Page) -> (pageMsg -> Msg) -> ( pageModel, Cmd pageMsg, Effect ) -> Model -> ( Model, Cmd Msg )
embed toPage toMsg ( next, cmd, effect ) model =
    apply effect ( { model | page = toPage next }, Cmd.map toMsg cmd )


{-| What a page asked of Main: leave the session, go to another address, or write the address
it is on (a list's query) without a new history entry.
-}
apply : Effect -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
apply effect ( model, cmd ) =
    case effect of
        NoEffect ->
            ( model, cmd )

        Unauthorized ->
            ( signedOut model, cmd )

        GoTo url ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.navKey url ] )

        ReplaceUrl url ->
            ( model, Cmd.batch [ cmd, Nav.replaceUrl model.navKey url ] )


{-| A session has started (the page loaded with a cookie, a sign-in, or a demo switch): open the page
and, in a demo, fetch the demo users for the user menu.
-}
signedIn : Api.Session.Session -> Model -> ( Model, Cmd Msg )
signedIn session model =
    let
        settings =
            session.preferences
                |> Maybe.andThen (Decode.decodeValue (Settings.preferencesDecoder model.settings) >> Result.toMaybe)
                |> Maybe.withDefault model.settings

        ( next, cmd ) =
            enter { model | auth = SignedIn session, settings = settings }

        kept =
            if session.preferences == Nothing then
                Cmd.none

            else
                saveSettings (Settings.encodePreferences settings)
    in
    ( next, Cmd.batch [ cmd, kept, Demo.fetchIf session.demo GotDemoUsers ] )


{-| Back to the sign-in screen with nothing of the old session kept. The address stays, so the
person comes back to the page they were on.
-}
signedOut : Model -> Model
signedOut model =
    { model
        | auth = SignedOut
        , signIn = Page.SignIn.init
        , accounts = Page.Accounts.init
        , journal = Page.Journal.init
        , customers = Page.Customers.init
        , invoices = Page.Invoices.init
        , page = NoPage
    }


{-| Start what the current page needs, when the user is signed in and may open it.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case model.auth of
        SignedIn session ->
            if Navigation.mayOpen session.permissions model.route then
                start model

            else
                ( { model | page = NoPage, shell = AppShell.setPage (Navigation.entries model.settings session.permissions) (Route.section model.route) model.shell }, Cmd.none )

        _ ->
            ( model, Cmd.none )


start : Model -> ( Model, Cmd Msg )
start model =
    case model.auth of
        SignedIn session ->
            let
                shelled =
                    { model
                        | shell = AppShell.setPage (Navigation.entries model.settings session.permissions) (Route.section model.route) model.shell
                        , counter = model.counter + 1
                        , page = NoPage
                    }

                seed =
                    model.seed ++ "-" ++ String.fromInt model.counter

                open page cmd =
                    ( { shelled | page = page }, cmd )
            in
            case model.route of
                Route.AccountNew ->
                    Page.Account.init seed Page.Account.New Nothing |> openWith AccountPage AccountMsg open

                Route.AccountDetail id ->
                    Page.Account.init seed Page.Account.Detail (Just id) |> openWith AccountPage AccountMsg open

                Route.AccountEdit id ->
                    Page.Account.init seed Page.Account.Edit (Just id) |> openWith AccountPage AccountMsg open

                Route.CustomerNew ->
                    Page.Customer.init seed Page.Customer.New Nothing |> openWith CustomerPage CustomerMsg open

                Route.CustomerDetail id ->
                    Page.Customer.init seed Page.Customer.Detail (Just id) |> openWith CustomerPage CustomerMsg open

                Route.CustomerEdit id ->
                    Page.Customer.init seed Page.Customer.Edit (Just id) |> openWith CustomerPage CustomerMsg open

                Route.JournalDetail id ->
                    Page.Entry.init seed model.settings id |> openWith EntryPage EntryMsg open

                Route.JournalNew ->
                    Page.EntryForm.init seed model.settings |> openWith EntryFormPage EntryFormMsg open

                Route.InvoiceDetail id ->
                    Page.Invoice.init seed model.settings id |> openWith InvoicePage InvoiceMsg open

                Route.Periods ->
                    Page.Periods.init seed |> openWith PeriodsPage PeriodsMsg open

                Route.Dashboard ->
                    Page.Dashboard.init |> openWith DashboardPage DashboardMsg open

                Route.Audit ->
                    Page.Audit.init |> openWith AuditPage AuditMsg open

                Route.Accounts ->
                    Page.Accounts.enter model.query model.accounts |> listed (\next -> { shelled | accounts = next }) AccountsMsg

                Route.Journal ->
                    Page.Journal.enter model.query model.journal |> listed (\next -> { shelled | journal = next }) JournalMsg

                Route.Customers ->
                    Page.Customers.enter model.query model.customers |> listed (\next -> { shelled | customers = next }) CustomersMsg

                Route.Invoices ->
                    Page.Invoices.enter model.query model.invoices |> listed (\next -> { shelled | invoices = next }) InvoicesMsg

                Route.Settings ->
                    ( shelled, Cmd.none )

                Route.NotFound ->
                    ( shelled, Cmd.none )

        _ ->
            ( model, Cmd.none )


openWith : (pageModel -> Page) -> (pageMsg -> Msg) -> (Page -> Cmd Msg -> ( Model, Cmd Msg )) -> ( pageModel, Cmd pageMsg ) -> ( Model, Cmd Msg )
openWith toPage toMsg open ( page, cmd ) =
    open (toPage page) (Cmd.map toMsg cmd)



-- VIEW


view : Model -> Browser.Document Msg
view model =
    let
        locale =
            Settings.locale model.settings
    in
    { title =
        (case model.auth of
            SignedIn _ ->
                title model

            _ ->
                Shell.signIn locale
        )
            ++ " - "
            ++ Copy.appName locale
    , body =
        [ Klar.stylesheetFor model.settings
        , case model.auth of
            Checking ->
                Layout.container [ Layout.maxWidth 420, Layout.padding 6 ]
                    [ Text.title (Copy.appName locale)
                    , Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings model.settings ] (Shell.checkingSession locale)
                    ]

            SignedOut ->
                Html.map SignInMsg (Page.SignIn.view model.settings model.signIn)

            SignedIn session ->
                viewShell model session
        ]
    }


viewShell : Model -> Api.Session.Session -> Html Msg
viewShell model session =
    let
        locale =
            Settings.locale model.settings
    in
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand
            (AppShell.brandLink
                { name = Copy.appName locale
                , href = Route.href Route.Dashboard
                , logo = Just (Icon.sized Icon.Large Icon.layers)
                }
            )
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (Navigation.entries model.settings session.permissions), SideNav.settings model.settings ] model.shell)
        , AppShell.userName session.user.name
        , AppShell.userRole (Copy.roleName locale session.user.role)
        , AppShell.userMenu
            (Menu.view UserMenuMsg
                [ Menu.kebab (Copy.settings locale)
                , Menu.alignEnd
                , Menu.settings model.settings
                , Menu.items (Demo.menuItem locale SwitchDemoUser session.user.email model.demoUsers ++ [ Menu.item (Shell.signOut locale) SignOutClicked |> Menu.withIcon Icon.logOut ])
                ]
                model.userMenu
            )
        , AppShell.pageTitle (title model)
        , AppShell.contentMaxWidth 1400
        , AppShell.overlays (pageOverlays model)
        ]
        [ viewPage model session ]


pageOverlays : Model -> List (Overlay.Overlay Msg)
pageOverlays model =
    case model.page of
        PeriodsPage page ->
            List.map (Overlay.map PeriodsMsg) (Page.Periods.overlays model.settings page)

        _ ->
            []


viewPage : Model -> Api.Session.Session -> Html Msg
viewPage model session =
    let
        context : Context
        context =
            Context.fromSession model.settings model.seed session
    in
    case Navigation.requires model.route |> Maybe.andThen (\permission -> ifMissing permission session.permissions) of
        Just needed ->
            Page.NoAccess.view context needed

        Nothing ->
            viewOpen model session context


ifMissing : String -> List String -> Maybe String
ifMissing permission held =
    if List.member permission held then
        Nothing

    else
        Just permission


viewOpen : Model -> Api.Session.Session -> Context -> Html Msg
viewOpen model session context =
    let
        allowed =
            session.permissions
    in
    case ( model.route, model.page ) of
        ( Route.Accounts, _ ) ->
            Html.map AccountsMsg (Page.Accounts.view context model.accounts)

        ( Route.Journal, _ ) ->
            Html.map JournalMsg (Page.Journal.view context model.journal)

        ( Route.Customers, _ ) ->
            Html.map CustomersMsg (Page.Customers.view context model.customers)

        ( Route.Invoices, _ ) ->
            Html.map InvoicesMsg (Page.Invoices.view context model.invoices)

        ( Route.Settings, _ ) ->
            Html.map SettingsMsg (Page.Settings.view context)

        ( Route.NotFound, _ ) ->
            Page.NotFound.view context

        ( Route.Audit, AuditPage page ) ->
            Html.map AuditMsg (Page.Audit.view model.settings page)

        ( _, AccountPage page ) ->
            Html.map AccountMsg (Page.Account.view model.settings allowed page)

        ( _, CustomerPage page ) ->
            Html.map CustomerMsg (Page.Customer.view model.settings allowed page)

        ( _, EntryPage page ) ->
            Html.map EntryMsg (Page.Entry.view model.settings allowed page)

        ( _, EntryFormPage page ) ->
            Html.map EntryFormMsg (Page.EntryForm.view model.settings page)

        ( _, PeriodsPage page ) ->
            Html.map PeriodsMsg (Page.Periods.view model.settings allowed session.user.name page)

        ( _, DashboardPage page ) ->
            Html.map DashboardMsg (Page.Dashboard.view model.settings page)

        ( _, InvoicePage page ) ->
            Html.map InvoiceMsg (Page.Invoice.view model.settings allowed page)

        _ ->
            Html.text ""
