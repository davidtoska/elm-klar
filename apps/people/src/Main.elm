module Main exposing (main)

import Api exposing (Dashboard, Department, Detail, Employee, Failure, HistoryEntry, Me, Page, Preferences)
import Browser
import Browser.Navigation as Nav
import Copy exposing (Key(..))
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
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route exposing (Route)
import Url exposing (Url)
import Url.Builder


type NavPage
    = NavDashboard_
    | NavDirectory_
    | NavSettings_


type alias Model =
    { key : Nav.Key
    , nonce : String
    , writes : Int
    , route : Route
    , shell : AppShell.State NavPage
    , settings : Settings.Settings
    , session : Remote Me
    , notice : Maybe ( Theme.Tone, String )

    -- sign in
    , email : String
    , password : PasswordInput.State
    , signingIn : Bool
    , signInFailure : Maybe Failure

    -- directory
    , table : Table.State Int
    , employees : Remote (Page Employee)
    , listGeneration : Int
    , departments : Remote (List Department)

    -- employee detail
    , detail : Remote Detail
    , history : Remote (Page HistoryEntry)
    , historyTable : Table.State Int

    -- dashboard
    , dashboard : Remote Dashboard

    -- settings
    , languageSelect : Select.State String
    , themeSelect : Select.State String
    , densitySelect : Select.State String
    }


type Msg
    = ShellMsg AppShell.Msg
    | LinkClicked Browser.UrlRequest
    | UrlChanged Url
    | NoOp
      -- session
    | GotSession (Result Failure Me)
    | EmailChanged String
    | PasswordMsg PasswordInput.Msg
    | UseDemoUser String String
    | SubmitSignIn
    | SignedIn (Result Failure ())
    | UseLocale String
    | SignOut
    | SignedOut (Result Failure ())
      -- directory
    | TableMsg Table.Msg
    | RefreshEmployees
    | GotEmployees Int (Result Failure (Page Employee))
    | GotDepartments (Result Failure (List Department))
    | OpenEmployee Employee
      -- detail
    | GotDetail Int (Result Failure Detail)
    | GotHistory Int (Result Failure (Page HistoryEntry))
    | HistoryTableMsg Table.Msg
    | RefreshDetail
      -- dashboard
    | GotDashboard (Result Failure Dashboard)
    | RefreshDashboard
      -- settings
    | LanguageMsg (Select.Msg String)
    | ThemeMsg (Select.Msg String)
    | DensityMsg (Select.Msg String)
    | PreferencesSaved (Result Failure Preferences)
    | DismissNotice


main : Program String Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        , onUrlRequest = LinkClicked
        , onUrlChange = UrlChanged
        }


init : String -> Url -> Nav.Key -> ( Model, Cmd Msg )
init nonce url key =
    let
        route =
            Route.fromUrl url
    in
    ( { key = key
      , nonce = nonce
      , writes = 0
      , route = route
      , shell = AppShell.init { id = "people", key = key, url = url } |> AppShell.setPage (navigation Locale.en) (navPage route)
      , settings = Settings.default |> Settings.withTheme Theme.ocean
      , session = Remote.Loading
      , notice = Nothing
      , email = ""
      , password = PasswordInput.init "sign-in-password"
      , signingIn = False
      , signInFailure = Nothing
      , table = Table.init "employees" |> Table.setPageSize 25
      , employees = Remote.NotAsked
      , listGeneration = 0
      , departments = Remote.NotAsked
      , detail = Remote.NotAsked
      , history = Remote.NotAsked
      , historyTable = Table.init "history"
      , dashboard = Remote.NotAsked
      , languageSelect = Select.init "settings-language"
      , themeSelect = Select.init "settings-theme"
      , densitySelect = Select.init "settings-density"
      }
    , Api.get "/api/me" Api.meDecoder GotSession
    )


locale : Model -> Locale
locale model =
    Settings.locale model.settings


t : Model -> Key -> String
t model =
    Copy.text (locale model)


nextKey : Model -> ( String, Model )
nextKey model =
    ( model.nonce ++ "-" ++ String.fromInt model.writes, { model | writes = model.writes + 1 } )



-- Routing and loading


navPage : Route -> NavPage
navPage route =
    case route of
        Route.Dashboard ->
            NavDashboard_

        Route.Settings ->
            NavSettings_

        _ ->
            NavDirectory_


navIds : Ids.Ids NavPage
navIds =
    Ids.make
        { toKey =
            \page ->
                case page of
                    NavDashboard_ ->
                        "dashboard"

                    NavDirectory_ ->
                        "directory"

                    NavSettings_ ->
                        "settings"
        , fromKey =
            \key ->
                case key of
                    "dashboard" ->
                        Just NavDashboard_

                    "directory" ->
                        Just NavDirectory_

                    "settings" ->
                        Just NavSettings_

                    _ ->
                        Nothing
        }


navigation : Locale -> List (SideNav.Entry NavPage Msg)
navigation lang =
    let
        label key =
            Copy.text lang key
    in
    [ SideNav.item navIds { key = NavDashboard_, label = label NavDashboard, href = Route.toPath Route.Dashboard } |> SideNav.withIcon Icon.home
    , SideNav.item navIds { key = NavDirectory_, label = label NavDirectory, href = Route.toPath Route.Directory } |> SideNav.withIcon Icon.users
    , SideNav.item navIds { key = NavSettings_, label = label NavSettings, href = Route.toPath Route.Settings } |> SideNav.withIcon Icon.settings
    ]


can : Model -> String -> Bool
can model permission =
    Remote.toMaybe model.session |> Maybe.map (.permissions >> List.member permission) |> Maybe.withDefault False


enter : Route -> Model -> ( Model, Cmd Msg )
enter route model =
    let
        base =
            { model | route = route, shell = AppShell.setPage (navigation (locale model)) (navPage route) model.shell }
    in
    case route of
        Route.Dashboard ->
            if can model "dashboard.view" then
                ( { base | dashboard = Remote.refresh base.dashboard |> startIfEmpty }, Api.get "/api/dashboard" Api.dashboardDecoder GotDashboard )

            else
                ( base, Cmd.none )

        Route.Directory ->
            let
                ( listed, listCmd ) =
                    fetchEmployees base
            in
            ( listed
            , Cmd.batch
                [ listCmd
                , if Remote.isLoaded base.departments then
                    Cmd.none

                  else
                    Api.get "/api/departments" Api.departmentsDecoder GotDepartments
                ]
            )

        Route.Employee id ->
            ( { base | detail = Remote.Loading, history = Remote.Loading, historyTable = Table.init "history" }
            , Cmd.batch
                [ Api.get (employeePath id) Api.detailDecoder (GotDetail id)
                , Api.get (employeePath id ++ "/history?pageSize=100") Api.historyPageDecoder (GotHistory id)
                ]
            )

        _ ->
            ( base, Cmd.none )


startIfEmpty : Remote a -> Remote a
startIfEmpty remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        other ->
            other


employeePath : Int -> String
employeePath id =
    "/api/employees/" ++ String.fromInt id


{-| The server list request is the table's query: search, filters, sort and page.
-}
fetchEmployees : Model -> ( Model, Cmd Msg )
fetchEmployees model =
    let
        query =
            Table.query model.table

        filterValue name =
            query.filters
                |> List.filter (\( column, _ ) -> Table.columnName column == name)
                |> List.head
                |> Maybe.andThen
                    (\( _, filter ) ->
                        case filter of
                            Table.OneOf (first :: _) ->
                                Just first

                            _ ->
                                Nothing
                    )

        ( sortKey, direction ) =
            case query.sort of
                ( column, dir ) :: _ ->
                    ( Table.columnName column
                    , if dir == Table.Ascending then
                        "asc"

                      else
                        "desc"
                    )

                [] ->
                    ( "name", "asc" )

        optional name value =
            value |> Maybe.map (\v -> [ Url.Builder.string name v ]) |> Maybe.withDefault []

        path =
            Url.Builder.absolute [ "api", "employees" ]
                ([ Url.Builder.int "page" query.page
                 , Url.Builder.int "pageSize" query.pageSize
                 , Url.Builder.string "sort" sortKey
                 , Url.Builder.string "dir" direction
                 ]
                    ++ (if String.trim query.search == "" then
                            []

                        else
                            [ Url.Builder.string "q" (String.trim query.search) ]
                       )
                    ++ optional "status" (filterValue "status")
                    ++ optional "department" (filterValue "department")
                )

        generation =
            model.listGeneration + 1
    in
    ( { model | employees = Remote.refresh model.employees |> startIfEmpty, listGeneration = generation }
    , Api.get path Api.employeePageDecoder (GotEmployees generation)
    )



-- Update


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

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
                        ( next, load ) =
                            enter (Route.fromUrl url) { model | shell = shell }
                    in
                    ( next, Cmd.batch [ Cmd.map ShellMsg cmd, load ] )

        LinkClicked request ->
            case request of
                Browser.Internal _ ->
                    AppShell.follow request model.shell |> Tuple.mapBoth (\shell -> { model | shell = shell }) (Cmd.map ShellMsg)

                Browser.External href ->
                    ( model, Nav.load href )

        UrlChanged url ->
            let
                ( shell, cmd ) =
                    ( model.shell, Cmd.none )

                route =
                    Route.fromUrl url
            in
            if route == model.route then
                ( { model | shell = shell }, cmd )

            else
                enter route model

        GotSession result ->
            case result of
                Ok me ->
                    let
                        ( next, load ) =
                            enter model.route (applyPreferences me.preferences { model | session = Remote.Loaded me })
                    in
                    ( next, load )

                Err failure ->
                    ( { model | session = Remote.Failed (Api.failureProblem failure) }, Cmd.none )

        EmailChanged value ->
            ( { model | email = value }, Cmd.none )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd )

        UseDemoUser email password ->
            ( { model | email = email, password = PasswordInput.setValue password model.password }, Cmd.none )

        SubmitSignIn ->
            ( { model | signingIn = True, signInFailure = Nothing }
            , Api.send "POST" "/api/session" "" (Api.sessionBody model.email (PasswordInput.value model.password)) (D.succeed ()) SignedIn
            )

        SignedIn (Ok ()) ->
            ( { model | signingIn = False, password = PasswordInput.clear model.password, session = Remote.Loading }
            , Api.get "/api/me" Api.meDecoder GotSession
            )

        SignedIn (Err failure) ->
            ( { model | signingIn = False, signInFailure = Just failure }, Cmd.none )

        UseLocale code ->
            ( { model | settings = Settings.withLocale (Locale.fromCode code |> Maybe.withDefault Locale.en) model.settings }, Cmd.none )

        SignOut ->
            let
                ( key, next ) =
                    nextKey model
            in
            ( next, Api.send "DELETE" "/api/session" key E.null (D.succeed ()) SignedOut )

        SignedOut _ ->
            ( { model
                | session = Remote.NotAsked
                , employees = Remote.NotAsked
                , detail = Remote.NotAsked
                , history = Remote.NotAsked
                , dashboard = Remote.NotAsked
                , departments = Remote.NotAsked
                , signInFailure = Nothing
              }
            , Nav.pushUrl model.key (Route.toPath Route.Dashboard)
            )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            if Table.query table /= Table.query model.table then
                let
                    ( next, request ) =
                        fetchEmployees { model | table = table }
                in
                ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ] )

            else
                ( { model | table = table }, Cmd.map TableMsg cmd )

        RefreshEmployees ->
            fetchEmployees model

        GotEmployees generation result ->
            if generation /= model.listGeneration then
                ( model, Cmd.none )

            else
                ( { model | employees = settle model.employees result }, Cmd.none ) |> sessionGuard result

        GotDepartments result ->
            ( { model | departments = settle model.departments result }, Cmd.none ) |> sessionGuard result

        OpenEmployee employee ->
            ( model, Nav.pushUrl model.key (Route.toPath (Route.Employee employee.id)) )

        GotDetail id result ->
            if model.route == Route.Employee id then
                ( { model | detail = settle model.detail result }, Cmd.none ) |> sessionGuard result

            else
                ( model, Cmd.none )

        GotHistory id result ->
            if model.route == Route.Employee id then
                ( { model | history = settle model.history result }, Cmd.none ) |> sessionGuard result

            else
                ( model, Cmd.none )

        HistoryTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.historyTable
            in
            ( { model | historyTable = table }, Cmd.map HistoryTableMsg cmd )

        RefreshDetail ->
            enter model.route model

        GotDashboard result ->
            ( { model | dashboard = settle model.dashboard result }, Cmd.none ) |> sessionGuard result

        RefreshDashboard ->
            enter Route.Dashboard model

        LanguageMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.languageSelect
            in
            savePreferences { model | languageSelect = select } (Cmd.map LanguageMsg cmd)

        ThemeMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.themeSelect
            in
            savePreferences { model | themeSelect = select } (Cmd.map ThemeMsg cmd)

        DensityMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.densitySelect
            in
            savePreferences { model | densitySelect = select } (Cmd.map DensityMsg cmd)

        PreferencesSaved (Ok _) ->
            ( { model | notice = Just ( Theme.Success, t model SettingsSaved ) }, Cmd.none )

        PreferencesSaved (Err failure) ->
            ( { model | notice = Just ( Theme.Warning, t model SettingsSaveFailed ) }, Cmd.none ) |> sessionGuard (Err failure)

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )


settle : Remote a -> Result Failure a -> Remote a
settle old result =
    Remote.settle old (Result.mapError Api.failureProblem result)


{-| A 401 on any request means the session ended: show the sign-in screen again.
-}
sessionGuard : Result Failure a -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
sessionGuard result ( model, cmd ) =
    case result of
        Err failure ->
            if failure.status == 401 then
                ( { model | session = Remote.Failed (Api.failureProblem failure) }, cmd )

            else
                ( model, cmd )

        Ok _ ->
            ( model, cmd )


applyPreferences : Preferences -> Model -> Model
applyPreferences p model =
    let
        lang =
            Locale.fromCode p.locale |> Maybe.withDefault Locale.en

        mode =
            Theme.modeFromKey p.theme |> Maybe.withDefault Theme.System

        density =
            if p.density == "compact" then
                Theme.Compact

            else
                Theme.Comfortable

        settings =
            model.settings |> Settings.withLocale lang |> Settings.withMode mode |> Settings.withDensity density
    in
    { model
        | settings = settings
        , languageSelect = Select.setValue (Just p.locale) model.languageSelect
        , themeSelect = Select.setValue (Just p.theme) model.themeSelect
        , densitySelect = Select.setValue (Just p.density) model.densitySelect
        , shell = AppShell.setPage (navigation lang) (navPage model.route) model.shell
    }


currentPreferences : Model -> Preferences
currentPreferences model =
    { locale = Select.value model.languageSelect |> Maybe.withDefault "en"
    , theme = Select.value model.themeSelect |> Maybe.withDefault "system"
    , density = Select.value model.densitySelect |> Maybe.withDefault "comfortable"
    }


{-| After a change in one of the settings selects: apply it at once and store it on the server.
-}
savePreferences : Model -> Cmd Msg -> ( Model, Cmd Msg )
savePreferences model cmd =
    let
        preferences =
            currentPreferences model
    in
    if preferences == preferencesOf model then
        ( model, cmd )

    else
        let
            ( key, next ) =
                nextKey (applyPreferences preferences model)
        in
        ( next
        , Cmd.batch [ cmd, Api.send "PUT" "/api/me/preferences" key (Api.preferencesBody preferences) (D.map3 Preferences (D.field "locale" D.string) (D.field "theme" D.string) (D.field "density" D.string)) PreferencesSaved ]
        )


preferencesOf : Model -> Preferences
preferencesOf model =
    { locale = Locale.toCode (locale model)
    , theme = Theme.modeKey (Settings.mode model.settings)
    , density =
        if Settings.density model.settings == Theme.Compact then
            "compact"

        else
            "comfortable"
    }



-- View


view : Model -> Browser.Document Msg
view model =
    { title = "People"
    , body =
        [ Klar.stylesheetFor model.settings
        , case model.session of
            Remote.Loaded me ->
                shellView model me

            Remote.Loading ->
                centered model [ Text.muted (t model Loading) ]

            _ ->
                signInView model
        ]
    }


centered : Model -> List (Html Msg) -> Html Msg
centered model content =
    Settings.scope model.settings [ Layout.container [ Layout.maxWidth 520, Layout.padding 12 ] content ]


demoUsers : List ( String, String, String )
demoUsers =
    [ ( "employee", "employee@people.example", "employee-demo-2026" )
    , ( "manager", "manager@people.example", "manager-demo-2026" )
    , ( "HR", "hr@people.example", "hr-demo-2026" )
    ]


signInView : Model -> Html Msg
signInView model =
    let
        problem =
            case ( model.signInFailure, model.session ) of
                ( Just failure, _ ) ->
                    Just failure.message

                ( Nothing, Remote.Failed p ) ->
                    if Remote.code p == Just "unauthenticated" then
                        Nothing

                    else
                        Remote.detail (locale model) p

                _ ->
                    Nothing
    in
    centered model
        [ Layout.stack [ Layout.gap 6 ]
            [ Layout.row [ Layout.gap 3, Layout.alignCenter ] [ Icon.sized Icon.Huge Icon.users, Text.title "People" ]
            , Text.lead (t model SignInLead)
            , Card.view [ Card.title (t model SignInTitle) ]
                [ Layout.stack [ Layout.gap 4 ]
                    [ TextInput.view
                        [ TextInput.label (t model Email)
                        , TextInput.value model.email
                        , TextInput.onInput EmailChanged
                        , TextInput.onEnter SubmitSignIn
                        , TextInput.email
                        , TextInput.autocomplete "username"
                        , TextInput.id "sign-in-email"
                        , TextInput.errorMaybe (model.signInFailure |> Maybe.andThen (.fields >> dictGet "email"))
                        , TextInput.settings model.settings
                        ]
                    , PasswordInput.view PasswordMsg
                        [ PasswordInput.label (t model Password)
                        , PasswordInput.onEnter SubmitSignIn
                        , PasswordInput.currentPassword
                        , PasswordInput.errorMaybe (model.signInFailure |> Maybe.andThen (.fields >> dictGet "password"))
                        , PasswordInput.settings model.settings
                        ]
                        model.password
                    , case problem of
                        Just message ->
                            Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings model.settings ] message

                        Nothing ->
                            Html.text ""
                    , Button.view [ Button.primary, Button.id "sign-in", Button.loading model.signingIn, Button.onClick SubmitSignIn ] (t model SignInLabel)
                    ]
                ]
            , Card.view [ Card.title (t model DemoUsers), Card.subtitle (t model DemoHint) ]
                [ Layout.row [ Layout.gap 2, Layout.wrap ]
                    (List.map (\( role, email, password ) -> Button.view [ Button.secondary, Button.small, Button.onClick (UseDemoUser email password) ] (Copy.text (locale model) (UseUser role))) demoUsers)
                ]
            , Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.ghost, Button.small, Button.onClick (UseLocale "en") ] "English"
                , Button.view [ Button.ghost, Button.small, Button.onClick (UseLocale "nb") ] "Norsk"
                ]
            ]
        ]


dictGet : String -> Dict.Dict String String -> Maybe String
dictGet =
    Dict.get


shellView : Model -> Me -> Html Msg
shellView model me =
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand (AppShell.brandLink { name = "People", href = Route.toPath Route.Dashboard, logo = Just (Icon.sized Icon.Large Icon.users) })
        , AppShell.userName me.user.name
        , AppShell.userRole (roleLabel (locale model) me.user.role)
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation (locale model)), SideNav.current (navPage model.route), SideNav.settings model.settings ] model.shell)
        , AppShell.pageTitle "People"
        , AppShell.contentMaxWidth 1500
        , AppShell.actions [ Button.view [ Button.ghost, Button.small, Button.icon Icon.logOut, Button.onClick SignOut ] (t model SignOutLabel) ]
        ]
        [ Layout.stack [ Layout.gap 6 ]
            [ noticeView model
            , routeView model me
            ]
        ]


roleLabel : Locale -> String -> String
roleLabel lang role =
    case role of
        "hr" ->
            Locale.pick lang { nb = "HR-administrator", en = "HR admin" }

        "manager" ->
            Locale.pick lang { nb = "Leder", en = "Manager" }

        _ ->
            Locale.pick lang { nb = "Ansatt", en = "Employee" }


noticeView : Model -> Html Msg
noticeView model =
    case model.notice of
        Nothing ->
            Html.text ""

        Just ( tone, message ) ->
            Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings model.settings ] message


routeView : Model -> Me -> Html Msg
routeView model me =
    case model.route of
        Route.Dashboard ->
            dashboardView model me

        Route.Directory ->
            directoryView model

        Route.Employee _ ->
            employeeView model

        Route.Settings ->
            settingsView model

        Route.NotFound ->
            Layout.stack [ Layout.gap 4 ]
                [ PageHeader.view [ PageHeader.title (t model NotFoundTitle) ]
                , EmptyState.view [ EmptyState.title (t model NotFoundTitle), EmptyState.description (t model NotFoundHint), EmptyState.settings model.settings ]
                ]



-- Dashboard


dashboardView : Model -> Me -> Html Msg
dashboardView model me =
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t model NavDashboard)
            , PageHeader.subtitle (t model (SignedInAs me.user.name))
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick RefreshDashboard ] (t model Retry) ]
            ]
        , if can model "dashboard.view" then
            Layout.stack [ Layout.gap 4 ]
                (RemoteView.view [ RemoteView.id "dashboard", RemoteView.onRetry RefreshDashboard, RemoteView.settings model.settings ]
                    model.dashboard
                    (\d ->
                        [ Text.muted
                            (t model
                                (if d.scope == "company" then
                                    DashboardCompany

                                 else
                                    DashboardTeam
                                )
                            )
                        , Layout.grid [ Layout.minColumn 200, Layout.gap 4 ]
                            [ statCard model (t model Headcount) d.headcount Icon.users
                            , statCard model (t model OnLeaveToday) d.onLeaveToday Icon.user
                            , statCard model (t model PendingApprovals) d.pendingLeave Icon.refresh
                            , statCard model (t model OpenReviews) d.openReviews Icon.layers
                            , statCard model (t model OnboardingOpen) d.onboarding Icon.building
                            ]
                        ]
                    )
                )

          else
            EmptyState.view
                [ EmptyState.icon Icon.home
                , EmptyState.title (t model (SignedInAs me.user.name))
                , EmptyState.actions [ Button.view [ Button.primary, Button.href (Link.internal (Route.toPath Route.Directory)) ] (t model NavDirectory) ]
                , EmptyState.settings model.settings
                ]
        ]


statCard : Model -> String -> Int -> Icon.Icon -> Html Msg
statCard model label value icon =
    Card.view [] [ Stat.view [ Stat.label label, Stat.int value, Stat.icon icon, Stat.settings model.settings ] ]



-- Directory


directoryView : Model -> Html Msg
directoryView model =
    let
        lang =
            locale model

        statusOptions =
            List.map (\s -> { value = s, label = Copy.statusLabel lang s }) [ "active", "on_leave", "terminated" ]

        departmentOptions =
            Remote.toMaybe model.departments
                |> Maybe.withDefault []
                |> List.map (\d -> { value = String.fromInt d.id, label = String.repeat d.depth "  " ++ d.name })
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t model NavDirectory)
            , PageHeader.subtitle (Remote.toMaybe model.employees |> Maybe.map (\p -> String.fromInt p.total) |> Maybe.withDefault "")
            ]
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel (\e -> e.firstName ++ " " ++ e.lastName)
            , Table.remote (Remote.map .items model.employees)
            , Table.server { total = Remote.toMaybe model.employees |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "name")
                    (t model Name)
                    (\e -> e.firstName ++ " " ++ e.lastName)
                    [ Table.cell (\e -> Link.view [] (Link.internal (Route.toPath (Route.Employee e.id))) (e.firstName ++ " " ++ e.lastName)), Table.minWidth 200 ]
                , Table.text (Table.columnId "title") (t model JobTitle) .title [ Table.minWidth 180 ]
                , Table.text (Table.columnId "department") (t model DepartmentName) .departmentName [ Table.filterSelect, Table.filterOptions departmentOptions, Table.minWidth 160 ]
                , Table.text (Table.columnId "location") (t model Location) .location []
                , Table.status (Table.columnId "status")
                    (t model Status)
                    (\e -> ( statusTone e.status, Copy.statusLabel lang e.status ))
                    [ Table.filterSelect, Table.filterOptions statusOptions ]
                , Table.text (Table.columnId "hireDate") (t model Hired) .hireDate []
                , Table.text (Table.columnId "email") (t model Email) .email [ Table.unsortable, Table.hiddenByDefault ]
                ]
            , Table.onRowClick OpenEmployee
            , Table.searchable
            , Table.searchPlaceholder (t model SearchEmployees)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.columnChooser
            , Table.settings model.settings
            , Table.onRetry RefreshEmployees
            , Table.onRefresh RefreshEmployees
            , Table.ariaLabel (t model NavDirectory)
            , Table.emptyState [ EmptyState.title (t model NoEmployees), EmptyState.description (t model NoEmployeesHint) ]
            ]
            model.table
        ]


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "active" ->
            Theme.Success

        "on_leave" ->
            Theme.Warning

        _ ->
            Theme.Neutral



-- Employee detail


employeeView : Model -> Html Msg
employeeView model =
    Layout.stack [ Layout.gap 6 ]
        (RemoteView.view [ RemoteView.id "employee", RemoteView.onRetry RefreshDetail, RemoteView.settings model.settings ]
            model.detail
            (\detail -> detailBody model detail)
        )


detailBody : Model -> Detail -> List (Html Msg)
detailBody model detail =
    let
        lang =
            locale model

        e =
            detail.employee

        hidden =
            Alert.view [ Alert.tone Theme.Info, Alert.compact, Alert.settings model.settings ] (t model HiddenReason)

        maybeText label value =
            DescriptionList.maybe label value
    in
    [ PageHeader.view
        [ PageHeader.title (e.firstName ++ " " ++ e.lastName)
        , PageHeader.subtitle (e.title ++ " · " ++ e.departmentName)
        , PageHeader.backLink { href = Route.toPath Route.Directory, label = t model NavDirectory }
        , PageHeader.badges [ Badge.status (statusTone e.status) (Copy.statusLabel lang e.status) ]
        , PageHeader.meta [ PageHeader.metaItem (t model Number) e.number ]
        ]
    , Layout.grid [ Layout.minColumn 380, Layout.gap 6 ]
        [ Card.view [ Card.title (t model SectionPersonal) ]
            [ if detail.seesPersonal then
                DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings model.settings ]
                    [ DescriptionList.text (t model Email) e.email
                    , DescriptionList.text (t model Phone) e.phone
                    , maybeText (t model BirthDate) detail.birthDate
                    , maybeText (t model Address) detail.address
                    ]

              else
                DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings model.settings ]
                    [ DescriptionList.text (t model Email) e.email
                    , DescriptionList.text (t model Phone) e.phone
                    ]
            ]
        , Card.view [ Card.title (t model SectionJob) ]
            [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings model.settings ]
                [ DescriptionList.text (t model JobTitle) e.title
                , DescriptionList.html (t model DepartmentName) (Link.view [] (Link.internal (Route.toPath Route.Directory)) e.departmentName)
                , DescriptionList.text (t model Manager)
                    (if e.managerId == 0 then
                        "-"

                     else
                        e.managerName
                    )
                , DescriptionList.text (t model Location) e.location
                , DescriptionList.text (t model EmploymentType) (Copy.employmentLabel lang e.employmentType)
                , DescriptionList.text (t model Hired) e.hireDate
                ]
            ]
        , Card.view [ Card.title (t model SectionCompensation) ]
            [ if detail.seesCompensation then
                DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings model.settings ]
                    [ DescriptionList.text (t model Salary)
                        (Maybe.map2 (\amount currency -> formatAmount lang amount ++ " " ++ currency) detail.salary detail.currency |> Maybe.withDefault "-")
                    , DescriptionList.text (t model Bonus) (detail.bonusPercent |> Maybe.map (\p -> String.fromInt p ++ " %") |> Maybe.withDefault "-")
                    ]

              else
                hidden
            ]
        , Card.view [ Card.title (t model SectionEmergency) ]
            [ if detail.seesPersonal then
                DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings model.settings ]
                    [ maybeText (t model EmergencyName) (detail.emergencyName |> nonEmpty)
                    , maybeText (t model EmergencyPhone) (detail.emergencyPhone |> nonEmpty)
                    , maybeText (t model EmergencyRelation) (detail.emergencyRelation |> nonEmpty)
                    ]

              else
                hidden
            ]
        ]
    , Card.view [ Card.title (t model SectionHistory) ]
        (if detail.seesPersonal then
            [ Table.view HistoryTableMsg
                [ Table.rowId Ids.int .id
                , Table.rowLabel .field
                , Table.remote (Remote.map .items model.history)
                , Table.columns
                    [ Table.text (Table.columnId "at") (t model HistoryWhen) (.at >> String.left 10) [ Table.width 120 ]
                    , Table.text (Table.columnId "field") (t model HistoryField) (.field >> Copy.field lang) []
                    , Table.text (Table.columnId "old") (t model HistoryOld) .old [ Table.wrap ]
                    , Table.text (Table.columnId "new") (t model HistoryNew) .new [ Table.wrap ]
                    , Table.text (Table.columnId "actor") (t model HistoryBy) .actor []
                    ]
                , Table.pageSizes [ 10, 25, 50 ]
                , Table.settings model.settings
                , Table.onRetry RefreshDetail
                , Table.ariaLabel (t model SectionHistory)
                , Table.emptyState [ EmptyState.title (t model NoHistory) ]
                ]
                model.historyTable
            ]

         else
            [ hidden ]
        )
    ]


nonEmpty : Maybe String -> Maybe String
nonEmpty value =
    value
        |> Maybe.andThen
            (\v ->
                if v == "" then
                    Nothing

                else
                    Just v
            )


formatAmount : Locale -> Int -> String
formatAmount lang amount =
    let
        separator =
            Locale.thousandSeparator lang

        digits =
            String.fromInt amount |> String.toList |> List.reverse

        grouped =
            digits
                |> List.indexedMap
                    (\i c ->
                        if i > 0 && modBy 3 i == 0 then
                            [ c ] ++ String.toList separator

                        else
                            [ c ]
                    )
                |> List.concat
    in
    grouped |> List.reverse |> String.fromList



-- Settings


settingsView : Model -> Html Msg
settingsView model =
    let
        lang =
            locale model
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view [ PageHeader.title (t model NavSettings) ]
        , Card.view [ Card.title (t model NavSettings) ]
            [ Layout.stack [ Layout.gap 4 ]
                [ Select.view LanguageMsg
                    [ Select.label (t model SettingsLanguage)
                    , Select.options [ Select.option "en" "English", Select.option "nb" "Norsk (bokmål)" ]
                    , Select.settings model.settings
                    ]
                    model.languageSelect
                , Select.view ThemeMsg
                    [ Select.label (t model SettingsTheme)
                    , Select.options
                        [ Select.option "light" (t model ThemeLight)
                        , Select.option "dark" (t model ThemeDark)
                        , Select.option "system" (t model ThemeSystem)
                        ]
                    , Select.settings model.settings
                    ]
                    model.themeSelect
                , Select.view DensityMsg
                    [ Select.label (t model SettingsDensity)
                    , Select.options [ Select.option "comfortable" (t model DensityComfortable), Select.option "compact" (t model DensityCompact) ]
                    , Select.settings model.settings
                    ]
                    model.densitySelect
                ]
            ]
        , Text.caption (Locale.name lang)
        ]
