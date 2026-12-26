port module Main exposing (main)

{-| Pulse: the shell. The server's clock plus an offset, never the browser's (plan 5.1); preferences on the server and in localStorage.
-}

import Api exposing (Failure, Session)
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
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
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
import Url exposing (Url)


port savePreferences : String -> Cmd msg


port printPage : () -> Cmd msg



-- MODEL


type Auth
    = Checking
    | SignedOut SignIn.Model
    | SignedIn Session
    | Public PublicStatus.Model


type alias Model =
    { key : Nav.Key
    , url : Url
    , route : Route
    , seed : String
    , counter : Int
    , settings : Settings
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
    }


type Msg
    = ShellMsg AppShell.Msg
    | GotSession (Result Failure Session)
    | SignInMsg SignIn.Msg
    | PageMsg Pages.Msg
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | SettingsMsg SettingsPage.Msg
    | SavedPreferences (Result Failure ())
    | RequestSignOut
    | LeftSession (Result Failure ())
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
    | GotAccount (Result Api.Failure Session)
    | GotNames (Result Api.Failure Session)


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
    in
    ( { key = key
      , url = url
      , route = Route.parse url
      , seed = D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "pulse"
      , counter = 0
      , settings = settings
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
      , paging = Paging.init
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
                    [ Shortcut.subscription ShortcutMsg (keys model) model.shortcuts
                    , Sub.map PageMsg (PagesView.subscriptions model.page)
                    , Sub.map LiveMsg (Live.subscriptions model.live)
                    , Sub.map PagingMsg Paging.subscriptions
                    ]

            _ ->
                Sub.none
        ]



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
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
            enter session model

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
                            SignIn.update (Settings.locale model.settings) (nextKey model) inner state

                        counted =
                            { model | auth = SignedOut next, counter = model.counter + 1 }
                    in
                    case entered of
                        Just session ->
                            enter session counted |> Tuple.mapSecond (\more -> Cmd.batch [ Cmd.map SignInMsg cmd, more ])

                        Nothing ->
                            ( counted, Cmd.map SignInMsg cmd )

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

        SavedPreferences _ ->
            ( model, Cmd.none )

        RequestSignOut ->
            ( { model | counter = model.counter + 1 }
            , Api.send (Settings.locale model.settings) "DELETE" "/session" (nextKey model) Nothing (D.succeed ()) LeftSession
            )

        LeftSession _ ->
            let
                ( next, cmd ) =
                    signedOut { model | page = Pages.none, palette = Palette.init }
            in
            ( next, Cmd.batch [ cmd, Nav.replaceUrl model.key (Route.href Route.SignIn) ] )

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
                    Shortcut.update (keys model) inner model.shortcuts
            in
            case fired of
                Just next ->
                    update next { model | shortcuts = state }

                Nothing ->
                    ( { model | shortcuts = state }, Cmd.none )

        ToastMsg inner ->
            Toast.update inner model.toasts |> Tuple.mapBoth (\toasts -> { model | toasts = toasts }) (Cmd.map ToastMsg)

        GoTo route ->
            go route ( model, Cmd.none )

        LiveToggle ->
            ( { model | live = Live.toggle model.live }, Cmd.none )

        PagingMsg inner ->
            Paging.update (Settings.locale model.settings) (nextKey model) inner model.paging
                |> (\( paging, cmd, outs ) -> List.foldl carryOut ( { model | paging = paging, counter = model.counter + 1 }, Cmd.map PagingMsg cmd ) outs)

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


nextKey : Model -> String
nextKey model =
    model.seed ++ "-" ++ String.fromInt model.counter


{-| What a page gets. A page counts its own requests from 0, so its keys start with a number that is new for every page
that is opened: the server refuses a key it has seen with another request.
-}
context : Session -> Model -> Context
context session model =
    Frame.context session model.settings (nextKey model)


remember : Model -> ( Model, Cmd Msg )
remember model =
    let
        value =
            Settings.encodePreferences model.settings
    in
    ( { model | counter = model.counter + 1 }
    , Cmd.batch
        [ savePreferences (E.encode 0 value)
        , case model.auth of
            SignedIn _ ->
                Api.send (Settings.locale model.settings) "PUT" "/preferences" (nextKey model) (Just value) (D.succeed ()) SavedPreferences

            _ ->
                Cmd.none
        ]
    )


signedOut : Model -> ( Model, Cmd Msg )
signedOut model =
    let
        ( state, cmd ) =
            SignIn.init (Settings.locale model.settings)
    in
    ( { model | auth = SignedOut state, page = Pages.none, paging = Paging.init }, Cmd.map SignInMsg cmd )


endSession : Model -> ( Model, Cmd Msg )
endSession model =
    let
        ( next, cmd ) =
            signedOut model
    in
    ( case next.auth of
        SignedOut state ->
            { next | auth = SignedOut (SignIn.sessionEnded state), page = model.page }

        _ ->
            next
    , cmd
    )


enter : Session -> Model -> ( Model, Cmd Msg )
enter session model =
    let
        settings =
            D.decodeValue (Settings.preferencesDecoder model.settings) session.preferences
                |> Result.withDefault model.settings
                |> Settings.withZone (Clock.zone session.zoneSteps)
                |> Settings.withNow session.now

        next =
            { model | auth = SignedIn session, settings = settings }

        ( opened, cmd ) =
            openRoute next
    in
    ( opened
    , Cmd.batch
        [ cmd
        , savePreferences (E.encode 0 (Settings.encodePreferences settings))
        , Task.perform (Synced session.now) Time.now
        , Cmd.map PagingMsg (Paging.load (Settings.locale settings))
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
    List.foldl carryOut ( { model | page = page, guard = LeaveGuard.setDirty () (Pages.isDirty page) model.guard }, Cmd.map PageMsg cmd ) outs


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
                ( toasts, toastCmd ) =
                    Toast.push [ Toast.tone Theme.Success, Toast.message text, Toast.action (Copy.undo (Settings.locale model.settings)) (PageMsg (Pages.undo undo)), Toast.settings model.settings ] model.toasts
            in
            ( { model | toasts = toasts }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd ] )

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
keys : Model -> List (Shortcut.Shortcut Msg)
keys model =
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
