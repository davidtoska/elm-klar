port module Main exposing (main)

{-| Ledger: accounting and invoicing. Main owns the session, the shell and the settings; the
list and detail screens are `Pages`, which delegates to the modules under `Page`. Every request
goes through `Api`.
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
import Html.Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard exposing (Answer(..), Change(..))
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Navigation
import Page.NoAccess
import Page.NotFound
import Page.Settings
import Page.SignIn
import Pages
import Route exposing (Route)
import Task
import Time
import Ui exposing (Effect(..))
import Url exposing (Url)


{-| The preferences as the text `Settings.encodePreferences` writes (COMMON 1.14); `boot.js`
keeps it in `localStorage` under `ledger.preferences`.
-}
port savePreferences : String -> Cmd msg


{-| The print page's button: `boot.js` calls `window.print()` (COMMON 1.14, 1.19).
-}
port printPage : () -> Cmd msg



-- MODEL


{-| What can hold unsaved work: the customer form. More forms add a constructor.
-}
type Source
    = CustomerFormSource


type Auth
    = Checking
    | SignedOut
    | SignedIn Api.Session.Session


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
    , pages : Pages.Model
    , guard : LeaveGuard.Guard Source Route
    }


type Msg
    = ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | UserMenuMsg Menu.Msg
    | GotSession (Result Api.Failure Api.Session.Session)
    | GotDemoUsers (Result Api.Failure (List Demo.User))
    | SwitchDemoUser String
    | GotSwitched (Result Api.Failure Api.Session.Session)
    | SignInMsg Page.SignIn.Msg
    | SignOutClicked
    | GotSignOut (Result Api.Failure ())
    | SavedPreferences (Result Api.Failure ())
    | PagesMsg Pages.Msg
    | SettingsMsg Page.Settings.Msg
    | GotTime ( Time.Zone, Time.Posix )


main : Program Decode.Value Model Msg
main =
    Browser.application
        { init = init
        , view = view
        , update = update
        , subscriptions = subscriptions
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.map PagesMsg (Pages.subscriptions model.settings model.pages)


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
      , pages = Pages.init
      , guard = LeaveGuard.initAt "leave-dialog" key Route.parse url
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
    case msg of
        ShellMsg inner ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell
            in
            case address of
                Just url ->
                    let
                        ( guard, guardCmd, change ) =
                            LeaveGuard.onUrlChange Route.parse url model.guard

                        route =
                            Route.parse url

                        entered =
                            { model
                                | route = route
                                , query = Route.queryOf url
                                , guard = guard
                                , shell = AppShell.setPage (Navigation.entries model.settings (permissions model)) (Route.section route) shell
                            }

                        ( next, enterCmd ) =
                            enter entered
                    in
                    case change of
                        Unchanged ->
                            ( { model | shell = shell, guard = guard }, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ] )

                        _ ->
                            ( next, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd, enterCmd ] )

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

        LinkClicked (Browser.Internal url) ->
            case LeaveGuard.request (Route.parse url) model.guard of
                Proceed _ ->
                    followLink (Browser.Internal url) model

                Hold guard cmd ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        LinkClicked request ->
            followLink request model

        GuardMsg inner ->
            let
                ( guard, cmd, decision ) =
                    LeaveGuard.update inner model.guard
            in
            case decision of
                Just answer ->
                    -- "Leave": the form is given up, and the address is followed
                    ( { model | guard = guard, pages = Pages.close model.pages }
                    , Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow Route.href answer guard ]
                    )

                Nothing ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        UserMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        GotTime ( zone, now ) ->
            ( { model | settings = model.settings |> Settings.withZone zone |> Settings.withNow now }, Cmd.none )

        GotSession (Ok session) ->
            signedIn session model

        GotDemoUsers result ->
            ( { model | demoUsers = Result.withDefault [] result }, Cmd.none )

        SwitchDemoUser email ->
            ( model, Demo.switch email GotSwitched )

        GotSwitched (Ok session) ->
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

        GotSwitched (Err _) ->
            ( model, Cmd.none )

        GotSession (Err _) ->
            ( { model | auth = SignedOut }, Cmd.none )

        SignInMsg inner ->
            let
                ( form, cmd, started ) =
                    Page.SignIn.update model.seed inner model.signIn
            in
            case started of
                Just opened ->
                    signedIn opened { model | signIn = form }

                Nothing ->
                    ( { model | signIn = form }, Cmd.map SignInMsg cmd )

        SignOutClicked ->
            let
                ( key, keyed ) =
                    nextKey model
            in
            ( keyed
            , Api.requestIn (Settings.locale model.settings) { method = "DELETE", path = "/api/session", key = key, body = Nothing, decoder = Decode.succeed (), toMsg = GotSignOut }
            )

        GotSignOut _ ->
            ( signedOut model, Cmd.none )

        PagesMsg inner ->
            let
                ( pages, cmd, effect ) =
                    Pages.update model.settings inner model.pages
            in
            apply effect
                ( { model | pages = pages, guard = LeaveGuard.setDirty CustomerFormSource (Pages.isDirty pages) model.guard }
                , Cmd.map PagesMsg cmd
                )

        SettingsMsg inner ->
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
                [ remember settings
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

        SavedPreferences _ ->
            -- The preferences are already applied and kept in the browser; a failed save to the
            -- server only means the next sign-in elsewhere starts from the browser's choice.
            ( model, Cmd.none )


followLink : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
followLink request model =
    let
        ( shell, cmd ) =
            AppShell.follow request model.shell
    in
    ( { model | shell = shell }, Cmd.map ShellMsg cmd )


{-| Keep the preferences in the browser, so the sign-in page is already in the person's language.
-}
remember : Settings -> Cmd msg
remember settings =
    savePreferences (Encode.encode 0 (Settings.encodePreferences settings))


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

        PrintDocument ->
            ( model, Cmd.batch [ cmd, printPage () ] )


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
                remember settings
    in
    ( next, Cmd.batch [ cmd, kept, Demo.fetchIf session.demo GotDemoUsers ] )


{-| Back to the sign-in screen with nothing of the old session kept. The address stays, so the
person comes back to the page they were on.
-}
signedOut : Model -> Model
signedOut model =
    { model | auth = SignedOut, signIn = Page.SignIn.init, pages = Pages.init, guard = LeaveGuard.setDirty CustomerFormSource False model.guard }


{-| Start what the current page needs, when the user is signed in and may open it.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case model.auth of
        SignedIn session ->
            if Navigation.mayOpen session.permissions model.route then
                start session model

            else
                ( { model
                    | pages = Pages.close model.pages
                    , shell = AppShell.setPage (Navigation.entries model.settings session.permissions) (Route.section model.route) model.shell
                  }
                , Cmd.none
                )

        _ ->
            ( model, Cmd.none )


start : Api.Session.Session -> Model -> ( Model, Cmd Msg )
start session model =
    let
        shelled =
            { model
                | shell = AppShell.setPage (Navigation.entries model.settings session.permissions) (Route.section model.route) model.shell
                , counter = model.counter + 1
            }

        ( pages, cmd, effect ) =
            Pages.enter session.permissions (model.seed ++ "-" ++ String.fromInt model.counter) model.settings model.query model.route model.pages
    in
    apply effect ( { shelled | pages = pages }, Cmd.map PagesMsg cmd )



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
        [ Klar.stylesheetFor
            (if isPrint model.route then
                Settings.withMode Theme.Light model.settings

             else
                model.settings
            )
        , case model.auth of
            Checking ->
                Layout.container [ Layout.maxWidth 420, Layout.padding 6 ]
                    [ Text.title (Copy.appName locale)
                    , Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings model.settings ] (Shell.checkingSession locale)
                    ]

            SignedOut ->
                Html.map SignInMsg (Page.SignIn.view model.settings model.signIn)

            SignedIn session ->
                if isPrint model.route && Navigation.mayOpen session.permissions model.route then
                    -- a document to print: no navigation, light mode (COMMON 1.19)
                    Html.map PagesMsg (Pages.view (Context.fromSession model.settings model.seed session) session.permissions session.user.name model.route model.pages)

                else
                    viewShell model session
        ]
    }


isPrint : Route -> Bool
isPrint route =
    case route of
        Route.PrintInvoice _ ->
            True

        Route.PrintTrialBalance ->
            True

        Route.PrintVat _ ->
            True

        _ ->
            False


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
        , AppShell.shortcuts (Html.Attributes.map PagesMsg (Pages.listen model.settings model.pages))
        , AppShell.pageTitle (title model)
        , AppShell.contentMaxWidth 1400
        , AppShell.overlays
            (LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard
                :: List.map (Overlay.map PagesMsg) (Pages.overlays model.settings model.pages)
            )
        ]
        [ viewPage model session ]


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
            case model.route of
                Route.Settings ->
                    Html.map SettingsMsg (Page.Settings.view context)

                Route.NotFound ->
                    Page.NotFound.view context

                _ ->
                    Html.map PagesMsg (Pages.view context session.permissions session.user.name model.route model.pages)


ifMissing : String -> List String -> Maybe String
ifMissing permission held =
    if List.member permission held then
        Nothing

    else
        Just permission
