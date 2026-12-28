module Driver exposing
    ( addressOfTarget
    , carryOut
    , clearPages
    , endSession
    , enterRoute
    , forget
    , guardAccount
    , guardForm
    , guardIssue
    , guardProjects
    , guardWorkspace
    , listKeysAfter
    , listReturnAfter
    , loadViews
    , refused
    , sayRefused
    , signedOut
    , step
    , storeProject
    , trackProject
    , withNav
    )

{-| What `Main` uses to drive the pages: entering a route, running a page's update, carrying out
what a page asks for, and the small shell bookkeeping around them. Nothing here dispatches a
message of `Main`'s own `update`.
-}

import Api
import Api.Views
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Json.Decode as D
import Json.Encode as E
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Theme as Theme
import Klar.Toast as Toast
import Live
import Navigation exposing (Entry(..))
import Page.Account as Account
import Page.Admin as Admin
import Page.Backlog as Backlog
import Page.Board as Board
import Page.Home as Home
import Page.Issue as Issue
import Page.Issue.Draft as IssueDraft
import Page.IssueForm as IssueForm
import Page.Issues as Issues
import Page.Logs as Logs
import Page.MyIssues as MyIssues
import Page.Projects as Projects
import Page.QuickCreate as QuickCreate
import Page.ReportVelocity as ReportVelocity
import Page.Search as Search
import Page.SignIn as SignIn
import Page.Sprints as Sprints
import Page.Views as PageViews
import Page.Workspace as Workspace
import Pages exposing (Pages)
import Palette
import Route exposing (ProjectsTarget(..), Route(..), SprintsTarget(..))
import Shortcuts exposing (Target(..))
import Types exposing (Model, Msg(..), SessionState(..), context, draftFor, draftTaken, localeOf, sessionOf)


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


{-| The address of that list with its query, for `u`.
-}
listReturnAfter : Model -> Route -> String
listReturnAfter model target =
    case ( model.route, target ) of
        ( BacklogRoute, IssueRoute _ ) ->
            withQuery model

        ( MyRoute _, IssueRoute _ ) ->
            withQuery model

        ( IssueRoute _, IssueRoute _ ) ->
            model.listReturn

        _ ->
            ""


withQuery : Model -> String
withQuery model =
    if model.query == "" then
        Route.href model.route

    else
        Route.href model.route ++ "?" ++ model.query


clearPages : Model -> Model
clearPages model =
    { model | pages = Pages.none }


{-| The shell marks the entry of the route.
-}
withNav : Model -> Model
withNav model =
    case sessionOf model of
        Just session ->
            { model | shell = AppShell.setPage (Navigation.entries (localeOf model) session model.views { unread = 0, untriaged = 0 }) (Navigation.entryOf model.route |> Maybe.withDefault EntryBacklog) model.shell }

        Nothing ->
            model



-- ENTERING A ROUTE


{-| What a route needs once the person is known: a fresh page model and its first requests.
-}
enterRoute : Model -> ( Model, Cmd Msg )
enterRoute model0 =
    let
        model =
            { model0 | sequence = model0.sequence + 1, guard = LeaveGuard.setDirty () False model0.guard, live = Live.clearStale model0.live }

        ctx =
            context model
    in
    if refused model /= Nothing then
        ( model, Cmd.none )

    else
        enterPage ctx model


{-| The permission the route needs and the person lacks (`Navigation.refused`).
-}
refused : Model -> Maybe String
refused model =
    sessionOf model |> Maybe.andThen (\session -> Navigation.refused session model.route)


enterPage : Context -> Model -> ( Model, Cmd Msg )
enterPage ctx model =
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
            into ViewsMsg (\p s -> { s | views = Just p }) model (PageViews.init ctx)

        IssueRoute issueKey ->
            into IssueMsg (\p s -> { s | issue = Just p }) (draftTaken model) (Issue.init ctx issueKey |> Tuple.mapFirst (IssueDraft.restore (draftFor model)))

        NewIssueRoute ->
            into IssueFormMsg (\p s -> { s | issueForm = Just p }) (draftTaken model) (IssueForm.init ctx IssueForm.Create (draftFor model))

        EditIssueRoute issueKey ->
            into IssueFormMsg (\p s -> { s | issueForm = Just p }) (draftTaken model) (IssueForm.init ctx (IssueForm.Edit issueKey) (draftFor model))

        ProjectsRoute target ->
            into ProjectsMsg (\p s -> { s | projects = Just p }) (draftTaken model) (Projects.init ctx target (draftFor model))

        SprintsRoute target ->
            into SprintsMsg (\p s -> { s | sprints = Just p }) model (Sprints.init ctx target)

        ProjectBacklogRoute ->
            into BacklogMsg (\p s -> { s | backlog = Just p }) model (Backlog.init ctx)

        DashboardRoute ->
            into DashboardMsg (\p s -> { s | dashboard = Just p }) model Home.init

        VelocityRoute ->
            into VelocityMsg (\p s -> { s | velocity = Just p }) model (ReportVelocity.init ctx)

        WorkspaceRoute target ->
            into WorkspaceMsg (\p s -> { s | workspace = Just p }) model (Workspace.init ctx target)

        BoardRoute ->
            into BoardMsg (\p s -> { s | board = Just p }) model (Board.init ctx.keySeed ctx.currentProject)

        AdminRoute tab ->
            into AdminMsg (\p s -> { s | admin = Just p }) model (Admin.init ctx tab)

        ActivityRoute ->
            into LogsMsg (\p s -> { s | logs = Just p }) model (Logs.init Logs.Feed)

        SearchRoute ->
            into SearchMsg (\p s -> { s | search = Just p }) model (Search.init ctx)

        SettingsRoute Route.SettingsAppearance ->
            ( model, Cmd.none )

        SettingsRoute _ ->
            into AccountMsg (\p s -> { s | account = Just p }) (draftTaken model) (Account.init ctx.keySeed (draftFor model))

        InboxRoute ->
            Live.reload model.live |> (\( live, cmd ) -> ( { model | live = live }, Cmd.map LiveMsg cmd ))

        NotFoundRoute ->
            ( model, Cmd.none )


into : (pmsg -> Msg) -> (page -> Pages -> Pages) -> Model -> ( page, Cmd pmsg ) -> ( Model, Cmd Msg )
into toMsg set model ( page, cmd ) =
    ( { model | pages = set page model.pages }, Cmd.map toMsg cmd )


{-| Tell the guard whether the issue page holds unsaved work.
-}
guardIssue : Model -> Model
guardIssue model =
    { model | guard = LeaveGuard.setDirty () (Maybe.map Issue.isDirty model.pages.issue |> Maybe.withDefault False) model.guard }


{-| Tell the guard whether the profile holds changes that are not saved.
-}
guardAccount : Model -> Model
guardAccount model =
    { model | guard = LeaveGuard.setDirty () (Maybe.map Account.isDirty model.pages.account |> Maybe.withDefault False) model.guard }


{-| Tell the guard whether the issue form holds unsaved work.
-}
guardForm : Model -> Model
guardForm model =
    { model | guard = LeaveGuard.setDirty () (Maybe.map IssueForm.isDirty model.pages.issueForm |> Maybe.withDefault False) model.guard }


{-| Tell the guard whether the workflow editor holds unsaved work.
-}
guardProjects : Model -> Model
guardProjects model =
    { model | guard = LeaveGuard.setDirty () (Maybe.map Projects.isDirty model.pages.projects |> Maybe.withDefault False) model.guard }


{-| Tell the guard whether the import holds corrections that are not sent.
-}
guardWorkspace : Model -> Model
guardWorkspace model =
    { model | guard = LeaveGuard.setDirty () (Maybe.map (Workspace.isDirty (context model)) model.pages.workspace |> Maybe.withDefault False) model.guard }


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
                    ( withoutRefusal { m | notice = Just text }, cmd )

                Refused text ->
                    sayRefused text m |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

                RefusalOver ->
                    ( withoutRefusal m, cmd )

                NoticeOver ->
                    ( { m | notice = Nothing }, cmd )

                Go route ->
                    ( m, Cmd.batch [ cmd, Nav.pushUrl m.key (Route.href route) ] )

                SessionEnded ->
                    ( endSession m, cmd )

                PushAddress address ->
                    ( m, Cmd.batch [ cmd, Nav.pushUrl m.key address ] )

                ReplaceAddress address ->
                    ( m, Cmd.batch [ cmd, Nav.replaceUrl m.key address ] )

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

                RefreshCounts ->
                    ( m, Cmd.batch [ cmd, Cmd.map LiveMsg (Live.askNow m.live) ] )

                WorkIn key ->
                    workIn key m |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

                OpenIssueForm typed ->
                    let
                        opened =
                            { m | route = NewIssueRoute, draft = sessionOf m |> Maybe.map (\s -> { owner = s.user.id, address = Route.href NewIssueRoute, typed = typed }) }
                    in
                    if m.route == NewIssueRoute then
                        -- The form is open already: it starts again with what was typed, at its top (the
                        -- address stays, so the shell does not scroll).
                        enterRoute (clearPages opened) |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more, AppShell.resetScroll "tracker-shell" NoOp ])

                    else
                        ( { m | draft = opened.draft }, Cmd.batch [ cmd, Nav.pushUrl m.key (Route.href NewIssueRoute) ] )
        )
        ( model, Cmd.none )
        requests


{-| Say why something was refused, in view wherever the page is scrolled. The success that stands above the page
is older than the refusal and goes.
-}
sayRefused : String -> Model -> ( Model, Cmd Msg )
sayRefused text model =
    let
        ( refusals, cmd ) =
            Toast.push [ Toast.tone Theme.Danger, Toast.key "refusal", Toast.message text, Toast.settings model.settings ] model.refusals
    in
    ( { model | refusals = refusals, notice = Nothing }, Cmd.map RefusalMsg cmd )


{-| A success answers the refusal before it, which would say the opposite.
-}
withoutRefusal : Model -> Model
withoutRefusal model =
    { model | refusals = Toast.dismiss "refusal" model.refusals }


{-| The cookie is gone or was refused, as a page or the live poll finds out: show the sign-in page on the same
address, so that signing in returns to it. The page models go, so no data of the last person stays; what was
typed waits for the same person. A page that asks for several things hears it several times, and the later
ones change nothing. While a sign-out is on its way the session is gone because the person asked for it, and
nothing waits.
-}
endSession : Model -> Model
endSession model =
    case ( sessionOf model, model.leaving ) of
        ( Just session, False ) ->
            signedOut { model | draft = typedOn model |> Maybe.map (\typed -> { owner = session.user.id, address = Route.href model.route, typed = typed }) }

        ( Just _, True ) ->
            signedOut (forget model)

        ( Nothing, _ ) ->
            model


{-| Nothing of the person is left, and what still comes back to them is let go (`Main.update`): they have
signed out, or somebody else signs in.
-}
forget : Model -> Model
forget model =
    let
        person =
            model.person + 1
    in
    { model
        | person = person
        , owner = Nothing
        , draft = Nothing
        , quick = QuickCreate.init (model.seed ++ "-quick" ++ String.fromInt person)
        , palette = Palette.init
        , recent = []
        , views = []
        , listKeys = []
        , listReturn = ""
    }


{-| What was typed on the page and not saved, for the pages that can take it back.
-}
typedOn : Model -> Maybe E.Value
typedOn model =
    case model.route of
        IssueRoute _ ->
            model.pages.issue |> Maybe.andThen IssueDraft.typed

        NewIssueRoute ->
            model.pages.issueForm |> Maybe.andThen IssueForm.typed

        EditIssueRoute _ ->
            model.pages.issueForm |> Maybe.andThen IssueForm.typed

        ProjectsRoute _ ->
            model.pages.projects |> Maybe.andThen Projects.typed

        SettingsRoute _ ->
            model.pages.account |> Maybe.andThen Account.typed

        _ ->
            Nothing


{-| Sign-in, with nothing of the last person on the screen.
-}
signedOut : Model -> Model
signedOut model =
    clearPages { model | live = Live.blank "", leaving = False, session = SignedOut, signIn = SignIn.clear model.signIn, notice = Nothing, guard = LeaveGuard.setDirty () False model.guard }


{-| The views of the person for the navigation: the first five of their own.
-}
loadViews : Cmd Msg
loadViews =
    Api.get "views?scope=issues" Api.Views.listDecoder ViewsLoaded


{-| Where a `g` sequence goes: the project-bound ones need a current project, else the projects.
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
            withProject (\_ -> Route.href ProjectBacklogRoute)

        Issues ->
            Route.href BacklogRoute

        Board ->
            withProject (\_ -> Route.href BoardRoute)

        Sprints ->
            withProject (\_ -> Route.href (SprintsRoute SprintsListing))

        Roadmap ->
            withProject (\key -> Route.href (ProjectsRoute (ProjectsRoadmap key)))

        Projects ->
            Route.href (ProjectsRoute ProjectsListing)

        Activity ->
            Route.href ActivityRoute

        Audit ->
            Route.href (AdminRoute Route.AdminAudit)

        Flow ->
            Route.href (WorkspaceRoute Route.WorkspaceFlow)

        Calendar ->
            Route.href (WorkspaceRoute Route.WorkspaceCalendar)

        Triage ->
            Route.href (WorkspaceRoute Route.WorkspaceTriage)

        Import ->
            Route.href (WorkspaceRoute Route.WorkspaceImport)

        Trash ->
            Route.href (WorkspaceRoute Route.WorkspaceTrash)


{-| Make a project the current one, here and on the server.
-}
workIn : String -> Model -> ( Model, Cmd Msg )
workIn key model =
    case sessionOf model of
        Just session ->
            if Just key == session.currentProject then
                ( model, Cmd.none )

            else
                storeProject key model |> Tuple.mapFirst withNav

        Nothing ->
            ( model, Cmd.none )


{-| It sets which project it is, so every choice is a new write: back to an earlier one too.
-}
storeProject : String -> Model -> ( Model, Cmd Msg )
storeProject key model =
    case sessionOf model of
        Just session ->
            { model | session = SignedIn { session | currentProject = Just key } }
                |> Api.writeAnew { method = "PUT", path = "session/project", body = Just (E.object [ ( "project", E.string key ) ]) }
                    (D.succeed ())
                    (ProjectStored session.currentProject)

        Nothing ->
            ( model, Cmd.none )


{-| A project route for another project than the current one makes it current, here and on the server.
-}
trackProject : Model -> ( Model, Cmd Msg )
trackProject model =
    case sessionOf model of
        Just session ->
            case Navigation.currentProject session.currentProject model.route of
                Just key ->
                    if Just key /= session.currentProject then
                        storeProject key model

                    else
                        ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        Nothing ->
            ( model, Cmd.none )
