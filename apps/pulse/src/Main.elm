port module Main exposing (main)

{-| Pulse: the shell. The server's clock plus an offset, never the browser's (plan 5.1); preferences on the server and in localStorage.
-}

import Api exposing (Session)
import Browser
import Browser.Navigation as Nav
import Clock
import Context exposing (Context, Out(..))
import Copy
import Frame
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Theme as Theme
import Klar.Toast as Toast
import Live
import Page.PublicStatus as PublicStatus
import Page.Settings as SettingsPage
import Page.SignIn as SignIn
import Pages
import Pages.View as PagesView
import Paging
import Palette
import Route exposing (Route)
import Shell
import Task
import Time
import Transport
import Url exposing (Url)


port savePreferences : String -> Cmd msg


port printPage : () -> Cmd msg



-- MODEL


type Auth
    = Checking
    | SignedOut SignIn.Model
    | SignedIn Session
    | Public PublicStatus.Model


{-| Every page that is opened gets the seed and the counter as the seed of its own keys; `keys` are those of Main (the
preferences and the sign-out, and one for each Undo of a toast). `resume` is the person whose session ended with a page open, and
`mark` is put on every command (see `update`). `leaving` says that a sign-out is on its way.
`browser` is the settings of somebody who has chosen none.
-}
type alias Model =
    { key : Nav.Key
    , url : Url
    , route : Route
    , seed : String
    , counter : Int
    , settings : Settings
    , browser : Settings
    , offset : Int
    , shell : AppShell.State String
    , auth : Auth
    , page : Pages.Page
    , guard : LeaveGuard.Guard () Route
    , palette : Palette.Model
    , help : ShortcutHelp.State
    , toasts : Toast.State Msg
    , shortcuts : Shortcut.State
    , live : Live.Model
    , paging : Paging.Model
    , keys : KlarApi.Keys
    , resume : Maybe Int
    , mark : Mark
    , leaving : Bool
    }


{-| `person` counts the people who have used this window, `signIns` every sign-in, also the same person's.
-}
type alias Mark =
    { person : Int, signIns : Int }


type Msg
    = From Mark Route Msg
    | ShellMsg AppShell.Msg
    | GotSession (Result Remote.Problem Session)
    | SignInMsg SignIn.Msg
    | PageMsg Pages.Msg
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | SettingsMsg SettingsPage.Msg
    | SavedPreferences (KlarApi.Reply ())
    | RequestSignOut
    | LeftSession (KlarApi.Reply ())
    | Undo String Context.Undo
    | Undone (Result Remote.Problem ())
    | Tick Time.Posix
    | Synced Time.Posix Time.Posix
    | OpenPalette
    | PaletteMsg Palette.Msg
    | OpenHelp
    | HelpMsg ShortcutHelp.Msg
    | ShortcutMsg Shortcut.Msg
    | ToastMsg Toast.Msg
    | GoTo Route
    | LiveMsg Live.Msg
    | LiveToggle
    | PagingMsg Paging.Msg
    | PublicMsg PublicStatus.Msg
    | GotAccount (Result Remote.Problem Session)
    | GotNames (Result Remote.Problem Session)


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
        settings =
            Clock.initialSettings flags

        seed =
            D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "pulse"
    in
    ( { key = key
      , url = url
      , route = Route.parse url
      , seed = seed
      , counter = 0
      , settings = settings
      , browser = Clock.browserSettings flags
      , offset = 0
      , shell = AppShell.init { id = "pulse-shell", key = key, url = url }
      , auth = Checking
      , page = Pages.none
      , guard = LeaveGuard.initAt "leave-guard" key Route.parse url
      , palette = Palette.init
      , help = ShortcutHelp.init "shortcut-help"
      , toasts = Toast.init "toasts"
      , shortcuts = Shortcut.init
      , live = Live.init
      , paging = Paging.init (KlarApi.keys (seed ++ "-paging"))
      , keys = KlarApi.keys seed
      , resume = Nothing
      , mark = { person = 0, signIns = 0 }
      , leaving = False
      }
    , Api.get (Settings.locale settings) "/session" Api.sessionDecoder GotSession
    )
        |> openPublic


{-| The public status page needs no session: it replaces the sign-in check and asks for nothing else.
-}
openPublic : ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
openPublic ( model, cmd ) =
    if model.route == Route.Status then
        PublicStatus.init model.settings |> Tuple.mapBoth (\state -> { model | auth = Public state }) (\more -> Cmd.map PublicMsg more)

    else
        ( model, cmd )


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Time.every 5000 Tick
        , case model.auth of
            SignedIn _ ->
                Sub.batch
                    [ Shortcut.subscription ShortcutMsg (keyList model) model.shortcuts
                    , Sub.map PageMsg (PagesView.subscriptions model.page)
                    , Sub.map LiveMsg (Live.subscriptions model.live)
                    , Sub.map PagingMsg Paging.subscriptions
                    ]

            _ ->
                Sub.none
        ]



-- UPDATE


{-| Every command is marked with the person and the sign-in it was sent in. What comes back after somebody else has signed in
is dropped: the saved views, the inbox and the toasts of the one before must be neither shown nor saved. The same person
still gets the answers to what they asked for before a new sign-in, but the end of that session does not end this one. The route is there for an answer about one record that comes when the
page of another one is open: each route has a page of its own, so it is dropped as well.
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        ( next, cmd ) =
            step msg model
    in
    ( next, Cmd.map (From next.mark next.route) cmd )


{-| Whether a message is about what the person who is signed in sees.
-}
isOfSession : Msg -> Bool
isOfSession msg =
    case msg of
        PageMsg _ ->
            True

        PagingMsg _ ->
            True

        LiveMsg _ ->
            True

        PaletteMsg _ ->
            True

        ToastMsg _ ->
            True

        Undone _ ->
            True

        GotAccount _ ->
            True

        GotNames _ ->
            True

        _ ->
            False


step : Msg -> Model -> ( Model, Cmd Msg )
step msg model =
    case msg of
        From mark route inner ->
            case ( route == model.route, inner ) of
                ( False, PageMsg _ ) ->
                    ( model, Cmd.none )

                _ ->
                    if mark == model.mark then
                        step inner model

                    else
                        late mark inner model

        ShellMsg inner ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell
            in
            -- the guard answers the clicks, the shell reports the address (Klar.LeaveGuard, "With an AppShell")
            case Maybe.map (\url -> ( url, LeaveGuard.onUrlChange Route.parse url model.guard )) address of
                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

                Just ( _, ( guard, guardCmd, LeaveGuard.Unchanged ) ) ->
                    ( { model | shell = shell, guard = guard }, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ] )

                Just ( url, ( guard, guardCmd, _ ) ) ->
                    routeChanged url { model | shell = shell, guard = guard }
                        |> Tuple.mapSecond (\more -> Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd, more ])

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
            ( { model | guard = guard }, Cmd.batch [ Cmd.map GuardMsg cmd, Maybe.map (\d -> LeaveGuard.follow Route.href d guard) decision |> Maybe.withDefault Cmd.none ] )

        GotSession (Ok session) ->
            signedIn session model

        GotSession (Err _) ->
            signedOut model

        GotAccount (Ok session) ->
            -- the own account, saved in the administration: a new role may not open the list it came from
            go
                (if List.member "user.admin" session.permissions then
                    Route.Users

                 else
                    Route.Home
                )
                ( { model | auth = SignedIn session }, Cmd.none )

        GotAccount (Err _) ->
            endSession model

        GotNames (Ok session) ->
            case model.auth of
                SignedIn _ ->
                    ( { model | auth = SignedIn session }, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        GotNames (Err _) ->
            -- the names from before are still good; the server judges what is chosen
            ( model, Cmd.none )

        SignInMsg inner ->
            case model.auth of
                SignedOut state ->
                    let
                        ( next, cmd, entered ) =
                            SignIn.update (Settings.locale model.settings) inner state

                        typed =
                            { model | auth = SignedOut next }
                    in
                    case entered of
                        Just session ->
                            signedIn session typed |> Tuple.mapSecond (\more -> Cmd.batch [ Cmd.map SignInMsg cmd, more ])

                        Nothing ->
                            ( typed, Cmd.map SignInMsg cmd )

                _ ->
                    ( model, Cmd.none )

        PublicMsg inner ->
            case model.auth of
                Public state ->
                    PublicStatus.update inner state |> Tuple.mapBoth (\next -> { model | auth = Public next }) (Cmd.map PublicMsg)

                _ ->
                    ( model, Cmd.none )

        PageMsg inner ->
            case model.auth of
                SignedIn session ->
                    Pages.update (context session model) inner model.page |> pageStep model

                _ ->
                    ( model, Cmd.none )

        SettingsMsg inner ->
            remember { model | settings = SettingsPage.update inner model.settings }

        SavedPreferences reply ->
            -- they are applied and kept in the browser already: a failed save is told by nothing, and the next change sends all
            ( { model | keys = Tuple.first (KlarApi.settle reply model.keys) }, Cmd.none )

        Undo key undoing ->
            ( model, Transport.send (Settings.locale model.settings) (Api.withKey key undoing.path undoing.body) Undone )

        Undone result ->
            case ( model.auth, result ) of
                ( SignedIn session, Ok () ) ->
                    Pages.undone (context session model) model.page |> pageStep model

                ( SignedIn _, Err failure ) ->
                    if KlarApi.sessionEnded failure then
                        endSession model

                    else
                        carryOut (Notify Theme.Danger (Api.explain (Settings.locale model.settings) failure)) ( model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        RequestSignOut ->
            write (Api.send (Settings.locale model.settings) "DELETE" "/session" Nothing (D.succeed ()) LeftSession) { model | leaving = True }

        LeftSession reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, leaving = False }
            in
            case ( result, model.auth ) of
                ( Err failure, SignedIn _ ) ->
                    if KlarApi.sessionEnded failure then
                        left settled

                    else
                        -- the cookie still opens the session: the sign-in page would say something else
                        carryOut (Notify Theme.Danger (Copy.signOutFailed (Settings.locale model.settings) (Api.explain (Settings.locale model.settings) failure))) ( settled, Cmd.none )

                _ ->
                    left settled

        Tick posix ->
            ( { model | settings = Settings.withNow (Clock.shifted model.offset posix) model.settings }, Cmd.none )

        Synced serverNow browserNow ->
            ( { model | offset = Clock.offset serverNow browserNow, settings = Settings.withNow serverNow model.settings }, Cmd.none )

        OpenPalette ->
            Palette.open model.palette |> Tuple.mapBoth (\palette -> { model | palette = palette }) (Cmd.map PaletteMsg)

        PaletteMsg inner ->
            Palette.update (Settings.locale model.settings) inner model.palette
                |> (\( palette, cmd, outs ) -> List.foldl carryOut ( { model | palette = palette }, Cmd.map PaletteMsg cmd ) outs)

        OpenHelp ->
            ShortcutHelp.open "" model.help |> Tuple.mapBoth (\help -> { model | help = help }) (Cmd.map HelpMsg)

        HelpMsg inner ->
            ShortcutHelp.update inner model.help |> Tuple.mapBoth (\help -> { model | help = help }) (Cmd.map HelpMsg)

        ShortcutMsg inner ->
            let
                ( state, fired ) =
                    Shortcut.update (keyList model) inner model.shortcuts
            in
            case fired of
                Just next ->
                    step next { model | shortcuts = state }

                Nothing ->
                    ( { model | shortcuts = state }, Cmd.none )

        ToastMsg inner ->
            Toast.update inner model.toasts |> Tuple.mapBoth (\toasts -> { model | toasts = toasts }) (Cmd.map ToastMsg)

        GoTo route ->
            go route ( model, Cmd.none )

        LiveToggle ->
            ( { model | live = Live.toggle model.live }, Cmd.none )

        PagingMsg inner ->
            Paging.update (Settings.locale model.settings) inner model.paging
                |> (\( paging, cmd, outs ) -> List.foldl carryOut ( { model | paging = paging }, Cmd.map PagingMsg cmd ) outs)

        LiveMsg inner ->
            let
                ( live, cmd, outcome ) =
                    Live.update (Settings.locale model.settings) inner model.live
            in
            case outcome of
                Live.Clock serverNow ->
                    ( { model | live = live }, Cmd.batch [ Cmd.map LiveMsg cmd, Task.perform (Synced serverNow) Time.now ] )

                Live.Ended ->
                    endSession { model | live = live }

                Live.Quiet ->
                    ( { model | live = live }, Cmd.map LiveMsg cmd )


{-| An answer to what was sent before the last sign-in.
-}
late : Mark -> Msg -> Model -> ( Model, Cmd Msg )
late mark msg model =
    case ( msg, model.auth ) of
        ( LeftSession reply, _ ) ->
            -- that session was over before this answer came, and somebody may have signed in since
            ( { model | keys = Tuple.first (KlarApi.settle reply model.keys) }, Cmd.none )

        ( _, SignedIn _ ) ->
            if mark.person /= model.mark.person && isOfSession msg then
                ( model, Cmd.none )

            else
                let
                    ( next, cmd ) =
                        step msg { model | leaving = False }
                in
                case next.auth of
                    SignedOut _ ->
                        -- the 401 of the session before this one; the page was opened anew at the sign-in
                        ( { next | auth = model.auth, resume = model.resume, leaving = model.leaving }, Cmd.none )

                    _ ->
                        ( { next | leaving = model.leaving }, cmd )

        _ ->
            if mark.person /= model.mark.person && isOfSession msg then
                ( model, Cmd.none )

            else
                step msg model


{-| Sends one of Main's own changes.
-}
write : (KlarApi.Keys -> ( KlarApi.Keys, Cmd Msg )) -> Model -> ( Model, Cmd Msg )
write change model =
    change model.keys |> Tuple.mapFirst (\keys -> { model | keys = keys })


{-| What a page gets. A page makes its own keys, so their seed has a number that is new for every page that is opened, and for
every step of it (`pageStep`): a dialog that is opened again starts with keys of its own, as it is another wish. The server
refuses a key it has seen with another request.
-}
context : Session -> Model -> Context
context session model =
    Frame.context session model.settings (model.seed ++ "-" ++ String.fromInt model.counter)


remember : Model -> ( Model, Cmd Msg )
remember model =
    let
        ( next, cmd ) =
            case model.auth of
                SignedIn _ ->
                    write (KlarApi.savePreferences model.settings >> Tuple.mapSecond (\request -> Transport.send (Settings.locale model.settings) request SavedPreferences)) model

                _ ->
                    ( model, Cmd.none )
    in
    ( next, Cmd.batch [ keep model.settings, cmd ] )


{-| In the browser too, so the sign-in page is already in the person's language.
-}
keep : Settings -> Cmd msg
keep settings =
    savePreferences (E.encode 0 (Settings.encodePreferences settings))


{-| The sign-in page, with nothing kept of the person who used the window.
-}
signedOut : Model -> ( Model, Cmd Msg )
signedOut model =
    let
        ( state, cmd ) =
            SignIn.init (Settings.locale model.settings)
    in
    ( { model
        | auth = SignedOut state
        , page = Pages.none
        , palette = Palette.init
        , toasts = Toast.init "toasts"
        , live = Live.init
        , paging = Paging.init model.paging.keys
        , guard = LeaveGuard.setDirty () False model.guard
        , resume = Nothing
        , mark = { person = model.mark.person + 1, signIns = model.mark.signIns }
        , leaving = False
      }
    , Cmd.map SignInMsg cmd
    )


{-| The person has signed out. That is so too when another question hears first that the session is over: the answer to the
sign-out itself may be lost.
-}
left : Model -> ( Model, Cmd Msg )
left model =
    signedOut model |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Nav.replaceUrl model.key (Route.href Route.SignIn) ])


{-| The server ended the session while the person worked: the sign-in page says so, and what the page held is kept for the
same person. A page that asks for several things hears it several times, and the later ones change nothing.
-}
endSession : Model -> ( Model, Cmd Msg )
endSession model =
    case model.auth of
        SignedIn session ->
            if model.leaving then
                left model

            else
                SignIn.init (Settings.locale model.settings)
                    |> Tuple.mapBoth (\state -> { model | auth = SignedOut (SignIn.sessionEnded state), resume = Just session.user.id }) (Cmd.map SignInMsg)

        _ ->
            ( model, Cmd.none )


{-| A session has started: the page was loaded with a cookie, or somebody signed in. After a session that ended, somebody
else gets nothing of the one before.
-}
signedIn : Session -> Model -> ( Model, Cmd Msg )
signedIn session model =
    if model.resume == Nothing || model.resume == Just session.user.id then
        enter session model

    else
        enter session (Tuple.first (signedOut model))


enter : Session -> Model -> ( Model, Cmd Msg )
enter session before =
    let
        mark =
            before.mark

        model =
            { before | mark = { mark | signIns = mark.signIns + 1 } }

        unchosen =
            Clock.unchosen model.browser model.settings

        settings =
            D.decodeValue (Settings.preferencesDecoder unchosen) session.preferences
                |> Result.withDefault unchosen
                |> Settings.withZone (Clock.zone session.zoneSteps)
                |> Settings.withNow session.now

        ( paging, pagingCmd ) =
            Paging.start (Settings.locale settings) model.paging

        ( opened, cmd ) =
            openRoute { model | auth = SignedIn session, settings = settings, paging = paging, resume = Nothing }
    in
    ( opened
    , Cmd.batch
        [ cmd
        , keep settings
        , Task.perform (Synced session.now) Time.now
        , Cmd.map PagingMsg pagingCmd
        ]
    )


routeChanged : Url -> Model -> ( Model, Cmd Msg )
routeChanged url model =
    let
        route =
            Route.parse url

        query =
            Maybe.withDefault "" url.query

        moved =
            { model | url = url, route = route }
    in
    case model.auth of
        SignedIn session ->
            case Pages.urlChanged (context session model) route query model.page of
                Just stepped ->
                    pageStep moved stepped

                Nothing ->
                    openRoute moved

        _ ->
            ( moved, Cmd.none )


openRoute : Model -> ( Model, Cmd Msg )
openRoute before =
    let
        model =
            { before | counter = before.counter + 1 }
    in
    case model.auth of
        SignedIn session ->
            let
                ctx =
                    context session model

                query =
                    Maybe.withDefault "" model.url.query

                shell =
                    AppShell.setPage (Shell.navigation ctx) (Route.key model.route) model.shell

                here =
                    { model | shell = shell, page = Pages.none }

                denied =
                    Route.permission model.route |> Maybe.map (\p -> not (ctx.can p)) |> Maybe.withDefault False
            in
            if denied then
                ( here, Cmd.none )

            else
                case model.route of
                    Route.SignIn ->
                        ( here, Nav.replaceUrl model.key (Route.href Route.Services) )

                    _ ->
                        Pages.open ctx model.route query |> Pages.carryDraft model.page |> pageStep here

        _ ->
            ( model, Cmd.none )


{-| A page step; the guard learns whether the page now holds unsaved work before any `Go` is asked.
-}
pageStep : Model -> ( Pages.Page, Cmd Pages.Msg, List Out ) -> ( Model, Cmd Msg )
pageStep model ( page, cmd, outs ) =
    List.foldl carryOut ( { model | page = page, counter = model.counter + 1, guard = LeaveGuard.setDirty () (Pages.isDirty page) model.guard }, Cmd.map PageMsg cmd ) outs


follow : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
follow request model =
    AppShell.follow request model.shell |> Tuple.mapBoth (\shell -> { model | shell = shell }) (Cmd.map ShellMsg)


{-| Goes to a route of the app's own choosing, asking first when the page holds unsaved work.
-}
go : Route -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
go route ( model, cmd ) =
    case LeaveGuard.request route model.guard of
        LeaveGuard.Proceed _ ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.key (Route.href route) ] )

        LeaveGuard.Hold guard more ->
            ( { model | guard = guard }, Cmd.batch [ cmd, Cmd.map GuardMsg more ] )


carryOut : Out -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
carryOut out ( model, cmd ) =
    case out of
        Notify tone text ->
            let
                ( toasts, toastCmd ) =
                    Toast.push [ Toast.tone tone, Toast.message text, Toast.settings model.settings ] model.toasts
            in
            ( { model | toasts = toasts }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd ] )

        Undoable text undo ->
            let
                -- each toast has a key of its own: taking back the same rows once more, later, is another change
                ( keys, key ) =
                    KlarApi.newKey model.keys

                ( toasts, toastCmd ) =
                    Toast.push [ Toast.tone Theme.Success, Toast.message text, Toast.action (Copy.undo (Settings.locale model.settings)) (Undo key undo), Toast.settings model.settings ] model.toasts
            in
            ( { model | toasts = toasts, keys = keys }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd ] )

        Replace path ->
            ( model, Cmd.batch [ cmd, Nav.replaceUrl model.key path ] )

        Go route ->
            go route ( model, cmd )

        Visit path ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.key path ] )

        PrintPage ->
            ( model, Cmd.batch [ cmd, printPage () ] )

        PagesChanged ->
            ( model, Cmd.batch [ cmd, Cmd.map PagingMsg (Paging.load (Settings.locale model.settings)) ] )

        AccountChanged ->
            ( model, Cmd.batch [ cmd, Api.get (Settings.locale model.settings) "/session" Api.sessionDecoder GotAccount ] )

        NamesWanted ->
            ( model, Cmd.batch [ cmd, Api.get (Settings.locale model.settings) "/session" Api.sessionDecoder GotNames ] )

        SessionEnded ->
            endSession model |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])


messages : Shell.Messages Msg
messages =
    { openPalette = OpenPalette
    , openHelp = OpenHelp
    , signOut = RequestSignOut
    , go = GoTo
    , shell = ShellMsg
    , palette = PaletteMsg
    , help = HelpMsg
    , toast = ToastMsg
    , shortcut = ShortcutMsg
    , settings = SettingsMsg
    }



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title = Paging.titlePrefix (Settings.locale model.settings) model.paging ++ Copy.pageTitle (Settings.locale model.settings) (Route.title (Settings.locale model.settings) model.route)
    , body =
        [ Klar.stylesheetFor (PagesView.styleSettings model.page model.settings)
        , case model.auth of
            SignedIn session ->
                PagesView.printView (context session model) model.page |> Maybe.map (Html.map PageMsg) |> Maybe.withDefault (frame model (context session model))

            SignedOut state ->
                Frame.signedOutPage SignInMsg ToastMsg model.settings model.toasts state

            Public state ->
                Html.main_ [] [ Html.map PublicMsg (PublicStatus.view state) ]

            Checking ->
                Html.text ""
        ]
    }


{-| The shell's keys and those of the page that is shown.
-}
keyList : Model -> List (Shortcut.Shortcut Msg)
keyList model =
    Shell.shortcuts model.settings messages (pageKeys model)


pageKeys : Model -> List (Shortcut.Shortcut Msg)
pageKeys model =
    case model.auth of
        SignedIn session ->
            PagesView.shortcuts (context session model) PageMsg model.page

        _ ->
            []


frame : Model -> Context -> Html Msg
frame model ctx =
    let
        shown =
            Frame.parts { page = PageMsg, settings = SettingsMsg } ctx model.route model.page
    in
    Shell.frame ctx
        messages
        { shell = model.shell
        , route = model.route
        , palette = model.palette.state
        , hits = model.palette.hits
        , help = model.help
        , toasts = model.toasts
        , shortcuts = model.shortcuts
        , pageKeys = pageKeys model
        , live = Live.view model.settings LiveToggle model.live
        , paged = Paging.banner model.settings model.paging |> Maybe.map (Html.map PagingMsg)
        , bell = Html.map PagingMsg (Paging.bell model.settings model.paging)
        , overlays = shown.overlays ++ [ LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard ]
        , header = shown.header
        , body = shown.body
        }
