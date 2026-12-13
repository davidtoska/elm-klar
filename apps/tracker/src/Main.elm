module Main exposing (main)

import Api exposing (Activity, Comment, Failure, Issue, IssueDetail, Page, Project, Session)
import Browser
import Browser.Navigation as Nav
import Copy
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
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Markdown as Markdown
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
import Task
import Time
import Url exposing (Url)
import Url.Builder
import Url.Parser as Parser exposing ((</>), Parser)



-- ROUTES


type Route
    = BacklogRoute
    | IssueRoute String
    | SettingsRoute
    | NotFoundRoute


{-| The pages of the side menu.
-}
type Page_
    = PageBacklog
    | PageSettings


routeParser : Parser (Route -> a) a
routeParser =
    Parser.oneOf
        [ Parser.map BacklogRoute Parser.top
        , Parser.map BacklogRoute (Parser.s "issues")
        , Parser.map IssueRoute (Parser.s "issues" </> Parser.string)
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

        IssueRoute _ ->
            Just PageBacklog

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

                PageSettings ->
                    "settings"
        )
        [ PageBacklog, PageSettings ]


navigation : Locale -> List (SideNav.Entry Page_ msg)
navigation locale =
    [ SideNav.section "Tracker"
        [ SideNav.item pageKeys { key = PageBacklog, label = Copy.backlog locale, href = "/issues" }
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
    , statusSelect : Select.State String
    , statusProblem : Maybe String
    }


type Msg
    = ShellMsg AppShell.Msg
    | SessionReply (Result Failure Session)
    | EmailInput String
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
    | SetLocale Locale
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
      , statusSelect = Select.init "issue-status"
      , statusProblem = Nothing
      }
    , Cmd.batch [ Api.get "session" Api.sessionDecoder SessionReply, Task.perform GotZone Time.here ]
    )


localeOf : Model -> Locale
localeOf model =
    Settings.locale model.settings


problem : Result Failure a -> Result Remote.Problem a
problem =
    Result.mapError Api.failureProblem


{-| A fresh Idempotency-Key. The same key is reused only to repeat the same write.
-}
nextKey : Model -> ( String, Model )
nextKey model =
    ( model.seed ++ "-" ++ String.fromInt model.sequence, { model | sequence = model.sequence + 1 } )


applyPreferences : Api.Preferences -> Settings -> Settings
applyPreferences prefs settings =
    settings
        |> Settings.withLocale (Locale.fromCode prefs.locale |> Maybe.withDefault Locale.en)
        |> Settings.withMode (Theme.modeFromKey prefs.theme |> Maybe.withDefault Theme.System)
        |> Settings.withDensity
            (if prefs.density == "compact" then
                Theme.Compact

             else
                Theme.Comfortable
            )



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

        _ ->
            ( model, Cmd.none )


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

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd )

        SubmitLogin ->
            ( { model | loginProblem = Nothing, session = Remote.Loading }
            , Api.send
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
            , Api.send { method = "DELETE", path = "session", body = Nothing, key = Nothing } (D.succeed ()) SignedOut
            )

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
                    ( { withKey | commentKey = Just key }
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
                        loadDiscussion detail.issue.id { model | commentDraft = "", commentKey = Nothing, commentProblem = Nothing }

                    Nothing ->
                        ( model, Cmd.none )

        CommentReply _ (Err failure) ->
            ( expired failure { model | commentProblem = Just (Dict.get "body" failure.fields |> Maybe.withDefault failure.message) }, Cmd.none )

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
    enterRoute
        { model
            | session = Remote.Loaded session
            , settings = applyPreferences session.preferences model.settings
            , loginProblem = Nothing
            , shell = AppShell.setPage (navigation (Locale.fromCode session.preferences.locale |> Maybe.withDefault Locale.en)) (pageOf model.route |> Maybe.withDefault PageBacklog) model.shell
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

        settings =
            model.settings
    in
    ( withKey
    , Api.send
        { method = "PUT"
        , path = "preferences"
        , body =
            Just
                (E.object
                    [ ( "locale", E.string (Locale.toCode (Settings.locale settings)) )
                    , ( "theme", E.string (Theme.modeKey (Settings.mode settings)) )
                    , ( "density"
                      , E.string
                            (if Settings.density settings == Theme.Compact then
                                "compact"

                             else
                                "comfortable"
                            )
                      )
                    ]
                )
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
                ]
                (if l == Locale.en then
                    "Norsk"

                 else
                    "English"
                )
            , Button.view [ Button.ghost, Button.small, Button.onClick SignOut ] (Copy.signOut l)
            ]
        ]
        [ case model.route of
            BacklogRoute ->
                backlogView model

            IssueRoute issueKey ->
                issueView model issueKey

            SettingsRoute ->
                settingsView model

            NotFoundRoute ->
                notFoundView l
        ]


routeTitle : Locale -> Route -> String
routeTitle l route =
    case route of
        BacklogRoute ->
            Copy.backlog l

        IssueRoute issueKey ->
            issueKey

        SettingsRoute ->
            Copy.settings l

        NotFoundRoute ->
            Copy.notFound l


notFoundView : Locale -> Html Msg
notFoundView l =
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.notFound l) ]
        , EmptyState.view [ EmptyState.title (Copy.notFound l), EmptyState.description (Copy.notFoundHint l), EmptyState.actions [ Button.view [ Button.primary, Button.href (Link.internal "/issues") ] (Copy.backlog l) ] ]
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
                        , Button.view [ Button.primary, Button.id "sign-in", Button.onClick SubmitLogin, Button.loading (Remote.isLoading model.session) ] (Copy.signIn l)
                        ]
                    ]
                , Text.caption (Copy.demoHint l)
                ]
            ]
        ]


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
        [ Table.rowId Ids.int .id
        , Table.rowLabel .key
        , Table.ariaLabel (Copy.backlog l)
        , Table.remote (Remote.map .items model.issues)
        , Table.server { total = Remote.toMaybe model.issues |> Maybe.map .total }
        , Table.columns
            [ Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 110, Table.cell (\i -> Link.view [] (Link.internal ("/issues/" ++ i.key)) i.key) ]
            , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 280, Table.wrap ]
            , Table.text (Table.columnId "type") "Type" (\i -> Copy.issueType l i.issueType) [ Table.width 110 ]
            , Table.status (Table.columnId "status") (Copy.status l) (\i -> ( categoryTone i.statusCategory, i.statusName )) [ Table.width 140 ]
            , Table.status (Table.columnId "priority") (Copy.priority l) (\i -> ( priorityTone i.priority, Copy.priorityName l i.priority )) [ Table.width 120 ]
            , Table.int (Table.columnId "estimate") (Copy.estimate l) .estimate [ Table.width 90, Table.alignRight ]
            , Table.text (Table.columnId "assignee") (Copy.assignee l) (\i -> assigneeText l i.assigneeName) [ Table.width 170 ]
            , Table.text (Table.columnId "updated") (Copy.updated l) (.updatedAt >> String.left 10) [ Table.width 120 ]
            ]
        , Table.searchable
        , Table.searchPlaceholder (Copy.searchIssues l)
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.settings model.settings
        , Table.onRetry Refresh
        , Table.onRefresh Refresh
        , Table.emptyState [ EmptyState.title (Copy.noIssues l) ]
        ]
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
                    , DescriptionList.text (Copy.updated l) (String.left 16 issue.updatedAt |> String.replace "T" " ")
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
                                [ Link.view [] (Link.internal ("/issues/" ++ child.key)) child.key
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
                        List.map (commentView l) page.items
                )
                ++ [ TextArea.view
                        [ TextArea.id "comment-body"
                        , TextArea.label (Copy.comment l)
                        , TextArea.placeholder (Copy.commentPlaceholder l)
                        , TextArea.value model.commentDraft
                        , TextArea.onInput CommentInput
                        , TextArea.onCtrlEnter SubmitComment
                        , TextArea.errorMaybe model.commentProblem
                        , TextArea.rows 3
                        , TextArea.settings model.settings
                        ]
                   , Layout.row [] [ Button.view [ Button.primary, Button.onClick SubmitComment, Button.disabled (String.trim model.commentDraft == "") ] (Copy.saveComment l) ]
                   ]
            )
        ]
    , Card.view [ Card.title (Copy.history l) ]
        (RemoteView.view [ RemoteView.id "issue-history", RemoteView.onRetry Refresh, RemoteView.settings model.settings ]
            model.activity
            (\page -> [ Layout.stack [ Layout.gap 2 ] (List.map (activityView l) page.items) ])
        )
    ]


nonEmpty : String -> Maybe String
nonEmpty value =
    if value == "" then
        Nothing

    else
        Just value


commentView : Locale -> Comment -> Html Msg
commentView l c =
    Layout.stack [ Layout.gap 1 ]
        [ Layout.row [ Layout.gap 2, Layout.alignBaseline ]
            [ Text.strong c.authorName
            , Text.caption (String.left 16 c.createdAt |> String.replace "T" " ")
            ]
        , Text.paragraph c.body
        ]


activityView : Locale -> Activity -> Html Msg
activityView l a =
    Layout.row [ Layout.gap 3, Layout.alignBaseline ]
        [ Text.caption (String.left 16 a.at |> String.replace "T" " ")
        , Text.text (Copy.activityLine l { actor = a.actorName, kind = a.kind, field = a.field, old = a.oldValue, new = a.newValue })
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
