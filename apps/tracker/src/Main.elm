port module Main exposing (main)

{-| Flags, session, the shell and the dispatch of routes to pages. Every page has its own
module; Main only holds what is shared between them. One port keeps the preferences in
`localStorage` (COMMON 1.14).
-}

import Api exposing (DemoUser, Failure, Session)
import Browser
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy
import Copy.Frame as CopyFrame
import Events
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.SideNav as SideNav
import Klar.Spinner as Spinner
import Klar.Theme as Theme
import Navigation exposing (Entry(..))
import Page.Board as Board
import Page.Dashboard as Dashboard
import Page.Issue as Issue
import Page.IssueForm as IssueForm
import Page.Issues as Issues
import Page.Logs as Logs
import Page.NotFound as NotFound
import Page.Projects as Projects
import Page.QuickCreate as QuickCreate
import Page.Search as Search
import Page.Settings as PageSettings
import Page.SignIn as SignIn
import Page.Sprints as Sprints
import Pages exposing (Pages)
import Palette
import Preferences
import Route exposing (ProjectsTarget(..), Route(..), SprintsTarget(..))
import Shortcuts exposing (Target(..))
import Time
import Url exposing (Url)
import UserMenu


port savePreferences : String -> Cmd msg



-- MODEL


type SessionState
    = Checking
    | SignedOut
    | SignedIn Session


type alias Model =
    { key : Nav.Key
    , seed : String
    , route : Route
    , query : String
    , shell : AppShell.State Entry
    , settings : Settings
    , session : SessionState
    , signIn : SignIn.Model
    , userMenu : Menu.State
    , sequence : Int
    , pages : Pages
    , listKeys : List String
    , notice : Maybe String
    , guard : LeaveGuard.Guard () Route
    , draft : Maybe ( String, E.Value )
    , quick : QuickCreate.Model
    , shortcuts : Shortcut.State
    , palette : Palette.Model
    , help : ShortcutHelp.State
    , recent : List String
    }


type Msg
    = ShellMsg AppShell.Msg
    | SessionReply (Result Failure Session)
    | SignInMsg SignIn.Msg
    | SignOut
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | SignedOutReply (Result Failure ())
    | UserMenuMsg Menu.Msg
    | SwitchDemoUser String
    | SwitchedUser (Result Failure Session)
    | IssuesMsg Issues.Msg
    | IssueMsg Issue.Msg
    | IssueFormMsg IssueForm.Msg
    | QuickMsg QuickCreate.Msg
    | ShortcutMsg Shortcut.Msg
    | OpenQuick
    | OpenPalette
    | OpenHelp
    | PaletteMsg Palette.Msg
    | HelpMsg ShortcutHelp.Msg
    | GoTarget Target
    | FocusSearch
    | SearchMsg Search.Msg
    | ProjectStored (Result Failure ())
    | NoOp
    | ProjectsMsg Projects.Msg
    | SprintsMsg Sprints.Msg
    | BoardMsg Board.Msg
    | DashboardMsg Dashboard.Msg
    | LogsMsg Logs.Msg
    | SettingsMsg PageSettings.Msg
    | PreferencesSaved (Result Failure D.Value)
    | DismissNotice
    | Tick Time.Posix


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


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Time.every 60000 Tick
        , Shortcut.subscription ShortcutMsg (shortcutsOf model) model.shortcuts
        , case ( model.route, model.pages.issue ) of
            ( IssueRoute _, Just page ) ->
                Sub.map IssueMsg (Issue.subscriptions page)

            _ ->
                Sub.none
        ]


{-| The one list of the keys of the frame (`Shortcuts.all`); the issue page adds its own.
-}
shortcutsOf : Model -> List (Shortcut.Shortcut Msg)
shortcutsOf model =
    Shortcuts.all (localeOf model)
        { palette = OpenPalette, help = OpenHelp, create = OpenQuick, search = FocusSearch, go = GoTarget }


seedOf : D.Value -> String
seedOf flags =
    D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "page"


init : D.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        settings =
            Preferences.fromFlags flags

        ( signIn, signInCmd ) =
            SignIn.init
    in
    ( { key = key
      , seed = D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "page"
      , route = Route.parse url
      , query = Maybe.withDefault "" url.query
      , shell = AppShell.init { id = "tracker-shell", key = key, url = url }
      , settings = settings
      , session = Checking
      , signIn = signIn
      , userMenu = Menu.init "user-menu"
      , sequence = 0
      , pages = Pages.none
      , listKeys = []
      , notice = Nothing
      , guard = LeaveGuard.initAt "leave-guard" key Route.parse url
      , draft = Nothing
      , quick = QuickCreate.init (seedOf flags ++ "-quick")
      , shortcuts = Shortcut.init
      , palette = Palette.init
      , help = ShortcutHelp.init "shortcut-help"
      , recent = []
      }
    , Cmd.batch [ Api.getIn (languageOf settings) "session" Api.sessionDecoder SessionReply, Cmd.map SignInMsg signInCmd ]
    )


localeOf : Model -> Locale
localeOf model =
    Settings.locale model.settings


languageOf : Settings -> String
languageOf settings =
    Locale.toCode (Settings.locale settings)


sessionOf : Model -> Maybe Session
sessionOf model =
    case model.session of
        SignedIn session ->
            Just session

        _ ->
            Nothing


{-| The keys of a page instance start with the key seed, so no two pages share a key.
-}
context : Model -> Context
context model =
    let
        made =
            Context.make model.settings (sessionOf model) (model.seed ++ "-p" ++ String.fromInt model.sequence ++ "-") model.query
    in
    { made | listKeys = model.listKeys }


{-| The list the person came from, kept while issues are opened one after the other (`[` and `]`
walk it); any other move forgets it.
-}
listKeysAfter : Model -> Route -> List String
listKeysAfter model target =
    case ( model.route, target ) of
        ( BacklogRoute, IssueRoute _ ) ->
            Maybe.map Issues.visibleKeys model.pages.issues |> Maybe.withDefault []

        ( IssueRoute _, IssueRoute _ ) ->
            model.listKeys

        _ ->
            []


clearPages : Model -> Model
clearPages model =
    { model | pages = Pages.none }


{-| The shell marks the entry of the route.
-}
withNav : Model -> Model
withNav model =
    case sessionOf model of
        Just session ->
            { model | shell = AppShell.setPage (Navigation.entries (localeOf model) session) (Navigation.entryOf model.route |> Maybe.withDefault EntryBacklog) model.shell }

        Nothing ->
            model



-- ENTERING A ROUTE


{-| What a route needs once the person is known: a fresh page model and its first requests.
-}
enterRoute : Model -> ( Model, Cmd Msg )
enterRoute model0 =
    let
        model =
            { model0 | sequence = model0.sequence + 1, guard = LeaveGuard.setDirty () False model0.guard }

        ctx =
            context model
    in
    case model.route of
        BacklogRoute ->
            let
                ( page, cmd, outs ) =
                    Issues.init ctx

                ( entered, outCmd ) =
                    carryOut outs { model | pages = (\p -> { p | issues = Just page }) model.pages }
            in
            ( entered, Cmd.batch [ Cmd.map IssuesMsg cmd, outCmd ] )

        IssueRoute issueKey ->
            into IssueMsg (\p s -> { s | issue = Just p }) model (Issue.init ctx issueKey)

        NewIssueRoute ->
            into IssueFormMsg (\p s -> { s | issueForm = Just p }) (draftTaken model) (IssueForm.init ctx IssueForm.Create (draftFor model))

        EditIssueRoute issueKey ->
            into IssueFormMsg (\p s -> { s | issueForm = Just p }) (draftTaken model) (IssueForm.init ctx (IssueForm.Edit issueKey) (draftFor model))

        ProjectsRoute target ->
            into ProjectsMsg (\p s -> { s | projects = Just p }) model (Projects.init ctx target)

        SprintsRoute target ->
            into SprintsMsg (\p s -> { s | sprints = Just p }) model (Sprints.init ctx target)

        DashboardRoute ->
            into DashboardMsg (\p s -> { s | dashboard = Just p }) model Dashboard.init

        BoardRoute ->
            into BoardMsg (\p s -> { s | board = Just p }) model (Board.init ctx.keySeed)

        AuditRoute ->
            into LogsMsg (\p s -> { s | logs = Just p }) model (Logs.init Logs.Audit)

        ActivityRoute ->
            into LogsMsg (\p s -> { s | logs = Just p }) model (Logs.init Logs.Feed)

        SearchRoute ->
            into SearchMsg (\p s -> { s | search = Just p }) model (Search.init ctx)

        SettingsRoute ->
            ( model, Cmd.none )

        NotFoundRoute ->
            ( model, Cmd.none )


into : (pmsg -> Msg) -> (page -> Pages -> Pages) -> Model -> ( page, Cmd pmsg ) -> ( Model, Cmd Msg )
into toMsg set model ( page, cmd ) =
    ( { model | pages = set page model.pages }, Cmd.map toMsg cmd )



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
                    in
                    if change == LeaveGuard.Unchanged then
                        -- Back or Forward with unsaved work: the page stays and the guard asks.
                        ( { model | shell = shell, guard = guard }, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ] )

                    else
                        enterAddress url { model | guard = guard } shell (Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ])

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

        LinkClicked (Browser.Internal url) ->
            case LeaveGuard.request (Route.parse url) model.guard of
                LeaveGuard.Proceed _ ->
                    followLink (Browser.Internal url) model

                LeaveGuard.Hold guard cmd ->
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
                    -- "Leave": the unsaved description is given up with the page.
                    ( { model | guard = guard }
                    , Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow Route.href answer guard ]
                    )

                Nothing ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        SessionReply (Ok session) ->
            signedIn session model

        SessionReply (Err _) ->
            ( { model | session = SignedOut }, Cmd.none )

        SignInMsg inner ->
            let
                ( signIn, cmd, session ) =
                    SignIn.update (context model) inner model.signIn

                moved =
                    { model | signIn = signIn }
            in
            case session of
                Just ok ->
                    let
                        ( next, enterCmd ) =
                            signedIn ok moved
                    in
                    ( next, Cmd.batch [ Cmd.map SignInMsg cmd, enterCmd ] )

                Nothing ->
                    ( moved, Cmd.map SignInMsg cmd )

        SignOut ->
            ( { model | sequence = model.sequence + 1 }
            , Api.sendIn (languageOf model.settings) { method = "DELETE", path = "session", body = Nothing, key = Just (model.seed ++ "-out" ++ String.fromInt model.sequence) } (D.succeed ()) SignedOutReply
            )

        SignedOutReply _ ->
            ( endSession model, Cmd.none )

        UserMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        SwitchDemoUser email ->
            let
                ( closed, closeCmd ) =
                    Menu.close model.userMenu
            in
            ( { model | userMenu = closed }
            , Cmd.batch
                [ Cmd.map UserMenuMsg closeCmd
                , Api.sendIn (languageOf model.settings)
                    { method = "POST", path = "demo-session", body = Just (E.object [ ( "email", E.string email ) ]), key = Nothing }
                    Api.sessionDecoder
                    SwitchedUser
                ]
            )

        SwitchedUser (Ok session) ->
            if Navigation.routeAllowed session model.route then
                signedIn session model

            else
                let
                    ( next, cmd ) =
                        signedIn session { model | route = Navigation.home session }
                in
                ( next, Cmd.batch [ cmd, Nav.replaceUrl model.key (Route.href (Navigation.home session)) ] )

        SwitchedUser (Err failure) ->
            ( { model | notice = Just failure.message }, Cmd.none )

        IssuesMsg inner ->
            step .issues (\p s -> { s | issues = Just p }) IssuesMsg Issues.update inner model

        IssueMsg inner ->
            step .issue (\p s -> { s | issue = Just p }) IssueMsg Issue.update inner model
                |> Tuple.mapFirst guardIssue

        IssueFormMsg inner ->
            step .issueForm (\p s -> { s | issueForm = Just p }) IssueFormMsg (\ctx i p -> Events.outs IssueForm.update ctx i p (Events.issueFormOuts (Settings.locale ctx.settings))) inner model
                |> Tuple.mapFirst guardForm

        QuickMsg inner ->
            let
                ( quick, cmd, event ) =
                    QuickCreate.update (context model) inner model.quick

                ( done, doneCmd ) =
                    carryOut (Events.quickOuts (localeOf model) event) { model | quick = quick }
            in
            ( done, Cmd.batch [ Cmd.map QuickMsg cmd, doneCmd ] )

        ShortcutMsg inner ->
            let
                ( shortcuts, fired ) =
                    Shortcut.update (shortcutsOf model) inner model.shortcuts
            in
            case fired of
                Just next ->
                    update next { model | shortcuts = shortcuts }

                Nothing ->
                    ( { model | shortcuts = shortcuts }, Cmd.none )

        OpenQuick ->
            if sessionOf model /= Nothing && (context model).can "issue.create" then
                let
                    ( quick, cmd ) =
                        QuickCreate.open (context model) model.quick
                in
                ( { model | quick = quick }, Cmd.map QuickMsg cmd )

            else
                ( model, Cmd.none )

        OpenPalette ->
            if sessionOf model == Nothing then
                ( model, Cmd.none )

            else
                let
                    ( palette, cmd ) =
                        Palette.open model.palette
                in
                ( { model | palette = palette }, Cmd.map PaletteMsg cmd )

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

        PaletteMsg inner ->
            let
                ( palette, cmd, picked ) =
                    Palette.update (context model) inner model.palette

                moved =
                    { model | palette = palette }
            in
            case picked of
                Just choice ->
                    choose choice moved |> Tuple.mapSecond (\c -> Cmd.batch [ Cmd.map PaletteMsg cmd, c ])

                Nothing ->
                    ( moved, Cmd.map PaletteMsg cmd )

        GoTarget target ->
            ( model, Nav.pushUrl model.key (Route.href (routeOfTarget model target)) )

        FocusSearch ->
            ( model, Klar.focus (Shortcuts.searchBoxOf model.route) NoOp )

        SearchMsg inner ->
            step .search (\p s -> { s | search = Just p }) SearchMsg (\ctx i p -> Events.outs Search.update ctx i p Events.searchOuts) inner model

        ProjectStored _ ->
            ( model, Cmd.none )

        NoOp ->
            ( model, Cmd.none )

        ProjectsMsg inner ->
            step .projects (\p s -> { s | projects = Just p }) ProjectsMsg (\ctx i p -> Events.outs Projects.update ctx i p Events.projectsOuts) inner model

        SprintsMsg inner ->
            step .sprints (\p s -> { s | sprints = Just p }) SprintsMsg (\ctx i p -> Events.outs Sprints.update ctx i p Events.sprintsOuts) inner model

        BoardMsg inner ->
            step .board (\p s -> { s | board = Just p }) BoardMsg (\ctx i p -> Events.outs (\c -> Board.update c.settings) ctx i p Events.boardOuts) inner model

        DashboardMsg inner ->
            step .dashboard (\p s -> { s | dashboard = Just p }) DashboardMsg (\ctx i p -> Events.outs (\_ -> Dashboard.update) ctx i p Events.expiredOuts) inner model

        LogsMsg inner ->
            step .logs (\p s -> { s | logs = Just p }) LogsMsg (\ctx i p -> Events.outs (\_ -> Logs.update) ctx i p Events.expiredOuts) inner model

        SettingsMsg inner ->
            savePrefs { model | settings = PageSettings.apply inner model.settings }

        PreferencesSaved _ ->
            ( model, Cmd.none )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )

        Tick now ->
            ( { model | settings = Settings.withNow now model.settings }, Cmd.none )


followLink : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
followLink request model =
    let
        ( shell, cmd ) =
            AppShell.follow request model.shell
    in
    ( { model | shell = shell }, Cmd.map ShellMsg cmd )


{-| The address changed to a page the guard let through: show its route.
-}
enterAddress : Url -> Model -> AppShell.State Entry -> Cmd Msg -> ( Model, Cmd Msg )
enterAddress url model shell shellCmd =
    let
        moved =
            withNav { model | recent = recentAfter model (Route.parse url), route = Route.parse url, query = Maybe.withDefault "" url.query, shell = shell, listKeys = listKeysAfter model (Route.parse url) }

        ( entered, enterCmd ) =
            if sessionOf model == Nothing then
                ( moved, Cmd.none )

            else
                case ( model.route, moved.route, model.pages.issues ) of
                    ( SearchRoute, SearchRoute, Just _ ) ->
                        ( moved, Cmd.none )

                    ( BacklogRoute, BacklogRoute, Just _ ) ->
                        -- Only the query of the list changed: the list reads it, the page stays.
                        step .issues (\p s -> { s | issues = Just p }) IssuesMsg Issues.update (Issues.addressChanged moved.query) moved

                    _ ->
                        enterRoute (clearPages moved)
    in
    trackProject entered |> Tuple.mapSecond (\c -> Cmd.batch [ shellCmd, enterCmd, c ])


{-| Tell the guard whether the issue page holds unsaved work.
-}
guardIssue : Model -> Model
guardIssue model =
    { model | guard = LeaveGuard.setDirty () (Maybe.map Issue.isDirty model.pages.issue |> Maybe.withDefault False) model.guard }


{-| Tell the guard whether the issue form holds unsaved work.
-}
guardForm : Model -> Model
guardForm model =
    { model | guard = LeaveGuard.setDirty () (Maybe.map IssueForm.isDirty model.pages.issueForm |> Maybe.withDefault False) model.guard }


{-| The draft a lost session kept, when it belongs to the address now entered.
-}
draftFor : Model -> Maybe E.Value
draftFor model =
    case model.draft of
        Just ( address, saved ) ->
            if address == Route.href model.route then
                Just saved

            else
                Nothing

        Nothing ->
            Nothing


draftTaken : Model -> Model
draftTaken model =
    case draftFor model of
        Just _ ->
            { model | draft = Nothing }

        Nothing ->
            model


{-| Run one page's update and carry out what it asks for.
-}
step :
    (Pages -> Maybe page)
    -> (page -> Pages -> Pages)
    -> (pmsg -> Msg)
    -> (Context -> pmsg -> page -> ( page, Cmd pmsg, List Out ))
    -> pmsg
    -> Model
    -> ( Model, Cmd Msg )
step get set toMsg run inner model =
    case get model.pages of
        Just page ->
            let
                ( next, cmd, requests ) =
                    run (context model) inner page

                ( done, doneCmd ) =
                    carryOut requests { model | pages = set next model.pages }
            in
            ( done, Cmd.batch [ Cmd.map toMsg cmd, doneCmd ] )

        Nothing ->
            ( model, Cmd.none )


carryOut : List Out -> Model -> ( Model, Cmd Msg )
carryOut requests model =
    List.foldl
        (\request ( m, cmd ) ->
            case request of
                Notify text ->
                    ( { m | notice = Just text }, cmd )

                Go route ->
                    ( m, Cmd.batch [ cmd, Nav.pushUrl m.key (Route.href route) ] )

                SessionEnded ->
                    ( endSession m, cmd )

                ReplaceAddress address ->
                    ( m, Cmd.batch [ cmd, Nav.replaceUrl m.key address ] )

                KeepDraft saved ->
                    ( { m | draft = Just ( Route.href m.route, saved ) }, cmd )

                ReplaceQuery query ->
                    ( m
                    , Cmd.batch
                        [ cmd
                        , Nav.replaceUrl m.key
                            (if query == "" then
                                Route.href BacklogRoute

                             else
                                Route.href BacklogRoute ++ "?" ++ query
                            )
                        ]
                    )
        )
        ( model, Cmd.none )
        requests


{-| The cookie is gone or was refused: show the sign-in page on the same address, so that
signing in returns to it. The page models go, so no data of the last person stays.
-}
endSession : Model -> Model
endSession model =
    clearPages { model | session = SignedOut, signIn = SignIn.clear model.signIn, notice = Nothing, guard = LeaveGuard.setDirty () False model.guard }


signedIn : Session -> Model -> ( Model, Cmd Msg )
signedIn session model =
    enterRoute
        (withNav
            (clearPages
                { model
                    | session = SignedIn session
                    , settings = Preferences.withSession session model.settings
                    , signIn = SignIn.clear model.signIn
                    , notice = Nothing
                }
            )
        )


savePrefs : Model -> ( Model, Cmd Msg )
savePrefs model =
    ( { model | sequence = model.sequence + 1 }
    , Cmd.batch
        [ savePreferences (E.encode 0 (Settings.encodePreferences model.settings))
        , Api.send
            { method = "PUT"
            , path = "preferences"
            , body = Just (Settings.encodePreferences model.settings)
            , key = Just (model.seed ++ "-pref" ++ String.fromInt model.sequence)
            }
            D.value
            PreferencesSaved
        ]
    )



-- VIEW


view : Model -> Browser.Document Msg
view model =
    let
        ctx =
            context model

        l =
            localeOf model
    in
    case model.session of
        SignedIn session ->
            { title = Route.title l model.route ++ " - " ++ Copy.appName
            , body = [ Klar.stylesheetFor model.settings, appView ctx model session ]
            }

        Checking ->
            { title = Copy.appName
            , body = [ Klar.stylesheetFor model.settings, Spinner.panel [] (Copy.loading l) ]
            }

        SignedOut ->
            { title = Copy.signIn l ++ " - " ++ Copy.appName
            , body = [ Klar.stylesheetFor model.settings, Html.map SignInMsg (SignIn.view ctx model.signIn) ]
            }


appView : Context -> Model -> Session -> Html Msg
appView ctx model session =
    let
        l =
            localeOf model
    in
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand (AppShell.brandLink { name = Copy.appName, href = "/issues", logo = Just (Icon.sized Icon.Large Icon.list) })
        , AppShell.userName session.user.name
        , AppShell.userRole session.user.role
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (Navigation.entries l session), SideNav.settings model.settings ] model.shell)
        , AppShell.pageTitle (Route.title l model.route)
        , AppShell.contentMaxWidth 1600
        , AppShell.overlays (overlaysOf ctx model)
        , AppShell.shortcuts (Shortcut.listen ShortcutMsg (shortcutsOf model) model.shortcuts)
        , AppShell.actions
            [ UserMenu.languageButton model.settings (PageSettings.SetLocale >> SettingsMsg)
            , Button.view [ Button.ghost, Button.small, Button.onClick SignOut, Button.settings model.settings ] (Copy.signOut l)
            ]
        , AppShell.userMenu (userMenuView model session)
        ]
        [ case model.notice of
            Just text ->
                Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings model.settings ] text

            Nothing ->
                Html.text ""
        , pageView ctx model
        ]


pageView : Context -> Model -> Html Msg
pageView ctx model =
    let
        pages =
            model.pages

        logs =
            pageOr pages.logs (Logs.view ctx.settings (ctx.can "audit.read") >> Html.map LogsMsg)
    in
    case model.route of
        BacklogRoute ->
            pageOr pages.issues (Issues.view ctx >> Html.map IssuesMsg)

        IssueRoute _ ->
            pageOr pages.issue (Issue.view ctx >> Html.map IssueMsg)

        NewIssueRoute ->
            pageOr pages.issueForm (IssueForm.view ctx >> Html.map IssueFormMsg)

        EditIssueRoute _ ->
            pageOr pages.issueForm (IssueForm.view ctx >> Html.map IssueFormMsg)

        ProjectsRoute _ ->
            pageOr pages.projects (Projects.view ctx >> Html.map ProjectsMsg)

        SprintsRoute _ ->
            pageOr pages.sprints (Sprints.view ctx >> Html.map SprintsMsg)

        DashboardRoute ->
            pageOr pages.dashboard (Dashboard.view ctx.settings >> Html.map DashboardMsg)

        AuditRoute ->
            logs

        ActivityRoute ->
            logs

        BoardRoute ->
            pageOr pages.board (Board.view ctx.settings (ctx.can "board.move") >> Html.map BoardMsg)

        SearchRoute ->
            pageOr pages.search (Search.view ctx >> Html.map SearchMsg)

        SettingsRoute ->
            Html.map SettingsMsg (PageSettings.view ctx)

        NotFoundRoute ->
            NotFound.view ctx


pageOr : Maybe a -> (a -> Html Msg) -> Html Msg
pageOr page toHtml =
    case page of
        Just value ->
            toHtml value

        Nothing ->
            Html.text ""


overlaysOf : Context -> Model -> List (Overlay Msg)
overlaysOf ctx model =
    LeaveGuard.view GuardMsg [ LeaveGuard.settings ctx.settings ] model.guard
        :: Overlay.map QuickMsg (QuickCreate.overlay ctx model.quick)
        :: Overlay.map PaletteMsg (Palette.overlay ctx (paletteInput model) model.palette)
        :: ShortcutHelp.view HelpMsg [ ShortcutHelp.title (CopyFrame.commandsHelp (localeOf model)), ShortcutHelp.settings ctx.settings, ShortcutHelp.extra (issueKeys model) ] (shortcutsOf model) model.help
        :: pageOverlays ctx model


pageOverlays : Context -> Model -> List (Overlay Msg)
pageOverlays ctx model =
    case ( model.route, model.pages.issues, model.pages.sprints ) of
        ( IssueRoute _, _, _ ) ->
            case model.pages.issue of
                Just page ->
                    List.map (Overlay.map IssueMsg) (Issue.overlays ctx page)

                Nothing ->
                    []

        ( BacklogRoute, Just page, _ ) ->
            List.map (Overlay.map IssuesMsg) (Issues.overlays ctx page)

        ( SprintsRoute _, _, Just page ) ->
            List.map (Overlay.map SprintsMsg) (Sprints.overlays ctx page)

        _ ->
            []


userMenuView : Model -> Session -> Html Msg
userMenuView model session =
    UserMenu.view { toMsg = UserMenuMsg, switch = SwitchDemoUser, signOut = SignOut }
        model.settings
        (localeOf model)
        session
        model.signIn.demoUsers
        model.userMenu


{-| What the palette needs of the page behind it.
-}
paletteInput : Model -> Palette.Input
paletteInput model =
    { allowed = \route -> Maybe.map (\session -> Navigation.routeAllowed session route) (sessionOf model) |> Maybe.withDefault False
    , issue =
        case ( model.route, model.pages.issue ) of
            ( IssueRoute _, Just page ) ->
                Issue.commands page

            _ ->
                Nothing
    , recent = model.recent
    }


{-| The keys of the issue page, for the help sheet only while an issue is open.
-}
issueKeys : Model -> List { group : String, label : String, keys : Shortcut.Keys }
issueKeys model =
    case model.route of
        IssueRoute _ ->
            Issue.shortcutHints

        _ ->
            []


{-| Where a `g` sequence goes: the project-bound ones need a current project, else the projects.
-}
routeOfTarget : Model -> Target -> Route
routeOfTarget model target =
    let
        withProject route =
            case (context model).currentProject of
                Just _ ->
                    route

                Nothing ->
                    ProjectsRoute ProjectsListing
    in
    case target of
        Dashboard ->
            Maybe.map Navigation.home (sessionOf model) |> Maybe.withDefault DashboardRoute

        Backlog ->
            BacklogRoute

        Board ->
            withProject BoardRoute

        Sprints ->
            withProject (SprintsRoute SprintsListing)

        Projects ->
            ProjectsRoute ProjectsListing

        Activity ->
            ActivityRoute

        Audit ->
            AuditRoute


{-| What a pick in the palette does.
-}
choose : Palette.Choice -> Model -> ( Model, Cmd Msg )
choose choice model =
    case choice of
        Palette.GoRoute route ->
            ( model, Nav.pushUrl model.key (Route.href route) )

        Palette.GoTarget target ->
            update (GoTarget target) model

        Palette.Create ->
            update OpenQuick model

        Palette.Help ->
            update OpenHelp model

        Palette.SeeAll text ->
            ( model, Nav.pushUrl model.key (Route.href SearchRoute ++ "?q=" ++ Url.percentEncode text) )

        Palette.OnIssue inner ->
            update (IssueMsg inner) model

        Palette.Switch key ->
            let
                session =
                    Maybe.map (\x -> { x | currentProject = Just key }) (sessionOf model)
            in
            ( { model | session = Maybe.map SignedIn session |> Maybe.withDefault model.session }
            , Cmd.batch
                [ storeProject model key
                , Nav.pushUrl model.key (Route.href BoardRoute)
                ]
            )


storeProject : Model -> String -> Cmd Msg
storeProject model key =
    Api.send
        { method = "PUT", path = "session/project", body = Just (E.object [ ( "project", E.string key ) ]), key = Just (model.seed ++ "-proj" ++ String.fromInt model.sequence ++ key) }
        (D.succeed ())
        ProjectStored


{-| The last issues opened, newest first.
-}
recentAfter : Model -> Route -> List String
recentAfter model route =
    case route of
        IssueRoute key ->
            key :: List.filter (\k -> k /= key) model.recent |> List.take 5

        _ ->
            model.recent


{-| A project route for another project than the current one makes it current, here and on the server.
-}
trackProject : Model -> ( Model, Cmd Msg )
trackProject model =
    case sessionOf model of
        Just session ->
            case Navigation.currentProject session.currentProject model.route of
                Just key ->
                    if Just key /= session.currentProject then
                        ( { model | session = SignedIn { session | currentProject = Just key } }, storeProject model key )

                    else
                        ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        Nothing ->
            ( model, Cmd.none )
