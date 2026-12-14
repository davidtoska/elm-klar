module Main exposing (main)

import Api exposing (Dashboard, Department, Employee, Failure, Me, Page, SearchResult)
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
import Klar.Chart as Chart
import Klar.CommandPalette as CommandPalette
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Approvals
import Page.Audit
import Page.Department
import Page.Departments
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
    | NavDepartments_
    | NavApprovals_
    | NavAudit_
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
    | ApprovalsPage Page.Approvals.Model
    | AuditPage Page.Audit.Model
    | DepartmentsPage Page.Departments.Model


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
    , demoUsers : List Api.DemoUser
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

    -- command palette
    , shortcut : Shortcut.State
    , palette : CommandPalette.State
    , paletteHits : Remote SearchResult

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
    | GotDemoUsers (Result Failure (List Api.DemoUser))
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
    | ApprovalsMsg Page.Approvals.Msg
    | AuditMsg Page.Audit.Msg
    | DepartmentsMsg Page.Departments.Msg
      -- command palette
    | ShortcutMsg Shortcut.Msg
    | OpenPalette
    | PaletteMsg CommandPalette.Msg
    | GotHits String (Result Failure SearchResult)
    | RetryHits
    | GoTo Route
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
        , subscriptions = \model -> Shortcut.subscription ShortcutMsg shortcuts model.shortcut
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
      , shell = AppShell.init { id = "people", key = key, url = url } |> AppShell.setPage (navigation Locale.en []) (navPage route)
      , settings = Settings.default |> Settings.withTheme Theme.ocean
      , session = Remote.Loading
      , notice = Nothing
      , email = ""
      , password = PasswordInput.init "sign-in-password"
      , signingIn = False
      , demoUsers = []
      , signInFailure = Nothing
      , table = Table.init "employees" |> Table.setPageSize 25
      , employees = Remote.NotAsked
      , listGeneration = 0
      , departments = Remote.NotAsked
      , page = NoPage
      , dashboard = Remote.NotAsked
      , shortcut = Shortcut.init
      , palette = CommandPalette.init "palette"
      , paletteHits = Remote.NotAsked
      , languageSelect = Select.init "settings-language"
      , themeSelect = Select.init "settings-theme"
      , densitySelect = Select.init "settings-density"
      }
    , Cmd.batch [ Api.get "/api/me" Api.meDecoder GotSession, Api.get "/api/demo-users" Api.demoUsersDecoder GotDemoUsers ]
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

        Route.Departments ->
            NavDepartments_

        Route.Department _ ->
            NavDepartments_

        Route.Approvals ->
            NavApprovals_

        Route.Audit ->
            NavAudit_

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

                    NavDepartments_ ->
                        "departments"

                    NavApprovals_ ->
                        "approvals"

                    NavAudit_ ->
                        "audit"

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

                    "departments" ->
                        Just NavDepartments_

                    "approvals" ->
                        Just NavApprovals_

                    "audit" ->
                        Just NavAudit_

                    "settings" ->
                        Just NavSettings_

                    _ ->
                        Nothing
        }


navigation : Locale -> List String -> List (SideNav.Entry NavPage Msg)
navigation lang permissions =
    let
        label key =
            Copy.text lang key

        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        only permission entries =
            if List.member permission permissions then
                entries

            else
                []
    in
    [ SideNav.item navIds { key = NavDashboard_, label = label NavDashboard, href = Route.toPath Route.Dashboard } |> SideNav.withIcon Icon.home
    , SideNav.item navIds { key = NavDirectory_, label = label NavDirectory, href = Route.toPath Route.Directory } |> SideNav.withIcon Icon.users
    , SideNav.item navIds { key = NavDepartments_, label = pick "Organisasjon" "Organization", href = Route.toPath Route.Departments } |> SideNav.withIcon Icon.building
    , SideNav.item navIds { key = NavLeave_, label = label NavLeave, href = Route.toPath Route.Leave } |> SideNav.withIcon Icon.calendar
    ]
        ++ only "leave.approve" [ SideNav.item navIds { key = NavApprovals_, label = pick "Godkjenninger" "Leave approvals", href = Route.toPath Route.Approvals } |> SideNav.withIcon Icon.check ]
        ++ [ SideNav.item navIds { key = NavReviews_, label = label NavReviews, href = Route.toPath Route.Reviews } |> SideNav.withIcon Icon.layers ]
        ++ only "audit.view" [ SideNav.item navIds { key = NavAudit_, label = pick "Revisjonslogg" "Audit log", href = Route.toPath Route.Audit } |> SideNav.withIcon Icon.list ]
        ++ [ SideNav.item navIds { key = NavSettings_, label = label NavSettings, href = Route.toPath Route.Settings } |> SideNav.withIcon Icon.settings ]


permissionsOf : Model -> List String
permissionsOf model =
    Remote.toMaybe model.session |> Maybe.map .permissions |> Maybe.withDefault []


can : Model -> String -> Bool
can model permission =
    Remote.toMaybe model.session |> Maybe.map (.permissions >> List.member permission) |> Maybe.withDefault False


{-| The dashboard shows company figures to those who may see reports and team
figures to those who lead a team.
-}
canDashboard : Model -> Bool
canDashboard model =
    can model "reports.view" || can model "leave.viewTeam"


enter : Route -> Model -> ( Model, Cmd Msg )
enter route model =
    let
        base =
            { model | route = route, shell = AppShell.setPage (navigation (locale model) (permissionsOf model)) (navPage route) model.shell }
    in
    case route of
        Route.Dashboard ->
            if canDashboard model then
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

        Route.Departments ->
            Page.Departments.init |> openPage base DepartmentsPage DepartmentsMsg

        Route.Department id ->
            Page.Department.init id |> openPage base DepartmentPage DepartmentMsg

        Route.Approvals ->
            withContext base (\ctx -> Page.Approvals.init ctx |> openPage base ApprovalsPage ApprovalsMsg)

        Route.Audit ->
            Page.Audit.init |> openPage base AuditPage AuditMsg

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

        GotDemoUsers (Ok users) ->
            ( { model | demoUsers = users }, Cmd.none )

        GotDemoUsers (Err _) ->
            ( model, Cmd.none )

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

        ApprovalsMsg inner ->
            case model.page of
                ApprovalsPage pm ->
                    pageUpdate model Page.Approvals.update ApprovalsPage ApprovalsMsg inner pm

                _ ->
                    ( model, Cmd.none )

        AuditMsg inner ->
            case model.page of
                AuditPage pm ->
                    pageUpdate model Page.Audit.update AuditPage AuditMsg inner pm

                _ ->
                    ( model, Cmd.none )

        DepartmentsMsg inner ->
            case model.page of
                DepartmentsPage pm ->
                    pageUpdate model Page.Departments.update DepartmentsPage DepartmentsMsg inner pm

                _ ->
                    ( model, Cmd.none )

        ShortcutMsg inner ->
            let
                ( state, fired ) =
                    Shortcut.update shortcuts inner model.shortcut
            in
            case fired of
                Just next ->
                    update next { model | shortcut = state }

                Nothing ->
                    ( { model | shortcut = state }, Cmd.none )

        OpenPalette ->
            let
                ( palette, cmd ) =
                    CommandPalette.open "open-palette" model.palette
            in
            ( { model | palette = palette, paletteHits = Remote.NotAsked }, Cmd.map PaletteMsg cmd )

        PaletteMsg inner ->
            let
                ( palette, cmd ) =
                    CommandPalette.update inner model.palette

                text =
                    String.trim (CommandPalette.query palette)
            in
            if CommandPalette.query palette /= CommandPalette.query model.palette then
                if text == "" then
                    ( { model | palette = palette, paletteHits = Remote.NotAsked }, Cmd.map PaletteMsg cmd )

                else
                    ( { model | palette = palette, paletteHits = Remote.Loading }
                    , Cmd.batch
                        [ Cmd.map PaletteMsg cmd
                        , searchHits text
                        ]
                    )

            else
                ( { model | palette = palette }, Cmd.map PaletteMsg cmd )

        GotHits asked result ->
            -- An answer to a text that is no longer the palette's comes too late.
            if asked == String.trim (CommandPalette.query model.palette) then
                ( { model | paletteHits = settle model.paletteHits result }, Cmd.none ) |> sessionGuard result

            else
                ( model, Cmd.none )

        RetryHits ->
            let
                text =
                    String.trim (CommandPalette.query model.palette)
            in
            ( { model | paletteHits = Remote.Loading }, searchHits text )

        GoTo route ->
            ( model, Nav.pushUrl model.key (Route.toPath route) )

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
        , shell = AppShell.setPage (navigation (Settings.locale settings) (permissionsOf model)) (navPage model.route) model.shell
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


{-| The demo password follows the name before the @ (see the README).
-}
demoPassword : String -> String
demoPassword email =
    "people-" ++ (String.split "@" email |> List.head |> Maybe.withDefault "") ++ "-1"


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
                    (List.map (\user -> Button.view [ Button.secondary, Button.small, Button.settings model.settings, Button.onClick (UseDemoUser user.email (demoPassword user.email)) ] (Copy.text (locale model) (UseUser (user.name ++ " (" ++ user.role ++ ")")))) model.demoUsers)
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
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation (locale model) me.permissions), SideNav.current (navPage model.route), SideNav.settings model.settings ] model.shell)
        , AppShell.pageTitle "People"
        , AppShell.shortcuts (Shortcut.listen ShortcutMsg shortcuts model.shortcut)
        , AppShell.overlays (overlays model me)
        , AppShell.contentMaxWidth 1500
        , AppShell.actions
            [ Button.view [ Button.ghost, Button.small, Button.id "open-palette", Button.settings model.settings, Button.icon Icon.search, Button.onClick OpenPalette ]
                (Locale.pick (locale model) { nb = "Søk (Ctrl K)", en = "Search (Ctrl K)" })
            , Button.view [ Button.ghost, Button.small, Button.settings model.settings, Button.icon Icon.logOut, Button.onClick SignOut ] (t model SignOutLabel)
            ]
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

        Route.Departments ->
            pageView model
                (\ctx pm ->
                    case pm of
                        DepartmentsPage m ->
                            Just (Html.map DepartmentsMsg (Page.Departments.view ctx m))

                        _ ->
                            Nothing
                )

        Route.Approvals ->
            pageView model
                (\ctx pm ->
                    case pm of
                        ApprovalsPage m ->
                            Just (Html.map ApprovalsMsg (Page.Approvals.view ctx m))

                        _ ->
                            Nothing
                )

        Route.Audit ->
            pageView model
                (\ctx pm ->
                    case pm of
                        AuditPage m ->
                            Just (Html.map AuditMsg (Page.Audit.view ctx m))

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



-- Shortcuts, overlays and the command palette


searchHits : String -> Cmd Msg
searchHits text =
    Api.get (Url.Builder.absolute [ "api", "search" ] [ Url.Builder.string "q" text ]) Api.searchDecoder (GotHits text)


shortcuts : List (Shortcut.Shortcut Msg)
shortcuts =
    [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) "Navigation" "Command palette" OpenPalette
        |> Shortcut.inInputs
    ]


{-| The dialogs of the open page and the command palette.
-}
overlays : Model -> Me -> List (Overlay Msg)
overlays model me =
    let
        pageOverlays =
            case ( model.page, context model ) of
                ( ApprovalsPage pm, Just ctx ) ->
                    List.map (Klar.Overlay.map ApprovalsMsg) (Page.Approvals.overlays ctx pm)

                _ ->
                    []
    in
    pageOverlays ++ [ paletteView model me ]


paletteView : Model -> Me -> Overlay Msg
paletteView model me =
    let
        lang =
            locale model

        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        go label icon route =
            CommandPalette.item label (GoTo route) |> CommandPalette.withIcon icon

        permitted permission entries =
            if List.member permission me.permissions then
                entries

            else
                []

        screens =
            [ go (t model NavDashboard) Icon.home Route.Dashboard |> CommandPalette.withKeywords [ "home", "dashboard" ]
            , go (t model NavDirectory) Icon.users Route.Directory |> CommandPalette.withKeywords [ "employees", "people", "ansatte" ]
            , go (pick "Organisasjon" "Organization") Icon.building Route.Departments |> CommandPalette.withKeywords [ "departments", "avdelinger", "org chart" ]
            , go (t model NavLeave) Icon.calendar Route.Leave
            , go (t model NavReviews) Icon.layers Route.Reviews
            , go (t model NavSettings) Icon.settings Route.Settings
            ]
                ++ permitted "leave.approve" [ go (pick "Godkjenninger" "Leave approvals") Icon.check Route.Approvals |> CommandPalette.withKeywords [ "approve", "godkjenn" ] ]
                ++ permitted "audit.view" [ go (pick "Revisjonslogg" "Audit log") Icon.list Route.Audit |> CommandPalette.withKeywords [ "audit", "log" ] ]
                ++ permitted "employee.create" [ go (t model NewEmployee) Icon.plus Route.EmployeeNew |> CommandPalette.withKeywords [ "create", "hire", "ny" ] ]

        employeeItems hits =
            List.map
                (\e ->
                    go (e.firstName ++ " " ++ e.lastName) Icon.user (Route.Employee e.id)
                        |> CommandPalette.withDescription (e.title ++ ", " ++ e.departmentName)
                )
                hits.employees

        departmentItems hits =
            List.map (\d -> go d.name Icon.building (Route.Department d.id) |> CommandPalette.withDescription d.headName) hits.departments
    in
    CommandPalette.view PaletteMsg
        [ CommandPalette.settings model.settings
        , CommandPalette.placeholder (pick "Søk etter ansatte, avdelinger og sider" "Search people, departments and screens")
        , CommandPalette.ariaLabel (pick "Kommandopalett" "Command palette")
        , CommandPalette.sections
            [ CommandPalette.section (pick "Sider" "Screens") screens
            , CommandPalette.remote (pick "Ansatte" "Employees") (Remote.map employeeItems model.paletteHits)
                |> CommandPalette.onRetry RetryHits
                |> CommandPalette.withEmptyText (pick "Ingen ansatte" "No employees")
            , CommandPalette.remote (pick "Avdelinger" "Departments") (Remote.map departmentItems model.paletteHits)
                |> CommandPalette.withEmptyText (pick "Ingen avdelinger" "No departments")
            ]
        ]
        model.palette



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
        , if canDashboard model then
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
                        , chartsView model d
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


{-| Headcount by department, hires per month and leave days by kind. The numbers
come from the server, scoped to the company or the manager's team.
-}
chartsView : Model -> Dashboard -> Html Msg
chartsView model d =
    let
        lang =
            locale model

        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        values items =
            List.map (.value >> toFloat) items
    in
    Layout.grid [ Layout.minColumn 420, Layout.gap 4 ]
        [ Card.view [ Card.title (pick "Ansatte per avdeling" "Headcount by department") ]
            [ Chart.bar
                [ Chart.categories (List.map .label d.byDepartment)
                , Chart.horizontal
                , Chart.valueLabels
                , Chart.hideLegend
                , Chart.id "chart-headcount"
                , Chart.ariaLabel (pick "Ansatte per avdeling" "Headcount by department")
                , Chart.emptyText (pick "Ingen data" "No data")
                , Chart.settings model.settings
                ]
                [ Chart.series (pick "Ansatte" "Employees") (values d.byDepartment) ]
            ]
        , Card.view [ Card.title (pick "Ansettelser per måned" "Hires per month") ]
            [ Chart.bar
                [ Chart.categories (List.map .label d.hiresPerMonth)
                , Chart.hideLegend
                , Chart.id "chart-hires"
                , Chart.includeZero
                , Chart.ariaLabel (pick "Ansettelser per måned, siste 12 måneder" "Hires per month, last 12 months")
                , Chart.emptyText (pick "Ingen data" "No data")
                , Chart.settings model.settings
                ]
                [ Chart.series (pick "Ansettelser" "Hires") (values d.hiresPerMonth) ]
            ]
        , Card.view [ Card.title (pick "Fraværsdager etter type i år" "Leave days by kind this year") ]
            [ Chart.donut
                [ Chart.id "chart-leave"
                , Chart.centerCaption (pick "dager" "days")
                , Chart.ariaLabel (pick "Fraværsdager etter type" "Leave days by kind")
                , Chart.emptyText (pick "Ingen godkjent fravær i år" "No approved leave this year")
                , Chart.settings model.settings
                ]
                (List.map (\k -> Chart.segment (Copy.leaveKindLabel lang k.label) (toFloat k.value)) d.leaveByKind)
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
                (if can model "employee.create" then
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
