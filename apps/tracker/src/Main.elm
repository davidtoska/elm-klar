port module Main exposing (main)

{-| Flags, session, the shell and the dispatch of routes to pages. Every page has its own
module; Main only holds what is shared between them. One port keeps the preferences in
`localStorage` (COMMON 1.14).
-}

import Api exposing (Session)
import AppView
import Browser
import Browser.Navigation as Nav
import Copy
import Copy.Failure
import Driver exposing (addressOfTarget, carryOut, clearPages, endSession, enterRoute, forget, guardAccount, guardForm, guardIssue, guardProjects, guardWorkspace, listKeysAfter, listReturnAfter, loadViews, sayRefused, signedOut, step, storeProject, trackProject, withNav)
import Events
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.ConfirmDialog as ConfirmDialog
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Toast as Toast
import Live
import LiveGlue
import Navigation exposing (Entry)
import Page.Account as Account
import Page.Admin as Admin
import Page.Backlog as Backlog
import Page.Board as Board
import Page.Home as Home
import Page.Issue as Issue
import Page.IssueForm as IssueForm
import Page.Issues as Issues
import Page.Logs as Logs
import Page.Projects as Projects
import Page.QuickCreate as QuickCreate
import Page.Release as Release
import Page.ReportVelocity as ReportVelocity
import Page.Search as Search
import Page.Settings as PageSettings
import Page.SignIn as SignIn
import Page.Sprints as Sprints
import Page.Sprints.Report as SprintReport
import Page.Sprints.Types as SprintsT
import Page.Views as PageViews
import Page.Workspace as Workspace
import Pages
import Palette
import Preferences
import Route exposing (Route(..))
import Shortcuts
import Subs
import Time
import Transport
import Types exposing (Mark, Model, Msg(..), SessionState(..), context, isOfPage, isOfSession, languageOf, localeOf, recentAfter, sessionOf, shortcutsOf)
import Url exposing (Url)


port savePreferences : String -> Cmd msg


port printPage : () -> Cmd msg


port setLang : String -> Cmd msg


main : Program D.Value Model Msg
main =
    Browser.application
        { init = init
        , update = updateWithLang
        , view = AppView.view
        , subscriptions = Subs.subscriptions
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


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
      , seed = seedOf flags
      , keys = KlarApi.keys (seedOf flags ++ "-main")
      , person = 0
      , signIns = 0
      , owner = Nothing
      , leaving = False
      , route = Route.parse url
      , query = Maybe.withDefault "" url.query
      , shell = AppShell.init { id = "tracker-shell", key = key, url = url }
      , settings = settings
      , browser = Preferences.fromBrowser flags
      , session = Checking
      , signIn = signIn
      , userMenu = Menu.init "user-menu"
      , sequence = 0
      , pages = Pages.none
      , listKeys = []
      , listReturn = ""
      , notice = Nothing
      , refusals = Toast.init "refusals"
      , guard = LeaveGuard.initAt "leave-guard" key Route.parse url
      , draft = Nothing
      , quick = QuickCreate.init (seedOf flags ++ "-quick0")
      , shortcuts = Shortcut.init
      , palette = Palette.init
      , help = ShortcutHelp.init "shortcut-help"
      , recent = []
      , views = []
      , live = Live.blank ""
      , refreshAsk = ConfirmDialog.init "refresh-ask"
      }
    , Cmd.batch
        [ setLang (languageOf settings)
        , Transport.send (Settings.locale settings) (KlarApi.get (Api.basePath ++ "session") Api.sessionDecoder) SessionReply
        , Cmd.map SignInMsg signInCmd
        ]
    )



-- UPDATE


{-| Keeps the html lang attribute in step with the language setting (RECIPES 21).
-}
updateWithLang : Msg -> Model -> ( Model, Cmd Msg )
updateWithLang msg model =
    let
        ( next, cmd ) =
            update msg model
    in
    if languageOf next.settings == languageOf model.settings then
        ( next, cmd )

    else
        ( next, Cmd.batch [ cmd, setLang (languageOf next.settings) ] )


{-| Every command says who asked and in which session, so that an answer to somebody else, or to a session
that is over, is known when it comes (`From`).
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        ( next, cmd ) =
            handle msg model
    in
    ( next, Cmd.map (From { person = next.person, signIns = next.signIns, sequence = next.sequence }) cmd )


{-| An answer to what was asked before the last sign-in, or by somebody who has left. The pages were entered
anew since, so they do not wait for it; neither may it end the session that began. The dialog for a new issue
and the palette stay open for the same person, and hear their answers.
-}
late : Mark -> Msg -> Model -> ( Model, Cmd Msg )
late mark msg model =
    case msg of
        SignedOutReply reply ->
            ( settled reply model, Cmd.none )

        ProjectStored _ reply ->
            ( settled reply model, Cmd.none )

        PreferencesSaved reply ->
            ( settled reply model, Cmd.none )

        QuickMsg _ ->
            ifSame mark msg model

        PaletteMsg _ ->
            ifSame mark msg model

        _ ->
            if isOfSession msg then
                ( model, Cmd.none )

            else
                handle msg model


ifSame : Mark -> Msg -> Model -> ( Model, Cmd Msg )
ifSame mark msg model =
    if mark.person /= model.person then
        ( model, Cmd.none )

    else
        let
            ( next, cmd ) =
                handle msg { model | leaving = False }
        in
        if sessionOf model /= Nothing && sessionOf next == Nothing then
            -- the 401 of the session before
            ( { model | quick = next.quick, palette = next.palette }, Cmd.none )

        else
            ( { next | leaving = model.leaving }, cmd )


{-| The keys of the frame after an answer that says nothing else.
-}
settled : KlarApi.Reply a -> Model -> Model
settled reply model =
    Tuple.first (Api.settle reply model)


{-| Why the sign-out was refused. A session that had ended already is as good as signed out.
-}
refusal : KlarApi.Reply () -> Model -> Maybe Remote.Problem
refusal reply model =
    case Api.settle reply model of
        ( _, Err problem ) ->
            if KlarApi.sessionEnded problem then
                Nothing

            else
                Just problem

        ( _, Ok () ) ->
            Nothing


handle : Msg -> Model -> ( Model, Cmd Msg )
handle msg model =
    case msg of
        From mark inner ->
            if mark.sequence /= model.sequence && isOfPage inner then
                -- The page was left: its answer must not mark another form as saved, or leave it.
                ( model, Cmd.none )

            else if mark.person == model.person && mark.signIns == model.signIns then
                handle inner model

            else
                late mark inner model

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
                    -- "Leave": the unsaved description is given up with the page, and so is the focus in it
                    -- (the next issue has a control with the same id).
                    ( { model | guard = guard }
                    , Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow Route.href answer guard ]
                    )
                        |> toContent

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
            let
                ( keys, request ) =
                    KlarApi.writeAnew { method = "DELETE", url = Api.basePath ++ "session", body = Nothing } (D.succeed ()) model.keys
            in
            ( { model | keys = keys, leaving = True }, Transport.send (localeOf model) request SignedOutReply )

        SignedOutReply reply ->
            case refusal reply model of
                Just problem ->
                    -- The session is still open on the server, so the page stays.
                    sayRefused (Copy.stillSignedIn (localeOf model) ++ " " ++ Copy.Failure.message (localeOf model) problem) (settled reply { model | leaving = False })

                Nothing ->
                    -- The person chose to leave: nothing waits for them.
                    ( signedOut (forget (settled reply model)), Cmd.none )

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
                , Transport.send (localeOf model)
                    (KlarApi.query (Api.basePath ++ "demo-session") (E.object [ ( "email", E.string email ) ]) Api.sessionDecoder)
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

        SwitchedUser (Err problem) ->
            Driver.sayRefused (Copy.Failure.message (localeOf model) problem) model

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

                after =
                    ( done, Cmd.batch [ Cmd.map QuickMsg cmd, doneCmd ] )
            in
            -- The dialog gives the focus back by id, and the page it leads to may have a control with that id.
            if QuickCreate.leads event then
                toContent after

            else
                after

        ShortcutMsg inner ->
            let
                ( shortcuts, fired ) =
                    Shortcut.update (shortcutsOf model) inner model.shortcuts
            in
            case fired of
                Just next ->
                    handle next { model | shortcuts = shortcuts }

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
                    handle (IssueMsg Issue.undoMsg) model

                ( BacklogRoute, _ ) ->
                    handle (IssuesMsg Issues.undoMsg) model

                ( MyRoute _, _ ) ->
                    handle (MyMsg Issues.undoMsg) model

                _ ->
                    ( model, Cmd.none )

        FocusSearch ->
            ( model, Klar.focus (Shortcuts.searchBoxOf model.route) NoOp )

        SearchMsg inner ->
            step .search (\p s -> { s | search = Just p }) SearchMsg (\ctx i p -> Events.outs Search.update ctx i p Events.searchOuts) inner model

        ProjectStored before reply ->
            case Api.settle reply model of
                ( next, Err problem ) ->
                    -- The server knows no such project (a mistyped address, an archived one): the one before stays.
                    ( if Remote.kind problem == Remote.validation then
                        withNav { next | session = Maybe.map (\s -> SignedIn { s | currentProject = before }) (sessionOf next) |> Maybe.withDefault next.session }

                      else
                        next
                    , Cmd.none
                    )

                ( next, Ok () ) ->
                    ( next, Cmd.none )

        NoOp ->
            ( model, Cmd.none )

        ProjectsMsg (Projects.ReleaseMsg Release.PrintNow) ->
            ( model, printPage () )

        ProjectsMsg inner ->
            step .projects (\p s -> { s | projects = Just p }) ProjectsMsg (\ctx i p -> Events.outs Projects.update ctx i p Events.projectsOuts) inner model
                |> Tuple.mapFirst guardProjects

        SprintsMsg (SprintsT.ReportMsg SprintReport.PrintNow) ->
            ( model, printPage () )

        SprintsMsg inner ->
            step .sprints (\p s -> { s | sprints = Just p }) SprintsMsg (\ctx i p -> Events.outs Sprints.update ctx i p Events.sprintsOuts) inner model

        BoardMsg inner ->
            step .board (\p s -> { s | board = Just p }) BoardMsg (\ctx i p -> Events.outs Board.update ctx i p Events.boardOuts) inner model

        BacklogMsg inner ->
            step .backlog (\p s -> { s | backlog = Just p }) BacklogMsg (\ctx i p -> Events.outs Backlog.update ctx i p Events.backlogOuts) inner model

        DashboardMsg inner ->
            step .dashboard (\p s -> { s | dashboard = Just p }) DashboardMsg (\ctx i p -> Events.outs (\_ -> Home.update) ctx i p Events.homeOuts) inner model

        VelocityMsg inner ->
            step .velocity (\p s -> { s | velocity = Just p }) VelocityMsg (\ctx i p -> Events.outs (\_ -> ReportVelocity.update) ctx i p Events.expiredOuts) inner model

        WorkspaceMsg inner ->
            step .workspace (\p s -> { s | workspace = Just p }) WorkspaceMsg Workspace.update inner model
                |> Tuple.mapFirst guardWorkspace

        LogsMsg inner ->
            step .logs (\p s -> { s | logs = Just p }) LogsMsg (\ctx i p -> Events.outs (\_ -> Logs.update) ctx i p Events.expiredOuts) inner model

        SettingsMsg inner ->
            savePrefs { model | settings = PageSettings.apply inner model.settings }

        AccountMsg inner ->
            step .account (\p s -> { s | account = Just p }) AccountMsg Account.update inner model
                |> Tuple.mapFirst guardAccount

        AdminMsg inner ->
            step .admin (\p s -> { s | admin = Just p }) AdminMsg Admin.update inner model

        LiveMsg inner ->
            let
                ( live, cmd, events ) =
                    Live.update (localeOf model) inner model.live
            in
            LiveGlue.apply events { model | live = live } |> Tuple.mapSecond (\extra -> Cmd.batch [ Cmd.map LiveMsg cmd, extra ])

        RefreshPage ->
            case ( model.route, model.pages.issue |> Maybe.andThen Issue.refreshMsg ) of
                ( IssueRoute _, Just inner ) ->
                    handle (IssueMsg inner) { model | live = Live.clearStale model.live } |> toContent

                _ ->
                    if LeaveGuard.isDirty model.guard then
                        let
                            ( ask, cmd ) =
                                ConfirmDialog.open "stale-refresh" model.refreshAsk
                        in
                        ( { model | refreshAsk = ask }, Cmd.map RefreshAskMsg cmd )

                    else
                        handle RefreshAnyway model

        RefreshAskMsg inner ->
            let
                ( ask, cmd ) =
                    ConfirmDialog.update inner model.refreshAsk
            in
            ( { model | refreshAsk = ask }, Cmd.map RefreshAskMsg cmd )

        RefreshAnyway ->
            enterRoute (clearPages { model | refreshAsk = Tuple.first (ConfirmDialog.close model.refreshAsk) }) |> toContent

        PreferencesSaved reply ->
            case Api.settle reply model of
                ( next, Ok () ) ->
                    ( next, Cmd.none )

                ( next, Err problem ) ->
                    if KlarApi.sessionEnded problem then
                        ( endSession next, Cmd.none )

                    else
                        -- The choice stays on the screen; the next one sends them all again.
                        sayRefused (Copy.choicesNotSaved (localeOf model) ++ " " ++ Copy.Failure.message (localeOf model) problem) next

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )

        RefusalMsg inner ->
            Toast.update inner model.refusals |> (\( refusals, cmd ) -> ( { model | refusals = refusals }, Cmd.map RefusalMsg cmd ))

        Tick now ->
            ( { model | settings = Settings.withNow now model.settings }, Cmd.none )


{-| The control that had the focus goes with what was done (the Refresh button, a dialog that led to
another page): the keyboard goes on at the start of the page.
-}
toContent : ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
toContent ( model, cmd ) =
    ( model, Cmd.batch [ cmd, Cmd.map ShellMsg (AppShell.goToContent model.shell) ] )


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
            withNav { model | recent = recentAfter model (Route.parse url), route = Route.parse url, query = Maybe.withDefault "" url.query, shell = shell, listKeys = listKeysAfter model (Route.parse url), listReturn = listReturnAfter model (Route.parse url) }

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


{-| Somebody is signed in. What another person had here is not shown to this one.
-}
signedIn : Session -> Model -> ( Model, Cmd Msg )
signedIn session before =
    let
        known =
            if before.owner == Nothing || before.owner == Just session.user.id then
                before

            else
                forget before

        model0 =
            { known | owner = Just session.user.id, signIns = known.signIns + 1, leaving = False }

        -- Home is the landing page of everyone but a guest, who lands on their requests.
        homeless =
            model0.route == DashboardRoute && not (Navigation.routeAllowed session DashboardRoute)

        model =
            if homeless then
                { model0 | route = Navigation.home session }

            else
                model0

        ( live, liveCmd ) =
            Live.init (model.seed ++ "-live" ++ String.fromInt model.signIns)

        ( entered, enterCmd ) =
            enterRoute
                (withNav
                    (clearPages
                        { model
                            | live = live
                            , session = SignedIn session
                            , settings = Preferences.withSession model.browser session model.settings
                            , signIn = SignIn.clear model.signIn
                            , notice = Nothing
                            , refusals = Toast.dismiss "refusal" model.refusals
                        }
                    )
                )
    in
    -- An address opened directly (an issue of API) makes its project current, as a link inside the app does.
    trackProject entered
        |> Tuple.mapSecond
            (\c ->
                Cmd.batch
                    [ enterCmd
                    , Cmd.map LiveMsg liveCmd
                    , c
                    , loadViews
                    , if homeless then
                        Nav.replaceUrl model.key (Route.href model.route)

                      else
                        Cmd.none
                    ]
            )


{-| The language, the mode and the density: kept in the browser for the sign-in page, and on the server for
the person.
-}
savePrefs : Model -> ( Model, Cmd Msg )
savePrefs model =
    let
        ( keys, request ) =
            KlarApi.savePreferences model.settings model.keys
    in
    ( { model | keys = keys }
    , Cmd.batch
        [ savePreferences (E.encode 0 (Settings.encodePreferences model.settings))
        , Transport.sendPlain request PreferencesSaved
        ]
    )


{-| What a pick in the palette does.
-}
choose : Palette.Choice -> Model -> ( Model, Cmd Msg )
choose choice model =
    case choice of
        Palette.GoRoute route ->
            ( model, Nav.pushUrl model.key (Route.href route) )

        Palette.GoTarget target ->
            handle (GoTarget target) model

        Palette.Create ->
            handle OpenQuick model

        Palette.Help ->
            handle OpenHelp model

        Palette.SeeAll text ->
            ( model, Nav.pushUrl model.key (Route.href SearchRoute ++ "?q=" ++ Url.percentEncode text) )

        Palette.OnIssue inner ->
            handle (IssueMsg inner) model

        Palette.Switch key ->
            storeProject key model |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Nav.pushUrl model.key (Route.href BoardRoute) ])
