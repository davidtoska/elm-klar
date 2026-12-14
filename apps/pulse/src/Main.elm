module Main exposing (main)

{-| Pulse, slice S2: the shell (AppShell with a side menu and path routes), sign-in with
the demo users, settings kept on the server, and the overview, metrics, log explorer and
incident screens. Each screen with state of its own is a module under `Page`.
-}

import Api exposing (DemoUser, Failure, User)
import Browser
import Browser.Navigation as Nav
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Overlay
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Incident as IncidentPage
import Page.Incidents as Incidents
import Page.Logs as Logs
import Page.Metrics as Metrics
import Page.Overview as Overview
import Route exposing (Route)
import Session exposing (Context, tr)
import Url exposing (Url)



-- MODEL


type Page
    = Blank
    | OverviewPage Overview.Model
    | MetricsPage Metrics.Model
    | LogsPage Logs.Model
    | IncidentsPage Incidents.Model
    | IncidentPage IncidentPage.Model


type alias Model =
    { key : Nav.Key
    , seed : String
    , counter : Int
    , route : Route
    , page : Page
    , shell : AppShell.State String
    , settings : Settings
    , session : Remote User
    , email : String
    , password : PasswordInput.State
    , signInFailure : Maybe Failure
    , demoUsers : Remote (List DemoUser)
    , saveFailure : Maybe Failure
    }


type Msg
    = ShellMsg AppShell.Msg
    | GotSession (Result Failure Api.SessionInfo)
    | GotDemoUsers (Result Failure (List DemoUser))
    | EmailChanged String
    | PickDemoUser String
    | PasswordMsg PasswordInput.Msg
    | SubmitSignIn
    | SignedIn (Result Failure Api.SessionInfo)
    | RequestSignOut
    | SignedOut (Result Failure ())
    | SetLocale Locale.Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density
    | SavedPreferences (Result Failure ())
    | Focused
    | OverviewMsg Overview.Msg
    | MetricsMsg Metrics.Msg
    | LogsMsg Logs.Msg
    | IncidentsMsg Incidents.Msg
    | IncidentMsg IncidentPage.Msg


main : Program String Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


baseSettings : Settings
baseSettings =
    Settings.default |> Settings.withTheme Theme.indigo


init : String -> Url -> Nav.Key -> ( Model, Cmd Msg )
init seed url key =
    ( { key = key
      , seed = seed
      , counter = 0
      , route = Route.fromUrl url
      , page = Blank
      , shell = AppShell.init { id = "pulse-shell", key = key, url = url }
      , settings = baseSettings
      , session = Remote.Loading
      , email = ""
      , password = PasswordInput.init "sign-in-password"
      , signInFailure = Nothing
      , demoUsers = Remote.Loading
      , saveFailure = Nothing
      }
    , Cmd.batch
        [ Api.get "/session" Api.sessionDecoder GotSession
        , Api.get "/demo-users" Api.demoUsersDecoder GotDemoUsers
        ]
    )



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
                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

                Just url ->
                    let
                        route =
                            Route.fromUrl url

                        ( entered, load ) =
                            enter { model | route = route, shell = AppShell.setPage (navigation model) (Route.key route) shell }
                    in
                    ( entered, Cmd.batch [ Cmd.map ShellMsg cmd, load ] )

        GotSession (Ok info) ->
            signedIn info model

        GotSession (Err _) ->
            ( { model | session = Remote.NotAsked }, Cmd.none )

        GotDemoUsers result ->
            ( { model | demoUsers = Remote.settle model.demoUsers (Result.mapError Api.failureProblem result) }, Cmd.none )

        EmailChanged email ->
            ( { model | email = email }, Cmd.none )

        PickDemoUser email ->
            ( { model | email = email }, Klar.focus "sign-in-password" Focused )

        Focused ->
            ( model, Cmd.none )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd )

        SubmitSignIn ->
            ( { model | session = Remote.Loading, signInFailure = Nothing }
            , Api.send "POST"
                "/session"
                (nextKey model)
                (Just (E.object [ ( "email", E.string model.email ), ( "password", E.string (PasswordInput.value model.password) ) ]))
                Api.sessionDecoder
                SignedIn
            )

        SignedIn (Ok info) ->
            signedIn info { model | password = PasswordInput.clear model.password, counter = model.counter + 1 }

        SignedIn (Err failure) ->
            ( { model | session = Remote.NotAsked, signInFailure = Just failure, counter = model.counter + 1 }, Cmd.none )

        RequestSignOut ->
            ( model, Api.send "DELETE" "/session" (nextKey model) Nothing (D.succeed ()) SignedOut )

        SignedOut _ ->
            ( { model | session = Remote.NotAsked, page = Blank, signInFailure = Nothing, counter = model.counter + 1 }, Cmd.none )

        SetLocale locale ->
            remember { model | settings = Settings.withLocale locale model.settings }

        SetMode mode ->
            remember { model | settings = Settings.withMode mode model.settings }

        SetDensity density ->
            remember { model | settings = Settings.withDensity density model.settings }

        SavedPreferences (Ok _) ->
            ( { model | saveFailure = Nothing }, Cmd.none )

        SavedPreferences (Err failure) ->
            ( expire (Just failure) { model | saveFailure = Just failure }, Cmd.none )

        OverviewMsg inner ->
            case model.page of
                OverviewPage page ->
                    step OverviewPage OverviewMsg (Overview.failure inner) (Overview.update inner page) model

                _ ->
                    ( model, Cmd.none )

        MetricsMsg inner ->
            case model.page of
                MetricsPage page ->
                    step MetricsPage MetricsMsg (Metrics.failure inner) (Metrics.update inner page) model

                _ ->
                    ( model, Cmd.none )

        LogsMsg inner ->
            case model.page of
                LogsPage page ->
                    step LogsPage LogsMsg (Logs.failure inner) (Logs.update inner page) model

                _ ->
                    ( model, Cmd.none )

        IncidentsMsg inner ->
            case model.page of
                IncidentsPage page ->
                    step IncidentsPage IncidentsMsg (Incidents.failure inner) (Incidents.update model.key inner page) model

                _ ->
                    ( model, Cmd.none )

        IncidentMsg inner ->
            case model.page of
                IncidentPage page ->
                    step IncidentPage IncidentMsg (IncidentPage.failure inner) (IncidentPage.update inner page) model

                _ ->
                    ( model, Cmd.none )


nextKey : Model -> String
nextKey model =
    model.seed ++ "-" ++ String.fromInt model.counter


{-| Every change of the settings is written to the server in the shape of
`Settings.encodePreferences`, with a new Idempotency-Key.
-}
remember : Model -> ( Model, Cmd Msg )
remember model =
    ( { model | counter = model.counter + 1 }
    , Api.send "PUT" "/preferences" (nextKey model) (Just (Settings.encodePreferences model.settings)) (D.succeed ()) SavedPreferences
    )


step : (a -> Page) -> (b -> Msg) -> Maybe Failure -> ( a, Cmd b ) -> Model -> ( Model, Cmd Msg )
step wrap toMsg failure ( inner, cmd ) model =
    ( expire failure { model | page = wrap inner }, Cmd.map toMsg cmd )


{-| A 401 from any request ends the session in the client too.
-}
expire : Maybe Failure -> Model -> Model
expire failure model =
    case failure of
        Just f ->
            if f.status == 401 then
                { model | session = Remote.NotAsked, page = Blank, signInFailure = Just f }

            else
                model

        Nothing ->
            model


signedIn : Api.SessionInfo -> Model -> ( Model, Cmd Msg )
signedIn info model =
    let
        settings =
            D.decodeValue (Settings.preferencesDecoder model.settings) info.preferences
                |> Result.withDefault model.settings

        next =
            { model | session = Remote.Loaded info.user, signInFailure = Nothing, settings = settings }
    in
    enter { next | shell = AppShell.setPage (navigation next) (Route.key next.route) next.shell }


{-| Load what the current route shows. Every entry starts fresh.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case model.session of
        Remote.Loaded _ ->
            let
                open wrap toMsg ( page, cmd ) =
                    ( { model | page = wrap page }, Cmd.map toMsg cmd )
            in
            case model.route of
                Route.Overview ->
                    open OverviewPage OverviewMsg Overview.init

                Route.Metrics ->
                    open MetricsPage MetricsMsg Metrics.init

                Route.Logs ->
                    open LogsPage LogsMsg Logs.init

                Route.Incidents ->
                    open IncidentsPage IncidentsMsg Incidents.init

                Route.IncidentShow id ->
                    open IncidentPage IncidentMsg (IncidentPage.init id)

                Route.Settings ->
                    ( { model | page = Blank }, Cmd.none )

                Route.NotFound ->
                    ( { model | page = Blank }, Cmd.none )

        _ ->
            ( model, Cmd.none )



-- NAVIGATION


navigation : Model -> List (SideNav.Entry String Msg)
navigation model =
    let
        t =
            tr model.settings

        item route label icon =
            SideNav.item Ids.string { key = Route.key route, label = label, href = Route.toPath route }
                |> SideNav.withIcon icon
    in
    [ SideNav.section (t "Operations" "Drift")
        [ item Route.Overview (t "Overview" "Oversikt") Icon.home
        , item Route.Metrics (t "Metrics" "Målinger") Icon.barChart
        , item Route.Logs (t "Logs" "Logger") Icon.terminal
        , item Route.Incidents (t "Incidents" "Hendelser") Icon.bell
        ]
    , SideNav.section (t "Account" "Konto") [ item Route.Settings (t "Settings" "Innstillinger") Icon.settings ]
    ]



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title = pageName model ++ " · Pulse"
    , body =
        [ Klar.stylesheetFor model.settings
        , case model.session of
            Remote.Loaded user ->
                frame model { settings = model.settings, user = user }

            _ ->
                signInView model
        ]
    }


pageName : Model -> String
pageName model =
    let
        t =
            tr model.settings
    in
    case model.route of
        Route.Overview ->
            t "Overview" "Oversikt"

        Route.Metrics ->
            t "Metrics" "Målinger"

        Route.Logs ->
            t "Logs" "Logger"

        Route.Incidents ->
            t "Incidents" "Hendelser"

        Route.IncidentShow _ ->
            t "Incident" "Hendelse"

        Route.Settings ->
            t "Settings" "Innstillinger"

        Route.NotFound ->
            t "Not found" "Finnes ikke"


frame : Model -> Context -> Html Msg
frame model ctx =
    let
        t =
            tr model.settings
    in
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand (AppShell.brandLink { name = "Pulse", href = Route.toPath Route.Overview, logo = Just (Icon.sized Icon.Large Icon.activity) })
        , AppShell.userName ctx.user.name
        , AppShell.userRole (Session.roleName model.settings ctx.user.role)
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model), SideNav.settings model.settings ] model.shell)
        , AppShell.pageTitle (pageName model)
        , AppShell.banner (Text.caption (t "Demo data: a fictional platform team." "Demodata: et oppdiktet plattformteam."))
        , AppShell.contentMaxWidth 1600
        , AppShell.actions
            [ Button.view [ Button.ghost, Button.small, Button.icon Icon.logOut, Button.onClick RequestSignOut, Button.settings model.settings ] (t "Sign out" "Logg ut") ]
        , AppShell.overlays
            (case model.page of
                LogsPage page ->
                    List.map (Klar.Overlay.map LogsMsg) (Logs.overlays ctx page)

                _ ->
                    []
            )
        ]
        [ pageView model ctx ]


pageView : Model -> Context -> Html Msg
pageView model ctx =
    case ( model.route, model.page ) of
        ( Route.Overview, OverviewPage page ) ->
            Html.map OverviewMsg (Overview.view ctx page)

        ( Route.Metrics, MetricsPage page ) ->
            Html.map MetricsMsg (Metrics.view ctx page)

        ( Route.Logs, LogsPage page ) ->
            Html.map LogsMsg (Logs.view ctx page)

        ( Route.Incidents, IncidentsPage page ) ->
            Html.map IncidentsMsg (Incidents.view ctx page)

        ( Route.IncidentShow _, IncidentPage page ) ->
            Html.map IncidentMsg (IncidentPage.view ctx page)

        ( Route.Settings, _ ) ->
            settingsView model

        _ ->
            Layout.stack [ Layout.gap 4 ]
                [ PageHeader.view [ PageHeader.title (pageName model) ]
                , EmptyState.view
                    [ EmptyState.title (tr model.settings "This page does not exist" "Denne siden finnes ikke")
                    , EmptyState.description (tr model.settings "Pick a page in the menu." "Velg en side i menyen.")
                    , EmptyState.settings model.settings
                    ]
                ]


settingsView : Model -> Html Msg
settingsView model =
    let
        t =
            tr model.settings

        locale =
            Settings.locale model.settings

        choice label pressed msg =
            Button.view [ Button.secondary, Button.pressed pressed, Button.onClick msg, Button.settings model.settings ] label
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (t "Settings" "Innstillinger"), PageHeader.subtitle (t "Kept with your account." "Lagres på kontoen din.") ]
        , case model.saveFailure of
            Just failure ->
                Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.settings model.settings ]
                    (t "The settings could not be saved: " "Innstillingene ble ikke lagret: " ++ failure.message)

            Nothing ->
                Html.text ""
        , Card.view [ Card.title (t "Language" "Språk"), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice "English" (locale == Locale.en) (SetLocale Locale.en)
                , choice "Norsk" (locale == Locale.nb) (SetLocale Locale.nb)
                ]
            ]
        , Card.view [ Card.title (t "Light or dark" "Lyst eller mørkt"), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (t "Light" "Lyst") (Settings.mode model.settings == Theme.Light) (SetMode Theme.Light)
                , choice (t "Dark" "Mørkt") (Settings.mode model.settings == Theme.Dark) (SetMode Theme.Dark)
                , choice (t "As the system" "Som systemet") (Settings.mode model.settings == Theme.System) (SetMode Theme.System)
                ]
            ]
        , Card.view [ Card.title (t "Density" "Tetthet"), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (t "Compact" "Kompakt") (Settings.density model.settings == Theme.Compact) (SetDensity Theme.Compact)
                , choice (t "Normal" "Normal") (Settings.density model.settings == Theme.Normal) (SetDensity Theme.Normal)
                , choice (t "Comfortable" "Luftig") (Settings.density model.settings == Theme.Comfortable) (SetDensity Theme.Comfortable)
                ]
            ]
        ]


signInView : Model -> Html Msg
signInView model =
    let
        t =
            tr model.settings

        problem field =
            model.signInFailure |> Maybe.andThen (\failure -> Dict.get field failure.fields)

        general =
            model.signInFailure
                |> Maybe.andThen
                    (\failure ->
                        if not (Dict.isEmpty failure.fields) then
                            Nothing

                        else if failure.code == "invalid_credentials" then
                            Just (t "The email or password is not right." "E-post eller passord er feil.")

                        else if failure.status == 401 then
                            Just (t "Your session has ended. Sign in again." "Økten er avsluttet. Logg inn igjen.")

                        else if failure.status == 429 then
                            Just (t "Too many failed attempts. Wait a minute and try again." "For mange mislykkede forsøk. Vent et minutt og prøv igjen.")

                        else
                            Just failure.message
                    )
    in
    Settings.scope model.settings
        [ Layout.container [ Layout.maxWidth 720, Layout.padding 10 ]
            [ Layout.stack [ Layout.gap 6 ]
                [ Layout.row [ Layout.gap 3, Layout.alignCenter ] [ Icon.sized Icon.Huge Icon.activity, Text.title "Pulse" ]
                , Text.lead (t "Sign in to the operations console." "Logg inn i driftskonsollet.")
                , Card.view [ Card.title (t "Sign in" "Logg inn") ]
                    [ Layout.stack [ Layout.gap 4 ]
                        [ case general of
                            Just message ->
                                Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings model.settings ] message

                            Nothing ->
                                Html.text ""
                        , TextInput.view
                            [ TextInput.id "sign-in-email"
                            , TextInput.label (t "Email" "E-post")
                            , TextInput.email
                            , TextInput.autocomplete "username"
                            , TextInput.value model.email
                            , TextInput.onInput EmailChanged
                            , TextInput.errorMaybe (problem "email")
                            , TextInput.settings model.settings
                            ]
                        , PasswordInput.view PasswordMsg
                            [ PasswordInput.label (t "Password" "Passord")
                            , PasswordInput.currentPassword
                            , PasswordInput.onEnter SubmitSignIn
                            , PasswordInput.errorMaybe (problem "password")
                            , PasswordInput.settings model.settings
                            ]
                            model.password
                        , Button.view [ Button.primary, Button.id "sign-in", Button.onClick SubmitSignIn, Button.loading (Remote.isLoading model.session), Button.settings model.settings ] (t "Sign in" "Logg inn")
                        ]
                    ]
                , Card.view [ Card.title (t "Demo users" "Demobrukere"), Card.subtitle (t "Pick one; the passwords are in the README." "Velg en; passordene står i README."), Card.headingLevel 2 ]
                    (RemoteView.view [ RemoteView.id "demo-users", RemoteView.settings model.settings ]
                        model.demoUsers
                        (\users ->
                            [ Layout.row [ Layout.gap 2, Layout.wrap ]
                                (List.map
                                    (\demo ->
                                        Button.view [ Button.secondary, Button.small, Button.onClick (PickDemoUser demo.email), Button.settings model.settings ]
                                            (demo.name ++ " · " ++ Session.roleName model.settings demo.role)
                                    )
                                    users
                                )
                            ]
                        )
                    )
                ]
            ]
        ]
