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
import Frame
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
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Ledger.Chrome as Chrome exposing (Auth(..))
import Navigation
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
    , frame : Frame.Model
    , resume : Maybe Int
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
    | FrameMsg Frame.Msg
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
    Sub.batch
        [ Sub.map PagesMsg (Pages.subscriptions model.settings model.pages)
        , Shortcut.subscription (Frame.KeysMsg >> FrameMsg) (keyList model) model.frame.keys
        ]


{-| Every key the open screen listens to: the frame's and the page's. Nobody signed in, none.
-}
keyList : Model -> List (Shortcut.Shortcut Msg)
keyList model =
    case model.auth of
        SignedIn session ->
            Frame.shortcuts FrameMsg model.settings model.route session.permissions
                ++ Pages.shortcuts PagesMsg model.settings session.permissions model.pages

        _ ->
            []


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
      , frame = Frame.init
      , resume = Nothing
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

                ( frame, frameCmd ) =
                    Frame.syncLive (Pages.liveUnread pages) model.frame
            in
            apply effect
                ( { model | pages = pages, frame = frame, guard = LeaveGuard.setDirty CustomerFormSource (Pages.isDirty pages) model.guard }
                , Cmd.batch [ Cmd.map PagesMsg cmd, Cmd.map FrameMsg frameCmd ]
                )

        FrameMsg (Frame.KeysMsg inner) ->
            let
                ( keys, fired ) =
                    Shortcut.update (keyList model) inner model.frame.keys

                next =
                    { model | frame = Frame.withKeys keys model.frame }
            in
            case fired of
                Just action ->
                    update action next

                Nothing ->
                    ( next, Cmd.none )

        FrameMsg inner ->
            let
                ( frame, cmd, out ) =
                    Frame.update model.settings model.seed inner model.frame
            in
            frameOut out ( { model | frame = frame }, Cmd.map FrameMsg cmd )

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


{-| What the frame asked of the application: an address, the other language or mode, the pause of
the polling, or the end of the session.
-}
frameOut : Frame.Out -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
frameOut out ( model, cmd ) =
    let
        also message =
            update message model |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])
    in
    case out of
        Frame.Stay ->
            ( model, cmd )

        Frame.Go url ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.navKey url ] )

        Frame.Language code ->
            also (SettingsMsg (Page.Settings.LanguageChosen code))

        Frame.Mode mode ->
            also (SettingsMsg (Page.Settings.ModeChosen mode))

        Frame.PauseLive paused ->
            also (PagesMsg (Pages.pauseLive paused))

        Frame.EndSession ->
            ( sessionEnded model, cmd )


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
            ( sessionEnded model, cmd )

        GoTo url ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.navKey url ] )

        ReplaceUrl url ->
            ( model, Cmd.batch [ cmd, Nav.replaceUrl model.navKey url ] )

        PrintDocument ->
            ( model, Cmd.batch [ cmd, printPage () ] )

        Renamed name ->
            ( { model | auth = renamed name model.auth }, cmd )


{-| The signed-in person has a new name: the header shows it at once.
-}
renamed : String -> Auth -> Auth
renamed name auth =
    case auth of
        SignedIn session ->
            let
                user =
                    session.user
            in
            SignedIn { session | user = { user | name = name } }

        _ ->
            auth


{-| A session has started (the page loaded with a cookie, a sign-in, or a demo switch): open the page
and, in a demo, fetch the demo users for the user menu.
-}
signedIn : Api.Session.Session -> Model -> ( Model, Cmd Msg )
signedIn session model =
    if model.resume == Just session.user.id then
        -- the same person after a session that ended: the page and its draft stay as they were (C13)
        ( { model | auth = SignedIn session, resume = Nothing, signIn = Page.SignIn.init }, Cmd.none )

    else
        signedInFresh session model


signedInFresh : Api.Session.Session -> Model -> ( Model, Cmd Msg )
signedInFresh session model =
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
    { model | auth = SignedOut, signIn = Page.SignIn.init, pages = Pages.init, frame = Frame.init, resume = Nothing, guard = LeaveGuard.setDirty CustomerFormSource False model.guard }


{-| The server ended the session while the person worked: the sign-in page says so, and the open
page and its draft are kept for the same person (C13).
-}
sessionEnded : Model -> Model
sessionEnded model =
    case model.auth of
        SignedIn session ->
            { model | auth = SignedOut, signIn = Page.SignIn.expired, resume = Just session.user.id }

        _ ->
            signedOut model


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

        ( frame, frameCmd ) =
            Frame.enter model.route model.frame
    in
    apply effect ( { shelled | pages = pages, frame = frame }, Cmd.batch [ Cmd.map PagesMsg cmd, Cmd.map FrameMsg frameCmd ] )



-- VIEW


view : Model -> Browser.Document Msg
view model =
    Chrome.view
        { shell = ShellMsg
        , userMenu = UserMenuMsg
        , signIn = SignInMsg
        , pages = PagesMsg
        , frame = FrameMsg
        , settings = { settings = SettingsMsg, pages = PagesMsg, frame = FrameMsg }
        , switchDemoUser = SwitchDemoUser
        , signOut = SignOutClicked
        }
        { auth = model.auth
        , settings = model.settings
        , seed = model.seed
        , route = model.route
        , shell = model.shell
        , userMenu = model.userMenu
        , demoUsers = model.demoUsers
        , signIn = model.signIn
        , pages = model.pages
        , frame = model.frame
        , keys = keyList model
        , leave = LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard
        }
