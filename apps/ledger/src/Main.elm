port module Main exposing (main)

{-| Ledger: accounting and invoicing. Main owns the session, the shell, the settings and which
page is open; every screen is a module under `Page`. Every request goes through `Api`.
-}

import Api
import Browser
import Browser.Navigation as Nav
import Copy exposing (Key(..))
import Dict
import Html exposing (Html)
import Html.Events
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Account
import Page.Audit
import Page.Customer
import Page.Dashboard
import Page.Entry
import Page.EntryForm
import Page.Invoice
import Page.Lists
import Page.Periods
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


type alias SignInForm =
    { email : String
    , password : PasswordInput.State
    , submitting : Bool
    , failure : Maybe Api.Failure
    }


{-| The open page. A detail or form page is made fresh every time its route is entered.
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
    , signIn : SignInForm
    , userMenu : Menu.State
    , lists : Page.Lists.Model
    , page : Page
    }


type alias Flags =
    { seed : String, language : String, preferences : Decode.Value }


type Msg
    = ShellMsg AppShell.Msg
    | UserMenuMsg Menu.Msg
    | GotSession (Result Api.Failure Api.Session)
    | EmailChanged String
    | PasswordMsg PasswordInput.Msg
    | SubmitSignIn
    | PickDemoUser String
    | GotSignIn (Result Api.Failure Api.Session)
    | SignOutClicked
    | GotSignOut (Result Api.Failure ())
    | ListsMsg Page.Lists.Msg
    | AccountMsg Page.Account.Msg
    | CustomerMsg Page.Customer.Msg
    | EntryMsg Page.Entry.Msg
    | EntryFormMsg Page.EntryForm.Msg
    | InvoiceMsg Page.Invoice.Msg
    | DashboardMsg Page.Dashboard.Msg
    | PeriodsMsg Page.Periods.Msg
    | AuditMsg Page.Audit.Msg
    | GotTime ( Time.Zone, Time.Posix )
    | LanguageChosen String
    | ModeChosen Theme.Mode
    | NoOp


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


flagsDecoder : Decoder Flags
flagsDecoder =
    Decode.map3 Flags
        (Decode.oneOf [ Decode.field "seed" Decode.string, Decode.succeed "seed" ])
        (Decode.oneOf [ Decode.field "language" Decode.string, Decode.succeed "en" ])
        (Decode.oneOf [ Decode.field "preferences" Decode.value, Decode.succeed (Encode.object []) ])


type alias Decoder a =
    Decode.Decoder a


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
            Route.fromUrl url
    in
    ( { route = route
      , settings = settings
      , shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (navigation settings True) (Route.section route)
      , navKey = key
      , auth = Checking
      , seed = flags.seed
      , counter = 0
      , query = Route.queryOf url
      , signIn = freshSignIn
      , userMenu = Menu.init "user-menu"
      , lists = Page.Lists.init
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


freshSignIn : SignInForm
freshSignIn =
    { email = "", password = PasswordInput.init "sign-in-password", submitting = False, failure = Nothing }


t : Model -> Key -> String
t model key =
    Ui.t model.settings key


{-| One Idempotency-Key per change: the page's seed and a counter.
-}
nextKey : Model -> ( String, Model )
nextKey model =
    ( "ledger-" ++ model.seed ++ "-" ++ String.fromInt model.counter, { model | counter = model.counter + 1 } )


permissions : Model -> List String
permissions model =
    case model.auth of
        SignedIn session ->
            session.permissions

        _ ->
            []



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        ShellMsg inner ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell
            in
            case address of
                Just url ->
                    let
                        route =
                            Route.fromUrl url

                        entered =
                            { model | route = route, query = Route.queryOf url, shell = AppShell.setPage (navigation model.settings (canAudit model)) (Route.section route) shell }

                        ( next, enterCmd ) =
                            enter entered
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

        EmailChanged email ->
            ( { model | signIn = updateSignIn (\form -> { form | email = email }) model.signIn }, Cmd.none )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.signIn.password
            in
            ( { model | signIn = updateSignIn (\form -> { form | password = password }) model.signIn }, Cmd.map PasswordMsg cmd )

        PickDemoUser email ->
            ( { model | signIn = updateSignIn (\form -> { form | email = email }) model.signIn }, Klar.focus "sign-in-password" NoOp )

        SubmitSignIn ->
            if model.signIn.submitting then
                ( model, Cmd.none )

            else
                let
                    ( key, keyed ) =
                        nextKey model
                in
                ( { keyed | signIn = updateSignIn (\form -> { form | submitting = True, failure = Nothing }) keyed.signIn }
                , Api.request
                    { method = "POST"
                    , path = "/api/session"
                    , key = key
                    , body =
                        Just
                            (Encode.object
                                [ ( "email", Encode.string model.signIn.email )
                                , ( "password", Encode.string (PasswordInput.value model.signIn.password) )
                                ]
                            )
                    , decoder = Api.sessionDecoder
                    , toMsg = GotSignIn
                    }
                )

        GotSignIn (Ok session) ->
            enter { model | auth = SignedIn session, signIn = freshSignIn }

        GotSignIn (Err failure) ->
            ( { model
                | signIn =
                    updateSignIn
                        (\form -> { form | submitting = False, failure = Just failure, password = PasswordInput.clear form.password })
                        model.signIn
              }
            , Klar.focus "sign-in-password" NoOp
            )

        SignOutClicked ->
            let
                ( key, keyed ) =
                    nextKey model
            in
            ( keyed
            , Api.request
                { method = "DELETE"
                , path = "/api/session"
                , key = key
                , body = Nothing
                , decoder = Decode.succeed ()
                , toMsg = GotSignOut
                }
            )

        GotSignOut _ ->
            ( signedOut model, Cmd.none )

        ListsMsg inner ->
            let
                ( lists, cmd, effect ) =
                    Page.Lists.update inner model.lists
            in
            apply effect ( { model | lists = lists }, Cmd.map ListsMsg cmd )

        AccountMsg inner ->
            case model.page of
                AccountPage page ->
                    let
                        ( next, cmd, effect ) =
                            Page.Account.update model.settings inner page
                    in
                    apply effect ( { model | page = AccountPage next }, Cmd.map AccountMsg cmd )

                _ ->
                    ( model, Cmd.none )

        CustomerMsg inner ->
            case model.page of
                CustomerPage page ->
                    let
                        ( next, cmd, effect ) =
                            Page.Customer.update model.settings inner page
                    in
                    apply effect ( { model | page = CustomerPage next }, Cmd.map CustomerMsg cmd )

                _ ->
                    ( model, Cmd.none )

        EntryMsg inner ->
            case model.page of
                EntryPage page ->
                    let
                        ( next, cmd, effect ) =
                            Page.Entry.update model.settings inner page
                    in
                    apply effect ( { model | page = EntryPage next }, Cmd.map EntryMsg cmd )

                _ ->
                    ( model, Cmd.none )

        EntryFormMsg inner ->
            case model.page of
                EntryFormPage page ->
                    let
                        ( next, cmd, effect ) =
                            Page.EntryForm.update model.settings inner page
                    in
                    apply effect ( { model | page = EntryFormPage next }, Cmd.map EntryFormMsg cmd )

                _ ->
                    ( model, Cmd.none )

        InvoiceMsg inner ->
            case model.page of
                InvoicePage page ->
                    let
                        ( next, cmd, effect ) =
                            Page.Invoice.update model.settings inner page
                    in
                    apply effect ( { model | page = InvoicePage next }, Cmd.map InvoiceMsg cmd )

                _ ->
                    ( model, Cmd.none )

        DashboardMsg inner ->
            case model.page of
                DashboardPage page ->
                    let
                        ( next, cmd, effect ) =
                            Page.Dashboard.update inner page
                    in
                    apply effect ( { model | page = DashboardPage next }, Cmd.map DashboardMsg cmd )

                _ ->
                    ( model, Cmd.none )

        PeriodsMsg inner ->
            case model.page of
                PeriodsPage page ->
                    let
                        ( next, cmd, effect ) =
                            Page.Periods.update inner page
                    in
                    apply effect ( { model | page = PeriodsPage next }, Cmd.map PeriodsMsg cmd )

                _ ->
                    ( model, Cmd.none )

        AuditMsg inner ->
            case model.page of
                AuditPage page ->
                    let
                        ( next, cmd, effect ) =
                            Page.Audit.update inner page
                    in
                    apply effect ( { model | page = AuditPage next }, Cmd.map AuditMsg cmd )

                _ ->
                    ( model, Cmd.none )

        LanguageChosen code ->
            let
                settings =
                    Settings.withLocale (Locale.fromCode code |> Maybe.withDefault Locale.en) model.settings
            in
            ( { model | settings = settings, shell = AppShell.setPage (navigation settings (canAudit model)) (Route.section model.route) model.shell }
            , saveSettings (Settings.encodePreferences settings)
            )

        ModeChosen mode ->
            let
                settings =
                    Settings.withMode mode model.settings
            in
            ( { model | settings = settings }, saveSettings (Settings.encodePreferences settings) )


{-| What a page asked of the application: leave the session, or go to another address.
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


updateSignIn : (SignInForm -> SignInForm) -> SignInForm -> SignInForm
updateSignIn change form =
    change form


{-| Back to the sign-in screen with nothing of the old session kept.
-}
signedOut : Model -> Model
signedOut model =
    { model
        | auth = SignedOut
        , signIn = freshSignIn
        , lists = Page.Lists.init
        , page = NoPage
    }


canAudit : Model -> Bool
canAudit model =
    List.member "audit" (permissions model)


{-| Start what the current page needs, when the user is signed in.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case model.auth of
        SignedIn _ ->
            let
                shelled =
                    { model
                        | shell = AppShell.setPage (navigation model.settings (canAudit model)) (Route.section model.route) model.shell
                        , counter = model.counter + 1
                    }

                seed =
                    model.seed ++ "-" ++ String.fromInt model.counter

                open page cmd =
                    ( { shelled | page = page }, cmd )

                ( lists, listCmd ) =
                    Page.Lists.enter model.route model.query shelled.lists

                listed =
                    { shelled | lists = lists, page = NoPage }
            in
            case model.route of
                Route.AccountNew ->
                    let
                        ( page, cmd ) =
                            Page.Account.init seed Page.Account.New Nothing
                    in
                    open (AccountPage page) (Cmd.map AccountMsg cmd)

                Route.AccountDetail id ->
                    let
                        ( page, cmd ) =
                            Page.Account.init seed Page.Account.Detail (Just id)
                    in
                    open (AccountPage page) (Cmd.map AccountMsg cmd)

                Route.AccountEdit id ->
                    let
                        ( page, cmd ) =
                            Page.Account.init seed Page.Account.Edit (Just id)
                    in
                    open (AccountPage page) (Cmd.map AccountMsg cmd)

                Route.CustomerNew ->
                    let
                        ( page, cmd ) =
                            Page.Customer.init seed Page.Customer.New Nothing
                    in
                    open (CustomerPage page) (Cmd.map CustomerMsg cmd)

                Route.CustomerDetail id ->
                    let
                        ( page, cmd ) =
                            Page.Customer.init seed Page.Customer.Detail (Just id)
                    in
                    open (CustomerPage page) (Cmd.map CustomerMsg cmd)

                Route.CustomerEdit id ->
                    let
                        ( page, cmd ) =
                            Page.Customer.init seed Page.Customer.Edit (Just id)
                    in
                    open (CustomerPage page) (Cmd.map CustomerMsg cmd)

                Route.JournalDetail id ->
                    let
                        ( page, cmd ) =
                            Page.Entry.init seed model.settings id
                    in
                    open (EntryPage page) (Cmd.map EntryMsg cmd)

                Route.JournalNew ->
                    let
                        ( page, cmd ) =
                            Page.EntryForm.init seed model.settings
                    in
                    open (EntryFormPage page) (Cmd.map EntryFormMsg cmd)

                Route.Audit ->
                    if canAudit model then
                        let
                            ( page, cmd ) =
                                Page.Audit.init
                        in
                        open (AuditPage page) (Cmd.map AuditMsg cmd)

                    else
                        open NoPage Cmd.none

                Route.Periods ->
                    let
                        ( page, cmd ) =
                            Page.Periods.init seed
                    in
                    open (PeriodsPage page) (Cmd.map PeriodsMsg cmd)

                Route.Dashboard ->
                    let
                        ( page, cmd ) =
                            Page.Dashboard.init
                    in
                    open (DashboardPage page) (Cmd.map DashboardMsg cmd)

                Route.InvoiceDetail id ->
                    let
                        ( page, cmd ) =
                            Page.Invoice.init seed model.settings id
                    in
                    open (InvoicePage page) (Cmd.map InvoiceMsg cmd)

                _ ->
                    ( listed, Cmd.map ListsMsg listCmd )

        _ ->
            ( model, Cmd.none )



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title = pageName model model.route ++ " - " ++ t model AppName
    , body =
        [ Klar.stylesheetFor model.settings
        , case model.auth of
            Checking ->
                viewChecking model

            SignedOut ->
                viewSignIn model

            SignedIn session ->
                viewShell model session
        ]
    }


viewChecking : Model -> Html Msg
viewChecking model =
    Layout.container [ Layout.maxWidth 420, Layout.padding 6 ]
        [ Text.title (t model AppName)
        , Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings model.settings ] (t model CheckingSession)
        ]


demoUsers : List ( String, Key )
demoUsers =
    [ ( "anna.accountant@ledger.example", RoleAccountant )
    , ( "kari.controller@ledger.example", RoleController )
    , ( "vera.viewer@ledger.example", RoleViewer )
    ]


viewSignIn : Model -> Html Msg
viewSignIn model =
    let
        form =
            model.signIn

        passwordError =
            form.failure |> Maybe.andThen (Api.fieldMessage "password")

        emailError =
            form.failure |> Maybe.andThen (Api.fieldMessage "email")
    in
    Layout.container [ Layout.maxWidth 460, Layout.padding 6 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Text.title (t model AppName)
            , Card.view [ Card.title (t model SignInTitle), Card.id "sign-in" ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ Text.secondary (t model SignInIntro)
                    , case form.failure of
                        Just failure ->
                            if Dict.isEmpty failure.fields then
                                Alert.view [ Alert.tone Theme.Danger, Alert.title (t model SignInFailed), Alert.settings model.settings ] (failureText failure)

                            else
                                Html.text ""

                        Nothing ->
                            Html.text ""
                    , Html.form [ Html.Events.onSubmit SubmitSignIn ]
                        [ Layout.stack [ Layout.gap 3 ]
                            [ TextInput.view
                                [ TextInput.id "sign-in-email"
                                , TextInput.label (t model Email)
                                , TextInput.email
                                , TextInput.autocomplete "username"
                                , TextInput.autofocus
                                , TextInput.required
                                , TextInput.value form.email
                                , TextInput.onInput EmailChanged
                                , TextInput.errorMaybe emailError
                                , TextInput.settings model.settings
                                ]
                            , PasswordInput.view PasswordMsg
                                [ PasswordInput.label (t model Password)
                                , PasswordInput.currentPassword
                                , PasswordInput.required
                                , PasswordInput.errorMaybe passwordError
                                , PasswordInput.onEnter SubmitSignIn
                                , PasswordInput.settings model.settings
                                ]
                                form.password
                            , Button.view
                                [ Button.primary
                                , Button.submit
                                , Button.loading form.submitting
                                , Button.id "sign-in-submit"
                                , Button.settings model.settings
                                ]
                                (if form.submitting then
                                    t model SigningIn

                                 else
                                    t model SignIn
                                )
                            ]
                        ]
                    ]
                ]
            , Card.view [ Card.title (t model DemoUsersTitle), Card.headingLevel 2 ]
                [ Layout.stack [ Layout.gap 2 ]
                    [ Text.caption (t model DemoUsersHint)
                    , Layout.row [ Layout.gap 2, Layout.wrap ]
                        (List.map
                            (\( email, role ) ->
                                Button.view
                                    [ Button.secondary
                                    , Button.small
                                    , Button.onClick (PickDemoUser email)
                                    , Button.settings model.settings
                                    ]
                                    (t model role)
                            )
                            demoUsers
                        )
                    ]
                ]
            ]
        ]


failureText : Api.Failure -> String
failureText failure =
    if String.isEmpty failure.message then
        failure.code

    else
        failure.message


viewShell : Model -> Api.Session -> Html Msg
viewShell model session =
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand
            (AppShell.brandLink
                { name = t model AppName
                , href = Route.href Route.Dashboard
                , logo = Just (Icon.sized Icon.Large Icon.layers)
                }
            )
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model.settings (List.member "audit" session.permissions)), SideNav.settings model.settings ] model.shell)
        , AppShell.userName session.user.name
        , AppShell.userRole (roleName model session.user.role)
        , AppShell.userMenu
            (Menu.view UserMenuMsg
                [ Menu.kebab (t model PageSettings)
                , Menu.alignEnd
                , Menu.settings model.settings
                , Menu.items
                    [ Menu.item (t model SignOut) SignOutClicked
                        |> Menu.withIcon Icon.logOut
                    ]
                ]
                model.userMenu
            )
        , AppShell.pageTitle (pageName model model.route)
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


roleName : Model -> String -> String
roleName model role =
    case role of
        "accountant" ->
            t model RoleAccountant

        "controller" ->
            t model RoleController

        _ ->
            t model RoleViewer


pageName : Model -> Route -> String
pageName model route =
    t model
        (case route of
            Route.Dashboard ->
                PageDashboard

            Route.Accounts ->
                PageAccounts

            Route.AccountNew ->
                NewAccount

            Route.AccountDetail _ ->
                PageAccount

            Route.AccountEdit _ ->
                EditAccount

            Route.Journal ->
                PageJournal

            Route.JournalNew ->
                NewEntry

            Route.JournalDetail _ ->
                PageEntry

            Route.Customers ->
                PageCustomers

            Route.CustomerNew ->
                NewCustomer

            Route.CustomerDetail _ ->
                PageCustomer

            Route.CustomerEdit _ ->
                EditCustomer

            Route.Invoices ->
                PageInvoices

            Route.InvoiceDetail _ ->
                PageInvoice

            Route.Reconciliation ->
                PageReconciliation

            Route.Periods ->
                PagePeriods

            Route.Reports ->
                PageReports

            Route.Audit ->
                PageAudit

            Route.Settings ->
                PageSettings

            Route.NotFound ->
                PageNotFound
        )


navigation : Settings -> Bool -> List (SideNav.Entry Route msg)
navigation settings audit =
    let
        say key =
            Ui.t settings key

        item route key icon =
            SideNav.item Route.ids { key = route, label = say key, href = Route.href route }
                |> SideNav.withIcon icon
    in
    [ SideNav.section (say NavOverview)
        [ item Route.Dashboard PageDashboard Icon.barChart ]
    , SideNav.section (say NavAccounting)
        [ item Route.Accounts PageAccounts Icon.listTree
        , item Route.Journal PageJournal Icon.fileText
        , item Route.Reconciliation PageReconciliation Icon.clipboardCheck
        , item Route.Periods PagePeriods Icon.calendar
        , item Route.Reports PageReports Icon.receipt
        ]
    , SideNav.section (say NavSales)
        [ item Route.Customers PageCustomers Icon.users
        , item Route.Invoices PageInvoices Icon.receipt
        ]
    , SideNav.section (say NavSystem)
        ((if audit then
            [ item Route.Audit PageAudit Icon.shield ]

          else
            []
         )
            ++ [ item Route.Settings PageSettings Icon.settings ]
        )
    ]


viewPage : Model -> Api.Session -> Html Msg
viewPage model session =
    let
        allowed =
            session.permissions
    in
    case ( model.route, model.page ) of
        ( Route.Accounts, _ ) ->
            Html.map ListsMsg (Page.Lists.viewAccounts model.settings allowed model.lists)

        ( Route.Journal, _ ) ->
            Html.map ListsMsg (Page.Lists.viewJournal model.settings allowed model.lists)

        ( Route.Customers, _ ) ->
            Html.map ListsMsg (Page.Lists.viewCustomers model.settings allowed model.lists)

        ( Route.Invoices, _ ) ->
            Html.map ListsMsg (Page.Lists.viewInvoices model.settings model.lists)

        ( _, AccountPage page ) ->
            Html.map AccountMsg (Page.Account.view model.settings allowed page)

        ( _, CustomerPage page ) ->
            Html.map CustomerMsg (Page.Customer.view model.settings allowed page)

        ( _, EntryPage page ) ->
            Html.map EntryMsg (Page.Entry.view model.settings allowed page)

        ( _, EntryFormPage page ) ->
            Html.map EntryFormMsg (Page.EntryForm.view model.settings page)

        ( _, AuditPage page ) ->
            Html.map AuditMsg (Page.Audit.view model.settings page)

        ( Route.Audit, _ ) ->
            viewPlaceholder model (t model PageAudit) (t model AuditDenied)

        ( _, PeriodsPage page ) ->
            Html.map PeriodsMsg (Page.Periods.view model.settings allowed session.user.name page)

        ( _, DashboardPage page ) ->
            Html.map DashboardMsg (Page.Dashboard.view model.settings page)

        ( _, InvoicePage page ) ->
            Html.map InvoiceMsg (Page.Invoice.view model.settings allowed page)

        ( Route.Settings, _ ) ->
            viewSettings model session

        ( Route.NotFound, _ ) ->
            viewPlaceholder model (t model PageNotFound) (t model PageNotFound)

        _ ->
            viewPlaceholder model (pageName model model.route) (t model NextSliceText)


header : String -> String -> Html Msg
header title subtitle =
    PageHeader.view [ PageHeader.title title, PageHeader.subtitle subtitle ]


viewPlaceholder : Model -> String -> String -> Html Msg
viewPlaceholder model title text =
    Layout.stack [ Layout.gap 4 ]
        [ header title ""
        , EmptyState.view
            [ EmptyState.icon Icon.clock
            , EmptyState.title (t model NextSliceTitle)
            , EmptyState.description text
            , EmptyState.settings model.settings
            ]
        ]


viewSettings : Model -> Api.Session -> Html Msg
viewSettings model session =
    Layout.stack [ Layout.gap 4 ]
        [ header (t model PageSettings) ""
        , Card.view [ Card.title (t model SettingsLanguage), Card.headingLevel 2 ]
            [ SegmentedControl.view
                [ SegmentedControl.label (t model SettingsLanguage)
                , SegmentedControl.labelHidden
                , SegmentedControl.id "settings-language"
                , SegmentedControl.options
                    [ SegmentedControl.option "en" (t model LanguageEnglish)
                    , SegmentedControl.option "nb" (t model LanguageNorwegian)
                    ]
                , SegmentedControl.selected (Locale.toCode (Settings.locale model.settings))
                , SegmentedControl.onChange LanguageChosen
                ]
            ]
        , Card.view [ Card.title (t model SettingsAppearance), Card.headingLevel 2 ]
            [ SegmentedControl.view
                [ SegmentedControl.label (t model SettingsAppearance)
                , SegmentedControl.labelHidden
                , SegmentedControl.id "settings-mode"
                , SegmentedControl.options
                    [ SegmentedControl.option Theme.Light (t model ModeLight)
                    , SegmentedControl.option Theme.Dark (t model ModeDark)
                    , SegmentedControl.option Theme.System (t model ModeSystem)
                    ]
                , SegmentedControl.selected (Settings.mode model.settings)
                , SegmentedControl.onChange ModeChosen
                ]
            ]
        , Card.view [ Card.title (t model SettingsAbout), Card.headingLevel 2 ]
            [ Layout.stack [ Layout.gap 1 ]
                [ Text.paragraph (t model SignedInAs ++ ": " ++ session.user.name ++ " (" ++ session.user.email ++ ")")
                , Text.paragraph (t model YourRole ++ ": " ++ roleName model session.user.role)
                , Text.paragraph (t model YourPermissions ++ ": " ++ String.join ", " session.permissions)
                ]
            ]
        ]
