module Main exposing (main)

import Api exposing (Activity, Comment, DemoUser, Failure, Issue, IssueDetail, Page, Project, Session)
import Browser
import Browser.Navigation as Nav
import Copy
import CopyReports
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Spinner as Spinner
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Board as Board
import Page.BulkEdit as BulkEdit
import Page.Dashboard as Dashboard
import Page.IssueForm as IssueForm
import Page.Logs as Logs
import Page.Projects as Projects
import Page.Sprints as Sprints
import Task
import Time
import Url exposing (Url)
import Url.Builder
import Url.Parser as Parser exposing ((</>), Parser)



-- ROUTES


type Route
    = BacklogRoute
    | DashboardRoute
    | BoardRoute
    | AuditRoute
    | ActivityRoute
    | IssueRoute String
    | NewIssueRoute
    | EditIssueRoute String
    | ProjectsRoute Projects.Target
    | SprintsRoute Sprints.Target
    | SettingsRoute
    | NotFoundRoute


{-| The pages of the side menu.
-}
type Page_
    = PageDashboard
    | PageBoard
    | PageActivity
    | PageAudit
    | PageBacklog
    | PageProjects
    | PageSprints
    | PageSettings


routeParser : Parser (Route -> a) a
routeParser =
    Parser.oneOf
        [ Parser.map BacklogRoute Parser.top
        , Parser.map BacklogRoute (Parser.s "issues")
        , Parser.map DashboardRoute (Parser.s "dashboard")
        , Parser.map BoardRoute (Parser.s "board")
        , Parser.map AuditRoute (Parser.s "audit")
        , Parser.map ActivityRoute (Parser.s "activity")
        , Parser.map NewIssueRoute (Parser.s "issues" </> Parser.s "new")
        , Parser.map EditIssueRoute (Parser.s "issues" </> Parser.string </> Parser.s "edit")
        , Parser.map IssueRoute (Parser.s "issues" </> Parser.string)
        , Parser.map (ProjectsRoute Projects.Listing) (Parser.s "projects")
        , Parser.map (ProjectsRoute Projects.Create) (Parser.s "projects" </> Parser.s "new")
        , Parser.map (\id -> ProjectsRoute (Projects.Edit id)) (Parser.s "projects" </> Parser.int </> Parser.s "edit")
        , Parser.map (\id -> ProjectsRoute (Projects.Detail id)) (Parser.s "projects" </> Parser.int)
        , Parser.map (SprintsRoute Sprints.Listing) (Parser.s "sprints")
        , Parser.map (SprintsRoute Sprints.Create) (Parser.s "sprints" </> Parser.s "new")
        , Parser.map (\id -> SprintsRoute (Sprints.Edit id)) (Parser.s "sprints" </> Parser.int </> Parser.s "edit")
        , Parser.map (\id -> SprintsRoute (Sprints.Detail id)) (Parser.s "sprints" </> Parser.int)
        , Parser.map SettingsRoute (Parser.s "settings")
        ]


routeFromUrl : Url -> Route
routeFromUrl url =
    Parser.parse routeParser url |> Maybe.withDefault NotFoundRoute


pageOf : Route -> Maybe Page_
pageOf route =
    case route of
        BacklogRoute ->
            Just PageBacklog

        DashboardRoute ->
            Just PageDashboard

        BoardRoute ->
            Just PageBoard

        AuditRoute ->
            Just PageAudit

        ActivityRoute ->
            Just PageActivity

        IssueRoute _ ->
            Just PageBacklog

        NewIssueRoute ->
            Just PageBacklog

        EditIssueRoute _ ->
            Just PageBacklog

        ProjectsRoute _ ->
            Just PageProjects

        SprintsRoute _ ->
            Just PageSprints

        SettingsRoute ->
            Just PageSettings

        NotFoundRoute ->
            Nothing


pageKeys : Ids Page_
pageKeys =
    Ids.list
        (\page ->
            case page of
                PageBacklog ->
                    "backlog"

                PageDashboard ->
                    "dashboard"

                PageBoard ->
                    "board"

                PageActivity ->
                    "activity"

                PageAudit ->
                    "audit"

                PageProjects ->
                    "projects"

                PageSprints ->
                    "sprints"

                PageSettings ->
                    "settings"
        )
        [ PageDashboard, PageBacklog, PageBoard, PageProjects, PageSprints, PageActivity, PageAudit, PageSettings ]


navigation : Locale -> List (SideNav.Entry Page_ msg)
navigation locale =
    [ SideNav.section "Tracker"
        [ SideNav.item pageKeys { key = PageDashboard, label = CopyReports.dashboardTitle locale, href = "/dashboard" }
            |> SideNav.withIcon Icon.list
        , SideNav.item pageKeys { key = PageBacklog, label = Copy.backlog locale, href = "/issues" }
            |> SideNav.withIcon Icon.list
        , SideNav.item pageKeys { key = PageBoard, label = CopyReports.boardTitle locale, href = "/board" }
            |> SideNav.withIcon Icon.list
        , SideNav.item pageKeys { key = PageProjects, label = Copy.projects locale, href = "/projects" }
            |> SideNav.withIcon Icon.list
        , SideNav.item pageKeys { key = PageSprints, label = Copy.sprints locale, href = "/sprints" }
            |> SideNav.withIcon Icon.list
        , SideNav.item pageKeys { key = PageActivity, label = CopyReports.activityTitle locale, href = "/activity" }
            |> SideNav.withIcon Icon.list
        , SideNav.item pageKeys { key = PageAudit, label = CopyReports.auditTitle locale, href = "/audit" }
            |> SideNav.withIcon Icon.list
        , SideNav.item pageKeys { key = PageSettings, label = Copy.settings locale, href = "/settings" }
            |> SideNav.withIcon Icon.settings
        ]
    ]



-- MODEL


type Scope
    = ScopeAll
    | ScopeOpen
    | ScopeMine


type alias Model =
    { key : Nav.Key
    , seed : String
    , route : Route
    , shell : AppShell.State Page_
    , settings : Settings
    , session : Remote Session
    , email : String
    , password : PasswordInput.State
    , loginProblem : Maybe String
    , demoUsers : List DemoUser
    , userMenu : Menu.State
    , sequence : Int
    , generation : Int
    , table : Table.State Int
    , issues : Remote (Page Issue)
    , projects : Remote (List Project)
    , projectFilter : Select.State String
    , typeFilter : Select.State String
    , priorityFilter : Select.State String
    , scope : Scope
    , detail : Remote IssueDetail
    , comments : Remote (Page Comment)
    , activity : Remote (Page Activity)
    , commentDraft : String
    , commentKey : Maybe String
    , commentProblem : Maybe String
    , commentBusy : Bool
    , statusSelect : Select.State String
    , statusProblem : Maybe String
    , issueForm : Maybe IssueForm.Model
    , projectsPage : Maybe Projects.Model
    , sprintsPage : Maybe Sprints.Model
    , boardPage : Maybe Board.Model
    , dashboardPage : Maybe Dashboard.Model
    , logsPage : Maybe Logs.Model
    , bulk : BulkEdit.Model
    , notice : Maybe String
    }


type Msg
    = ShellMsg AppShell.Msg
    | SessionReply (Result Failure Session)
    | EmailInput String
    | DemoUsersReply (Result Failure (List DemoUser))
    | PickDemoUser String
    | PasswordMsg PasswordInput.Msg
    | SubmitLogin
    | LoginReply (Result Failure Session)
    | SignOut
    | SignedOut (Result Failure ())
    | TableMsg Table.Msg
    | IssuesReply Int (Result Failure (Page Issue))
    | ProjectsReply (Result Failure (List Project))
    | ProjectMsg (Select.Msg String)
    | TypeMsg (Select.Msg String)
    | PriorityMsg (Select.Msg String)
    | ScopeChanged Scope
    | Refresh
    | DetailReply Int (Result Failure IssueDetail)
    | CommentsReply Int (Result Failure (Page Comment))
    | ActivityReply Int (Result Failure (Page Activity))
    | CommentInput String
    | SubmitComment
    | CommentReply Int (Result Failure Comment)
    | StatusMsg (Select.Msg String)
    | StatusReply Int (Result Failure IssueDetail)
    | IssueFormMsg IssueForm.Msg
    | ProjectsMsg Projects.Msg
    | SprintsMsg Sprints.Msg
    | BoardMsg Board.Msg
    | DashboardMsg Dashboard.Msg
    | LogsMsg Logs.Msg
    | BulkMsg BulkEdit.Msg
    | OpenBulk
    | DismissNotice
    | SetLocale Locale
    | UserMenuMsg Menu.Msg
    | SwitchDemoUser String
    | SwitchedUser (Result Failure Session)
    | SetMode Theme.Mode
    | SetDensity Theme.Density
    | PreferencesSaved (Result Failure D.Value)
    | GotZone Time.Zone
    | Tick Time.Posix
    | NoOp


main : Program String Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Time.every 60000 Tick
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : String -> Url -> Nav.Key -> ( Model, Cmd Msg )
init seed url key =
    let
        route =
            routeFromUrl url
    in
    ( { key = key
      , seed = seed
      , route = route
      , shell = AppShell.init { id = "tracker-shell", key = key, url = url }
      , settings = Settings.default |> Settings.withTheme Theme.indigo
      , session = Remote.Loading
      , email = ""
      , password = PasswordInput.init "login-password"
      , loginProblem = Nothing
      , demoUsers = []
      , userMenu = Menu.init "user-menu"
      , sequence = 0
      , generation = 0
      , table = Table.init "issues" |> Table.setSort [ ( Table.columnId "updated", Table.Descending ) ]
      , issues = Remote.NotAsked
      , projects = Remote.NotAsked
      , projectFilter = Select.init "filter-project"
      , typeFilter = Select.init "filter-type"
      , priorityFilter = Select.init "filter-priority"
      , scope = ScopeAll
      , detail = Remote.NotAsked
      , comments = Remote.NotAsked
      , activity = Remote.NotAsked
      , commentDraft = ""
      , commentKey = Nothing
      , commentProblem = Nothing
      , commentBusy = False
      , statusSelect = Select.init "issue-status"
      , statusProblem = Nothing
      , issueForm = Nothing
      , projectsPage = Nothing
      , sprintsPage = Nothing
      , boardPage = Nothing
      , dashboardPage = Nothing
      , logsPage = Nothing
      , bulk = BulkEdit.init (seed ++ "-bulk-")
      , notice = Nothing
      }
    , Cmd.batch [ Api.getIn (languageOf Settings.default) "session" Api.sessionDecoder SessionReply, Api.get "demo-users" Api.demoUsersDecoder DemoUsersReply, Task.perform GotZone Time.here ]
    )


localeOf : Model -> Locale
localeOf model =
    Settings.locale model.settings


{-| The Accept-Language of the settings: "en" or "nb".
-}
languageOf : Settings -> String
languageOf settings =
    Locale.toCode (Settings.locale settings)


{-| Whether a person with these permissions may open the route. The server decides; this only
decides where to land after a switch of demo user.
-}
routeAllowed : Session -> Route -> Bool
routeAllowed session route =
    case route of
        AuditRoute ->
            Api.can "audit.read" session

        ActivityRoute ->
            Api.can "report.read" session

        NewIssueRoute ->
            Api.can "issue.create" session

        _ ->
            True


problem : Result Failure a -> Result Remote.Problem a
problem =
    Result.mapError Api.failureProblem


{-| A fresh Idempotency-Key. The same key is reused only to repeat the same write.
-}
nextKey : Model -> ( String, Model )
nextKey model =
    ( model.seed ++ "-" ++ String.fromInt model.sequence, { model | sequence = model.sequence + 1 } )


applyPreferences : D.Value -> Settings -> Settings
applyPreferences prefs settings =
    D.decodeValue (Settings.preferencesDecoder settings) prefs |> Result.withDefault settings



-- REQUESTS


issuesPath : Model -> String
issuesPath model =
    let
        query =
            Table.query model.table

        ( sortColumn, direction ) =
            List.head query.sort |> Maybe.withDefault ( Table.columnId "updated", Table.Descending )

        optional name value =
            Maybe.map (Url.Builder.string name) value
    in
    Url.Builder.relative [ "issues" ]
        (List.filterMap identity
            [ Just (Url.Builder.string "sort" (Table.columnName sortColumn))
            , Just
                (Url.Builder.string "dir"
                    (if direction == Table.Ascending then
                        "asc"

                     else
                        "desc"
                    )
                )
            , Just (Url.Builder.int "page" query.page)
            , Just (Url.Builder.int "pageSize" query.pageSize)
            , if query.search == "" then
                Nothing

              else
                Just (Url.Builder.string "q" query.search)
            , optional "project" (Select.value model.projectFilter)
            , optional "type" (Select.value model.typeFilter)
            , optional "priority" (Select.value model.priorityFilter)
            , if model.scope == ScopeAll then
                Nothing

              else
                Just (Url.Builder.string "open" "1")
            , if model.scope == ScopeMine then
                Just (Url.Builder.string "assignee" "me")

              else
                Nothing
            ]
        )


reloadIssues : Model -> ( Model, Cmd Msg )
reloadIssues model =
    let
        generation =
            model.generation + 1
    in
    ( { model | generation = generation, issues = Remote.refresh model.issues }
    , Api.get (issuesPath model) Api.issuePageDecoder (IssuesReply generation)
    )


loadDetail : String -> Model -> ( Model, Cmd Msg )
loadDetail issueKey model =
    let
        generation =
            model.generation + 1
    in
    ( { model
        | generation = generation
        , detail = Remote.refresh model.detail
        , comments = Remote.NotAsked
        , activity = Remote.NotAsked
        , statusProblem = Nothing
        , commentProblem = Nothing
      }
    , Api.get ("issue-keys/" ++ issueKey) Api.issueDetailDecoder (DetailReply generation)
    )


loadDiscussion : Int -> Model -> ( Model, Cmd Msg )
loadDiscussion issueId model =
    ( { model | comments = Remote.refresh model.comments, activity = Remote.refresh model.activity }
    , Cmd.batch
        [ Api.get ("issues/" ++ String.fromInt issueId ++ "/comments?pageSize=100") Api.commentPageDecoder (CommentsReply model.generation)
        , Api.get ("issues/" ++ String.fromInt issueId ++ "/activity?pageSize=100") Api.activityPageDecoder (ActivityReply model.generation)
        ]
    )


{-| What a route needs once the user is known.
-}
enterRoute : Model -> ( Model, Cmd Msg )
enterRoute model =
    case model.route of
        BacklogRoute ->
            let
                ( withIssues, issuesCmd ) =
                    reloadIssues model

                projectsCmd =
                    if Remote.isLoaded model.projects then
                        Cmd.none

                    else
                        Api.get "projects" Api.projectsDecoder ProjectsReply
            in
            ( { withIssues | projects = Remote.refresh withIssues.projects }, Cmd.batch [ issuesCmd, projectsCmd ] )

        IssueRoute issueKey ->
            loadDetail issueKey model

        NewIssueRoute ->
            let
                ( page, cmd ) =
                    IssueForm.init (pagePrefix model) IssueForm.Create
            in
            ( { model | issueForm = Just page, sequence = model.sequence + 1 }, Cmd.map IssueFormMsg cmd )

        EditIssueRoute issueKey ->
            let
                ( page, cmd ) =
                    IssueForm.init (pagePrefix model) (IssueForm.Edit issueKey)
            in
            ( { model | issueForm = Just page, sequence = model.sequence + 1 }, Cmd.map IssueFormMsg cmd )

        ProjectsRoute target ->
            let
                ( page, cmd ) =
                    Projects.init (pagePrefix model) target
            in
            ( { model | projectsPage = Just page, sequence = model.sequence + 1 }, Cmd.map ProjectsMsg cmd )

        SprintsRoute target ->
            let
                ( page, cmd ) =
                    Sprints.init (pagePrefix model) target
            in
            ( { model | sprintsPage = Just page, sequence = model.sequence + 1 }, Cmd.map SprintsMsg cmd )

        DashboardRoute ->
            let
                ( page, cmd ) =
                    Dashboard.init
            in
            ( { model | dashboardPage = Just page }, Cmd.map DashboardMsg cmd )

        BoardRoute ->
            let
                ( page, cmd ) =
                    Board.init (pagePrefix model)
            in
            ( { model | boardPage = Just page, sequence = model.sequence + 1 }, Cmd.map BoardMsg cmd )

        AuditRoute ->
            enterLogs Logs.Audit model

        ActivityRoute ->
            enterLogs Logs.Feed model

        SettingsRoute ->
            ( model, Cmd.none )

        NotFoundRoute ->
            ( model, Cmd.none )


enterLogs : Logs.Target -> Model -> ( Model, Cmd Msg )
enterLogs target model =
    if target == Logs.Audit && not (can "audit.read" model) then
        ( { model | logsPage = Just (Tuple.first (Logs.init target)) }, Cmd.none )

    else
        let
            ( page, cmd ) =
                Logs.init target
        in
        ( { model | logsPage = Just page }, Cmd.map LogsMsg cmd )


{-| Idempotency-Keys of a page instance start with this, so no two pages share a key.
-}
pagePrefix : Model -> String
pagePrefix model =
    model.seed ++ "-p" ++ String.fromInt model.sequence ++ "-"


{-| Whether the session holds a permission. The server decides; this hides or disables controls.
-}
can : String -> Model -> Bool
can permission model =
    Remote.toMaybe model.session |> Maybe.map (Api.can permission) |> Maybe.withDefault False


expired : Failure -> Model -> Model
expired failure model =
    if failure.status == 401 then
        { model | session = Remote.Failed (Api.failureProblem failure) }

    else
        model



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        ShellMsg inner ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell
            in
            case address of
                Just url ->
                    let
                        route =
                            routeFromUrl url

                        moved =
                            { model
                                | route = route
                                , shell = AppShell.setPage (navigation (localeOf model)) (pageOf route |> Maybe.withDefault PageBacklog) shell
                            }

                        ( entered, enterCmd ) =
                            if Remote.isLoaded model.session then
                                enterRoute moved

                            else
                                ( moved, Cmd.none )
                    in
                    ( entered, Cmd.batch [ Cmd.map ShellMsg cmd, enterCmd ] )

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

        SessionReply (Ok session) ->
            signedIn session model

        SessionReply (Err failure) ->
            ( { model | session = Remote.Failed (Api.failureProblem failure) }, Cmd.none )

        EmailInput value ->
            ( { model | email = value }, Cmd.none )

        DemoUsersReply result ->
            ( { model | demoUsers = Result.withDefault [] result }, Cmd.none )

        PickDemoUser email ->
            ( { model | email = email }, Cmd.none )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd )

        SubmitLogin ->
            ( { model | loginProblem = Nothing, session = Remote.Loading }
            , Api.sendIn (languageOf model.settings)
                { method = "POST"
                , path = "session"
                , body = Just (E.object [ ( "email", E.string model.email ), ( "password", E.string (PasswordInput.value model.password) ) ])
                , key = Nothing
                }
                Api.sessionDecoder
                LoginReply
            )

        LoginReply (Ok session) ->
            signedIn session { model | password = PasswordInput.clear model.password }

        LoginReply (Err failure) ->
            ( { model
                | session = Remote.Failed (Api.failureProblem failure)
                , loginProblem =
                    Just
                        (if failure.status == 401 then
                            Copy.attemptsFailed (localeOf model)

                         else
                            failure.message
                        )
              }
            , Cmd.none
            )

        SignOut ->
            ( model
            , Api.sendIn (languageOf model.settings) { method = "DELETE", path = "session", body = Nothing, key = Nothing } (D.succeed ()) SignedOut
            )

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
            let
                cleared =
                    { model
                        | issues = Remote.NotAsked
                        , detail = Remote.NotAsked
                        , projects = Remote.NotAsked
                        , issueForm = Nothing
                        , projectsPage = Nothing
                        , sprintsPage = Nothing
                        , boardPage = Nothing
                        , dashboardPage = Nothing
                        , logsPage = Nothing
                        , notice = Nothing
                    }
            in
            if routeAllowed session model.route then
                signedIn session cleared

            else
                let
                    ( next, cmd ) =
                        signedIn session { cleared | route = DashboardRoute }
                in
                ( next, Cmd.batch [ cmd, Nav.replaceUrl model.key "/dashboard" ] )

        SwitchedUser (Err failure) ->
            ( { model | notice = Just failure.message }, Cmd.none )

        SignedOut _ ->
            ( { model
                | session = Remote.Failed (Remote.problem Remote.unauthorized)
                , issues = Remote.NotAsked
                , detail = Remote.NotAsked
                , projects = Remote.NotAsked
                , loginProblem = Nothing
              }
            , Cmd.none
            )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                changed =
                    Table.query table /= Table.query model.table

                ( next, request ) =
                    if changed then
                        reloadIssues { model | table = table }

                    else
                        ( { model | table = table }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ] )

        IssuesReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                ( expiredFrom result { model | issues = Remote.settle model.issues (problem result) }, Cmd.none )

        ProjectsReply result ->
            ( { model | projects = Remote.settle model.projects (problem result) }, Cmd.none )

        ProjectMsg inner ->
            filterChanged ProjectMsg inner model.projectFilter (\s m -> { m | projectFilter = s }) model

        TypeMsg inner ->
            filterChanged TypeMsg inner model.typeFilter (\s m -> { m | typeFilter = s }) model

        PriorityMsg inner ->
            filterChanged PriorityMsg inner model.priorityFilter (\s m -> { m | priorityFilter = s }) model

        ScopeChanged scope ->
            reloadIssues { model | scope = scope, table = Table.setPage 1 model.table }

        Refresh ->
            enterRoute model

        DetailReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                case result of
                    Ok detail ->
                        let
                            withDetail =
                                { model
                                    | detail = Remote.settle model.detail (Ok detail)
                                    , statusSelect = Select.setValue (Just detail.issue.status) model.statusSelect
                                }
                        in
                        loadDiscussion detail.issue.id withDetail

                    Err failure ->
                        ( expired failure { model | detail = Remote.settle model.detail (problem result) }, Cmd.none )

        CommentsReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                ( { model | comments = Remote.settle model.comments (problem result) }, Cmd.none )

        ActivityReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                ( { model | activity = Remote.settle model.activity (problem result) }, Cmd.none )

        CommentInput value ->
            -- A changed text is another comment, so it gets another Idempotency-Key.
            ( { model | commentDraft = value, commentKey = Nothing, commentProblem = Nothing }, Cmd.none )

        SubmitComment ->
            case Remote.toMaybe model.detail of
                Nothing ->
                    ( model, Cmd.none )

                Just detail ->
                    let
                        ( key, withKey ) =
                            case model.commentKey of
                                Just existing ->
                                    ( existing, model )

                                Nothing ->
                                    nextKey model
                    in
                    ( { withKey | commentKey = Just key, commentBusy = True, commentProblem = Nothing }
                    , Api.send
                        { method = "POST"
                        , path = "issues/" ++ String.fromInt detail.issue.id ++ "/comments"
                        , body = Just (E.object [ ( "body", E.string model.commentDraft ) ])
                        , key = Just key
                        }
                        Api.commentDecoder
                        (CommentReply model.generation)
                    )

        CommentReply generation (Ok _) ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                case Remote.toMaybe model.detail of
                    Just detail ->
                        loadDiscussion detail.issue.id { model | commentDraft = "", commentKey = Nothing, commentProblem = Nothing, commentBusy = False }

                    Nothing ->
                        ( model, Cmd.none )

        CommentReply _ (Err failure) ->
            ( expired failure { model | commentBusy = False, commentProblem = Just (Dict.get "body" failure.fields |> Maybe.withDefault failure.message) }, Cmd.none )

        StatusMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.statusSelect

                moved =
                    { model | statusSelect = select }
            in
            case ( Select.value select, Select.value model.statusSelect, Remote.toMaybe model.detail ) of
                ( Just status, previous, Just detail ) ->
                    if Just status /= previous && status /= detail.issue.status then
                        let
                            ( key, withKey ) =
                                nextKey moved
                        in
                        ( { withKey | statusProblem = Nothing }
                        , Cmd.batch
                            [ Cmd.map StatusMsg cmd
                            , Api.send
                                { method = "PUT"
                                , path = "issues/" ++ String.fromInt detail.issue.id
                                , body = Just (E.object [ ( "version", E.int detail.issue.version ), ( "status", E.string status ) ])
                                , key = Just key
                                }
                                Api.issueDetailDecoder
                                (StatusReply model.generation)
                            ]
                        )

                    else
                        ( moved, Cmd.map StatusMsg cmd )

                _ ->
                    ( moved, Cmd.map StatusMsg cmd )

        StatusReply generation (Ok detail) ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                loadDiscussion detail.issue.id { model | detail = Remote.settle model.detail (Ok detail) }

        StatusReply _ (Err failure) ->
            let
                reset =
                    case Remote.toMaybe model.detail of
                        Just detail ->
                            Select.setValue (Just detail.issue.status) model.statusSelect

                        Nothing ->
                            model.statusSelect
            in
            ( expired failure
                { model
                    | statusSelect = reset
                    , statusProblem = Just (Dict.get "status" failure.fields |> Maybe.withDefault failure.message)
                }
            , if failure.status == 409 then
                case model.route of
                    IssueRoute issueKey ->
                        Api.get ("issue-keys/" ++ issueKey) Api.issueDetailDecoder (DetailReply model.generation)

                    _ ->
                        Cmd.none

              else
                Cmd.none
            )

        IssueFormMsg inner ->
            case model.issueForm of
                Just page ->
                    let
                        ( next, cmd, event ) =
                            IssueForm.update model.settings inner page

                        moved =
                            { model | issueForm = Just next }
                    in
                    case event of
                        Just (IssueForm.Saved detail) ->
                            ( { moved | notice = Just (Copy.save (localeOf model) ++ ": " ++ detail.issue.key) }
                            , Cmd.batch [ Cmd.map IssueFormMsg cmd, Nav.pushUrl model.key ("/issues/" ++ detail.issue.key) ]
                            )

                        Just IssueForm.Expired ->
                            ( { moved | session = Remote.Failed (Remote.problem Remote.unauthorized) }, Cmd.map IssueFormMsg cmd )

                        Nothing ->
                            ( moved, Cmd.map IssueFormMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        ProjectsMsg inner ->
            case model.projectsPage of
                Just page ->
                    let
                        ( next, cmd, event ) =
                            Projects.update model.settings inner page

                        moved =
                            { model | projectsPage = Just next }
                    in
                    case event of
                        Just (Projects.Saved detail) ->
                            ( moved, Cmd.batch [ Cmd.map ProjectsMsg cmd, Nav.pushUrl model.key ("/projects/" ++ String.fromInt detail.project.id) ] )

                        Just Projects.Expired ->
                            ( { moved | session = Remote.Failed (Remote.problem Remote.unauthorized) }, Cmd.map ProjectsMsg cmd )

                        Nothing ->
                            ( moved, Cmd.map ProjectsMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        SprintsMsg inner ->
            case model.sprintsPage of
                Just page ->
                    let
                        ( next, cmd, event ) =
                            Sprints.update model.settings inner page

                        moved =
                            { model | sprintsPage = Just next }
                    in
                    case event of
                        Just (Sprints.Saved sprint) ->
                            ( moved, Cmd.batch [ Cmd.map SprintsMsg cmd, Nav.pushUrl model.key ("/sprints/" ++ String.fromInt sprint.id) ] )

                        Just Sprints.Expired ->
                            ( { moved | session = Remote.Failed (Remote.problem Remote.unauthorized) }, Cmd.map SprintsMsg cmd )

                        Nothing ->
                            ( moved, Cmd.map SprintsMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        BoardMsg inner ->
            case model.boardPage of
                Just page ->
                    let
                        ( next, cmd, event ) =
                            Board.update model.settings inner page

                        moved =
                            { model | boardPage = Just next }
                    in
                    case event of
                        Just (Board.Open issueKey) ->
                            ( moved, Cmd.batch [ Cmd.map BoardMsg cmd, Nav.pushUrl model.key ("/issues/" ++ issueKey) ] )

                        Just Board.Expired ->
                            ( { moved | session = Remote.Failed (Remote.problem Remote.unauthorized) }, Cmd.map BoardMsg cmd )

                        Nothing ->
                            ( moved, Cmd.map BoardMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        DashboardMsg inner ->
            case model.dashboardPage of
                Just page ->
                    let
                        ( next, cmd, event ) =
                            Dashboard.update inner page

                        moved =
                            { model | dashboardPage = Just next }
                    in
                    case event of
                        Just Dashboard.Expired ->
                            ( { moved | session = Remote.Failed (Remote.problem Remote.unauthorized) }, Cmd.map DashboardMsg cmd )

                        Nothing ->
                            ( moved, Cmd.map DashboardMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        LogsMsg inner ->
            case model.logsPage of
                Just page ->
                    let
                        ( next, cmd, event ) =
                            Logs.update inner page

                        moved =
                            { model | logsPage = Just next }
                    in
                    case event of
                        Just Logs.Expired ->
                            ( { moved | session = Remote.Failed (Remote.problem Remote.unauthorized) }, Cmd.map LogsMsg cmd )

                        Nothing ->
                            ( moved, Cmd.map LogsMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        OpenBulk ->
            case Table.selection Ids.int model.table of
                Table.AllMatching _ ->
                    -- Cross-page edits belong on the backend; here only the ticked rows of the page change.
                    ( { model | notice = Just (Copy.bulkSelectSelected (localeOf model)), table = Table.dropAllMatching model.table }, Cmd.none )

                Table.Selected [] ->
                    ( model, Cmd.none )

                Table.Selected ids ->
                    let
                        ( bulk, cmd ) =
                            BulkEdit.open "bulk-open" ids model.bulk
                    in
                    ( { model | bulk = bulk }, Cmd.map BulkMsg cmd )

        BulkMsg inner ->
            let
                ( bulk, cmd, event ) =
                    BulkEdit.update inner model.bulk

                moved =
                    { model | bulk = bulk }
            in
            case event of
                Just (BulkEdit.Applied count) ->
                    let
                        ( reloaded, request ) =
                            reloadIssues { moved | table = Table.clearSelection moved.table, notice = Just (Copy.bulkDone (localeOf model) count) }
                    in
                    ( reloaded, Cmd.batch [ Cmd.map BulkMsg cmd, request ] )

                Just BulkEdit.Expired ->
                    ( { moved | session = Remote.Failed (Remote.problem Remote.unauthorized) }, Cmd.map BulkMsg cmd )

                Nothing ->
                    ( moved, Cmd.map BulkMsg cmd )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )

        SetLocale next ->
            savePreferences { model | settings = Settings.withLocale next model.settings }

        SetMode mode ->
            savePreferences { model | settings = Settings.withMode mode model.settings }

        SetDensity density ->
            savePreferences { model | settings = Settings.withDensity density model.settings }

        PreferencesSaved _ ->
            ( model, Cmd.none )

        GotZone zone ->
            ( { model | settings = Settings.withZone zone model.settings }, Cmd.none )

        Tick now ->
            ( { model | settings = Settings.withNow now model.settings }, Cmd.none )


expiredFrom : Result Failure a -> Model -> Model
expiredFrom result model =
    case result of
        Err failure ->
            expired failure model

        Ok _ ->
            model


signedIn : Session -> Model -> ( Model, Cmd Msg )
signedIn session model =
    let
        settings =
            applyPreferences session.preferences model.settings
    in
    enterRoute
        { model
            | session = Remote.Loaded session
            , settings = settings
            , loginProblem = Nothing
            , shell = AppShell.setPage (navigation (Settings.locale settings)) (pageOf model.route |> Maybe.withDefault PageBacklog) model.shell
        }


filterChanged :
    (Select.Msg String -> Msg)
    -> Select.Msg String
    -> Select.State String
    -> (Select.State String -> Model -> Model)
    -> Model
    -> ( Model, Cmd Msg )
filterChanged toMsg inner state set model =
    let
        ( next, cmd ) =
            Select.update inner state

        moved =
            set next model
    in
    if Select.value next /= Select.value state then
        let
            ( reloaded, request ) =
                reloadIssues { moved | table = Table.setPage 1 moved.table }
        in
        ( reloaded, Cmd.batch [ Cmd.map toMsg cmd, request ] )

    else
        ( moved, Cmd.map toMsg cmd )


savePreferences : Model -> ( Model, Cmd Msg )
savePreferences model =
    let
        ( key, withKey ) =
            nextKey model
    in
    ( withKey
    , Api.send
        { method = "PUT"
        , path = "preferences"
        , body = Just (Settings.encodePreferences model.settings)
        , key = Just key
        }
        D.value
        PreferencesSaved
    )



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title = Copy.appName
    , body =
        [ Klar.stylesheetFor model.settings
        , case Remote.toMaybe model.session of
            Just session ->
                appView model session

            Nothing ->
                if Remote.isLoading model.session then
                    Spinner.panel [] (Copy.loading (localeOf model))

                else
                    loginView model
        ]
    }


appView : Model -> Session -> Html Msg
appView model session =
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
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation l), SideNav.settings model.settings ] model.shell)
        , AppShell.pageTitle (routeTitle l model.route)
        , AppShell.contentMaxWidth 1600
        , AppShell.overlays (overlaysOf model)
        , AppShell.actions
            [ Button.view
                [ Button.ghost
                , Button.small
                , Button.onClick
                    (SetLocale
                        (if l == Locale.en then
                            Locale.nb

                         else
                            Locale.en
                        )
                    )
                , Button.settings model.settings
                ]
                (if l == Locale.en then
                    "Norsk"

                 else
                    "English"
                )
            , Button.view [ Button.ghost, Button.small, Button.onClick SignOut, Button.settings model.settings ] (Copy.signOut l)
            ]
        , AppShell.userMenu (userMenuView model session)
        ]
        [ case model.notice of
            Just text ->
                Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings model.settings ] text

            Nothing ->
                Html.text ""
        , case model.route of
            BacklogRoute ->
                backlogView model

            IssueRoute issueKey ->
                issueView model issueKey

            NewIssueRoute ->
                pageOr model.issueForm (\page -> Html.map IssueFormMsg (IssueForm.view model.settings page))

            EditIssueRoute _ ->
                pageOr model.issueForm (\page -> Html.map IssueFormMsg (IssueForm.view model.settings page))

            ProjectsRoute _ ->
                pageOr model.projectsPage (\page -> Html.map ProjectsMsg (Projects.view model.settings (can "project.manage" model) page))

            DashboardRoute ->
                pageOr model.dashboardPage (\page -> Html.map DashboardMsg (Dashboard.view model.settings page))

            AuditRoute ->
                pageOr model.logsPage (\page -> Html.map LogsMsg (Logs.view model.settings (can "audit.read" model) page))

            ActivityRoute ->
                pageOr model.logsPage (\page -> Html.map LogsMsg (Logs.view model.settings (can "audit.read" model) page))

            BoardRoute ->
                pageOr model.boardPage (\page -> Html.map BoardMsg (Board.view model.settings (can "board.move" model) page))

            SprintsRoute _ ->
                pageOr model.sprintsPage (\page -> Html.map SprintsMsg (Sprints.view model.settings (can "sprint.manage" model) page))

            SettingsRoute ->
                settingsView model

            NotFoundRoute ->
                notFoundView model.settings
        ]


pageOr : Maybe a -> (a -> Html Msg) -> Html Msg
pageOr page toHtml =
    case page of
        Just value ->
            toHtml value

        Nothing ->
            Html.text ""


overlaysOf : Model -> List (Overlay.Overlay Msg)
overlaysOf model =
    BulkEdit.overlay model.settings model.bulk
        |> Overlay.map BulkMsg
        |> List.singleton
        |> (\base ->
                case ( model.route, model.sprintsPage ) of
                    ( SprintsRoute _, Just page ) ->
                        base ++ List.map (Overlay.map SprintsMsg) (Sprints.overlays model.settings page)

                    _ ->
                        base
           )


routeTitle : Locale -> Route -> String
routeTitle l route =
    case route of
        BacklogRoute ->
            Copy.backlog l

        IssueRoute issueKey ->
            issueKey

        NewIssueRoute ->
            Copy.newIssue l

        EditIssueRoute issueKey ->
            Copy.editIssue l ++ " " ++ issueKey

        ProjectsRoute _ ->
            Copy.projects l

        SprintsRoute _ ->
            Copy.sprints l

        DashboardRoute ->
            CopyReports.dashboardTitle l

        BoardRoute ->
            CopyReports.boardTitle l

        AuditRoute ->
            CopyReports.auditTitle l

        ActivityRoute ->
            CopyReports.activityTitle l

        SettingsRoute ->
            Copy.settings l

        NotFoundRoute ->
            Copy.notFound l


notFoundView : Settings -> Html Msg
notFoundView settings =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.notFound l) ]
        , EmptyState.view [ EmptyState.title (Copy.notFound l), EmptyState.description (Copy.notFoundHint l), EmptyState.settings settings, EmptyState.actions [ Button.view [ Button.primary, Button.href (Link.internal "/issues"), Button.settings settings ] (Copy.backlog l) ] ]
        ]


loginView : Model -> Html Msg
loginView model =
    let
        l =
            localeOf model
    in
    Settings.scope model.settings
        [ Layout.container [ Layout.maxWidth 520, Layout.padding 12 ]
            [ Layout.stack [ Layout.gap 6 ]
                [ Text.title (Copy.signInTitle l)
                , Text.lead (Copy.signInHint l)
                , Card.view [ Card.title (Copy.signIn l) ]
                    [ Layout.stack [ Layout.gap 4 ]
                        [ case model.loginProblem of
                            Just message ->
                                Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings model.settings ] message

                            Nothing ->
                                Html.text ""
                        , TextInput.view
                            [ TextInput.id "login-email"
                            , TextInput.label (Copy.email l)
                            , TextInput.email
                            , TextInput.autocomplete "username"
                            , TextInput.autofocus
                            , TextInput.value model.email
                            , TextInput.onInput EmailInput
                            , TextInput.settings model.settings
                            ]
                        , PasswordInput.view PasswordMsg
                            [ PasswordInput.label (Copy.password l)
                            , PasswordInput.currentPassword
                            , PasswordInput.onEnter SubmitLogin
                            , PasswordInput.settings model.settings
                            ]
                            model.password
                        , Button.view [ Button.primary, Button.id "sign-in", Button.onClick SubmitLogin, Button.loading (Remote.isLoading model.session), Button.settings model.settings ] (Copy.signIn l)
                        ]
                    ]
                , Text.caption (Copy.demoHint l)
                , if List.isEmpty model.demoUsers then
                    Html.text ""

                  else
                    Layout.row [ Layout.gap 2, Layout.wrap ]
                        (List.map
                            (\user ->
                                Button.view [ Button.small, Button.onClick (PickDemoUser user.email), Button.settings model.settings ]
                                    (user.name ++ " (" ++ user.role ++ ")")
                            )
                            model.demoUsers
                        )
                ]
            ]
        ]


{-| The account menu. With --demo it lists the demo users: choosing one switches the session
without typing a password.
-}
userMenuView : Model -> Session -> Html Msg
userMenuView model session =
    let
        l =
            localeOf model
    in
    Menu.view UserMenuMsg
        [ Menu.kebab (Copy.accountMenu l)
        , Menu.alignEnd
        , Menu.settings model.settings
        , Menu.items
            (if session.demo && not (List.isEmpty model.demoUsers) then
                Menu.heading (Copy.switchDemoUser l)
                    :: List.map
                        (\user ->
                            Menu.item (user.name ++ " (" ++ user.role ++ ")") (SwitchDemoUser user.email)
                                |> (if user.email == session.user.email then
                                        Menu.disabledItem

                                    else
                                        identity
                                   )
                        )
                        model.demoUsers
                    ++ [ Menu.separator, Menu.item (Copy.signOut l) SignOut ]

             else
                [ Menu.item (Copy.signOut l) SignOut ]
            )
        ]
        model.userMenu


categoryTone : String -> Theme.Tone
categoryTone category =
    case category of
        "done" ->
            Theme.Success

        "doing" ->
            Theme.Primary

        _ ->
            Theme.Neutral


priorityTone : String -> Theme.Tone
priorityTone priority =
    case priority of
        "urgent" ->
            Theme.Danger

        "high" ->
            Theme.Warning

        "medium" ->
            Theme.Info

        _ ->
            Theme.Neutral


backlogView : Model -> Html Msg
backlogView model =
    let
        l =
            localeOf model

        projectOptions =
            Remote.toMaybe model.projects
                |> Maybe.withDefault []
                |> List.map (\p -> Select.option p.key (p.key ++ " · " ++ p.name))
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.backlog l)
            , PageHeader.subtitle (Copy.backlogHint l)
            , PageHeader.actions
                (if can "issue.create" model then
                    [ Button.view [ Button.primary, Button.id "new-issue", Button.href (Link.internal "/issues/new"), Button.settings model.settings ] (Copy.newIssue l) ]

                 else
                    []
                )
            ]
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
            [ SegmentedControl.view
                [ SegmentedControl.label (Copy.scope l)
                , SegmentedControl.options
                    [ SegmentedControl.option ScopeAll (Copy.filterAll l)
                    , SegmentedControl.option ScopeOpen (Copy.filterOpen l)
                    , SegmentedControl.option ScopeMine (Copy.filterMine l)
                    ]
                , SegmentedControl.selected model.scope
                , SegmentedControl.onChange ScopeChanged
                ]
            , Select.view ProjectMsg
                [ Select.label (Copy.project l)
                , Select.options projectOptions
                , Select.clearable
                , Select.placeholder (Copy.projectAll l)
                , Select.settings model.settings
                ]
                model.projectFilter
            , Select.view TypeMsg
                [ Select.label "Type"
                , Select.options (List.map (\t -> Select.option t (Copy.issueType l t)) [ "epic", "story", "task", "bug" ])
                , Select.clearable
                , Select.placeholder (Copy.typeAll l)
                , Select.settings model.settings
                ]
                model.typeFilter
            , Select.view PriorityMsg
                [ Select.label (Copy.priority l)
                , Select.options (List.map (\p -> Select.option p (Copy.priorityName l p)) [ "urgent", "high", "medium", "low" ])
                , Select.clearable
                , Select.placeholder (Copy.priorityAll l)
                , Select.settings model.settings
                ]
                model.priorityFilter
            ]
        , issueTable model
        ]


issueTable : Model -> Html Msg
issueTable model =
    let
        l =
            localeOf model
    in
    Table.view TableMsg
        ([ Table.rowId Ids.int .id
         , Table.rowLabel .key
         , Table.ariaLabel (Copy.backlog l)
         , Table.remote (Remote.map .items model.issues)
         , Table.server { total = Remote.toMaybe model.issues |> Maybe.map .total }
         , Table.columns
            [ Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 110, Table.cell (\i -> Link.view [ Link.settings model.settings ] (Link.internal ("/issues/" ++ i.key)) i.key) ]
            , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 280, Table.wrap ]
            , Table.text (Table.columnId "type") "Type" (\i -> Copy.issueType l i.issueType) [ Table.width 110 ]
            , Table.status (Table.columnId "status") (Copy.status l) (\i -> ( categoryTone i.statusCategory, i.statusName )) [ Table.width 140 ]
            , Table.status (Table.columnId "priority") (Copy.priority l) (\i -> ( priorityTone i.priority, Copy.priorityName l i.priority )) [ Table.width 120 ]
            , Table.int (Table.columnId "estimate") (Copy.estimate l) .estimate [ Table.width 90, Table.alignRight ]
            , Table.text (Table.columnId "assignee") (Copy.assignee l) (\i -> assigneeText l i.assigneeName) [ Table.width 170 ]
            , Table.text (Table.columnId "updated") (Copy.updated l) (.updatedAt >> timeText model.settings) [ Table.width 120 ]
            ]
         , Table.searchable
         , Table.searchPlaceholder (Copy.searchIssues l)
         , Table.pageSizes [ 25, 50, 100 ]
         , Table.settings model.settings
         , Table.onRetry Refresh
         , Table.onRefresh Refresh
         , Table.emptyState [ EmptyState.title (Copy.noIssues l), EmptyState.settings model.settings ]
         ]
            ++ (if can "issue.bulk" model then
                    [ Table.selectable
                    , Table.bulkActions [ Button.view [ Button.small, Button.id "bulk-open", Button.onClick OpenBulk, Button.settings model.settings ] (Copy.editSelected l) ]
                    ]

                else
                    []
               )
        )
        model.table


assigneeText : Locale -> String -> String
assigneeText l name =
    if name == "" then
        Copy.unassigned l

    else
        name


issueView : Model -> String -> Html Msg
issueView model issueKey =
    let
        l =
            localeOf model

        subtitle =
            Remote.toMaybe model.detail |> Maybe.map (.issue >> .title) |> Maybe.withDefault ""
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view
            [ PageHeader.title issueKey
            , PageHeader.subtitle subtitle
            , PageHeader.backLink { href = "/issues", label = Copy.backlog l }
            , PageHeader.actions
                (if can "issue.edit" model then
                    [ Button.view [ Button.id "edit-issue", Button.href (Link.internal ("/issues/" ++ issueKey ++ "/edit")), Button.settings model.settings ] (Copy.edit l) ]

                 else
                    []
                )
            ]
            :: RemoteView.view [ RemoteView.id "issue-detail", RemoteView.onRetry Refresh, RemoteView.settings model.settings ] model.detail (detailBody model)
        )


detailBody : Model -> IssueDetail -> List (Html Msg)
detailBody model detail =
    let
        l =
            localeOf model

        issue =
            detail.issue
    in
    [ Layout.grid [ Layout.columns 2, Layout.gap 4, Layout.minColumn 420 ]
        [ Card.view [ Card.title (Copy.description l) ]
            [ if detail.description == "" then
                Text.muted "-"

              else
                Markdown.view [ Markdown.headingOffset 2, Markdown.settings model.settings ] detail.description
            ]
        , Card.view [ Card.title "Details" ]
            [ Layout.stack [ Layout.gap 4 ]
                [ Select.view StatusMsg
                    [ Select.label (Copy.status l)
                    , Select.options (List.map (\s -> Select.option s.key s.name) detail.workflow)
                    , Select.errorMaybe model.statusProblem
                    , Select.settings model.settings
                    ]
                    model.statusSelect
                , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings model.settings ]
                    [ DescriptionList.text "Type" (Copy.issueType l issue.issueType)
                    , DescriptionList.html (Copy.priority l) (Badge.status (priorityTone issue.priority) (Copy.priorityName l issue.priority))
                    , DescriptionList.text (Copy.estimate l) (String.fromInt issue.estimate)
                    , DescriptionList.text (Copy.assignee l) (assigneeText l issue.assigneeName)
                    , DescriptionList.text (Copy.reporter l) detail.reporterName
                    , DescriptionList.maybe (Copy.sprint l) (nonEmpty issue.sprintName)
                    , DescriptionList.maybe (Copy.parent l) (nonEmpty issue.parentKey)
                    , DescriptionList.maybe (Copy.dueDate l) (nonEmpty issue.dueDate)
                    , DescriptionList.maybe (Copy.labelsLabel l) (nonEmpty (String.join ", " issue.labels))
                    , DescriptionList.text (Copy.updated l) (timeText model.settings issue.updatedAt)
                    ]
                ]
            ]
        ]
    , if issue.issueType == "epic" then
        Card.view [ Card.title (Copy.children l) ]
            [ if List.isEmpty detail.children then
                Text.muted (Copy.noChildren l)

              else
                Layout.stack [ Layout.gap 2 ]
                    (List.map
                        (\child ->
                            Layout.row [ Layout.gap 3, Layout.alignCenter ]
                                [ Link.view [ Link.settings model.settings ] (Link.internal ("/issues/" ++ child.key)) child.key
                                , Text.text child.title
                                , Badge.status (categoryTone child.statusCategory) child.statusName
                                ]
                        )
                        detail.children
                    )
            ]

      else
        Html.text ""
    , Card.view [ Card.title (Copy.comments l ++ " (" ++ String.fromInt detail.commentCount ++ ")") ]
        [ Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "issue-comments", RemoteView.onRetry Refresh, RemoteView.settings model.settings ]
                model.comments
                (\page ->
                    if List.isEmpty page.items then
                        [ Text.muted (Copy.noComments l) ]

                    else
                        List.map (commentView model.settings) page.items
                )
                ++ [ TextArea.view
                        [ TextArea.id "comment-body"
                        , TextArea.label (Copy.comment l)
                        , TextArea.placeholder (Copy.commentPlaceholder l)
                        , TextArea.hint (Copy.commentMarkdown l)
                        , TextArea.value model.commentDraft
                        , TextArea.onInput CommentInput
                        , TextArea.onCtrlEnter SubmitComment
                        , TextArea.errorMaybe model.commentProblem
                        , TextArea.rows 3
                        , TextArea.settings model.settings
                        ]
                   , Layout.row [] [ Button.view [ Button.primary, Button.onClick SubmitComment, Button.disabled (String.trim model.commentDraft == ""), Button.loading model.commentBusy, Button.settings model.settings ] (Copy.saveComment l) ]
                   ]
            )
        ]
    , Card.view [ Card.title (Copy.history l) ]
        (RemoteView.view [ RemoteView.id "issue-history", RemoteView.onRetry Refresh, RemoteView.settings model.settings ]
            model.activity
            (\page ->
                if List.isEmpty page.items then
                    [ Text.muted (Copy.noActivity l) ]

                else
                    [ Layout.stack [ Layout.gap 2 ] (List.map (activityView model.settings) page.items) ]
            )
        )
    ]


nonEmpty : String -> Maybe String
nonEmpty value =
    if value == "" then
        Nothing

    else
        Just value


{-| A server timestamp in the zone and language of the user.
-}
timeText : Settings -> String -> String
timeText settings iso =
    case Date.posixFromIso iso of
        Just posix ->
            Settings.dateTime settings posix

        Nothing ->
            iso


commentView : Settings -> Comment -> Html Msg
commentView settings c =
    Layout.stack [ Layout.gap 1 ]
        [ Layout.row [ Layout.gap 2, Layout.alignBaseline ]
            [ Text.strong c.authorName
            , Text.caption (timeText settings c.createdAt)
            ]
        , Markdown.view [ Markdown.headingOffset 3, Markdown.settings settings ] c.body
        ]


activityView : Settings -> Activity -> Html Msg
activityView settings a =
    Layout.row [ Layout.gap 3, Layout.alignBaseline ]
        [ Text.caption (timeText settings a.at)
        , Text.text (Copy.activityLine (Settings.locale settings) { actor = a.actorName, kind = a.kind, field = a.field, old = a.oldValue, new = a.newValue })
        ]


settingsView : Model -> Html Msg
settingsView model =
    let
        l =
            localeOf model
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.settings l), PageHeader.subtitle (Copy.settingsHint l) ]
        , Card.view []
            [ Layout.stack [ Layout.gap 6 ]
                [ SegmentedControl.view
                    [ SegmentedControl.id "setting-language"
                    , SegmentedControl.label (Copy.language l)
                    , SegmentedControl.options [ SegmentedControl.option Locale.en "English", SegmentedControl.option Locale.nb "Norsk" ]
                    , SegmentedControl.selected l
                    , SegmentedControl.onChange SetLocale
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.id "setting-theme"
                    , SegmentedControl.label (Copy.theme l)
                    , SegmentedControl.options
                        [ SegmentedControl.option Theme.Light (Copy.light l)
                        , SegmentedControl.option Theme.Dark (Copy.dark l)
                        , SegmentedControl.option Theme.System (Copy.system l)
                        ]
                    , SegmentedControl.selected (Settings.mode model.settings)
                    , SegmentedControl.onChange SetMode
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.id "setting-density"
                    , SegmentedControl.label (Copy.density l)
                    , SegmentedControl.options
                        [ SegmentedControl.option Theme.Comfortable (Copy.comfortable l)
                        , SegmentedControl.option Theme.Compact (Copy.compact l)
                        ]
                    , SegmentedControl.selected (Settings.density model.settings)
                    , SegmentedControl.onChange SetDensity
                    ]
                ]
            ]
        ]
