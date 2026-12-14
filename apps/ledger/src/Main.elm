port module Main exposing (main)

{-| Ledger: accounting and invoicing. Main owns the session, the shell, the settings and which
page is open; every screen is a module under `Page`. Every request goes through `Api`.
-}

import Api
import Browser
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Copy.Shell as Shell
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale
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
    | SignedIn Api.Session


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
    , accounts : Page.Accounts.Model
    , journal : Page.Journal.Model
    , customers : Page.Customers.Model
    , invoices : Page.Invoices.Model
    , page : Page
    }


type alias Flags =
    { seed : String, language : String, preferences : Decode.Value }


type Msg
    = ShellMsg AppShell.Msg
    | UserMenuMsg Menu.Msg
    | GotSession (Result Api.Failure Api.Session)
    | SignInMsg Page.SignIn.Msg
    | SignOutClicked
    | GotSignOut (Result Api.Failure ())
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


flagsDecoder : Decode.Decoder Flags
flagsDecoder =
    Decode.map3 Flags
        (Decode.oneOf [ Decode.field "seed" Decode.string, Decode.succeed "seed" ])
        (Decode.oneOf [ Decode.field "language" Decode.string, Decode.succeed "en" ])
        (Decode.oneOf [ Decode.field "preferences" Decode.value, Decode.succeed (Encode.object []) ])


init : Decode.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init raw url key =
    let
        flags =
            Decode.decodeValue flagsDecoder raw
                |> Result.withDefault { seed = "seed", language = "en", preferences = Encode.object [] }

        fallback =
            Settings.default
                |> Settings.withLocale (Locale.fromCode flags.language |> Maybe.withDefault Locale.en)

        settings =
            Decode.decodeValue (Settings.preferencesDecoder fallback) flags.preferences
                |> Result.withDefault fallback

        route =
            Route.parse url
    in
    ( { route = route
      , settings = settings
      , shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (Navigation.entries settings []) (Route.section route)
      , navKey = key
      , auth = Checking
      , seed = flags.seed
      , counter = 0
      , query = Route.queryOf url
      , signIn = Page.SignIn.init
      , userMenu = Menu.init "user-menu"
      , accounts = Page.Accounts.init
      , journal = Page.Journal.init
      , customers = Page.Customers.init
      , invoices = Page.Invoices.init
      , page = NoPage
      }
    , Cmd.batch
        [ Api.request
            { method = "GET"
            , path = "/api/me"
            , key = ""
            , body = Nothing
            , decoder = Api.sessionDecoder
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
    case msg of
        ShellMsg inner ->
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

        UserMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        GotTime ( zone, now ) ->
            ( { model | settings = model.settings |> Settings.withZone zone |> Settings.withNow now }, Cmd.none )

        GotSession (Ok session) ->
            enter { model | auth = SignedIn session }

        GotSession (Err _) ->
            ( { model | auth = SignedOut }, Cmd.none )

        SignInMsg inner ->
            let
                ( form, cmd, session ) =
                    Page.SignIn.update model.seed inner model.signIn
            in
            case session of
                Just signedIn ->
                    enter { model | auth = SignedIn signedIn, signIn = form }

                Nothing ->
                    ( { model | signIn = form }, Cmd.map SignInMsg cmd )

        SignOutClicked ->
            let
                ( key, keyed ) =
                    nextKey model
            in
            ( keyed
            , Api.request { method = "DELETE", path = "/api/session", key = key, body = Nothing, decoder = Decode.succeed (), toMsg = GotSignOut }
            )

        GotSignOut _ ->
            ( signedOut model, Cmd.none )

        AccountsMsg inner ->
            let
                ( next, cmd, effect ) =
                    Page.Accounts.update inner model.accounts
            in
            apply effect ( { model | accounts = next }, Cmd.map AccountsMsg cmd )

        JournalMsg inner ->
            let
                ( next, cmd, effect ) =
                    Page.Journal.update inner model.journal
            in
            apply effect ( { model | journal = next }, Cmd.map JournalMsg cmd )

        CustomersMsg inner ->
            let
                ( next, cmd, effect ) =
                    Page.Customers.update inner model.customers
            in
            apply effect ( { model | customers = next }, Cmd.map CustomersMsg cmd )

        InvoicesMsg inner ->
            let
                ( next, cmd, effect ) =
                    Page.Invoices.update inner model.invoices
            in
            apply effect ( { model | invoices = next }, Cmd.map InvoicesMsg cmd )

        AccountMsg inner ->
            case model.page of
                AccountPage page ->
                    embed AccountPage AccountMsg (Page.Account.update model.settings inner page) model

                _ ->
                    ( model, Cmd.none )

        CustomerMsg inner ->
            case model.page of
                CustomerPage page ->
                    embed CustomerPage CustomerMsg (Page.Customer.update model.settings inner page) model

                _ ->
                    ( model, Cmd.none )

        EntryMsg inner ->
            case model.page of
                EntryPage page ->
                    embed EntryPage EntryMsg (Page.Entry.update model.settings inner page) model

                _ ->
                    ( model, Cmd.none )

        EntryFormMsg inner ->
            case model.page of
                EntryFormPage page ->
                    embed EntryFormPage EntryFormMsg (Page.EntryForm.update model.settings inner page) model

                _ ->
                    ( model, Cmd.none )

        InvoiceMsg inner ->
            case model.page of
                InvoicePage page ->
                    embed InvoicePage InvoiceMsg (Page.Invoice.update model.settings inner page) model

                _ ->
                    ( model, Cmd.none )

        DashboardMsg inner ->
            case model.page of
                DashboardPage page ->
                    embed DashboardPage DashboardMsg (Page.Dashboard.update inner page) model

                _ ->
                    ( model, Cmd.none )

        PeriodsMsg inner ->
            case model.page of
                PeriodsPage page ->
                    embed PeriodsPage PeriodsMsg (Page.Periods.update inner page) model

                _ ->
                    ( model, Cmd.none )

        AuditMsg inner ->
            case model.page of
                AuditPage page ->
                    embed AuditPage AuditMsg (Page.Audit.update inner page) model

                _ ->
                    ( model, Cmd.none )

        SettingsMsg inner ->
            let
                settings =
                    Page.Settings.update inner model.settings
            in
            ( { model
                | settings = settings
                , shell = AppShell.setPage (Navigation.entries settings (permissions model)) (Route.section model.route) model.shell
              }
            , saveSettings (Settings.encodePreferences settings)
            )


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


{-| Start what the current page needs, when the user is signed in.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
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
                    if List.member "audit" session.permissions then
                        Page.Audit.init |> openWith AuditPage AuditMsg open

                    else
                        ( shelled, Cmd.none )

                Route.Accounts ->
                    let
                        ( next, cmd, effect ) =
                            Page.Accounts.enter model.query model.accounts
                    in
                    apply effect ( { shelled | accounts = next }, Cmd.map AccountsMsg cmd )

                Route.Journal ->
                    let
                        ( next, cmd, effect ) =
                            Page.Journal.enter model.query model.journal
                    in
                    apply effect ( { shelled | journal = next }, Cmd.map JournalMsg cmd )

                Route.Customers ->
                    let
                        ( next, cmd, effect ) =
                            Page.Customers.enter model.query model.customers
                    in
                    apply effect ( { shelled | customers = next }, Cmd.map CustomersMsg cmd )

                Route.Invoices ->
                    let
                        ( next, cmd, effect ) =
                            Page.Invoices.enter model.query model.invoices
                    in
                    apply effect ( { shelled | invoices = next }, Cmd.map InvoicesMsg cmd )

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


viewShell : Model -> Api.Session -> Html Msg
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
                , Menu.items [ Menu.item (Shell.signOut locale) SignOutClicked |> Menu.withIcon Icon.logOut ]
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


viewPage : Model -> Api.Session -> Html Msg
viewPage model session =
    let
        context : Context
        context =
            Context.fromSession model.settings model.seed session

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

        ( Route.Audit, _ ) ->
            Page.NoAccess.view context "audit"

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
