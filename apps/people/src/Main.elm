port module Main exposing (main)

{-| The shell: flags, the session, the navigation, the route dispatch, the command
palette and the notice. Every screen is a module of `Page/`. The preferences are stored on the
server (`Klar.Api.savePreferences`), and by the one port in the browser, so the sign-in page
already has the person's language and mode.
-}

import Api
import Api.Session as Session exposing (Me)
import Browser
import Browser.Dom
import Browser.Events
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Api as KlarApi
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
import Transport
import Ui
import Url exposing (Url)


{-| `last` is the person of the session, also after the session has ended, until they sign out.
`person` counts the people who have used this window, `signIns` the sessions and `opened` the addresses (see `update`).
`ended` says that the server ended the session, and `leaving` that a sign-out is on its way.
-}
type alias Model =
    { key : Nav.Key
    , keySeed : String
    , keys : KlarApi.Keys
    , visits : Int
    , last : Maybe Me
    , person : Int
    , signIns : Int
    , opened : Int
    , ended : Bool
    , leaving : Bool
    , saving : Saving
    , route : Route
    , query : String
    , shell : AppShell.State Navigation.NavPage
    , browser : Settings.Settings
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


{-| The save of the preferences: one at a time, so that an older choice never lands after a newer one.
`newer` says that something was chosen while a save was out, and `tell` that the settings page asked
and wants to hear that it went well.
-}
type alias Saving =
    { out : Bool, newer : Bool, tell : Bool }


type alias Mark =
    { person : Int, signIns : Int, opened : Int }


type Msg
    = From Mark Msg
    | ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | GotSession (Result Remote.Problem Me)
    | SignInMsg Page.SignIn.Msg
    | PasswordMsg Page.Password.Msg
    | SignOut
    | SignedOut (KlarApi.Reply ())
    | PreferencesSaved (KlarApi.Reply ())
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
    | GotInbox (Result Remote.Problem Int)
    | UserMenuMsg Menu.Msg
    | GotDemoUsers (Result Remote.Problem (List Session.DemoUser))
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
        , if context model == Nothing then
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

        { seed, browser, settings } =
            Shell.startSettings flags

        ( signIn, signInCmd ) =
            Page.SignIn.init (Settings.locale settings)
    in
    ( { key = key
      , keySeed = seed
      , keys = KlarApi.keys (seed ++ "-main")
      , visits = 0
      , last = Nothing
      , person = 0
      , signIns = 0
      , opened = 0
      , ended = False
      , leaving = False
      , saving = idle
      , route = route
      , query = Route.queryOf url
      , shell = AppShell.init { id = "people", key = key, url = url } |> AppShell.setPage (Navigation.entries (Settings.locale settings) [] Nothing) (Navigation.pageOf route)
      , browser = browser
      , settings = settings
      , ahead = 0
      , session = Remote.Loading
      , notice = Nothing
      , signIn = signIn
      , password = Page.Password.init (KlarApi.keys "")
      , page = Pages.empty
      , shortcut = Shortcut.init
      , palette = Palette.init
      , guard = LeaveGuard.initAt "leave-guard" key Route.parse url
      , inbox = Nothing
      , userMenu = Menu.init "user-menu"
      , demoUsers = []
      , live = Live.init (KlarApi.keys "")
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
    contextOf (Remote.toMaybe model.session) model


{-| What the answers to the pages are read with: a page that is kept for the same person hears its
answers also after the session ended, so that a form does not wait for ever.
-}
answerContext : Model -> Maybe Context
answerContext model =
    contextOf model.last model


contextOf : Maybe Me -> Model -> Maybe Context
contextOf person model =
    person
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

                -- A page counts its keys from 1 each time it opens, so the visit is part of
                -- the key: the second request of a day is not the first one again.
                , keySeed = model.keySeed ++ "-" ++ String.fromInt model.visits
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



-- The session


{-| Somebody has signed in, or the window was opened with a session. The person whose session ended
gets their unsaved page back; somebody else gets nothing of the one before.
-}
signedIn : Me -> Model -> ( Model, Cmd Msg )
signedIn me before =
    let
        same =
            Maybe.map (.user >> .id) before.last == Just me.user.id

        kept =
            if same || before.last == Nothing then
                before

            else
                forget before

        count =
            String.fromInt (kept.signIns + 1)

        model =
            navigationOf
                { kept
                    | session = Remote.Loaded me
                    , last = Just me
                    , signIns = kept.signIns + 1
                    , ended = False
                    , leaving = False
                    , saving = idle
                    , password = Page.Password.init (KlarApi.keys (kept.keySeed ++ "-first-" ++ count))
                    , live = Live.init (KlarApi.keys (kept.keySeed ++ "-live-" ++ count))
                    , settings = kept.settings |> Shell.settingsOf kept.browser me.preferences |> Settings.withNow me.now
                }

        ( entered, load ) =
            if same && not me.mustChangePassword && Pages.isDirty model.page then
                ( model, Shell.inboxCount (locale model) GotInbox )

            else
                enter model.route model

        ( live, poll ) =
            if context entered == Nothing then
                ( entered.live, Cmd.none )

            else
                Live.start (locale entered) entered.live
    in
    ( { entered | live = live }
    , Cmd.batch
        [ load
        , Cmd.map LiveMsg poll
        , store entered.settings
        , Task.perform (GotClock me.now) Time.now
        , if me.demo then
            Api.get (locale entered) "/api/demo-users" Session.demoUsersDecoder GotDemoUsers

          else
            Cmd.none
        ]
    )


{-| Nothing of the person who was here stays: what they had on the screen, had typed or searched for.
-}
forget : Model -> Model
forget model =
    { model
        | person = model.person + 1
        , last = Nothing
        , page = Pages.empty
        , guard = LeaveGuard.setDirty () False model.guard
        , palette = Palette.init
        , live = Live.init (KlarApi.keys "")
        , inbox = Nothing
        , notice = Nothing
        , saving = idle
    }


{-| The server ended the session while the person worked: the sign-in page says so, and what the page
holds is kept for the same person. A page that asks for several things hears it several times, and the
later ones change nothing. During a sign-out it means that the sign-out went through.
-}
endSession : Bool -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
endSession over ( model, cmd ) =
    if not over || Remote.toMaybe model.session == Nothing then
        ( model, cmd )

    else if model.leaving then
        left model |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

    else
        ( { model | session = Remote.NotAsked, ended = True }, cmd )


left : Model -> ( Model, Cmd Msg )
left model =
    let
        gone =
            forget model
    in
    ( { gone | session = Remote.NotAsked, ended = False, leaving = False }
    , Nav.pushUrl model.key (Route.href Route.Dashboard)
    )



-- Update


{-| Every command is marked with the person and the session it was sent in. What comes back after
somebody else has signed in is dropped, for what the one before saw must be neither shown nor saved;
only the key of a write is given back. The same person gets every answer, but a 401 from before the
last sign-in is about a session that is gone and does not end the new one: what it was the answer to is
asked for again, unless the page holds unsaved changes. An answer to a page that was left says nothing of the
page that is open now: it must not mark another form as saved, or leave it.
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        ( next, cmd ) =
            step msg model
    in
    ( next, Cmd.map (From { person = next.person, signIns = next.signIns, opened = next.opened }) cmd )


{-| Whether a message is about what the person who is signed in sees.
-}
isOfSession : Msg -> Bool
isOfSession msg =
    case msg of
        PageMsg _ ->
            True

        LiveMsg _ ->
            True

        PaletteMsg _ ->
            True

        PasswordMsg _ ->
            True

        GotInbox _ ->
            True

        _ ->
            False


{-| Every address opens its page anew, except the tabs of an employee.
-}
isOfPageLeft : Msg -> Bool
isOfPageLeft msg =
    case msg of
        PageMsg inner ->
            not (Pages.isTab inner)

        _ ->
            False


answered : Mark -> Msg -> Model -> ( Model, Cmd Msg )
answered mark msg model =
    let
        current =
            mark.person == model.person && mark.signIns == model.signIns

        settled reply =
            ( { model | keys = Tuple.first (KlarApi.settle reply model.keys) }, Cmd.none )
    in
    case msg of
        SignedOut reply ->
            if current then
                step msg model

            else
                settled reply

        PreferencesSaved reply ->
            if current then
                step msg model

            else
                settled reply

        _ ->
            if mark.opened /= model.opened && isOfPageLeft msg then
                ( model, Cmd.none )

            else if current || not (isOfSession msg) then
                step msg model

            else if mark.person /= model.person then
                ( model, Cmd.none )

            else
                let
                    ( next, cmd ) =
                        step msg model
                in
                if Remote.toMaybe model.session == Nothing || Remote.toMaybe next.session /= Nothing then
                    ( next, cmd )

                else
                    let
                        going =
                            { next | session = model.session, ended = model.ended }
                    in
                    if Pages.isDirty going.page then
                        ( going, cmd )

                    else
                        enter going.route going |> Tuple.mapSecond (\load -> Cmd.batch [ cmd, load ])


step : Msg -> Model -> ( Model, Cmd Msg )
step msg model =
    case msg of
        From mark inner ->
            answered mark inner model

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
                                        enter (Route.parse url)
                                            { model
                                                | shell = shell
                                                , guard = guard
                                                , query = Route.queryOf url
                                                , opened =
                                                    if Route.parse url == model.route then
                                                        model.opened

                                                    else
                                                        model.opened + 1
                                            }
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
            signedIn me model

        GotSession (Err problem) ->
            if Remote.toMaybe model.session == Nothing then
                ( { model | session = Remote.Failed problem }, Cmd.none )

            else
                -- a switch to a demo user that failed: the one who is signed in still is
                ( { model | notice = Just ( Theme.Danger, Ui.explain (locale model) problem ) }, Cmd.none )

        SignInMsg inner ->
            let
                ( signIn, cmd, outs ) =
                    Page.SignIn.update (locale model) inner model.signIn
            in
            runOuts outs ( { model | signIn = signIn }, Cmd.map SignInMsg cmd )

        PasswordMsg inner ->
            let
                ( password, cmd, outs ) =
                    Page.Password.update { settings = model.settings, first = True } inner model.password
            in
            runOuts outs ( { model | password = password }, Cmd.map PasswordMsg cmd )

        SignOut ->
            Api.write (locale model) { method = "DELETE", url = "/api/session", body = Nothing } (D.succeed ()) SignedOut model.keys
                |> Tuple.mapFirst (\keys -> { model | keys = keys, leaving = True })

        SignedOut reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                next =
                    { model | keys = keys, leaving = False }
            in
            case Shell.stillSignedIn (locale model) result of
                Just problem ->
                    ( { next | notice = Just ( Theme.Danger, problem ) }, Cmd.none )

                Nothing ->
                    left next

        PreferencesSaved reply ->
            preferencesSaved reply model

        PageMsg inner ->
            case answerContext model of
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
                    step next { model | shortcut = state }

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
                    step (PaletteMsg Palette.Open) model

        Focused ->
            ( model, Cmd.none )

        Visit label route ->
            go (Route.href route) ( { model | palette = Palette.visited label route model.palette }, Cmd.none )

        OpenSearch text ->
            go (Route.href Route.Search ++ "?q=" ++ Url.percentEncode text) ( model, Cmd.none )

        ToggleLanguage ->
            runOut (Shell.otherLanguage model.settings) ( model, Cmd.none )

        ToggleMode ->
            choose False (Shell.otherMode model.settings) model

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )

        GotInbox (Ok count) ->
            ( withInbox (Just count) model, Cmd.none )

        LiveMsg inner ->
            let
                ( live, cmd, effects ) =
                    Live.update model.settings inner model.live
            in
            runOuts effects ( { model | live = live }, Cmd.map LiveMsg cmd )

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
            ( model
            , Transport.send (locale model) (KlarApi.query "/api/demo-session" (E.object [ ( "email", E.string email ) ]) Session.meDecoder) GotSession
            )

        GotInbox (Err problem) ->
            ( model, Cmd.none ) |> endSession (KlarApi.sessionEnded problem)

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
            choose True settings model |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

        ChooseLocale code ->
            choose False (Settings.withLocale (Locale.fromCode code |> Maybe.withDefault Locale.en) model.settings) model
                |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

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
            ( { model | session = Remote.Loading, ended = False }, Cmd.batch [ cmd, Api.get (Settings.locale model.settings) "/api/me" Session.meDecoder GotSession ] )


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


{-| A choice of language, mode or density, on a page or in the palette: it applies at once, and is
stored in the browser and, for somebody who is signed in, on the server, which writes its own words in
the stored language.
-}
choose : Bool -> Settings.Settings -> Model -> ( Model, Cmd Msg )
choose tell settings model =
    let
        next =
            applySettings settings model

        saving =
            model.saving

        ( asked, save ) =
            if context model == Nothing then
                ( next, Cmd.none )

            else if saving.out then
                ( { next | saving = { saving | newer = True, tell = saving.tell || tell } }, Cmd.none )

            else
                sendPreferences tell next
    in
    ( asked, Cmd.batch [ store settings, save ] )


idle : Saving
idle =
    { out = False, newer = False, tell = False }


sendPreferences : Bool -> Model -> ( Model, Cmd Msg )
sendPreferences tell model =
    let
        ( keys, request ) =
            KlarApi.savePreferences model.settings model.keys
    in
    ( { model | keys = keys, saving = { out = True, newer = False, tell = tell } }
    , Transport.send (locale model) request PreferencesSaved
    )


{-| A choice that did not reach the server stays in the browser; the next one sends all three again.
-}
preferencesSaved : KlarApi.Reply () -> Model -> ( Model, Cmd Msg )
preferencesSaved reply model =
    let
        ( keys, result ) =
            KlarApi.settle reply model.keys

        settled =
            { model | keys = keys, saving = idle }
    in
    if Ui.expired result then
        endSession True ( settled, Cmd.none )

    else if model.saving.newer then
        sendPreferences model.saving.tell settled

    else
        case result of
            Ok () ->
                if model.saving.tell then
                    ( { settled | notice = Just ( Theme.Success, Copy.settingsSaved (locale model) ) }, Cmd.none )

                else
                    ( settled, Cmd.none )

            Err _ ->
                ( { settled | notice = Just ( Theme.Warning, Copy.settingsSaveFailed (locale model) ) }, Cmd.none )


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
                , Page.SignIn.view model.settings (Shell.signedOutNotice (locale model) model.ended problem) model.signIn |> Html.map SignInMsg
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
                    (Live.view LiveMsg model.settings model.live ++ Shell.actions model.settings SignOut)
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
