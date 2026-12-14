port module Main exposing (main)

{-| Campus: the school office system. Main owns the session, the shell, the settings and which
page is open; every screen is a module under `Page`. Every request goes through `Api`.
-}

import Api
import Api.Session exposing (DemoUser, Session)
import Browser
import Browser.Navigation as Nav
import Clock exposing (Clock)
import Context exposing (Context)
import Copy
import Copy.Shell as Shell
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
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Navigation
import Page.NoAccess
import Page.NotFound
import Page.Portal
import Page.Settings
import Page.SignIn
import Page.Start
import Page.Student
import Page.Students
import Route exposing (Route)
import Task
import Time
import Ui exposing (Effect(..))
import Url exposing (Url)


port savePreferences : String -> Cmd msg



-- MODEL


type Auth
    = Checking
    | SignedOut
    | SignedIn Session Clock


{-| The open page that is made fresh every time its route is entered.
-}
type Page
    = NoPage
    | StartPage Page.Start.Model
    | StudentPage Page.Student.Model
    | PortalPage Page.Portal.Model


type alias Model =
    { route : Route
    , settings : Settings
    , shell : AppShell.State Route
    , navKey : Nav.Key
    , auth : Auth
    , seed : String
    , counter : Int
    , query : String
    , browserNow : Time.Posix
    , demoUsers : List DemoUser
    , signIn : Page.SignIn.Model
    , userMenu : Menu.State
    , students : Page.Students.Model
    , page : Page
    }


type Msg
    = ShellMsg AppShell.Msg
    | UserMenuMsg Menu.Msg
    | GotSession (Result Api.Failure Session)
    | SessionAt Session Time.Posix
    | GotDemoUsers (Result Api.Failure (List DemoUser))
    | SignInMsg Page.SignIn.Msg
    | SignOutClicked
    | GotSignOut (Result Api.Failure ())
    | PreferencesSaved (Result Api.Failure ())
    | StartMsg Page.Start.Msg
    | StudentsMsg Page.Students.Msg
    | StudentMsg Page.Student.Msg
    | PortalMsg Page.Portal.Msg
    | SettingsMsg Page.Settings.Msg
    | Tick Time.Posix
    | GotNow Time.Posix


main : Program Decode.Value Model Msg
main =
    Browser.application
        { init = init
        , view = view
        , update = update
        , subscriptions = \_ -> Time.every 60000 Tick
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
      , browserNow = Time.millisToPosix 0
      , demoUsers = []
      , signIn = Page.SignIn.init
      , userMenu = Menu.init "user-menu"
      , students = Page.Students.init
      , page = NoPage
      }
    , Cmd.batch
        [ Api.get (Context.language flags.settings) "/api/session" Api.Session.sessionDecoder GotSession
        , Api.get (Context.language flags.settings) "/api/demo-users" Api.Session.demoUsersDecoder GotDemoUsers
        , Task.perform GotNow Time.now
        ]
    )


nextKey : Model -> ( String, Model )
nextKey model =
    ( "campus-" ++ model.seed ++ "-" ++ String.fromInt model.counter, { model | counter = model.counter + 1 } )


clockOf : Auth -> Maybe Clock
clockOf auth =
    case auth of
        SignedIn _ clock ->
            Just clock

        _ ->
            Nothing


permissions : Model -> List String
permissions model =
    case model.auth of
        SignedIn session _ ->
            session.permissions

        _ ->
            []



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

                        query =
                            Route.queryOf url
                    in
                    if route == model.route && query == model.query then
                        ( { model | shell = shell }, Cmd.map ShellMsg cmd )

                    else
                        let
                            ( next, enterCmd ) =
                                enter
                                    { model
                                        | route = route
                                        , query = query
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

        ( GotNow now, _ ) ->
            ( { model | browserNow = now }, Cmd.none )

        ( Tick now, _ ) ->
            ( { model | browserNow = now, settings = Clock.apply (clockOf model.auth) now model.settings }, Cmd.none )

        ( GotSession (Ok session), _ ) ->
            ( model, Task.perform (SessionAt session) Time.now )

        ( GotSession (Err _), _ ) ->
            ( { model | auth = SignedOut }, Cmd.none )

        ( SessionAt session now, _ ) ->
            startSession session now model

        ( GotDemoUsers (Ok users), _ ) ->
            ( { model | demoUsers = users }, Cmd.none )

        ( GotDemoUsers (Err _), _ ) ->
            ( model, Cmd.none )

        ( SignInMsg inner, _ ) ->
            let
                ( form, cmd, session ) =
                    Page.SignIn.update model.settings model.seed inner model.signIn
            in
            case session of
                Just signedIn ->
                    ( { model | signIn = form }, Task.perform (SessionAt signedIn) Time.now )

                Nothing ->
                    ( { model | signIn = form }, Cmd.map SignInMsg cmd )

        ( SignOutClicked, _ ) ->
            let
                ( key, keyed ) =
                    nextKey model
            in
            ( keyed
            , Api.request
                { language = Context.language model.settings
                , method = "DELETE"
                , path = "/api/session"
                , key = key
                , body = Just (Encode.object [])
                , decoder = Decode.succeed ()
                , toMsg = GotSignOut
                }
            )

        ( GotSignOut _, _ ) ->
            ( signedOut model, Cmd.none )

        ( PreferencesSaved _, _ ) ->
            ( model, Cmd.none )

        ( StartMsg inner, StartPage page ) ->
            withContext model (\context -> embed StartPage StartMsg (Page.Start.update context inner page) model)

        ( StudentsMsg inner, _ ) ->
            withContext model
                (\context ->
                    let
                        ( next, cmd, effect ) =
                            Page.Students.update context inner model.students
                    in
                    apply effect ( { model | students = next }, Cmd.map StudentsMsg cmd )
                )

        ( StudentMsg inner, StudentPage page ) ->
            withContext model (\context -> embed StudentPage StudentMsg (Page.Student.update context inner page) model)

        ( PortalMsg inner, PortalPage page ) ->
            withContext model (\context -> embed PortalPage PortalMsg (Page.Portal.update context inner page) model)

        ( SettingsMsg inner, _ ) ->
            let
                settings =
                    Page.Settings.update inner model.settings

                ( key, keyed ) =
                    nextKey model

                preferences =
                    Settings.encodePreferences settings
            in
            ( { keyed
                | settings = settings
                , shell = AppShell.setPage (Navigation.entries settings (permissions model)) (Route.section model.route) model.shell
              }
            , Cmd.batch
                [ savePreferences (Encode.encode 0 preferences)
                , Api.request
                    { language = Context.language settings
                    , method = "PUT"
                    , path = "/api/preferences"
                    , key = key
                    , body = Just preferences
                    , decoder = Decode.succeed ()
                    , toMsg = PreferencesSaved
                    }
                ]
            )

        _ ->
            ( model, Cmd.none )


{-| A session arrived (the first check or a sign-in): build the school clock and the settings
(the person's stored preferences win over the browser's), then open the page of the address.
-}
startSession : Session -> Time.Posix -> Model -> ( Model, Cmd Msg )
startSession session now model =
    let
        clock =
            Clock.fromSession now session

        stored =
            Decode.decodeValue (Settings.preferencesDecoder model.settings) session.preferences
                |> Result.withDefault model.settings

        settings =
            Clock.apply (Just clock) now stored

        ( entered, cmd ) =
            enter
                { model
                    | auth = SignedIn session clock
                    , settings = settings
                    , browserNow = now
                    , signIn = Page.SignIn.init
                }
    in
    ( entered
    , Cmd.batch
        [ cmd
        , if settings /= model.settings && Settings.locale settings /= Settings.locale model.settings then
            savePreferences (Encode.encode 0 (Settings.encodePreferences settings))

          else
            Cmd.none
        ]
    )


withContext : Model -> (Context -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withContext model run =
    case model.auth of
        SignedIn session _ ->
            run (Context.fromSession model.settings model.seed session)

        _ ->
            ( model, Cmd.none )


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
        , students = Page.Students.init
        , page = NoPage
    }


{-| Start what the current page needs, when the user is signed in and may open it.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case model.auth of
        SignedIn session _ ->
            let
                context =
                    Context.fromSession model.settings model.seed session

                shelled =
                    { model
                        | shell = AppShell.setPage (Navigation.entries model.settings session.permissions) (Route.section model.route) model.shell
                        , page = NoPage
                    }

                open page cmd =
                    ( { shelled | page = page }, cmd )
            in
            if model.route == Route.Start && session.guardianId /= Nothing then
                -- a guardian has no start page: the portal is the home
                enter { model | route = Route.Portal }
                    |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Nav.replaceUrl model.navKey (Route.href Route.Portal) ])

            else if not (Route.allowed session.permissions model.route) then
                ( shelled, Cmd.none )

            else
                case model.route of
                    Route.Start ->
                        Page.Start.init context |> openWith StartPage StartMsg open

                    Route.Students ->
                        let
                            ( next, cmd, effect ) =
                                Page.Students.enter context model.query model.students
                        in
                        apply effect ( { shelled | students = next }, Cmd.map StudentsMsg cmd )

                    Route.StudentDetail id ->
                        Page.Student.init context id |> openWith StudentPage StudentMsg open

                    Route.Portal ->
                        Page.Portal.init context |> openWith PortalPage PortalMsg open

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
            SignedIn _ _ ->
                Route.title locale model.route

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
                Html.map SignInMsg (Page.SignIn.view model.settings model.demoUsers model.signIn)

            SignedIn session _ ->
                viewShell model session
        ]
    }


viewShell : Model -> Session -> Html Msg
viewShell model session =
    let
        locale =
            Settings.locale model.settings

        clockText =
            case Settings.now model.settings of
                Just now ->
                    session.zoneName ++ " " ++ Settings.time model.settings now

                Nothing ->
                    session.zoneName
    in
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand
            (AppShell.brandLink
                { name = Copy.appName locale
                , href = Route.href (Route.home (session.guardianId /= Nothing))
                , logo = Just (Icon.sized Icon.Large Icon.home)
                }
            )
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (Navigation.entries model.settings session.permissions), SideNav.settings model.settings ] model.shell)
        , AppShell.actions [ Text.caption clockText ]
        , AppShell.userName session.user.name
        , AppShell.userRole (Copy.roleName locale session.role)
        , AppShell.userMenu
            (Menu.view UserMenuMsg
                [ Menu.kebab (Shell.userMenu locale)
                , Menu.alignEnd
                , Menu.settings model.settings
                , Menu.items [ Menu.item (Shell.signOut locale) SignOutClicked |> Menu.withIcon Icon.logOut ]
                ]
                model.userMenu
            )
        , AppShell.pageTitle (Route.title locale model.route)
        , AppShell.contentMaxWidth 1400
        , AppShell.overlays []
        ]
        [ viewPage model session ]


viewPage : Model -> Session -> Html Msg
viewPage model session =
    let
        context =
            Context.fromSession model.settings model.seed session
    in
    case Route.permission model.route of
        Just permission ->
            if List.member permission session.permissions then
                viewOpen model context

            else
                Page.NoAccess.view context permission

        Nothing ->
            viewOpen model context


viewOpen : Model -> Context -> Html Msg
viewOpen model context =
    case ( model.route, model.page ) of
        ( Route.Students, _ ) ->
            Html.map StudentsMsg (Page.Students.view context model.students)

        ( Route.Settings, _ ) ->
            Html.map SettingsMsg (Page.Settings.view context)

        ( Route.NotFound, _ ) ->
            Page.NotFound.view context

        ( _, StartPage page ) ->
            Html.map StartMsg (Page.Start.view context page)

        ( _, StudentPage page ) ->
            Html.map StudentMsg (Page.Student.view context page)

        ( _, PortalPage page ) ->
            Html.map PortalMsg (Page.Portal.view context page)

        _ ->
            Html.text ""
