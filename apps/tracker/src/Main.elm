port module Main exposing (main)

{-| Flags, session, the shell and the dispatch of routes to pages. Every page has its own
module; Main only holds what is shared between them. One port keeps the preferences in
`localStorage` (COMMON 1.14).
-}

import Api exposing (Failure, Session)
import Api.Views
import AppView
import Browser
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Events
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Navigation exposing (Entry(..))
import Page.Board as Board
import Page.Dashboard as Dashboard
import Page.Issue as Issue
import Page.IssueForm as IssueForm
import Page.Issues as Issues
import Page.Logs as Logs
import Page.MyIssues as MyIssues
import Page.Projects as Projects
import Page.QuickCreate as QuickCreate
import Page.Search as Search
import Page.Settings as PageSettings
import Page.SignIn as SignIn
import Page.Sprints as Sprints
import Page.Views as PageViews
import Pages exposing (Pages)
import Palette
import Preferences
import Route exposing (ProjectsTarget(..), Route(..), SprintsTarget(..))
import Shortcuts exposing (Target(..))
import Time
import Types exposing (Model, Msg(..), SessionState(..), context, draftFor, draftTaken, languageOf, localeOf, recentAfter, sessionOf, shortcutsOf)
import Url exposing (Url)


port savePreferences : String -> Cmd msg


main : Program D.Value Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = AppView.view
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
        , listKeysSub model
        ]


{-| The keys of a selection in a list (s, a, p, l open the bulk edit).
-}
listKeysSub : Model -> Sub Msg
listKeysSub model =
    case ( model.route, model.pages.issues, model.pages.my ) of
        ( BacklogRoute, Just page, _ ) ->
            Sub.map IssuesMsg (Issues.subscriptions (context model) page)

        ( MyRoute _, _, Just page ) ->
            Sub.map MyMsg (Issues.subscriptions (context model) page)

        _ ->
            Sub.none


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
      , views = []
      }
    , Cmd.batch [ Api.getIn (languageOf settings) "session" Api.sessionDecoder SessionReply, Cmd.map SignInMsg signInCmd ]
    )


{-| The list the person came from, kept while issues are opened one after the other (`[` and `]`
walk it); any other move forgets it.
-}
listKeysAfter : Model -> Route -> List String
listKeysAfter model target =
    case ( model.route, target ) of
        ( BacklogRoute, IssueRoute _ ) ->
            Maybe.map Issues.visibleKeys model.pages.issues |> Maybe.withDefault []

        ( MyRoute _, IssueRoute _ ) ->
            Maybe.map Issues.visibleKeys model.pages.my |> Maybe.withDefault []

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
            { model | shell = AppShell.setPage (Navigation.entries (localeOf model) session model.views) (Navigation.entryOf model.route |> Maybe.withDefault EntryBacklog) model.shell }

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

        MyRoute tab ->
            let
                ( page, cmd, outs ) =
                    MyIssues.init tab ctx

                ( entered, outCmd ) =
                    carryOut outs { model | pages = (\p -> { p | my = Just page }) model.pages }
            in
            ( entered, Cmd.batch [ Cmd.map MyMsg cmd, outCmd ] )

        ViewsRoute ->
            into ViewsMsg (\p s -> { s | views = Just p }) model PageViews.init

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
            into BoardMsg (\p s -> { s | board = Just p }) model (Board.init ctx.keySeed ctx.currentProject)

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

        MyMsg inner ->
            step .my (\p s -> { s | my = Just p }) MyMsg Issues.update inner model

        ViewsMsg inner ->
            step .views (\p s -> { s | views = Just p }) ViewsMsg PageViews.update inner model

        ViewsLoaded (Ok records) ->
            ( withNav { model | views = records }, Cmd.none )

        ViewsLoaded (Err _) ->
            ( model, Cmd.none )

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
            ( model, Nav.pushUrl model.key (addressOfTarget model target) )

        UndoNewest ->
            -- The newest live Undo: today the issue page's last change; bulk edits join in S17.
            case ( model.route, model.pages.issue ) of
                ( IssueRoute _, Just _ ) ->
                    update (IssueMsg Issue.undoMsg) model

                ( BacklogRoute, _ ) ->
                    update (IssuesMsg Issues.undoMsg) model

                ( MyRoute _, _ ) ->
                    update (MyMsg Issues.undoMsg) model

                _ ->
                    ( model, Cmd.none )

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

                    ( MyRoute a, MyRoute b, _ ) ->
                        if a == b && model.pages.my /= Nothing then
                            step .my (\p s -> { s | my = Just p }) MyMsg Issues.update (Issues.addressChanged moved.query) moved

                        else
                            enterRoute (clearPages moved)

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
                                Route.href m.route

                             else
                                Route.href m.route ++ "?" ++ query
                            )
                        ]
                    )

                RefreshViews ->
                    ( m, Cmd.batch [ cmd, loadViews ] )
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
    let
        ( entered, enterCmd ) =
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
    in
    -- An address opened directly (an issue of API) makes its project current, as a link inside the app does.
    trackProject entered |> Tuple.mapSecond (\c -> Cmd.batch [ enterCmd, c, loadViews ])


{-| The views of the person for the navigation: the first five of their own.
-}
loadViews : Cmd Msg
loadViews =
    Api.get "views?scope=issues" Api.Views.listDecoder ViewsLoaded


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


{-| Where a `g` sequence goes: the project-bound ones need a current project, else the projects.
`g l` is the open issues of the current project in All issues.
-}
addressOfTarget : Model -> Target -> String
addressOfTarget model target =
    let
        withProject toAddress =
            case (context model).currentProject of
                Just key ->
                    toAddress key

                Nothing ->
                    Route.href (ProjectsRoute ProjectsListing)
    in
    case target of
        Dashboard ->
            Route.href (Maybe.map Navigation.home (sessionOf model) |> Maybe.withDefault DashboardRoute)

        Backlog ->
            withProject (\key -> Route.issuesWhere [ ( "project", key ), ( "category", "open" ) ])

        Board ->
            withProject (\_ -> Route.href BoardRoute)

        Sprints ->
            withProject (\_ -> Route.href (SprintsRoute SprintsListing))

        Projects ->
            Route.href (ProjectsRoute ProjectsListing)

        Activity ->
            Route.href ActivityRoute

        Audit ->
            Route.href AuditRoute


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
