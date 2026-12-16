port module Main exposing (main)

{-| The shell: flags, the session, the navigation, the route dispatch, the command
palette and the notice. Every screen is a module of `Page/`. The one port stores the
preferences in the browser, so the sign-in page already has the person's language and mode.
-}

import Api exposing (Failure)
import Api.Home exposing (SearchResult)
import Api.Session as Session exposing (Me)
import Browser
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.CommandPalette as CommandPalette
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard exposing (Answer(..), Change(..))
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Navigation
import Page.SignIn
import Pages
import Palette
import Route exposing (Route)
import Shell
import Ui
import Url exposing (Url)


type alias Model =
    { key : Nav.Key
    , keySeed : String
    , writes : Int
    , route : Route
    , query : String
    , shell : AppShell.State Navigation.NavPage
    , settings : Settings.Settings
    , session : Remote Me
    , notice : Maybe ( Theme.Tone, String )
    , signIn : Page.SignIn.Model
    , page : Pages.Page
    , shortcut : Shortcut.State
    , palette : CommandPalette.State
    , paletteHits : Remote SearchResult
    , help : ShortcutHelp.State
    , recent : List ( String, Route )
    , guard : LeaveGuard.Guard () Route
    , inbox : Maybe Int
    , userMenu : Menu.State
    , demoUsers : List Session.DemoUser
    }


type Msg
    = ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | GotSession (Result Failure Me)
    | SignInMsg Page.SignIn.Msg
    | SignOut
    | SignedOut (Result Failure ())
    | PageMsg Pages.Msg
    | ShortcutMsg Shortcut.Msg
    | OpenPalette
    | PaletteMsg CommandPalette.Msg
    | GotHits String (Result Failure SearchResult)
    | RetryHits
    | OpenHelp
    | HelpMsg ShortcutHelp.Msg
    | Visit String Route
    | OpenSearch String
    | ToggleLanguage
    | ToggleMode
    | GoTo Route
    | DismissNotice
    | GuardMsg LeaveGuard.Msg
    | GotInbox (Result Failure Int)
    | UserMenuMsg Menu.Msg
    | GotDemoUsers (Result Failure (List Session.DemoUser))
    | SwitchDemo String


port savePreferences : String -> Cmd msg


main : Program D.Value Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions = \model -> Shortcut.subscription ShortcutMsg (shortcuts model) model.shortcut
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
      , writes = 0
      , route = route
      , query = Route.queryOf url
      , shell = AppShell.init { id = "people", key = key, url = url } |> AppShell.setPage (Navigation.entries (Settings.locale settings) [] Nothing) (Navigation.pageOf route)
      , settings = settings
      , session = Remote.Loading
      , notice = Nothing
      , signIn = signIn
      , page = Pages.empty
      , shortcut = Shortcut.init
      , palette = CommandPalette.init "palette"
      , paletteHits = Remote.NotAsked
      , help = ShortcutHelp.init "shortcut-help"
      , recent = []
      , guard = LeaveGuard.initAt "leave-guard" key Route.parse url
      , inbox = Nothing
      , userMenu = Menu.init "user-menu"
      , demoUsers = []
      }
    , Cmd.batch [ Api.get (Settings.locale settings) "/api/me" Session.meDecoder GotSession, Cmd.map SignInMsg signInCmd ]
    )


locale : Model -> Locale.Locale
locale model =
    Settings.locale model.settings


permissionsOf : Model -> List String
permissionsOf model =
    Remote.toMaybe model.session |> Maybe.map .permissions |> Maybe.withDefault []


context : Model -> Maybe Context
context model =
    Remote.toMaybe model.session
        |> Maybe.map
            (\me ->
                { key = model.key
                , settings = model.settings
                , me = me
                , user = me.user
                , can = \permission -> List.member permission me.permissions
                , keySeed = model.keySeed
                }
            )



-- Routing and loading


enter : Route -> Model -> ( Model, Cmd Msg )
enter route model =
    let
        base =
            { model | route = route, shell = AppShell.setPage (Navigation.entries (locale model) (permissionsOf model) model.inbox) (Navigation.pageOf route) model.shell }
    in
    case context base of
        Nothing ->
            ( { base | page = Pages.empty }, Cmd.none )

        Just ctx ->
            Pages.init ctx route model.query model.page
                |> Tuple.mapBoth (\page -> { base | page = page }) (\cmd -> Cmd.batch [ Cmd.map PageMsg cmd, fetchInbox (locale model) ])


endSession : Bool -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
endSession ended ( model, cmd ) =
    if ended then
        ( { model | session = Remote.Failed (Api.toProblem { status = 401, code = "sessionExpired", message = "", fields = Dict.empty }) }, cmd )

    else
        ( model, cmd )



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
                    enter model.route (applyPreferences me.preferences { model | session = Remote.Loaded me })
            in
            ( next
            , Cmd.batch
                [ cmd
                , store next.settings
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

        SignOut ->
            let
                key =
                    model.keySeed ++ "-" ++ String.fromInt model.writes
            in
            ( { model | writes = model.writes + 1 }, Api.send (Settings.locale model.settings) "DELETE" "/api/session" key E.null (D.succeed ()) SignedOut )

        SignedOut _ ->
            ( { model | session = Remote.NotAsked, page = Pages.empty, notice = Nothing }
            , Nav.pushUrl model.key (Route.href Route.Dashboard)
            )

        PageMsg inner ->
            case context model of
                Just ctx ->
                    let
                        ( page, cmd, outs ) =
                            Pages.update ctx inner model.page
                    in
                    runOuts outs ( { model | page = page, guard = LeaveGuard.setDirty () (Pages.isDirty page) model.guard }, Cmd.map PageMsg cmd )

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

        OpenPalette ->
            let
                ( palette, cmd ) =
                    CommandPalette.open "open-palette" model.palette
            in
            ( { model | palette = palette, paletteHits = Remote.NotAsked }, Cmd.map PaletteMsg cmd )

        PaletteMsg inner ->
            let
                ( palette, cmd ) =
                    CommandPalette.update inner model.palette

                text =
                    String.trim (CommandPalette.query palette)
            in
            if CommandPalette.query palette /= CommandPalette.query model.palette then
                if text == "" then
                    ( { model | palette = palette, paletteHits = Remote.NotAsked }, Cmd.map PaletteMsg cmd )

                else
                    ( { model | palette = palette, paletteHits = Remote.Loading }, Cmd.batch [ Cmd.map PaletteMsg cmd, searchHits (Settings.locale model.settings) text ] )

            else
                ( { model | palette = palette }, Cmd.map PaletteMsg cmd )

        GotHits asked result ->
            -- An answer to a text that is no longer the palette's comes too late.
            if asked == String.trim (CommandPalette.query model.palette) then
                ( { model | paletteHits = Ui.settle model.paletteHits result }, Cmd.none ) |> endSession (Ui.expired result)

            else
                ( model, Cmd.none )

        RetryHits ->
            ( { model | paletteHits = Remote.Loading }, searchHits (Settings.locale model.settings) (String.trim (CommandPalette.query model.palette)) )

        GoTo route ->
            closePalette model |> go (Route.href route)

        Visit label route ->
            closePalette { model | recent = ( label, route ) :: List.filter (\( _, other ) -> other /= route) model.recent |> List.take 5 }
                |> go (Route.href route)

        OpenSearch text ->
            closePalette model |> go (Route.href Route.Search ++ "?q=" ++ Url.percentEncode text)

        OpenHelp ->
            let
                ( help, cmd ) =
                    ShortcutHelp.open "" model.help
            in
            ( { model | help = help }, Cmd.map HelpMsg cmd )

        HelpMsg inner ->
            let
                ( help, cmd ) =
                    ShortcutHelp.update inner model.help
            in
            ( { model | help = help }, Cmd.map HelpMsg cmd )

        ToggleLanguage ->
            runOut
                (ChooseLocale
                    (if locale model == Locale.nb then
                        "en"

                     else
                        "nb"
                    )
                )
                ( model, Cmd.none )

        ToggleMode ->
            runOut
                (SettingsChanged
                    (Settings.withMode
                        (if Settings.mode model.settings == Theme.Dark then
                            Theme.Light

                         else
                            Theme.Dark
                        )
                        model.settings
                    )
                )
                ( model, Cmd.none )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )

        GotInbox (Ok count) ->
            ( withInbox (Just count) model, Cmd.none )

        UserMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        GotDemoUsers result ->
            -- only a server started with --demo answers; any failure leaves the menu out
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


{-| A picked item closes the palette, whichever way it was picked.
-}
closePalette : Model -> ( Model, Cmd Msg )
closePalette model =
    let
        ( palette, cmd ) =
            CommandPalette.close model.palette
    in
    ( { model | palette = palette }, Cmd.map PaletteMsg cmd )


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
            ( model, Cmd.batch [ cmd, fetchInbox (locale model) ] )

        SignedIn ->
            ( { model | session = Remote.Loading }, Cmd.batch [ cmd, Api.get (Settings.locale model.settings) "/api/me" Session.meDecoder GotSession ] )


{-| The Inbox count of the navigation.
-}
withInbox : Maybe Int -> Model -> Model
withInbox count model =
    let
        next =
            { model | inbox = count }
    in
    { next | shell = AppShell.setPage (Navigation.entries (locale next) (permissionsOf next) count) (Navigation.pageOf next.route) next.shell }


fetchInbox : Locale.Locale -> Cmd Msg
fetchInbox language =
    Api.get language "/api/inbox?pageSize=1" (D.field "total" D.int) GotInbox


{-| The stored choices come back as Klar's own preferences object; the settings read
it themselves and keep whatever it does not say.
-}
applyPreferences : D.Value -> Model -> Model
applyPreferences stored model =
    applySettings (D.decodeValue (Settings.preferencesDecoder model.settings) stored |> Result.withDefault model.settings) model


applySettings : Settings.Settings -> Model -> Model
applySettings settings model =
    { model
        | settings = settings
        , shell = AppShell.setPage (Navigation.entries (Settings.locale settings) (permissionsOf model) model.inbox) (Navigation.pageOf model.route) model.shell
    }


{-| The preferences in the browser, for the next visit and the sign-in page.
-}
store : Settings.Settings -> Cmd Msg
store settings =
    savePreferences (E.encode 0 (Settings.encodePreferences settings))


searchHits : Locale.Locale -> String -> Cmd Msg
searchHits language text =
    Api.Home.search language text GotHits


shortcuts : Model -> List (Shortcut.Shortcut Msg)
shortcuts model =
    Palette.shortcuts (locale model) (permissionsOf model) { palette = OpenPalette, help = OpenHelp, go = GoTo }



-- View


view : Model -> Browser.Document Msg
view model =
    case model.session of
        Remote.Loaded me ->
            { title = Route.title (locale model) model.route
            , body = [ Klar.stylesheetFor model.settings, shellView model me ]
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
            ++ [ AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (Navigation.entries lang me.permissions model.inbox), SideNav.current (Navigation.pageOf model.route), SideNav.settings model.settings ] model.shell)
               , AppShell.pageTitle "People"
               , AppShell.shortcuts (Shortcut.listen ShortcutMsg (shortcuts model) model.shortcut)
               , AppShell.overlays (overlays model me)
               , AppShell.contentMaxWidth 1500
               , AppShell.pageKey (Pages.key model.route)
               , AppShell.actions
                    [ Button.view [ Button.ghost, Button.small, Button.id "open-palette", Button.settings model.settings, Button.icon Icon.search, Button.onClick OpenPalette ]
                        (Locale.pick lang { nb = "Søk (Ctrl K)", en = "Search (Ctrl K)" })
                    , Button.view [ Button.ghost, Button.small, Button.id "sign-out", Button.settings model.settings, Button.icon Icon.logOut, Button.onClick SignOut ] (Copy.signOutLabel lang)
                    ]
               ]
        )
        [ Layout.stack [ Layout.gap 6 ] [ Shell.notice model.settings DismissNotice model.notice, routeView model ] ]


routeView : Model -> Html Msg
routeView model =
    case context model of
        Just ctx ->
            Html.map PageMsg (Pages.view ctx model.route model.page)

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
                , hits = model.paletteHits
                , recent = model.recent
                , toMsg = PaletteMsg
                , go = GoTo
                , visit = Visit
                , search = OpenSearch
                , retry = RetryHits
                , toggleLanguage = ToggleLanguage
                , toggleMode = ToggleMode
                }
                model.palette
           , ShortcutHelp.view HelpMsg [ ShortcutHelp.settings model.settings, ShortcutHelp.title (Locale.pick (locale model) { nb = "Hurtigtaster", en = "Keyboard shortcuts" }) ] (shortcuts model) model.help
           ]
