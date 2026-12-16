port module Main exposing (main)

{-| Console: the admin console of Fjordbase AS. Main owns the session (`Checking`, `SignedOut`
or `SignedIn`), the shell, the settings, the toasts and which route is open; the pages live
behind `Pages`. Every request goes through `Api`.
-}

import Api
import Api.Session exposing (DemoUser, Session)
import Banner
import Browser
import Browser.Events
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy
import Copy.Invitations as InvitationTexts
import Copy.Support as SupportTexts
import Flags
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard exposing (Change(..))
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Live
import Navigation
import Page.AcceptInvitation
import Page.SignIn
import Pages
import Preferences
import Route exposing (Route)
import Task
import Time
import Url exposing (Url)


port savePreferences : Encode.Value -> Cmd msg



-- MODEL


type Auth
    = Checking
    | SignedOut
    | SignedIn Session


type alias Model =
    { route : Route
    , origin : String
    , query : String
    , settings : Settings
    , shell : AppShell.State Route
    , navKey : Nav.Key
    , auth : Auth
    , seed : String
    , counter : Int
    , zoneKey : String
    , browserZone : Time.Zone
    , demoUsers : List DemoUser
    , signIn : Page.SignIn.Model
    , accept : Page.AcceptInvitation.Model
    , userMenu : Menu.State
    , toasts : Toast.State Msg
    , pages : Pages.Model
    , guard : LeaveGuard.Guard () Route
    , live : Live.State
    }


type Msg
    = ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | UserMenuMsg Menu.Msg
    | ToastMsg Toast.Msg
    | GotSession (Result Api.Failure Session)
    | SignInMsg Page.SignIn.Msg
    | AcceptMsg Page.AcceptInvitation.Msg
    | SignOutClicked
    | GotSignOut (Result Api.Failure ())
    | PagesMsg Pages.Msg
    | GotTime ( Time.Zone, Time.Posix )
    | GotDemoUsers (Result Api.Failure (List DemoUser))
    | SwitchTo String
    | GotSwitch (Result Api.Failure Session)
    | PreferenceSaved (Result Api.Failure ())
    | StopViewing
    | GotStop (Result Api.Failure Int)
    | Reloaded Route (Result Api.Failure Session)
    | Tick Time.Posix
    | LiveToggled
    | VisibilityChanged Browser.Events.Visibility
    | PollTick Time.Posix
    | GotChanges (Result Api.Failure Live.Answer)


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


{-| While a staff member views as a member the clock ticks, so the banner's minutes left count down
and the end of the session is noticed.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ case session model |> Maybe.andThen .impersonation of
            Just _ ->
                Time.every (toFloat Banner.tickMs) Tick

            Nothing ->
                Sub.none
        , Browser.Events.onVisibilityChange VisibilityChanged
        , case session model of
            Just signedIn ->
                if Live.isRunning model.live then
                    Time.every (toFloat signedIn.pollMs) PollTick

                else
                    Sub.none

            Nothing ->
                Sub.none
        ]


init : Decode.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init raw url key =
    let
        flags =
            Flags.decode raw

        route =
            Route.parse url
    in
    ( { route = route
      , origin = originOf url
      , query = Route.queryOf url
      , settings = flags.settings
      , shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (Navigation.entries flags.settings Nothing) route
      , navKey = key
      , auth = Checking
      , seed = flags.seed
      , counter = 0
      , zoneKey = "browser"
      , browserZone = Time.utc
      , demoUsers = []
      , signIn = Page.SignIn.init False
      , accept = Page.AcceptInvitation.init (tokenOf route)
      , userMenu = Menu.init "user-menu"
      , toasts = Toast.init "toasts"
      , pages = Pages.init
      , guard = LeaveGuard.initAt "leave-dialog" key Route.parse url
      , live = Live.init
      }
    , Cmd.batch
        [ Api.request
            { locale = Settings.locale flags.settings
            , method = "GET"
            , path = "/api/session"
            , key = ""
            , body = Nothing
            , decoder = Api.Session.sessionDecoder
            , toMsg = GotSession
            }
        , Task.map2 Tuple.pair Time.here Time.now |> Task.perform GotTime
        , loadAccept flags.settings route
        ]
    )


{-| The token of an invitation address, or nothing.
-}
tokenOf : Route -> String
tokenOf route =
    case route of
        Route.Invite token ->
            token

        _ ->
            ""


{-| The accept page asks what its token is as soon as the address names one.
-}
loadAccept : Settings -> Route -> Cmd Msg
loadAccept settings route =
    case route of
        Route.Invite token ->
            Cmd.map AcceptMsg (Page.AcceptInvitation.load settings token)

        _ ->
            Cmd.none


originOf : Url -> String
originOf url =
    Url.toString { url | path = "", query = Nothing, fragment = Nothing }


session : Model -> Maybe Session
session model =
    case model.auth of
        SignedIn signedIn ->
            Just signedIn

        _ ->
            Nothing


contextOf : Model -> Session -> Context
contextOf model signedIn =
    Context.fromSession model.settings model.origin model.seed model.zoneKey signedIn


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
                    -- The shell reports the address, the guard says whether to open it (a Back
                    -- press with unsaved work is held and asks first).
                    let
                        ( guard, guardCmd, change ) =
                            LeaveGuard.onUrlChange Route.parse url model.guard

                        cmds =
                            Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ]
                    in
                    if change == Unchanged then
                        ( { model | shell = shell, guard = guard }, cmds )

                    else
                        enter { model | route = Route.parse url, query = Route.queryOf url, shell = shell, guard = guard }
                            |> Tuple.mapSecond (\enterCmd -> Cmd.batch [ cmds, enterCmd ])

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

        LinkClicked (Browser.Internal url) ->
            case LeaveGuard.request (Route.parse url) model.guard of
                LeaveGuard.Proceed _ ->
                    follow (Browser.Internal url) model

                LeaveGuard.Hold guard cmd ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        LinkClicked request ->
            follow request model

        GuardMsg inner ->
            let
                ( guard, cmd, decision ) =
                    LeaveGuard.update inner model.guard
            in
            case decision of
                Just answer ->
                    -- "Leave": the draft is given up, the edit page starts from the server next time.
                    ( { model | guard = guard, pages = Pages.discard model.pages }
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

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )

        GotTime ( zone, now ) ->
            ( { model
                | browserZone = zone
                , settings = model.settings |> Settings.withZone (Preferences.zoneOf model.zoneKey zone) |> Settings.withNow now
              }
            , Cmd.none
            )

        GotDemoUsers (Ok users) ->
            ( { model | demoUsers = users }, Cmd.none )

        GotDemoUsers (Err _) ->
            ( model, Cmd.none )

        SwitchTo email ->
            ( { model | counter = model.counter + 1 }
            , Api.request
                { locale = Settings.locale model.settings
                , method = "POST"
                , path = "/api/session/switch"
                , key = "console-" ++ model.seed ++ "-switch-" ++ String.fromInt model.counter
                , body = Just (Encode.object [ ( "email", Encode.string email ) ])
                , decoder = Api.Session.sessionDecoder
                , toMsg = GotSwitch
                }
            )

        GotSwitch (Ok signedIn) ->
            -- Every page model is dropped: nothing of the earlier person may stay on screen.
            let
                ( next, cmd ) =
                    signedInAs signedIn { model | pages = Pages.init, guard = LeaveGuard.setDirty () False model.guard, route = Route.Home, query = "" }
            in
            ( next, Cmd.batch [ cmd, Nav.pushUrl model.navKey (Route.href Route.Home) ] )

        GotSwitch (Err _) ->
            ( model, Cmd.none )

        PreferenceSaved _ ->
            ( model, Cmd.none )

        StopViewing ->
            ( { model | counter = model.counter + 1 }
            , Banner.stop (Settings.locale model.settings) ("console-" ++ model.seed ++ "-stop-" ++ String.fromInt model.counter) GotStop
            )

        GotStop (Ok tenantId) ->
            ( model, reload model (Route.Tenant tenantId) )

        GotStop (Err failure) ->
            if failure.status == 401 then
                signedOut True model

            else
                apply (Notify Theme.Danger (SupportTexts.stopFailed (Settings.locale model.settings))) ( model, Cmd.none )

        Reloaded route (Ok signedIn) ->
            -- start or stop of a view as a member: every page model is dropped
            let
                ( next, cmd ) =
                    signedInAs signedIn { model | pages = Pages.init, guard = LeaveGuard.setDirty () False model.guard, route = route, query = "" }
            in
            ( next, Cmd.batch [ cmd, Nav.pushUrl model.navKey (Route.href route) ] )

        Reloaded _ (Err _) ->
            signedOut False model

        Tick now ->
            case model.auth of
                SignedIn signedIn ->
                    let
                        ( counted, over ) =
                            Banner.countDown signedIn
                    in
                    ( { model | settings = Settings.withNow now model.settings, auth = SignedIn counted }
                    , case ( over, signedIn.impersonation ) of
                        ( True, Just viewing ) ->
                            reload model (Route.Tenant viewing.tenantId)

                        _ ->
                            Cmd.none
                    )

                _ ->
                    ( { model | settings = Settings.withNow now model.settings }, Cmd.none )

        LiveToggled ->
            ( { model | live = Live.toggle model.live }, Cmd.none )

        VisibilityChanged visibility ->
            ( { model | live = Live.setVisible (visibility == Browser.Events.Visible) model.live }, Cmd.none )

        PollTick _ ->
            case model.auth of
                SignedIn _ ->
                    ( model, Live.request model.settings model.live GotChanges )

                _ ->
                    ( model, Cmd.none )

        GotChanges (Err failure) ->
            if failure.status == 401 then
                signedOut True model

            else
                ( model, Cmd.none )

        GotChanges (Ok answer) ->
            case session model of
                Just signedIn ->
                    let
                        first =
                            model.live.latest == 0

                        live =
                            Live.withLatest answer.latest model.live

                        ( pages, cmd, outs ) =
                            if first || List.isEmpty answer.entities then
                                ( model.pages, Cmd.none, [] )

                            else
                                Pages.refresh (contextOf model signedIn) model.route answer.entities model.pages
                    in
                    applyAll outs ( { model | live = live, pages = pages }, Cmd.map PagesMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        GotSession (Ok signedIn) ->
            signedInAs signedIn model

        GotSession (Err _) ->
            signedOut False model

        SignInMsg inner ->
            let
                ( form, cmd, result ) =
                    Page.SignIn.update model.settings model.seed inner model.signIn
            in
            case result of
                Just signedIn ->
                    signedInAs signedIn { model | signIn = form }

                Nothing ->
                    ( { model | signIn = form }, Cmd.map SignInMsg cmd )

        AcceptMsg inner ->
            let
                ( accept, cmd, result ) =
                    Page.AcceptInvitation.update model.settings inner model.accept
            in
            case result of
                Just signedIn ->
                    -- The person has an account now and is signed in: leave the invitation address.
                    signedInAs signedIn { model | accept = accept, route = Route.Home, query = "" }

                Nothing ->
                    ( { model | accept = accept }, Cmd.map AcceptMsg cmd )

        SignOutClicked ->
            ( { model | counter = model.counter + 1 }
            , Api.request
                { locale = Settings.locale model.settings
                , method = "DELETE"
                , path = "/api/session"
                , key = "console-" ++ model.seed ++ "-out-" ++ String.fromInt model.counter
                , body = Just (Encode.object [])
                , decoder = Decode.succeed ()
                , toMsg = GotSignOut
                }
            )

        GotSignOut _ ->
            signedOut False model

        PagesMsg inner ->
            case session model of
                Just signedIn ->
                    let
                        ( pages, cmd, outs ) =
                            Pages.update (contextOf model signedIn) inner model.pages

                        -- Only a page message edits a form, so the guard learns of it here.
                        guard =
                            LeaveGuard.setDirty () (Pages.isDirty pages) model.guard
                    in
                    applyAll outs ( { model | pages = pages, guard = guard }, Cmd.map PagesMsg cmd )

                Nothing ->
                    ( model, Cmd.none )


{-| Ask for the session again (after a view as starts or stops) and open this route with it.
-}
reload : Model -> Route -> Cmd Msg
reload model route =
    Api.request
        { locale = Settings.locale model.settings
        , method = "GET"
        , path = "/api/session"
        , key = ""
        , body = Nothing
        , decoder = Api.Session.sessionDecoder
        , toMsg = Reloaded route
        }


{-| The person is signed in: take over their preferences (and keep them for the sign-in page),
then open the page the address names.
-}
signedInAs : Session -> Model -> ( Model, Cmd Msg )
signedInAs signedIn model =
    let
        ( settings, zoneKey ) =
            Preferences.fromSession signedIn.preferences model.browserZone model.settings

        ( next, cmd ) =
            enter { model | auth = SignedIn signedIn, settings = settings, zoneKey = zoneKey }

        demoCmd =
            if signedIn.demo then
                Api.request
                    { locale = Settings.locale settings
                    , method = "GET"
                    , path = "/api/demo-users"
                    , key = ""
                    , body = Nothing
                    , decoder = Api.Session.demoUsersDecoder
                    , toMsg = GotDemoUsers
                    }

            else
                Cmd.none
    in
    ( next
    , Cmd.batch
        [ cmd
        , demoCmd
        , if signedIn.impersonation == Nothing then
            savePreferences (Settings.encodePreferences settings)

          else
            -- the tenant's theme is borrowed for the length of the session, not kept
            Cmd.none
        ]
    )


{-| A link the guard let through: the shell follows it with its own rules.
-}
follow : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
follow request model =
    let
        ( shell, cmd ) =
            AppShell.follow request model.shell
    in
    ( { model | shell = shell }, Cmd.map ShellMsg cmd )


{-| A preference the person chose on the Appearance page: applied at once, kept for the next
visit in `localStorage`, and saved on the server so it follows them to another browser.
-}
choose : String -> String -> Model -> ( Model, Cmd Msg )
choose key value model =
    let
        settings =
            Preferences.choose key value model.browserZone model.settings

        zoneKey =
            if key == "zone" then
                value

            else
                model.zoneKey
    in
    ( { model | settings = settings, zoneKey = zoneKey, counter = model.counter + 1 }
    , Cmd.batch
        [ savePreferences (Settings.encodePreferences settings)
        , Api.request
            { locale = Settings.locale settings
            , method = "PUT"
            , path = "/api/preferences"
            , key = "console-" ++ model.seed ++ "-pref-" ++ String.fromInt model.counter
            , body = Just (Encode.object [ ( key, Encode.string value ) ])
            , decoder = Decode.succeed ()
            , toMsg = PreferenceSaved
            }
        ]
    )


applyAll : List Out -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
applyAll outs start =
    List.foldl apply start outs


{-| What a page asked of Main: a toast, another address, the address it is on (a list's
query), or the end of the session.
-}
apply : Out -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
apply out ( model, cmd ) =
    case out of
        Notify tone text ->
            let
                ( toasts, toastCmd ) =
                    Toast.push [ Toast.tone tone, Toast.message text, Toast.settings model.settings ] model.toasts
            in
            ( { model | toasts = toasts }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd ] )

        NotifyUndoRole text undo ->
            let
                ( toasts, toastCmd ) =
                    Toast.push
                        [ Toast.tone Theme.Success
                        , Toast.message text
                        , Toast.action (Copy.undo (Settings.locale model.settings)) (PagesMsg (Pages.undoRole undo))
                        , Toast.settings model.settings
                        ]
                        model.toasts
            in
            ( { model | toasts = toasts }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd ] )

        NotifyUndoInvitation text undo ->
            let
                ( toasts, toastCmd ) =
                    Toast.push
                        [ Toast.tone Theme.Success
                        , Toast.message text
                        , Toast.action (Copy.undo (Settings.locale model.settings)) (PagesMsg (Pages.undoInvitation undo))
                        , Toast.settings model.settings
                        ]
                        model.toasts
            in
            ( { model | toasts = toasts }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd ] )

        ViewAsStarted tenantId ->
            ( model, Cmd.batch [ cmd, reload model (Route.Tenant tenantId) ] )

        Go url ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.navKey url ] )

        Replace url ->
            ( model, Cmd.batch [ cmd, Nav.replaceUrl model.navKey url ] )

        SessionEnded ->
            signedOut True model |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

        SetPreference key value ->
            choose key value model |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

        SetName name ->
            case model.auth of
                SignedIn signedIn ->
                    let
                        user =
                            signedIn.user
                    in
                    ( { model | auth = SignedIn { signedIn | user = { user | name = name } } }, cmd )

                _ ->
                    ( model, cmd )


{-| Back to the sign-in page with nothing of the old session kept, except, when the session
ended by itself, an open draft. The address stays, so the person comes back to the page they
were on.
-}
signedOut : Bool -> Model -> ( Model, Cmd Msg )
signedOut ended model =
    let
        pages =
            if ended then
                Pages.keepDraft model.pages

            else
                Pages.init
    in
    ( { model
        | auth = SignedOut
        , signIn = Page.SignIn.init ended
        , accept =
            if model.accept.token == tokenOf model.route then
                model.accept

            else
                Page.AcceptInvitation.init (tokenOf model.route)
        , pages = pages
        , guard = LeaveGuard.setDirty () (Pages.isDirty pages) model.guard
        , demoUsers = []
        , shell = AppShell.setPage (Navigation.entries model.settings Nothing) model.route model.shell
      }
    , Cmd.batch
        [ Cmd.map SignInMsg (Page.SignIn.load model.settings)
        , if model.accept.token == tokenOf model.route then
            Cmd.none

          else
            loadAccept model.settings model.route
        ]
    )


{-| Open what the address names, when the person is signed in. A staff member's start page is
the dashboard; a member's is the own organisation. `/sign-in` while signed in is the start page.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case model.auth of
        SignedIn signedIn ->
            let
                shelled =
                    { model | shell = AppShell.setPage (Navigation.entries model.settings (Just signedIn)) (Navigation.current (Just signedIn) model.route) model.shell }

                context =
                    contextOf model signedIn

                start =
                    case ( signedIn.user.kind, signedIn.tenantId ) of
                        ( "member", Just tenantId ) ->
                            Route.Tenant tenantId

                        _ ->
                            Route.Home
            in
            if model.route == Route.SignIn && start == Route.Home then
                ( shelled, Nav.replaceUrl model.navKey (Route.href Route.Home) )

            else if (model.route == Route.Home || model.route == Route.SignIn) && start /= Route.Home then
                ( shelled, Nav.replaceUrl model.navKey (Route.href start) )

            else
                let
                    ( pages, cmd, outs ) =
                        Pages.enter context model.route model.query shelled.pages
                in
                applyAll outs ( { shelled | pages = pages }, Cmd.map PagesMsg cmd )

        _ ->
            ( model, Cmd.none )



-- VIEW


view : Model -> Browser.Document Msg
view model =
    let
        locale =
            Settings.locale model.settings
    in
    { title =
        (case ( model.route, model.auth ) of
            ( Route.Invite _, _ ) ->
                InvitationTexts.acceptTitle locale

            ( _, SignedIn _ ) ->
                title model

            _ ->
                Copy.signIn locale
        )
            ++ " - "
            ++ Copy.appName locale
    , body =
        [ Klar.stylesheetFor model.settings
        , case ( model.route, model.auth ) of
            ( Route.Invite _, SignedOut ) ->
                Html.map AcceptMsg (Page.AcceptInvitation.view model.settings model.accept)

            ( Route.Invite _, SignedIn _ ) ->
                Page.AcceptInvitation.signedInView model.settings SignOutClicked

            ( _, Checking ) ->
                Layout.container [ Layout.maxWidth 420, Layout.padding 6 ]
                    [ Text.title (Copy.appName locale)
                    , Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings model.settings ] (Copy.checkingSession locale)
                    ]

            ( _, SignedOut ) ->
                Html.map SignInMsg (Page.SignIn.view model.settings model.signIn)

            ( _, SignedIn signedIn ) ->
                viewShell model signedIn
        ]
    }


viewShell : Model -> Session -> Html Msg
viewShell model signedIn =
    let
        locale =
            Settings.locale model.settings

        page =
            Pages.view (contextOf model signedIn) model.route model.pages
    in
    AppShell.view
        ([ AppShell.state ShellMsg model.shell
         , AppShell.settings model.settings
         , AppShell.brand
            (AppShell.brandLink
                { name = Copy.appName locale
                , href = Route.href Route.Home
                , logo = Just (Icon.sized Icon.Large Icon.layers)
                }
            )
         , AppShell.sidebar
            (AppShell.sideNav ShellMsg
                [ SideNav.entries (Navigation.entries model.settings (Just signedIn)), SideNav.settings model.settings ]
                model.shell
            )
         , AppShell.actions [ Live.button model.settings LiveToggled model.live ]
         , AppShell.userName signedIn.user.name
         , AppShell.userRole
            (if signedIn.user.kind == "staff" then
                Copy.roleName locale (Maybe.withDefault "" signedIn.user.staffRole)

             else
                signedIn.user.roleName
            )
         , AppShell.userMenu
            (Menu.view UserMenuMsg
                [ Menu.kebab (Copy.userMenu locale)
                , Menu.alignEnd
                , Menu.settings model.settings
                , Menu.items
                    (List.map
                        (\demo -> Menu.item (Copy.switchTo locale demo.name) (SwitchTo demo.email) |> Menu.withIcon Icon.user)
                        (List.filter (\demo -> demo.email /= signedIn.user.email) model.demoUsers)
                        ++ [ Menu.item (Copy.signOut locale) SignOutClicked |> Menu.withIcon Icon.logOut ]
                    )
                ]
                model.userMenu
            )
         , AppShell.pageTitle (title model)
         , AppShell.contentMaxWidth 1400
         , AppShell.overlays
            (List.map (Overlay.map PagesMsg) (Pages.overlays (contextOf model signedIn) model.route model.pages)
                ++ [ Toast.view ToastMsg [ Toast.settings model.settings ] model.toasts
                   , LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard
                   ]
            )
         ]
            ++ Banner.view model.settings signedIn StopViewing
        )
        [ Html.map PagesMsg page.header
        , Html.map PagesMsg page.body
        ]
