module AppView exposing (view)

{-| The document of `Main`: the shell with its navigation, the page of the route and the overlays.
-}

import Api exposing (Session)
import Browser
import Context exposing (Context)
import Copy
import Copy.Admin as CopyAdmin
import Copy.Frame as CopyFrame
import Copy.Live as CopyLive
import Driver
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.SideNav as SideNav
import Klar.Spinner as Spinner
import Klar.Theme as Theme
import Klar.Toast as Toast
import Live
import Navigation
import Page.Account as Account
import Page.Admin as Admin
import Page.Backlog as Backlog
import Page.Board as Board
import Page.Home as Home
import Page.Inbox as Inbox
import Page.Issue as Issue
import Page.IssueForm as IssueForm
import Page.Issues as Issues
import Page.Logs as Logs
import Page.MyIssues as MyIssues
import Page.NoAccess as NoAccess
import Page.NotFound as NotFound
import Page.Projects as Projects
import Page.QuickCreate as QuickCreate
import Page.ReportVelocity as ReportVelocity
import Page.Search as Search
import Page.Settings as PageSettings
import Page.SignIn as SignIn
import Page.Sprints as Sprints
import Page.Views as Views
import Page.Workspace as Workspace
import Palette
import Route exposing (Route(..))
import Types exposing (Model, Msg(..), SessionState(..), context, localeOf, sessionOf, shortcutsOf)
import UserMenu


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
            case model.route of
                SprintsRoute (Route.SprintsPrint _) ->
                    printed ctx model

                ProjectsRoute (Route.ProjectsReleasePrint _) ->
                    printed ctx model

                _ ->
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
        , AppShell.brand (AppShell.brandLink { name = Copy.appName, href = Route.href (Navigation.home session), logo = Just (Icon.sized Icon.Large Icon.list) })
        , AppShell.userName session.user.name
        , AppShell.userRole (CopyAdmin.roleName l session.user.role)
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (Navigation.entries l session model.views { unread = model.live.unread, untriaged = model.live.untriaged }), SideNav.settings model.settings ] model.shell)
        , AppShell.pageTitle (Route.title l model.route)
        , AppShell.contentMaxWidth 1600
        , AppShell.overlays (overlaysOf ctx model)
        , AppShell.shortcuts (Shortcut.listen ShortcutMsg (shortcutsOf model) model.shortcuts)
        , AppShell.actions
            [ Html.map LiveMsg (Live.mark model.settings model.live)
            , Html.map LiveMsg (Live.bell model.settings model.live)
            , UserMenu.languageButton model.settings (PageSettings.SetLocale >> SettingsMsg)
            , Button.view [ Button.ghost, Button.small, Button.onClick SignOut, Button.settings model.settings ] (Copy.signOut l)
            ]
        , AppShell.userMenu (userMenuView model session)
        ]
        [ Layout.stack [ Layout.gap 4 ] [ notices model, pageView ctx model ] ]


{-| What stands above the page, with a gap to it: newer data, and what was just done.
-}
notices : Model -> Html Msg
notices model =
    if model.live.stale || model.notice /= Nothing then
        Layout.stack [ Layout.gap 3 ]
            [ staleNotice model
            , case model.notice of
                Just text ->
                    Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "app-notice", Alert.onDismiss DismissNotice, Alert.settings model.settings ] text

                Nothing ->
                    Html.text ""
            ]

    else
        Html.text ""


{-| A page that is not refreshed by itself (the board, an issue, a form) says that there is newer data.
-}
staleNotice : Model -> Html Msg
staleNotice model =
    let
        l =
            localeOf model
    in
    if model.live.stale then
        Alert.view
            [ Alert.tone Theme.Info
            , Alert.polite
            , Alert.id "stale-notice"
            , Alert.actions [ Button.view [ Button.id "stale-refresh", Button.small, Button.onClick RefreshPage, Button.settings model.settings ] (CopyLive.refreshNow l) ]
            , Alert.settings model.settings
            ]
            (CopyLive.staleBody l)

    else
        Html.text ""


pageView : Context -> Model -> Html Msg
pageView ctx model =
    case Driver.refused model of
        Just permission ->
            NoAccess.view ctx permission

        Nothing ->
            if missing model then
                NotFound.view ctx

            else
                routeView ctx model


{-| The address names a record that is not there: a wrong key, a purged issue, a project the person
may not know of.
-}
missing : Model -> Bool
missing { route, pages } =
    let
        asks page isMissing =
            Maybe.map isMissing page |> Maybe.withDefault False
    in
    case route of
        IssueRoute _ ->
            asks pages.issue Issue.isMissing

        EditIssueRoute _ ->
            asks pages.issueForm IssueForm.isMissing

        ProjectsRoute _ ->
            asks pages.projects Projects.isMissing

        SprintsRoute _ ->
            asks pages.sprints Sprints.isMissing

        _ ->
            False


routeView : Context -> Model -> Html Msg
routeView ctx model =
    let
        pages =
            model.pages

        logs =
            pageOr pages.logs (Logs.view ctx.settings (ctx.can "audit.read") >> Html.map LogsMsg)
    in
    case model.route of
        BacklogRoute ->
            pageOr pages.issues (Issues.view ctx >> Html.map IssuesMsg)

        MyRoute tab ->
            pageOr pages.my (MyIssues.view tab ctx >> Html.map MyMsg)

        ViewsRoute ->
            pageOr pages.views (Views.view ctx >> Html.map ViewsMsg)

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

        ProjectBacklogRoute ->
            pageOr pages.backlog (Backlog.view ctx >> Html.map BacklogMsg)

        DashboardRoute ->
            pageOr pages.dashboard (Home.view ctx >> Html.map DashboardMsg)

        VelocityRoute ->
            pageOr pages.velocity (ReportVelocity.view ctx.settings >> Html.map VelocityMsg)

        WorkspaceRoute _ ->
            pageOr pages.workspace (Workspace.view ctx (shortcutsOf model) >> Html.map WorkspaceMsg)

        AdminRoute _ ->
            pageOr pages.admin (Admin.view ctx >> Html.map AdminMsg)

        ActivityRoute ->
            logs

        BoardRoute ->
            pageOr pages.board (Board.view ctx >> Html.map BoardMsg)

        SearchRoute ->
            pageOr pages.search (Search.view ctx >> Html.map SearchMsg)

        SettingsRoute Route.SettingsAppearance ->
            Html.map SettingsMsg (PageSettings.view ctx)

        SettingsRoute tab ->
            pageOr pages.account (Account.view ctx tab >> Html.map AccountMsg)

        InboxRoute ->
            Html.map LiveMsg (Inbox.view ctx model.live)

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
        :: refreshQuestion model
        :: Toast.view RefusalMsg [ Toast.settings ctx.settings ] model.refusals
        :: Overlay.map PaletteMsg (Palette.overlay ctx (paletteInput model) model.palette)
        :: ShortcutHelp.view HelpMsg [ ShortcutHelp.title (CopyFrame.commandsHelp (localeOf model)), ShortcutHelp.settings ctx.settings ] (shortcutsOf model) model.help
        :: List.map (Overlay.map QuickMsg) (QuickCreate.overlays ctx model.quick)
        ++ pageOverlays ctx model


{-| Refresh reads the page anew: with unsaved work on it, it asks first.
-}
refreshQuestion : Model -> Overlay Msg
refreshQuestion model =
    let
        l =
            localeOf model
    in
    ConfirmDialog.view RefreshAskMsg
        [ ConfirmDialog.message (CopyLive.refreshAskBody l)
        , ConfirmDialog.confirmLabel (CopyLive.refreshNow l)
        , ConfirmDialog.cancelLabel (CopyFrame.keepEditing l)
        , ConfirmDialog.onConfirm RefreshAnyway
        , ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.settings model.settings
        ]
        model.refreshAsk
        (CopyLive.refreshAskTitle l)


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

        ( MyRoute _, _, _ ) ->
            case model.pages.my of
                Just page ->
                    List.map (Overlay.map MyMsg) (Issues.overlays ctx page)

                Nothing ->
                    []

        ( ViewsRoute, _, _ ) ->
            case model.pages.views of
                Just page ->
                    List.map (Overlay.map ViewsMsg) (Views.overlays ctx page)

                Nothing ->
                    []

        ( ProjectsRoute _, _, _ ) ->
            case model.pages.projects of
                Just page ->
                    List.map (Overlay.map ProjectsMsg) (Projects.overlays ctx page)

                Nothing ->
                    []

        ( SprintsRoute _, _, Just page ) ->
            List.map (Overlay.map SprintsMsg) (Sprints.overlays ctx page)

        ( AdminRoute _, _, _ ) ->
            case model.pages.admin of
                Just page ->
                    List.map (Overlay.map AdminMsg) (Admin.overlays ctx page)

                Nothing ->
                    []

        ( WorkspaceRoute _, _, _ ) ->
            case model.pages.workspace of
                Just page ->
                    List.map (Overlay.map WorkspaceMsg) (Workspace.overlays ctx page)

                Nothing ->
                    []

        ( BoardRoute, _, _ ) ->
            case model.pages.board of
                Just page ->
                    List.map (Overlay.map BoardMsg) (Board.overlays ctx page)

                Nothing ->
                    []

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


{-| A print document has no shell and is always light (COMMON 1.19).
-}
printed : Context -> Model -> Browser.Document Msg
printed ctx model =
    { title = Route.title (localeOf model) model.route ++ " - " ++ Copy.appName
    , body = [ Klar.stylesheetFor (Settings.withMode Theme.Light model.settings), pageView { ctx | settings = Settings.withMode Theme.Light ctx.settings } model ]
    }
