module Main exposing (main)

import Api exposing (Dashboard, Department, Employee, Failure, Me, Page)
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
import Klar.Button as Button
import Klar.Card as Card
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
import Page.Department
import Page.EmployeeDetail
import Page.EmployeeForm
import Page.Leave
import Page.Reviews
import Route exposing (Route)
import Shared
import Url exposing (Url)
import Url.Builder


type NavPage
    = NavDashboard_
    | NavDirectory_
    | NavLeave_
    | NavReviews_
    | NavSettings_


{-| The page that is open besides the directory, the dashboard and the settings.
Each page module keeps its own model and messages.
-}
type OpenPage
    = NoPage
    | DetailPage Page.EmployeeDetail.Model
    | FormPage Page.EmployeeForm.Model
    | DepartmentPage Page.Department.Model
    | LeavePage Page.Leave.Model
    | ReviewsPage Page.Reviews.Model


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

    -- the other pages
    , page : OpenPage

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
      -- pages
    | DetailMsg Page.EmployeeDetail.Msg
    | FormMsg Page.EmployeeForm.Msg
    | DepartmentMsg Page.Department.Msg
    | LeaveMsg Page.Leave.Msg
    | ReviewsMsg Page.Reviews.Msg
      -- dashboard
    | GotDashboard (Result Failure Dashboard)
    | RefreshDashboard
      -- settings
    | LanguageMsg (Select.Msg String)
    | ThemeMsg (Select.Msg String)
    | DensityMsg (Select.Msg String)
    | PreferencesSaved (Result Failure D.Value)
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
      , page = NoPage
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

        Route.Leave ->
            NavLeave_

        Route.Reviews ->
            NavReviews_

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

                    NavLeave_ ->
                        "leave"

                    NavReviews_ ->
                        "reviews"

                    NavSettings_ ->
                        "settings"
        , fromKey =
            \key ->
                case key of
                    "dashboard" ->
                        Just NavDashboard_

                    "directory" ->
                        Just NavDirectory_

                    "leave" ->
                        Just NavLeave_

                    "reviews" ->
                        Just NavReviews_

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
    , SideNav.item navIds { key = NavLeave_, label = label NavLeave, href = Route.toPath Route.Leave } |> SideNav.withIcon Icon.calendar
    , SideNav.item navIds { key = NavReviews_, label = label NavReviews, href = Route.toPath Route.Reviews } |> SideNav.withIcon Icon.layers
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
            Page.EmployeeDetail.init id |> openPage base DetailPage DetailMsg

        Route.EmployeeNew ->
            withContext base (\ctx -> Page.EmployeeForm.init ctx Nothing |> openPage base FormPage FormMsg)

        Route.EmployeeEdit id ->
            withContext base (\ctx -> Page.EmployeeForm.init ctx (Just id) |> openPage base FormPage FormMsg)

        Route.Department id ->
            Page.Department.init id |> openPage base DepartmentPage DepartmentMsg

        Route.Leave ->
            withContext base (\ctx -> Page.Leave.init ctx |> openPage base LeavePage LeaveMsg)

        Route.Reviews ->
            withContext base (\ctx -> Page.Reviews.init ctx |> openPage base ReviewsPage ReviewsMsg)

        _ ->
            ( base, Cmd.none )


openPage : Model -> (a -> OpenPage) -> (b -> Msg) -> ( a, Cmd b ) -> ( Model, Cmd Msg )
openPage model wrap toMsg ( page, cmd ) =
    ( { model | page = wrap page }, Cmd.map toMsg cmd )


withContext : Model -> (Shared.Context -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg )
withContext model build =
    case context model of
        Just ctx ->
            build ctx

        Nothing ->
            ( model, Cmd.none )


context : Model -> Maybe Shared.Context
context model =
    Remote.toMaybe model.session
        |> Maybe.map (\me -> { key = model.key, settings = model.settings, me = me, nonce = model.nonce })


{-| Run an update of a page module: it answers the new page model, its command and
whether the server said the session ended (401).
-}
pageUpdate :
    Model
    -> (Shared.Context -> msg -> pm -> ( pm, Cmd msg, Bool ))
    -> (pm -> OpenPage)
    -> (msg -> Msg)
    -> msg
    -> pm
    -> ( Model, Cmd Msg )
pageUpdate model step wrap toMsg msg pm =
    case context model of
        Nothing ->
            ( model, Cmd.none )

        Just ctx ->
            let
                ( next, cmd, ended ) =
                    step ctx msg pm
            in
            ( { model
                | page = wrap next
                , session =
                    if ended then
                        Remote.Failed (Api.failureProblem { status = 401, code = "unauthenticated", message = "", fields = Dict.empty })

                    else
                        model.session
              }
            , Cmd.map toMsg cmd
            )


startIfEmpty : Remote a -> Remote a
startIfEmpty remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        other ->
            other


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
                , page = NoPage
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

        DetailMsg inner ->
            case model.page of
                DetailPage pm ->
                    pageUpdate model Page.EmployeeDetail.update DetailPage DetailMsg inner pm

                _ ->
                    ( model, Cmd.none )

        FormMsg inner ->
            case model.page of
                FormPage pm ->
                    pageUpdate model Page.EmployeeForm.update FormPage FormMsg inner pm

                _ ->
                    ( model, Cmd.none )

        DepartmentMsg inner ->
            case model.page of
                DepartmentPage pm ->
                    pageUpdate model Page.Department.update DepartmentPage DepartmentMsg inner pm

                _ ->
                    ( model, Cmd.none )

        LeaveMsg inner ->
            case model.page of
                LeavePage pm ->
                    pageUpdate model Page.Leave.update LeavePage LeaveMsg inner pm

                _ ->
                    ( model, Cmd.none )

        ReviewsMsg inner ->
            case model.page of
                ReviewsPage pm ->
                    pageUpdate model Page.Reviews.update ReviewsPage ReviewsMsg inner pm

                _ ->
                    ( model, Cmd.none )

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


{-| The stored choices come back as Klar's own preferences object; the settings read
it themselves and keep whatever it does not say.
-}
applyPreferences : D.Value -> Model -> Model
applyPreferences stored model =
    let
        settings =
            D.decodeValue (Settings.preferencesDecoder model.settings) stored |> Result.withDefault model.settings
    in
    applySettings settings model


applySettings : Settings.Settings -> Model -> Model
applySettings settings model =
    { model
        | settings = settings
        , languageSelect = Select.setValue (Just (Locale.toCode (Settings.locale settings))) model.languageSelect
        , themeSelect = Select.setValue (Just (Theme.modeKey (Settings.mode settings))) model.themeSelect
        , densitySelect = Select.setValue (Just (densityKey (Settings.density settings))) model.densitySelect
        , shell = AppShell.setPage (navigation (Settings.locale settings)) (navPage model.route) model.shell
    }


densityKey : Theme.Density -> String
densityKey density =
    case density of
        Theme.Compact ->
            "compact"

        Theme.Normal ->
            "normal"

        Theme.Comfortable ->
            "comfortable"


densityFromKey : String -> Theme.Density
densityFromKey key =
    case key of
        "compact" ->
            Theme.Compact

        "comfortable" ->
            Theme.Comfortable

        _ ->
            Theme.Normal


{-| The settings as the three selects say them.
-}
chosenSettings : Model -> Settings.Settings
chosenSettings model =
    model.settings
        |> Settings.withLocale (Select.value model.languageSelect |> Maybe.andThen Locale.fromCode |> Maybe.withDefault (locale model))
        |> Settings.withMode (Select.value model.themeSelect |> Maybe.andThen Theme.modeFromKey |> Maybe.withDefault (Settings.mode model.settings))
        |> Settings.withDensity (Select.value model.densitySelect |> Maybe.map densityFromKey |> Maybe.withDefault (Settings.density model.settings))


{-| After a change in one of the settings selects: apply it at once and store it on the server.
-}
savePreferences : Model -> Cmd Msg -> ( Model, Cmd Msg )
savePreferences model cmd =
    let
        chosen =
            chosenSettings model
    in
    if E.encode 0 (Settings.encodePreferences chosen) == E.encode 0 (Settings.encodePreferences model.settings) then
        ( model, cmd )

    else
        let
            ( key, next ) =
                nextKey (applySettings chosen model)
        in
        ( next
        , Cmd.batch [ cmd, Api.send "PUT" "/api/me/preferences" key (Settings.encodePreferences chosen) D.value PreferencesSaved ]
        )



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
                    , Button.view [ Button.primary, Button.settings model.settings, Button.id "sign-in", Button.loading model.signingIn, Button.onClick SubmitSignIn ] (t model SignInLabel)
                    ]
                ]
            , Card.view [ Card.title (t model DemoUsers), Card.subtitle (t model DemoHint) ]
                [ Layout.row [ Layout.gap 2, Layout.wrap ]
                    (List.map (\( role, email, password ) -> Button.view [ Button.secondary, Button.small, Button.settings model.settings, Button.onClick (UseDemoUser email password) ] (Copy.text (locale model) (UseUser role))) demoUsers)
                ]
            , Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.ghost, Button.small, Button.settings model.settings, Button.onClick (UseLocale "en") ] "English"
                , Button.view [ Button.ghost, Button.small, Button.settings model.settings, Button.onClick (UseLocale "nb") ] "Norsk"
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
        , AppShell.actions [ Button.view [ Button.ghost, Button.small, Button.settings model.settings, Button.icon Icon.logOut, Button.onClick SignOut ] (t model SignOutLabel) ]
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
            pageView model
                (\ctx pm ->
                    case pm of
                        DetailPage m ->
                            Just (Html.map DetailMsg (Page.EmployeeDetail.view ctx m))

                        _ ->
                            Nothing
                )

        Route.EmployeeNew ->
            formPage model

        Route.EmployeeEdit _ ->
            formPage model

        Route.Department _ ->
            pageView model
                (\ctx pm ->
                    case pm of
                        DepartmentPage m ->
                            Just (Html.map DepartmentMsg (Page.Department.view ctx m))

                        _ ->
                            Nothing
                )

        Route.Leave ->
            pageView model
                (\ctx pm ->
                    case pm of
                        LeavePage m ->
                            Just (Html.map LeaveMsg (Page.Leave.view ctx m))

                        _ ->
                            Nothing
                )

        Route.Reviews ->
            pageView model
                (\ctx pm ->
                    case pm of
                        ReviewsPage m ->
                            Just (Html.map ReviewsMsg (Page.Reviews.view ctx m))

                        _ ->
                            Nothing
                )

        Route.Settings ->
            settingsView model

        Route.NotFound ->
            Layout.stack [ Layout.gap 4 ]
                [ PageHeader.view [ PageHeader.title (t model NotFoundTitle) ]
                , EmptyState.view [ EmptyState.title (t model NotFoundTitle), EmptyState.description (t model NotFoundHint), EmptyState.settings model.settings ]
                ]



-- Pages


pageView : Model -> (Shared.Context -> OpenPage -> Maybe (Html Msg)) -> Html Msg
pageView model draw =
    context model
        |> Maybe.andThen (\ctx -> draw ctx model.page)
        |> Maybe.withDefault (Text.muted (t model Loading))


formPage : Model -> Html Msg
formPage model =
    pageView model
        (\ctx pm ->
            case pm of
                FormPage m ->
                    Just (Html.map FormMsg (Page.EmployeeForm.view ctx m))

                _ ->
                    Nothing
        )



-- Dashboard


dashboardView : Model -> Me -> Html Msg
dashboardView model me =
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t model NavDashboard)
            , PageHeader.subtitle (t model (SignedInAs me.user.name))
            , PageHeader.actions [ Button.view [ Button.secondary, Button.settings model.settings, Button.icon Icon.refresh, Button.onClick RefreshDashboard ] (t model Retry) ]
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
                , EmptyState.actions [ Button.view [ Button.primary, Button.settings model.settings, Button.href (Link.internal (Route.toPath Route.Directory)) ] (t model NavDirectory) ]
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
            , PageHeader.actions
                (if can model "employees.create" then
                    [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "new-employee", Button.settings model.settings, Button.href (Link.internal (Route.toPath Route.EmployeeNew)) ] (t model NewEmployee) ]

                 else
                    []
                )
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
                    [ Table.cell (\e -> Link.view [ Link.settings model.settings ] (Link.internal (Route.toPath (Route.Employee e.id))) (e.firstName ++ " " ++ e.lastName)), Table.minWidth 200 ]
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
                    , Select.options [ Select.option "compact" (t model DensityCompact), Select.option "normal" (t model DensityNormal), Select.option "comfortable" (t model DensityComfortable) ]
                    , Select.settings model.settings
                    ]
                    model.densitySelect
                ]
            ]
        , Text.caption (Locale.name lang)
        ]
