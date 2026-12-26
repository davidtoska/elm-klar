port module Main exposing (main)

{-| The shell: flags, the session, the navigation, the route dispatch, the command
palette and the notice. Every screen is a module of `Page/`. The one port stores the
preferences in the browser, so the sign-in page already has the person's language and mode.
-}

import Api exposing (Failure)
import Api.Session as Session exposing (Me)
import Browser
import Browser.Dom
import Browser.Events
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard exposing (Answer(..), Change(..))
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Live
import Navigation
import Page.Password
import Page.SignIn
import Pages
import Pages.Rules
import Palette
import Route exposing (Route)
import Shell
import Task
import Time
import Ui
import Url exposing (Url)


type alias Model =
    { key : Nav.Key
    , keySeed : String
    , visits : Int
    , writes : Int
    , route : Route
    , query : String
    , shell : AppShell.State Navigation.NavPage
    , settings : Settings.Settings
    , ahead : Int
    , session : Remote Me
    , notice : Maybe ( Theme.Tone, String )
    , signIn : Page.SignIn.Model
    , password : Page.Password.Model
    , page : Pages.Page
    , shortcut : Shortcut.State
    , palette : Palette.Model
    , guard : LeaveGuard.Guard () Route
    , inbox : Maybe Int
    , userMenu : Menu.State
    , demoUsers : List Session.DemoUser
    , live : Live.Model
    , width : Int
    }


type Msg
    = ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | GotSession (Result Failure Me)
    | SignInMsg Page.SignIn.Msg
    | PasswordMsg Page.Password.Msg
    | SignOut
    | SignedOut (Result Failure ())
    | PageMsg Pages.Msg
    | ShortcutMsg Shortcut.Msg
    | PaletteMsg Palette.Msg
    | Visit String Route
    | OpenSearch String
    | ToggleLanguage
    | ToggleMode
    | GoTo Route
    | FocusSearch
    | Focused
    | DismissNotice
    | GuardMsg LeaveGuard.Msg
    | GotInbox (Result Failure Int)
    | UserMenuMsg Menu.Msg
    | GotDemoUsers (Result Failure (List Session.DemoUser))
    | SwitchDemo String
    | LiveMsg Live.Msg
    | GotZone Time.Zone
    | GotClock Time.Posix Time.Posix
    | Tick Time.Posix
    | GotWidth Int


port savePreferences : String -> Cmd msg


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Shortcut.subscription ShortcutMsg (shortcuts model) model.shortcut
        , Browser.Events.onResize (\width _ -> GotWidth width)
        , if Remote.toMaybe model.session == Nothing then
            Sub.none

          else
            Sub.batch [ Sub.map LiveMsg (Live.subscriptions model.live), Sub.map PageMsg (Pages.subscriptions model.page), Time.every 60000 Tick ]
        ]


main : Program D.Value Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions = subscriptions
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : D.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        route =
            Route.parse url

        ( seed, settings ) =
            Shell.startSettings flags

        ( signIn, signInCmd ) =
            Page.SignIn.init (Settings.locale settings)
    in
    ( { key = key
      , keySeed = seed
      , visits = 0
      , writes = 0
      , route = route
      , query = Route.queryOf url
      , shell = AppShell.init { id = "people", key = key, url = url } |> AppShell.setPage (Navigation.entries (Settings.locale settings) [] Nothing) (Navigation.pageOf route)
      , settings = settings
      , ahead = 0
      , session = Remote.Loading
      , notice = Nothing
      , signIn = signIn
      , password = Page.Password.init
      , page = Pages.empty
      , shortcut = Shortcut.init
      , palette = Palette.init
      , guard = LeaveGuard.initAt "leave-guard" key Route.parse url
      , inbox = Nothing
      , userMenu = Menu.init "user-menu"
      , demoUsers = []
      , live = Live.init
      , width = 1280
      }
    , Cmd.batch [ Api.get (Settings.locale settings) "/api/me" Session.meDecoder GotSession, Cmd.map SignInMsg signInCmd, Task.perform GotZone Time.here, Task.perform (.viewport >> .width >> round >> GotWidth) Browser.Dom.getViewport ]
    )


locale : Model -> Locale.Locale
locale model =
    Settings.locale model.settings


permissionsOf : Model -> List String
permissionsOf model =
    Remote.toMaybe model.session |> Maybe.map .permissions |> Maybe.withDefault []


{-| What the pages get; nothing while the person still has to choose a password, because
the server answers no page then.
-}
context : Model -> Maybe Context
context model =
    Remote.toMaybe model.session
        |> Maybe.andThen
            (\me ->
                if me.mustChangePassword then
                    Nothing

                else
                    Just me
            )
        |> Maybe.map
            (\me ->
                { key = model.key
                , settings = model.settings
                , me = me
                , user = me.user
                , can = \permission -> List.member permission me.permissions

                -- A page counts its writes from 0 each time it opens, so the visit is part of
                -- the key: the second request of a day is not the first one again.
                , keySeed = model.keySeed ++ "." ++ String.fromInt model.visits
                , phone = model.width < 520
                }
            )



-- Routing and loading


enter : Route -> Model -> ( Model, Cmd Msg )
enter route model =
    let
        base =
            { model | route = route, visits = model.visits + 1 }
    in
    case context base of
        Nothing ->
            ( navigationOf { base | page = Pages.empty }, Cmd.none )

        Just ctx ->
            Pages.init ctx route model.query model.page
                |> Tuple.mapBoth (\page -> navigationOf { base | page = page }) (\cmd -> Cmd.batch [ Cmd.map PageMsg cmd, Shell.inboxCount (locale model) GotInbox ])


endSession : Bool -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
endSession ended ( model, cmd ) =
    ( if ended then
        { model | session = Remote.Failed (Api.toProblem { status = 401, code = "sessionExpired", message = "", fields = Dict.empty, current = "" }) }

      else
        model
    , cmd
    )



-- Update


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        ShellMsg inner ->
            let
                ( shell, cmd, changed ) =
                    AppShell.update inner model.shell
            in
            case changed of
                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

                Just url ->
                    let
                        ( guard, guardCmd, change ) =
                            LeaveGuard.onUrlChange Route.parse url model.guard

                        ( next, load ) =
                            case change of
                                Unchanged ->
                                    ( { model | shell = shell, guard = guard }, Cmd.none )

                                _ ->
                                    if Route.parse url == model.route && Route.queryOf url == model.query then
                                        ( { model | shell = shell, guard = guard }, Cmd.none )

                                    else
                                        enter (Route.parse url) { model | shell = shell, guard = guard, query = Route.queryOf url }
                    in
                    ( next, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd, load ] )

        LinkClicked request ->
            case request of
                Browser.Internal url ->
                    case LeaveGuard.request (Route.parse url) model.guard of
                        Proceed _ ->
                            AppShell.follow request model.shell |> Tuple.mapBoth (\shell -> { model | shell = shell }) (Cmd.map ShellMsg)

                        Hold guard cmd ->
                            ( { model | guard = guard }, Cmd.map GuardMsg cmd )

                Browser.External href ->
                    ( model, Nav.load href )

        GuardMsg inner ->
            let
                ( guard, cmd, decision ) =
                    LeaveGuard.update inner model.guard
            in
            case decision of
                Just answer ->
                    -- "Leave": the draft is given up with the page.
                    ( { model | guard = guard, page = Pages.empty }
                    , Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow Route.href answer guard ]
                    )

                Nothing ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        GotSession (Ok me) ->
            let
                ( next, cmd ) =
                    enter model.route (applyPreferences me.preferences { model | session = Remote.Loaded me, password = Page.Password.init, live = Live.init, settings = Settings.withNow me.now model.settings })
            in
            ( next
            , Cmd.batch
                [ cmd
                , Cmd.map LiveMsg (Live.start (context next))
                , store next.settings
                , Task.perform (GotClock me.now) Time.now
                , if me.demo then
                    Api.get (locale model) "/api/demo-users" Session.demoUsersDecoder GotDemoUsers

                  else
                    Cmd.none
                ]
            )

        GotSession (Err failure) ->
            ( { model | session = Remote.Failed (Api.toProblem failure) }, Cmd.none )

        SignInMsg inner ->
            let
                ( signIn, cmd, outs ) =
                    Page.SignIn.update (locale model) inner model.signIn
            in
            runOuts outs ( { model | signIn = signIn }, Cmd.map SignInMsg cmd )

        PasswordMsg inner ->
            let
                ( password, cmd, outs ) =
                    Page.Password.update { settings = model.settings, keySeed = model.keySeed, first = True } inner model.password
            in
            runOuts outs ( { model | password = password }, Cmd.map PasswordMsg cmd )

        SignOut ->
            let
                key =
                    model.keySeed ++ "-" ++ String.fromInt model.writes
            in
            ( { model | writes = model.writes + 1 }, Api.send (Settings.locale model.settings) "DELETE" "/api/session" key E.null (D.succeed ()) SignedOut )

        SignedOut result ->
            case Shell.stillSignedIn (locale model) result of
                Just problem ->
                    ( { model | notice = Just ( Theme.Danger, problem ) }, Cmd.none )

                Nothing ->
                    ( { model | session = Remote.NotAsked, page = Pages.empty, notice = Nothing }
                    , Nav.pushUrl model.key (Route.href Route.Dashboard)
                    )

        PageMsg inner ->
            case context model of
                Just ctx ->
                    let
                        ( page, cmd, outs ) =
                            Pages.update ctx inner model.page

                        next =
                            { model | page = page, guard = LeaveGuard.setDirty () (Pages.isDirty page) model.guard }
                    in
                    runOuts outs
                        ( if navPage next == navPage model then
                            next

                          else
                            navigationOf next
                        , Cmd.map PageMsg cmd
                        )

                Nothing ->
                    ( model, Cmd.none )

        ShortcutMsg inner ->
            let
                ( state, fired ) =
                    Shortcut.update (shortcuts model) inner model.shortcut
            in
            case fired of
                Just next ->
                    update next { model | shortcut = state }

                Nothing ->
                    ( { model | shortcut = state }, Cmd.none )

        PaletteMsg inner ->
            let
                ( palette, cmd, expired ) =
                    Palette.update (locale model) inner model.palette
            in
            ( { model | palette = palette }, Cmd.map PaletteMsg cmd ) |> endSession expired

        GoTo route ->
            go (Route.href route) ( model, Cmd.none )

        FocusSearch ->
            case Navigation.searchBox model.route of
                Just box ->
                    ( model, Klar.focus box Focused )

                Nothing ->
                    update (PaletteMsg Palette.Open) model

        Focused ->
            ( model, Cmd.none )

        Visit label route ->
            go (Route.href route) ( { model | palette = Palette.visited label route model.palette }, Cmd.none )

        OpenSearch text ->
            go (Route.href Route.Search ++ "?q=" ++ Url.percentEncode text) ( model, Cmd.none )

        ToggleLanguage ->
            runOut (Shell.otherLanguage model.settings) ( model, Cmd.none )

        ToggleMode ->
            runOut (Shell.otherMode model.settings) ( model, Cmd.none )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )

        GotInbox (Ok count) ->
            ( withInbox (Just count) model, Cmd.none )

        LiveMsg inner ->
            case context model of
                Just ctx ->
                    let
                        ( live, cmd, effects ) =
                            Live.update ctx inner model.live
                    in
                    runOuts effects ( { model | live = live }, Cmd.map LiveMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        UserMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        GotDemoUsers result ->
            -- only a server started with --demo answers; any failure leaves them out of the menu
            ( { model | demoUsers = Result.withDefault [] result }, Cmd.none )

        SwitchDemo email ->
            let
                key =
                    model.keySeed ++ "-" ++ String.fromInt model.writes
            in
            ( { model | writes = model.writes + 1 }
            , Api.send (locale model) "POST" "/api/demo-session" key (E.object [ ( "email", E.string email ) ]) Session.meDecoder GotSession
            )

        GotInbox (Err failure) ->
            ( model, Cmd.none ) |> endSession (failure.status == 401)

        GotZone zone ->
            ( { model | settings = Settings.withZone zone model.settings }, Cmd.none )

        GotWidth width ->
            ( { model | width = width }, Cmd.none )

        GotClock server browser ->
            ( { model | ahead = Time.posixToMillis server - Time.posixToMillis browser }, Cmd.none )

        Tick browser ->
            -- today, "Overdue" and the date on a print follow the server's clock, also past midnight
            ( { model | settings = Settings.withNow (Time.millisToPosix (Time.posixToMillis browser + model.ahead)) model.settings }, Cmd.none )


go : String -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
go address ( model, cmd ) =
    ( model, Cmd.batch [ cmd, Nav.pushUrl model.key address ] )


{-| What a page asked of the shell.
-}
runOuts : List Out -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
runOuts outs start =
    List.foldl runOut start outs


runOut : Out -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
runOut out ( model, cmd ) =
    case out of
        Notify tone text ->
            ( { model | notice = Just ( tone, text ) }, cmd )

        Go route ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.key (Route.href route) ] )

        SessionEnded ->
            endSession True ( model, cmd )

        SettingsChanged settings ->
            ( applySettings settings model, Cmd.batch [ cmd, store settings ] )

        ChooseLocale code ->
            let
                settings =
                    Settings.withLocale (Locale.fromCode code |> Maybe.withDefault Locale.en) model.settings
            in
            ( applySettings settings model, Cmd.batch [ cmd, store settings ] )

        ReplaceQuery query ->
            if query == model.query then
                ( model, cmd )

            else
                ( { model | query = query }
                , Cmd.batch [ cmd, Nav.replaceUrl model.key (Route.href model.route ++ Route.withQuery query) ]
                )

        InboxChanged count ->
            ( withInbox (Just count) model, cmd )

        InboxStale ->
            ( model, Cmd.batch [ cmd, Shell.inboxCount (locale model) GotInbox ] )

        RefreshPages entities ->
            case context model of
                Just ctx ->
                    Pages.refresh ctx entities model.page
                        |> Tuple.mapBoth (\page -> { model | page = page }) (\pageCmd -> Cmd.batch [ cmd, Cmd.map PageMsg pageCmd, Shell.inboxCount (locale model) GotInbox ])

                Nothing ->
                    ( model, cmd )

        SignedIn ->
            ( { model | session = Remote.Loading }, Cmd.batch [ cmd, Api.get (Settings.locale model.settings) "/api/me" Session.meDecoder GotSession ] )


withInbox : Maybe Int -> Model -> Model
withInbox count model =
    navigationOf { model | inbox = count }


navigationOf : Model -> Model
navigationOf model =
    { model | shell = AppShell.setPage (Navigation.entries (locale model) (permissionsOf model) model.inbox) (navPage model) model.shell }


{-| The entry of the navigation the open page is under.
-}
navPage : Model -> Navigation.NavPage
navPage model =
    Navigation.pageFor (Remote.toMaybe model.session |> Maybe.map (.user >> .employeeId)) (Pages.leaveOwner model.page) model.route


{-| The stored choices come back as Klar's own preferences object; the settings read
it themselves and keep whatever it does not say.
-}
applyPreferences : D.Value -> Model -> Model
applyPreferences stored model =
    applySettings (D.decodeValue (Settings.preferencesDecoder model.settings) stored |> Result.withDefault model.settings) model


applySettings : Settings.Settings -> Model -> Model
applySettings settings model =
    navigationOf { model | settings = settings }


{-| The preferences in the browser, for the next visit and the sign-in page.
-}
store : Settings.Settings -> Cmd Msg
store settings =
    savePreferences (E.encode 0 (Settings.encodePreferences settings))


shortcuts : Model -> List (Shortcut.Shortcut Msg)
shortcuts model =
    Palette.shortcuts (locale model) (permissionsOf model) { palette = PaletteMsg Palette.Open, help = PaletteMsg Palette.OpenHelp, search = FocusSearch, go = GoTo }



-- View


view : Model -> Browser.Document Msg
view model =
    case model.session of
        Remote.Loaded me ->
            if me.mustChangePassword then
                { title = Page.Password.title (locale model) ++ " - People"
                , body =
                    [ Klar.stylesheetFor model.settings
                    , Page.Password.firstView { settings = model.settings, name = me.user.name, signOut = SignOut, toMsg = PasswordMsg } model.password
                    ]
                }

            else
                { title = Route.title (locale model) model.route
                , body =
                    [ Klar.stylesheetFor (Shell.printLight model.route model.settings)
                    , if Route.isPrint model.route then
                        routeView model

                      else
                        shellView model me
                    ]
                }

        Remote.Loading ->
            { title = "People"
            , body = [ Klar.stylesheetFor model.settings, Ui.centered model.settings [ Text.muted (Copy.loading (locale model)) ] ]
            }

        problem ->
            { title = Locale.pick (locale model) { nb = "Logg inn - People", en = "Sign in - People" }
            , body =
                [ Klar.stylesheetFor model.settings
                , Page.SignIn.view model.settings (Shell.signedOutNotice (locale model) problem) model.signIn |> Html.map SignInMsg
                ]
            }


shellView : Model -> Me -> Html Msg
shellView model me =
    let
        lang =
            locale model
    in
    AppShell.view
        ([ AppShell.state ShellMsg model.shell
         , AppShell.settings model.settings
         , AppShell.brand (AppShell.brandLink { name = "People", href = Route.href Route.Dashboard, logo = Just (Icon.sized Icon.Large Icon.users) })
         , AppShell.userName me.user.name
         , AppShell.userRole (Ui.roleLabel lang me.user.role)
         ]
            ++ Shell.userMenu { settings = model.settings, toMsg = UserMenuMsg, switch = SwitchDemo, users = model.demoUsers, me = me } model.userMenu
            ++ [ AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (Navigation.entries lang me.permissions model.inbox), SideNav.current (navPage model), SideNav.settings model.settings ] model.shell)
               , AppShell.pageTitle "People"
               , AppShell.onSearch (PaletteMsg Palette.Open)
               , AppShell.searchPlaceholder (Locale.pick lang { nb = "Søk eller gå til", en = "Search or go to" })
               , AppShell.shortcuts (Shortcut.listen ShortcutMsg (shortcuts model) model.shortcut)
               , AppShell.overlays (overlays model me)
               , AppShell.contentMaxWidth 1500
               , AppShell.pageKey (Pages.Rules.key model.route)
               , AppShell.actions
                    (Live.view LiveMsg { key = model.key, settings = model.settings, me = me, user = me.user, can = \p -> List.member p me.permissions, keySeed = model.keySeed, phone = model.width < 520 } model.live
                        ++ Shell.actions model.settings SignOut
                    )
               ]
        )
        [ Layout.stack [ Layout.gap 6 ] [ Shell.notice model.settings DismissNotice model.notice, routeView model ] ]


routeView : Model -> Html Msg
routeView model =
    case context model of
        Just ctx ->
            Html.map PageMsg (Pages.view { ctx | settings = Shell.printLight model.route ctx.settings } model.route model.page)

        Nothing ->
            Text.muted (Copy.loading (locale model))


{-| The dialogs of the open page and the command palette.
-}
overlays : Model -> Me -> List (Overlay Msg)
overlays model me =
    let
        pageOverlays =
            context model |> Maybe.map (\ctx -> List.map (Klar.Overlay.map PageMsg) (Pages.overlays ctx model.page)) |> Maybe.withDefault []
    in
    pageOverlays
        ++ [ LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard
           , Palette.view
                { settings = model.settings
                , permissions = me.permissions
                , toMsg = PaletteMsg
                , go = GoTo
                , visit = Visit
                , search = OpenSearch
                , toggleLanguage = ToggleLanguage
                , toggleMode = ToggleMode
                }
                model.palette
           , Palette.help { settings = model.settings, toMsg = PaletteMsg } (shortcuts model) model.palette
           ]
