module Main exposing (main)

import Api exposing (Action, Actor, DemoUser, Detail, Failure, Field, Outcome, Page, Record, Workspace)
import Browser
import Browser.Navigation as Nav
import Copy
import Dict exposing (Dict)
import File exposing (File)
import File.Select
import Html exposing (Html)
import Html.Attributes as Attr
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
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale
import Klar.Markdown as Markdown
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
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Workflow as Workflow
import Klar.WorkflowBuilder as WorkflowBuilder
import Task
import Time
import Url exposing (Url)
import Url.Builder
import WorkflowEditor as Process


type alias Route =
    { org : String, kind : String, record : String }


type alias Editor =
    { action : Action
    , record : String
    , kind : String
    , revision : Int
    , fields : Dict String String
    , selects : Dict String (Select.State String)
    , dirty : Bool
    , version : Int
    , session : Int
    , submission : Submission.State
    , recovered : Maybe { fields : Dict String String, revision : Int }
    , selectedNode : Maybe String
    }


type alias Pending =
    { ticket : Submission.Ticket
    , id : String
    , editorSession : Int
    , version : Int
    , path : String
    , body : E.Value
    , fields : Dict String String
    }


type alias Model =
    { key : Nav.Key
    , nonce : String
    , route : Route
    , shell : AppShell.State String
    , guard : LeaveGuard.Guard String Route
    , settings : Settings.Settings
    , actor : Remote Actor
    , previousActor : Maybe Actor
    , email : String
    , password : PasswordInput.State
    , demoUsers : List DemoUser
    , organization : Select.State String
    , workspace : Remote Workspace
    , page : Remote Page
    , detail : Remote Detail
    , table : Table.State String
    , editor : Maybe Editor
    , pending : Maybe Pending
    , uncertain : Bool
    , generation : Int
    , sequence : Int
    , notice : Maybe ( Theme.Tone, String )
    , uploading : Bool
    }


type Msg
    = ShellMsg AppShell.Msg
    | GuardMsg LeaveGuard.Msg
    | LinkClicked Browser.UrlRequest
    | SessionReply Int (Result Failure Actor)
    | WorkspaceReply Int (Result Failure Workspace)
    | PageReply Int (Result Failure Page)
    | DetailReply Int (Result Failure Detail)
    | EmailInput String
    | PasswordMsg PasswordInput.Msg
    | DemoUsersReply (Result Failure (List DemoUser))
    | PickDemoUser DemoUser
    | OrganizationMsg (Select.Msg String)
    | Login
    | Logout
    | LoggedOut (Result Failure Bool)
    | TableMsg Table.Msg
    | OpenAction Action
    | Edit String String
    | Choice String (Select.Msg String)
    | SubmissionMsg Submission.Msg
    | Submit
    | CommandReply Int (Result Failure Outcome)
    | Reconcile
    | RetryCommand
    | Reconciled Int (Result Failure Outcome)
    | SaveDraft
    | DraftSaved Int Int (Result Failure Bool)
    | DraftFound Int (Result Failure { fields : Dict String String, revision : Int })
    | RecoverDraft
    | CloseEditor
    | Refresh
    | Tick Time.Posix
    | GotZone Time.Zone
    | ToggleLocale
    | ToggleDensity
    | DismissNotice
    | FocusField String
    | ChooseFile
    | FileChosen File
    | FileUploaded Int (Result Failure Outcome)
    | ProcessChanged (Workflow.Definition String)
    | ProcessSelected String
    | ProcessAdded Workflow.Kind
    | SettingsReply String String (Result Failure { locale : String, density : String })
    | NoOp


main : Program String Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Time.every 5000 Tick
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


routeFromUrl : Url -> Route
routeFromUrl url =
    case url.fragment |> Maybe.withDefault "" |> String.split "/" |> List.filter ((/=) "") of
        org :: kind :: record :: _ ->
            Route org kind record

        org :: kind :: _ ->
            Route org kind ""

        _ ->
            Route "harbor" "work" ""


routePath : Route -> String
routePath route =
    "#/"
        ++ route.org
        ++ "/"
        ++ route.kind
        ++ (if route.record == "" then
                ""

            else
                "/" ++ route.record
           )


init : String -> Url -> Nav.Key -> ( Model, Cmd Msg )
init nonce url key =
    ( { key = key
      , nonce = nonce
      , route = routeFromUrl url
      , shell = AppShell.init { id = "harbor", key = key, url = url }
      , guard = LeaveGuard.initAt "leave-harbor" key routeFromUrl url
      , settings = Settings.default |> Settings.withTheme Theme.ocean
      , actor = Remote.Loading
      , previousActor = Nothing
      , email = ""
      , password = PasswordInput.init "login-password"
      , demoUsers = []
      , organization = Select.init "login-organization" |> Select.setValue (Just "harbor")
      , workspace = Remote.NotAsked
      , page = Remote.NotAsked
      , detail = Remote.NotAsked
      , table = Table.init "records"
      , editor = Nothing
      , pending = Nothing
      , uncertain = False
      , generation = 0
      , sequence = 0
      , notice = Nothing
      , uploading = False
      }
    , Cmd.batch [ Api.get "session" Api.actorDecoder (SessionReply 0), Api.get "demo-users" Api.demoUsersDecoder DemoUsersReply, Task.perform GotZone Time.here ]
    )


t : Model -> String -> String
t model =
    Copy.text (Settings.locale model.settings)


currentActor : Model -> Maybe Actor
currentActor model =
    Remote.toMaybe model.actor


scoped : Model -> String -> String
scoped model path =
    if path == "session" then
        path

    else
        case currentActor model of
            Just actor ->
                "scope/" ++ actor.org ++ "/" ++ actor.id ++ "/" ++ path

            Nothing ->
                path


get : Model -> String -> D.Decoder a -> (Result Failure a -> Msg) -> Cmd Msg
get model path decoder toMsg =
    Api.get (scoped model path) decoder toMsg


post : Model -> String -> E.Value -> D.Decoder a -> (Result Failure a -> Msg) -> Cmd Msg
post model path body decoder toMsg =
    Api.post (scoped model path) body decoder toMsg


listPath : Model -> String
listPath model =
    let
        query =
            Table.query model.table

        ( sort, direction ) =
            List.head query.sort |> Maybe.withDefault ( Table.columnId "title", Table.Ascending )
    in
    Url.Builder.relative [ model.route.kind ]
        [ Url.Builder.string "search" query.search
        , Url.Builder.string "sort" (Table.columnName sort)
        , Url.Builder.string "direction"
            (if direction == Table.Ascending then
                "asc"

             else
                "desc"
            )
        , Url.Builder.int "page" query.page
        , Url.Builder.int "pageSize" query.pageSize
        ]


refresh : Model -> ( Model, Cmd Msg )
refresh model =
    case currentActor model of
        Nothing ->
            ( model, Cmd.none )

        Just actor ->
            if model.route.org /= actor.org then
                ( model, Nav.replaceUrl model.key (routePath (Route actor.org "work" "")) )

            else
                let
                    generation =
                        model.generation + 1

                    base =
                        { model | generation = generation, workspace = Remote.refresh model.workspace }

                    workspaceCmd =
                        get model "workspace" Api.workspaceDecoder (WorkspaceReply generation)
                in
                if List.member model.route.kind [ "work", "reports" ] then
                    ( base, workspaceCmd )

                else if model.route.record == "" then
                    ( { base | page = Remote.refresh model.page }, Cmd.batch [ workspaceCmd, get model (listPath model) Api.pageDecoder (PageReply generation) ] )

                else
                    ( { base | detail = Remote.refresh model.detail }, Cmd.batch [ workspaceCmd, get model (model.route.kind ++ "/" ++ model.route.record) Api.detailDecoder (DetailReply generation) ] )


authenticationFailure : Failure -> Model -> Model
authenticationFailure failure model =
    if failure.status == 401 || failure.status == 403 then
        { model
            | actor = Remote.Failed (Api.failureProblem failure)
            , previousActor = currentActor model |> Maybe.map Just |> Maybe.withDefault model.previousActor
            , workspace = Remote.NotAsked
            , page = Remote.NotAsked
            , detail = Remote.NotAsked
            , generation = model.generation + 1
        }

    else
        model


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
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
                        ( guard, guardCmd, change ) =
                            LeaveGuard.onUrlChange routeFromUrl url model.guard

                        next =
                            { model | shell = shell, guard = guard }
                    in
                    case change of
                        LeaveGuard.Enter route ->
                            let
                                ( loaded, loadCmd ) =
                                    refresh
                                        { next
                                            | route = route
                                            , editor = Nothing
                                            , page = Remote.NotAsked
                                            , detail = Remote.NotAsked
                                            , table =
                                                if route.kind == model.route.kind then
                                                    model.table

                                                else
                                                    Table.init "records"
                                            , shell = AppShell.setPage (navigation next) route.kind shell
                                        }
                            in
                            ( loaded, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd, loadCmd ] )

                        _ ->
                            ( next, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ] )

        LinkClicked request ->
            case request of
                Browser.Internal url ->
                    case LeaveGuard.request (routeFromUrl url) model.guard of
                        LeaveGuard.Proceed _ ->
                            AppShell.follow request model.shell |> Tuple.mapBoth (\shell -> { model | shell = shell }) (Cmd.map ShellMsg)

                        LeaveGuard.Hold guard cmd ->
                            ( { model | guard = guard }, Cmd.map GuardMsg cmd )

                Browser.External href ->
                    ( model, Nav.load href )

        GuardMsg inner ->
            let
                ( guard, cmd, decision ) =
                    LeaveGuard.update inner model.guard
            in
            case decision of
                Just answer ->
                    ( { model | guard = guard, editor = Nothing }, Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow routePath answer guard ] )

                Nothing ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        SessionReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                case result of
                    Err failure ->
                        -- A refused sign-in keeps the address; the password is cleared.
                        ( { model | actor = Remote.Failed (Api.failureProblem failure), password = PasswordInput.clear model.password }, Cmd.none )

                    Ok actor ->
                        let
                            same =
                                model.previousActor |> Maybe.map (\previous -> previous == actor) |> Maybe.withDefault False

                            route =
                                if model.route.org == actor.org then
                                    model.route

                                else
                                    Route actor.org "work" ""

                            next =
                                { model
                                    | actor = Remote.Loaded actor
                                    , previousActor = Just actor
                                    , route = route
                                    , editor =
                                        if same then
                                            model.editor

                                        else
                                            Nothing
                                    , pending =
                                        if same then
                                            model.pending

                                        else
                                            Nothing
                                    , uncertain = same && model.uncertain
                                    , guard = LeaveGuard.setDirty "editor" (same && (model.editor |> Maybe.map .dirty |> Maybe.withDefault False)) model.guard
                                }

                            ( loaded, cmd ) =
                                refresh next
                        in
                        ( loaded, Cmd.batch [ cmd, get next "preferences" (D.map2 (\locale density -> { locale = locale, density = density }) (D.field "locale" D.string) (D.field "density" D.string)) (SettingsReply actor.org actor.id), Nav.replaceUrl model.key (routePath route) ] )

        Login ->
            if Remote.isLoading model.actor then
                ( model, Cmd.none )

            else
                let
                    generation =
                        model.generation + 1
                in
                ( { model | actor = Remote.Loading, generation = generation, password = PasswordInput.hide model.password }
                , post model
                    "session"
                    (E.object
                        [ ( "email", E.string (String.trim model.email) )
                        , ( "password", E.string (PasswordInput.value model.password) )
                        , ( "org", E.string (Select.value model.organization |> Maybe.withDefault "harbor") )
                        ]
                    )
                    Api.actorDecoder
                    (SessionReply generation)
                )

        Logout ->
            ( model, Api.request "DELETE" "session" Nothing (D.field "signedOut" D.bool) LoggedOut )

        LoggedOut result ->
            case result of
                Err failure ->
                    ( { model | notice = Just ( Theme.Danger, failure.message ) }, Cmd.none )

                Ok _ ->
                    ( { model | actor = Remote.NotAsked, previousActor = currentActor model, workspace = Remote.NotAsked, page = Remote.NotAsked, detail = Remote.NotAsked, editor = Nothing, pending = Nothing, notice = Nothing, generation = model.generation + 1 }, Cmd.none )

        EmailInput value ->
            ( { model | email = value }, Cmd.none )

        PasswordMsg inner ->
            PasswordInput.update inner model.password |> Tuple.mapBoth (\state -> { model | password = state }) (Cmd.map PasswordMsg)

        DemoUsersReply result ->
            ( { model | demoUsers = Result.withDefault [] result }, Cmd.none )

        PickDemoUser user ->
            ( { model
                | email = user.email
                , organization = Select.setValue (Just user.organisation) model.organization
              }
            , Cmd.none
            )

        OrganizationMsg inner ->
            Select.update inner model.organization |> Tuple.mapBoth (\state -> { model | organization = state }) (Cmd.map OrganizationMsg)

        WorkspaceReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                let
                    next =
                        case result of
                            Err failure ->
                                authenticationFailure failure model

                            Ok workspace ->
                                if currentActor model == Just workspace.actor then
                                    model

                                else
                                    authenticationFailure { status = 403, code = "sessionChanged", message = "Your workspace permissions changed. Sign in again to use your current access.", fields = Dict.empty } model
                in
                ( { next
                    | workspace =
                        if currentActor next == Nothing then
                            Remote.NotAsked

                        else
                            Remote.settle model.workspace (Result.mapError Api.failureProblem result)
                  }
                , Cmd.none
                )

        PageReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                let
                    next =
                        case result of
                            Err failure ->
                                authenticationFailure failure model

                            Ok _ ->
                                model
                in
                ( { next
                    | page =
                        if currentActor next == Nothing then
                            Remote.NotAsked

                        else
                            Remote.settle model.page (Result.mapError Api.failureProblem result)
                  }
                , Cmd.none
                )

        DetailReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                let
                    next =
                        case result of
                            Err failure ->
                                authenticationFailure failure model

                            Ok _ ->
                                model
                in
                ( { next
                    | detail =
                        if currentActor next == Nothing then
                            Remote.NotAsked

                        else
                            case result of
                                Err failure ->
                                    if failure.status == 404 then
                                        Remote.Failed (Api.failureProblem failure)

                                    else
                                        Remote.settle model.detail (Err (Api.failureProblem failure))

                                Ok detail ->
                                    Remote.settle model.detail (Ok detail)
                  }
                , Cmd.none
                )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                ( next, request ) =
                    if Table.query table /= Table.query model.table then
                        refresh { model | table = table }

                    else
                        ( { model | table = table }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ] )

        OpenAction action ->
            let
                session =
                    model.sequence + 1

                record =
                    Remote.toMaybe model.detail |> Maybe.map .record

                fields =
                    List.map (\field -> ( field.key, field.value )) action.fields |> Dict.fromList

                editor =
                    { action = action
                    , record =
                        if action.id == "create" then
                            "new"

                        else
                            model.route.record
                    , kind = model.route.kind
                    , revision =
                        if action.id == "create" then
                            0

                        else
                            record |> Maybe.map .revision |> Maybe.withDefault 0
                    , fields = fields
                    , selects = selectStates action fields
                    , dirty = False
                    , version = 0
                    , session = session
                    , submission = Submission.init "command-form"
                    , recovered = Nothing
                    , selectedNode = Nothing
                    }
            in
            ( { model | editor = Just editor, sequence = session, notice = Nothing }
            , Cmd.batch [ get model (Url.Builder.relative [ "drafts" ] [ Url.Builder.string "record" (draftIdentity editor), Url.Builder.string "action" action.id ]) (D.map2 (\savedFields revision -> { fields = savedFields, revision = revision }) (D.field "fields" (D.dict D.string)) (D.field "revision" D.int)) (DraftFound session), Klar.focus "action-heading" NoOp ]
            )

        Edit key value ->
            editField key value model

        Choice key inner ->
            case model.editor of
                Nothing ->
                    ( model, Cmd.none )

                Just editor ->
                    let
                        previous =
                            Dict.get key editor.selects |> Maybe.withDefault (Select.init ("field-" ++ key))

                        ( state, cmd ) =
                            Select.update inner previous

                        nextEditor =
                            { editor | selects = Dict.insert key state editor.selects }

                        next =
                            { model | editor = Just nextEditor }

                        ( edited, _ ) =
                            if Select.value state /= Select.value previous then
                                editField key (Select.value state |> Maybe.withDefault "") next

                            else
                                ( next, Cmd.none )
                    in
                    ( edited, Cmd.map (Choice key) cmd )

        SubmissionMsg inner ->
            case model.editor of
                Just editor ->
                    let
                        ( state, cmd ) =
                            Submission.update inner editor.submission
                    in
                    ( { model | editor = Just { editor | submission = state } }, Cmd.map SubmissionMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        Submit ->
            submit model

        CommandReply session result ->
            finishCommand session result model

        Reconcile ->
            case model.pending of
                Just pending ->
                    ( model, get model ("commands/" ++ pending.id) Api.outcomeDecoder (Reconciled pending.editorSession) )

                Nothing ->
                    ( model, Cmd.none )

        Reconciled session result ->
            case result of
                Err failure ->
                    ( authenticationFailure failure { model | notice = Just ( Theme.Warning, failure.message ) }, Cmd.none )

                Ok _ ->
                    finishCommand session result model

        RetryCommand ->
            case model.pending of
                Just pending ->
                    ( { model | uncertain = False }, post model pending.path pending.body Api.outcomeDecoder (CommandReply pending.editorSession) )

                Nothing ->
                    ( model, Cmd.none )

        SaveDraft ->
            case model.editor of
                Just editor ->
                    ( model, post model "drafts" (E.object [ ( "record", E.string (draftIdentity editor) ), ( "action", E.string editor.action.id ), ( "revision", E.int editor.revision ), ( "fields", E.dict identity E.string editor.fields ) ]) (D.field "saved" D.bool) (DraftSaved editor.session editor.version) )

                Nothing ->
                    ( model, Cmd.none )

        DraftSaved session version result ->
            case model.editor of
                Just editor ->
                    if editor.session /= session then
                        ( model, Cmd.none )

                    else
                        case result of
                            Ok _ ->
                                ( { model | editor = Just { editor | dirty = editor.version /= version }, guard = LeaveGuard.setDirty "editor" (editor.version /= version) model.guard, notice = Just ( Theme.Info, "Draft saved. The business action has not been submitted." ) }, Cmd.none )

                            Err failure ->
                                ( authenticationFailure failure { model | notice = Just ( Theme.Danger, failure.message ) }, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        DraftFound session result ->
            ( { model
                | editor =
                    Maybe.map
                        (\editor ->
                            if editor.session == session then
                                { editor
                                    | recovered =
                                        Result.toMaybe result
                                            |> Maybe.andThen
                                                (\fields ->
                                                    if Dict.isEmpty fields.fields then
                                                        Nothing

                                                    else
                                                        Just fields
                                                )
                                }

                            else
                                editor
                        )
                        model.editor
              }
            , Cmd.none
            )

        RecoverDraft ->
            case model.editor of
                Just editor ->
                    case editor.recovered of
                        Just saved ->
                            ( { model | editor = Just { editor | fields = saved.fields, revision = saved.revision, selects = selectStates editor.action saved.fields, dirty = True, version = editor.version + 1, recovered = Nothing }, guard = LeaveGuard.setDirty "editor" True model.guard }, Cmd.none )

                        Nothing ->
                            ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        CloseEditor ->
            case LeaveGuard.request model.route model.guard of
                LeaveGuard.Proceed _ ->
                    ( { model | editor = Nothing }, Klar.focus "record-actions" NoOp )

                LeaveGuard.Hold guard cmd ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        Refresh ->
            let
                ( next, cmd ) =
                    refresh model
            in
            ( next
            , Cmd.batch
                [ cmd
                , Klar.focus
                    (if model.route.record == "" then
                        "records"

                     else
                        "record-detail"
                    )
                    NoOp
                ]
            )

        Tick instant ->
            let
                next =
                    { model | settings = Settings.withNow instant model.settings }
            in
            if Remote.isRefreshing model.workspace || Remote.isLoading model.workspace || model.uploading then
                ( next, Cmd.none )

            else
                refresh next

        GotZone zone ->
            ( { model | settings = Settings.withZone zone model.settings }, Cmd.none )

        ToggleLocale ->
            persistPreferences
                { model
                    | settings =
                        Settings.withLocale
                            (if Locale.toCode (Settings.locale model.settings) == "en" then
                                Locale.nb

                             else
                                Locale.en
                            )
                            model.settings
                }

        ToggleDensity ->
            persistPreferences
                { model
                    | settings =
                        Settings.withDensity
                            (if Settings.density model.settings == Theme.Compact then
                                Theme.Comfortable

                             else
                                Theme.Compact
                            )
                            model.settings
                }

        SettingsReply org actor result ->
            if currentActor model |> Maybe.map (\a -> a.org == org && a.id == actor) |> Maybe.withDefault False then
                case result of
                    Ok settings ->
                        ( { model
                            | settings =
                                model.settings
                                    |> Settings.withLocale (Locale.fromCode settings.locale |> Maybe.withDefault Locale.en)
                                    |> Settings.withDensity
                                        (if settings.density == "compact" then
                                            Theme.Compact

                                         else
                                            Theme.Comfortable
                                        )
                          }
                        , Cmd.none
                        )

                    Err _ ->
                        ( model, Cmd.none )

            else
                ( model, Cmd.none )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )

        FocusField key ->
            ( model
            , Klar.focus
                (if String.startsWith "line:" key then
                    "detail-table-0"

                 else
                    "field-" ++ key
                )
                NoOp
            )

        ChooseFile ->
            ( model, File.Select.file [] FileChosen )

        ProcessSelected id ->
            ( { model | editor = Maybe.map (\editor -> { editor | selectedNode = Just id }) model.editor }, Cmd.none )

        ProcessChanged definition ->
            let
                ( next, _ ) =
                    editField "nodes" (Process.encodeNodes definition) model
            in
            editField "edges" (Process.encodeEdges definition) next

        ProcessAdded kind ->
            case model.editor of
                Just editor ->
                    let
                        definition =
                            Process.decode (Dict.get "nodes" editor.fields |> Maybe.withDefault "[]") (Dict.get "edges" editor.fields |> Maybe.withDefault "")

                        node =
                            Workflow.node (model.nonce ++ "-node-" ++ String.fromInt model.sequence) kind (Workflow.kindLabel (Settings.locale model.settings) kind)

                        nodes =
                            definition.nodes ++ [ node ]

                        edges =
                            definition.edges ++ (List.reverse definition.nodes |> List.head |> Maybe.map (\previous -> [ Workflow.edge previous.id node.id "" ]) |> Maybe.withDefault [])
                    in
                    update (ProcessChanged { definition | nodes = nodes, edges = edges }) { model | sequence = model.sequence + 1 }

                Nothing ->
                    ( model, Cmd.none )

        FileChosen file ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    ( { model | uploading = True, sequence = model.sequence + 1 }, Api.upload (scoped model ("files/" ++ detail.record.id ++ "/stage")) (model.nonce ++ "-upload-" ++ String.fromInt model.sequence) detail.record.revision file (FileUploaded model.generation) )

                Nothing ->
                    ( model, Cmd.none )

        FileUploaded generation result ->
            if generation /= model.generation then
                ( { model | uploading = False }, Cmd.none )

            else
                case result of
                    Ok outcome ->
                        ( { model | uploading = False, notice = Just ( Theme.Info, outcome.message ) }, Nav.pushUrl model.key (routePath (Route model.route.org outcome.kind outcome.record)) )

                    Err failure ->
                        ( authenticationFailure failure { model | uploading = False, notice = Just ( Theme.Warning, failure.message ) }, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


selectStates : Action -> Dict String String -> Dict String (Select.State String)
selectStates action fields =
    action.fields
        |> List.map
            (\field ->
                ( field.key
                , Select.init ("field-" ++ field.key)
                    |> Select.setValue
                        (Dict.get field.key fields
                            |> Maybe.andThen
                                (\value ->
                                    if value == "" then
                                        Nothing

                                    else
                                        Just value
                                )
                        )
                )
            )
        |> Dict.fromList


draftIdentity : Editor -> String
draftIdentity editor =
    if editor.record == "new" then
        "new:" ++ editor.kind

    else
        editor.record


persistPreferences : Model -> ( Model, Cmd Msg )
persistPreferences model =
    ( model
    , Api.request "PUT"
        (scoped model "preferences")
        (Just
            (E.object
                [ ( "locale", E.string (Locale.toCode (Settings.locale model.settings)) )
                , ( "density"
                  , E.string
                        (if Settings.density model.settings == Theme.Compact then
                            "compact"

                         else
                            "comfortable"
                        )
                  )
                ]
            )
        )
        (D.field "locale" D.string)
        (\_ -> NoOp)
    )


editField : String -> String -> Model -> ( Model, Cmd Msg )
editField key value model =
    ( { model | editor = Maybe.map (\editor -> { editor | fields = Dict.insert key value editor.fields, dirty = True, version = editor.version + 1, submission = Submission.edited key editor.submission }) model.editor, guard = LeaveGuard.setDirty "editor" True model.guard }, Cmd.none )


submit : Model -> ( Model, Cmd Msg )
submit model =
    case ( model.editor, model.pending ) of
        ( Just editor, Nothing ) ->
            let
                problems =
                    editor.action.fields |> List.filter (\field -> field.required && String.trim (Dict.get field.key editor.fields |> Maybe.withDefault "") == "") |> List.map (\field -> { field = field.key, message = field.label ++ " is required." })

                attempt =
                    Submission.begin
                        (if List.isEmpty problems then
                            Ok editor.fields

                         else
                            Err problems
                        )
                        editor.submission

                next =
                    { model | editor = Just { editor | submission = attempt.state }, sequence = model.sequence + 1 }
            in
            case attempt.request of
                Nothing ->
                    ( next, Cmd.map SubmissionMsg attempt.cmd )

                Just request ->
                    let
                        id =
                            model.nonce ++ "-" ++ String.fromInt next.sequence

                        path =
                            if editor.record == "new" then
                                editor.kind

                            else
                                editor.kind ++ "/" ++ editor.record ++ "/commands"

                        body =
                            E.object [ ( "id", E.string id ), ( "action", E.string editor.action.id ), ( "revision", E.int editor.revision ), ( "fields", E.dict identity E.string request.values ) ]

                        pending =
                            { ticket = request.ticket, id = id, editorSession = editor.session, version = editor.version, path = path, body = body, fields = request.values }
                    in
                    ( { next | pending = Just pending, guard = LeaveGuard.setDirty "editor" True model.guard }, Cmd.batch [ Cmd.map SubmissionMsg attempt.cmd, post model path body Api.outcomeDecoder (CommandReply editor.session) ] )

        _ ->
            ( model, Cmd.none )


finishCommand : Int -> Result Failure Outcome -> Model -> ( Model, Cmd Msg )
finishCommand session result model =
    case model.pending of
        Nothing ->
            ( model, Cmd.none )

        Just pending ->
            if session /= pending.editorSession then
                ( model, Cmd.none )

            else
                case result of
                    Err failure ->
                        let
                            uncertain =
                                failure.status == 0 || failure.status >= 500 || failure.status == 401

                            submissionError =
                                if Dict.isEmpty failure.fields then
                                    Submission.Failed (Api.failureProblem failure)

                                else
                                    Submission.Rejected (Dict.toList failure.fields |> List.map (\( field, message ) -> { field = field, message = message }))

                            ( editor, cmd ) =
                                case model.editor of
                                    Just current ->
                                        if current.session == session then
                                            Submission.finish pending.ticket (Err submissionError) current.submission |> Tuple.mapBoth (\state -> Just { current | submission = state }) (Cmd.map SubmissionMsg)

                                        else
                                            ( model.editor, Cmd.none )

                                    Nothing ->
                                        ( Nothing, Cmd.none )
                        in
                        ( authenticationFailure failure
                            { model
                                | editor = editor
                                , uncertain = uncertain
                                , pending =
                                    if uncertain then
                                        model.pending

                                    else
                                        Nothing
                                , notice = Just ( Theme.Warning, failure.message )
                            }
                        , cmd
                        )

                    Ok outcome ->
                        let
                            ( editor, cmd, clean ) =
                                case model.editor of
                                    Just current ->
                                        if current.session == session then
                                            let
                                                ( state, submissionCmd ) =
                                                    Submission.finish pending.ticket (Ok outcome.message) current.submission

                                                unchanged =
                                                    current.version == pending.version
                                            in
                                            ( Just
                                                { current
                                                    | submission = state
                                                    , dirty = not unchanged
                                                    , revision =
                                                        if outcome.record == current.record then
                                                            outcome.revision

                                                        else
                                                            current.revision
                                                }
                                            , Cmd.map SubmissionMsg submissionCmd
                                            , unchanged
                                            )

                                        else
                                            ( model.editor, Cmd.none, False )

                                    Nothing ->
                                        ( Nothing, Cmd.none, False )

                            next =
                                { model | editor = editor, pending = Nothing, uncertain = False, guard = LeaveGuard.setDirty "editor" (editor |> Maybe.map .dirty |> Maybe.withDefault False) model.guard, notice = Just ( Theme.Success, outcome.message ) }

                            ( loaded, loadCmd ) =
                                refresh next
                        in
                        if clean then
                            ( { loaded | editor = Nothing }, Cmd.batch [ cmd, loadCmd, Nav.pushUrl model.key (routePath (Route model.route.org outcome.kind outcome.record)) ] )

                        else
                            ( loaded, Cmd.batch [ cmd, loadCmd ] )


navigation : Model -> List (SideNav.Entry String Msg)
navigation model =
    let
        actor =
            currentActor model

        org =
            actor |> Maybe.map .org |> Maybe.withDefault model.route.org

        role =
            actor |> Maybe.map .role |> Maybe.withDefault ""

        item kind =
            SideNav.item Ids.string { key = kind, label = t model (Copy.label kind), href = routePath (Route org kind "") } |> SideNav.withIcon (kindIcon kind)

        section title kinds =
            SideNav.section (t model title) (List.map item kinds)
    in
    if role == "customer" then
        [ section "Your workspace" [ "work", "requests", "quotations", "orders", "order-changes", "shipments", "returns", "incidents", "documents" ] ]

    else if role == "supplier" then
        [ section "Your workspace" [ "work", "rfqs", "offers", "purchases", "documents" ] ]

    else
        [ section "My work" [ "work", "notifications", "reports" ]
        , section "Customers and sales" [ "customers", "requests", "quotations", "orders", "order-changes", "invoices", "credits", "payments" ]
        , section "Supply and inventory" [ "products", "suppliers", "rfqs", "offers", "purchases", "receipts", "stock", "transfers", "warehouses" ]
        , section "Delivery and projects" [ "projects", "work-items", "bookings", "shipments", "incidents", "returns" ]
        , section "Knowledge and AI" [ "documents", "ai-runs", "proposals", "workflow-definitions", "workflow-runs" ]
        , section "Administration" [ "imports", "bulk-jobs", "memberships", "connectors", "outbox" ]
        ]


kindIcon : String -> Icon.Icon
kindIcon kind =
    case kind of
        "work" ->
            Icon.dashboard

        "customers" ->
            Icon.users

        "orders" ->
            Icon.shoppingBag

        "stock" ->
            Icon.warehouse

        "shipments" ->
            Icon.truck

        "documents" ->
            Icon.book

        "ai-runs" ->
            Icon.lightbulb

        "proposals" ->
            Icon.gitBranch

        "reports" ->
            Icon.barChart

        "notifications" ->
            Icon.bell

        "invoices" ->
            Icon.receipt

        "work-items" ->
            Icon.clipboardCheck

        "bookings" ->
            Icon.calendar

        "connectors" ->
            Icon.link

        _ ->
            Icon.folder


view : Model -> Browser.Document Msg
view model =
    { title = (Remote.toMaybe model.detail |> Maybe.map (.record >> .title) |> Maybe.withDefault (Copy.label model.route.kind)) ++ " · Harbor"
    , body =
        [ Klar.stylesheetFor model.settings
        , case currentActor model of
            Nothing ->
                loginView model

            Just actor ->
                AppShell.view
                    [ AppShell.state ShellMsg model.shell
                    , AppShell.settings model.settings
                    , AppShell.brand (AppShell.brandLink { name = "Harbor", href = routePath (Route actor.org "work" ""), logo = Just (Icon.sized Icon.Large Icon.layers) })
                    , AppShell.userName (actor.name ++ " · " ++ actor.role)
                    , AppShell.userRole
                        (if actor.org == "harbor" then
                            "Harbor Supply"

                         else
                            "Cove Equipment"
                        )
                    , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model), SideNav.settings model.settings ] model.shell)
                    , AppShell.pageTitle (t model (Copy.label model.route.kind))
                    , AppShell.banner
                        (Text.caption
                            ((if actor.org == "harbor" then
                                "Harbor Supply"

                              else
                                "Cove Equipment"
                             )
                                ++ " · "
                                ++ actor.name
                                ++ " · "
                                ++ actor.role
                                ++ " · "
                                ++ t model "Synthetic data · local demo"
                            )
                        )
                    , AppShell.contentMaxWidth 1600
                    , AppShell.actions
                        [ Button.view [ Button.ghost, Button.small, Button.onClick ToggleLocale ]
                            (if Locale.toCode (Settings.locale model.settings) == "en" then
                                "Norsk"

                             else
                                "English"
                            )
                        , Button.iconOnly [ Button.ghost, Button.small, Button.onClick ToggleDensity ]
                            Icon.rows
                            (t model
                                (if Settings.density model.settings == Theme.Compact then
                                    "Comfortable"

                                 else
                                    "Compact"
                                )
                            )
                        , Button.view [ Button.ghost, Button.small, Button.onClick Logout, Button.disabled (LeaveGuard.isDirty model.guard || model.pending /= Nothing) ] (t model "Sign out")
                        ]
                    , AppShell.overlays [ LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard ]
                    , AppShell.onStrayDrop NoOp
                    ]
                    [ Layout.stack [ Layout.gap 6 ]
                        [ noticeView model
                        , if List.member model.route.kind [ "work", "reports" ] then
                            dashboard model actor

                          else
                            recordPage model
                        ]
                    ]
        ]
    }


noticeView : Model -> Html Msg
noticeView model =
    case model.notice of
        Nothing ->
            Html.text ""

        Just ( tone, message ) ->
            Alert.view [ Alert.tone tone, Alert.onDismiss DismissNotice, Alert.polite ] message


loginView : Model -> Html Msg
loginView model =
    Settings.scope model.settings
        [ Layout.container [ Layout.maxWidth 840, Layout.padding 12 ]
            [ Layout.stack [ Layout.gap 8 ]
                [ Layout.row [ Layout.gap 3 ] [ Icon.sized Icon.Huge Icon.layers, Text.title "Harbor" ]
                , Text.lead "Clear commitments. Connected operations."
                , Text.paragraph "From the first customer request to the final delivery. A shared workspace for the people who make work happen."
                , Card.view [ Card.title (t model "Your workspace"), Card.subtitle (t model "Synthetic data · local demo") ]
                    [ Select.view OrganizationMsg [ Select.label (t model "Organization"), Select.options [ Select.option "harbor" "Harbor Supply", Select.option "cove" "Cove Equipment" ], Select.settings model.settings ] model.organization
                    , TextInput.view
                        [ TextInput.id "login-email"
                        , TextInput.label (t model "Email")
                        , TextInput.value model.email
                        , TextInput.onInput EmailInput
                        , TextInput.onEnter Login
                        , TextInput.autocomplete "username"
                        , TextInput.settings model.settings
                        ]
                    , PasswordInput.view PasswordMsg
                        [ PasswordInput.label (t model "Password")
                        , PasswordInput.currentPassword
                        , PasswordInput.onEnter Login
                        , PasswordInput.settings model.settings
                        ]
                        model.password
                    , case model.actor of
                        Remote.Failed problem ->
                            Alert.view [ Alert.tone Theme.Warning ] (Remote.detail (Settings.locale model.settings) problem |> Maybe.withDefault "Sign in to continue.")

                        _ ->
                            Html.text ""
                    , Button.view [ Button.primary, Button.onClick Login, Button.loading (Remote.isLoading model.actor), Button.id "sign-in" ] (t model "Sign in")
                    ]
                , demoUsersView model
                , Text.caption "All people, documents and transactions are fictional. Persona selection is a local demo feature; permissions are checked by the Go service on every request."
                ]
            ]
        ]


demoUsersView : Model -> Html Msg
demoUsersView model =
    let
        selected =
            Select.value model.organization |> Maybe.withDefault "harbor"
    in
    if List.isEmpty model.demoUsers then
        Html.text ""

    else
        Card.view [ Card.title (t model "Demo users"), Card.subtitle (t model "Choose one to fill in the address. Demo passwords are listed in the README (harbor-<role>-1).") ]
            [ Layout.stack [ Layout.gap 1 ]
                (model.demoUsers
                    |> List.filter (\user -> user.organisation == selected)
                    |> List.map
                        (\user ->
                            ListItem.view
                                [ ListItem.id ("demo-" ++ String.replace "@" "-" user.email)
                                , ListItem.secondary (user.title ++ " · " ++ user.email)
                                , ListItem.onClick (PickDemoUser user)
                                ]
                                (user.name ++ " · " ++ user.role)
                        )
                )
            ]


dashboard : Model -> Actor -> Html Msg
dashboard model actor =
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title
                (if model.route.kind == "reports" then
                    t model "Reports"

                 else
                    "Good work starts here, " ++ actor.name ++ "."
                )
            , PageHeader.subtitle
                (if model.route.kind == "reports" then
                    "Current authorized record counts. Open a metric to inspect the records in its scope."

                 else
                    "Your commitments, decisions and next steps — across the whole operation."
                )
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh ] (t model "Refresh") ]
            ]
        , Layout.stack []
            (RemoteView.view [ RemoteView.id "workspace-data", RemoteView.onRetry Refresh, RemoteView.settings model.settings ]
                model.workspace
                (\workspace ->
                    let
                        kinds =
                            if actor.role == "customer" then
                                [ "quotations", "orders", "order-changes", "shipments", "returns" ]

                            else if actor.role == "supplier" then
                                [ "purchases", "documents" ]

                            else
                                [ "requests", "quotations", "orders", "work-items" ]
                    in
                    [ Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
                        (List.map (\kind -> Card.view [ Card.accent Theme.Primary ] [ Stat.view [ Stat.label (t model (Copy.label kind)), Stat.int (Dict.get kind workspace.counts |> Maybe.withDefault 0), Stat.icon (kindIcon kind), Stat.caption "Authorized records · current snapshot" ], Link.view [] (Link.internal (routePath (Route actor.org kind ""))) (t model "Open") ]) kinds)
                    , if model.route.kind == "reports" then
                        Card.view [ Card.title "Record counts by operational area", Card.subtitle ("Snapshot: " ++ workspace.snapshot) ]
                            [ DescriptionList.view [ DescriptionList.columns 3 ] (Dict.toList workspace.counts |> List.map (\( kind, count ) -> DescriptionList.html (t model (Copy.label kind)) (Link.view [] (Link.internal (routePath (Route actor.org kind ""))) (String.fromInt count)))) ]

                      else
                        Layout.grid [ Layout.minColumn 300, Layout.gap 6 ]
                            [ if List.member actor.role [ "customer", "supplier" ] then
                                Card.view [ Card.title "Your shared records", Card.subtitle "Only explicitly shared work appears in this portal." ]
                                    [ Text.paragraph "Review the terms and progress visible to your organization. Internal planning, competing offers and supplier costs are kept in the staff workspace." ]

                              else
                                Card.view [ Card.title "The twelve-location commitment", Card.subtitle "Beacon Offices · REQ-1042", Card.accent Theme.Info ]
                                    [ Text.paragraph "120 Dock Pro kits. Twelve delivery sites. NOK 228,000 after the agreed 5% discount. Opening stock covers 80 units; procurement must bridge the remaining 40."
                                    , Text.paragraph "Start by confirming the missing contact at location 12. Prepare an offer as Morgan, approve as Noor, then accept as Riley."
                                    , Button.view [ Button.primary, Button.href (Link.internal (routePath (Route actor.org "requests" (actor.org ++ "-request-beacon")))) ] "Open customer request"
                                    ]
                            , Card.view [ Card.title (t model "Next action"), Card.subtitle "The right decision, with the right authority." ]
                                [ Text.paragraph (roleBrief actor.role)
                                , Link.view [ Link.icon Icon.arrowRight ] (Link.internal (routePath (Route actor.org (roleWork actor.role) ""))) (t model (Copy.label (roleWork actor.role)))
                                , Layout.divider
                                , Text.caption "Changes persist across restarts. Polling refreshes active records every five seconds. Unsaved form values stay in your editor."
                                ]
                            ]
                    ]
                )
            )
        ]


roleWork : String -> String
roleWork role =
    case role of
        "commercial" ->
            "quotations"

        "customer" ->
            "quotations"

        "procurement" ->
            "orders"

        "supplier" ->
            "purchases"

        "warehouse" ->
            "purchases"

        "planner" ->
            "work-items"

        "quality" ->
            "incidents"

        "finance" ->
            "invoices"

        "manager" ->
            "purchases"

        "admin" ->
            "connectors"

        _ ->
            "requests"


roleBrief : String -> String
roleBrief role =
    case role of
        "sales" ->
            "Clarify requirements, prepare quotations and share independently approved offers."

        "commercial" ->
            "Review the exact commercial terms. Changes after review need a new decision."

        "customer" ->
            "Review shared offers, accept your company's terms and follow delivery progress."

        "procurement" ->
            "Resolve order shortages, request independent purchase approval and place approved purchases."

        "warehouse" ->
            "Receive goods, isolate damage, allocate eligible stock and record delivery evidence."

        "finance" ->
            "Match invoices to accepted terms and physical evidence before recording settlement."

        _ ->
            "Open the work for your role. Every action is validated against current permissions and record revisions."


recordPage : Model -> Html Msg
recordPage model =
    let
        title =
            Remote.toMaybe model.detail |> Maybe.map (.record >> .title) |> Maybe.withDefault (t model (Copy.label model.route.kind))
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            ([ PageHeader.title
                (if model.route.record == "" then
                    t model (Copy.label model.route.kind)

                 else
                    title
                )
             , PageHeader.subtitle (Copy.description model.route.kind)
             , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh ] (t model "Refresh") ]
             ]
                ++ (if model.route.record == "" then
                        []

                    else
                        [ PageHeader.backLink { href = routePath { org = model.route.org, kind = model.route.kind, record = "" }, label = t model (Copy.label model.route.kind) } ]
                   )
            )
        , case model.editor of
            Just editor ->
                if (model.route.record == "" && Remote.toMaybe model.page /= Nothing) || Remote.toMaybe model.detail /= Nothing then
                    editorView model editor

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , if model.route.record == "" then
            listView model

          else
            Layout.stack [] (RemoteView.view [ RemoteView.id "record-detail", RemoteView.onRetry Refresh, RemoteView.settings model.settings ] model.detail (detailView model))
        ]


listView : Model -> Html Msg
listView model =
    Table.view TableMsg
        [ Table.rowId Ids.string .id
        , Table.rowLabel .title
        , Table.remote (Remote.map .rows model.page)
        , Table.server { total = Just (Remote.toMaybe model.page |> Maybe.map .total |> Maybe.withDefault 0) }
        , Table.columns
            [ Table.text (Table.columnId "title") (t model "Record") .title [ Table.cell (\r -> Link.view [] (Link.internal (recordHref model r)) r.title), Table.minWidth 240, Table.wrap ]
            , Table.status (Table.columnId "status") (t model "State") (\r -> ( statusTone r.status, r.status )) []
            , Table.int (Table.columnId "revision") (t model "Revision") .revision [ Table.unsortable ]
            , Table.text (Table.columnId "updated") (t model "Last saved") (.updated >> String.left 19 >> String.replace "T" " ") []
            ]
        , Table.searchable
        , Table.searchPlaceholder (t model "Search records")
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.settings model.settings
        , Table.onRetry Refresh
        , Table.onRefresh Refresh
        , Table.emptyState [ EmptyState.title (t model "No matching records"), EmptyState.description "Try another search, or create the first record when your role permits it." ]
        , Table.toolbarActions
            ((Remote.toMaybe model.page |> Maybe.andThen .create |> Maybe.map (\action -> [ Button.view [ Button.primary, Button.icon Icon.plus, Button.onClick (OpenAction action), Button.disabled (model.editor /= Nothing || model.pending /= Nothing) ] action.label ]) |> Maybe.withDefault [])
                ++ [ Button.view [ Button.secondary, Button.icon Icon.download, Button.newTab, Button.href (Link.internal ("/api/v1/" ++ scoped model "exports" ++ "?kind=" ++ model.route.kind ++ "&search=" ++ Url.percentEncode (Table.search model.table))) ] (t model "Export all matching") ]
            )
        ]
        model.table


recordHref : Model -> Record -> String
recordHref model record =
    routePath (Route model.route.org record.kind record.id)


detailView : Model -> Detail -> List (Html Msg)
detailView model detail =
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (statusTone detail.record.status) detail.record.status
        , Text.mono detail.record.id
        , Text.caption ("Revision " ++ String.fromInt detail.record.revision)
        , if detail.record.kind == "attachments" && detail.record.status == "attached" then
            Button.view [ Button.secondary, Button.newTab, Button.href (Link.internal ("/api/v1/" ++ scoped model ("files/" ++ detail.record.id))), Button.icon Icon.download ] "Download attachment"

          else if detail.record.kind /= "attachments" && (currentActor model |> Maybe.map (\a -> not (List.member a.role [ "auditor", "admin" ])) |> Maybe.withDefault False) then
            Button.view [ Button.secondary, Button.onClick ChooseFile, Button.icon Icon.paperclip, Button.loading model.uploading, Button.disabled (model.editor /= Nothing || model.pending /= Nothing || model.uploading) ] "Upload evidence"

          else
            Html.text ""
        ]
    , Layout.grid [ Layout.minColumn 300, Layout.gap 6 ]
        [ Card.view [ Card.title "Record summary" ] [ DescriptionList.view [ DescriptionList.columns 2 ] (List.map (\fact -> DescriptionList.text (t model fact.label) fact.value) detail.facts) ]
        , Card.view [ Card.title (t model "Next action"), Card.id "record-actions" ]
            (if List.isEmpty detail.actions then
                [ Text.paragraph "No transition is available to your current role in this state. Related records and evidence remain available below." ]

             else
                List.indexedMap
                    (\index action ->
                        Layout.stack [ Layout.gap 2 ]
                            [ Button.view
                                [ if index == 0 then
                                    Button.primary

                                  else
                                    Button.secondary
                                , Button.onClick (OpenAction action)
                                , Button.disabled (model.editor /= Nothing || model.pending /= Nothing)
                                , Button.id ("action-" ++ action.id)
                                ]
                                action.label
                            , Text.caption action.description
                            ]
                    )
                    detail.actions
            )
        ]
    , Layout.stack []
        ([ "notes", "body", "rationale", "evidence", "deliveryEvidence", "holdReason", "inspection", "decision", "internalNotes" ]
            |> List.filterMap
                (\key ->
                    let
                        value =
                            Api.stringData key detail.record
                    in
                    if value == "" then
                        Nothing

                    else
                        Just
                            (Card.view
                                [ Card.title
                                    (if key == "body" then
                                        "Document"

                                     else
                                        keyLabel key
                                    )
                                ]
                                [ Markdown.view [ Markdown.headingOffset 2, Markdown.settings model.settings ] value ]
                            )
                )
        )
    , Layout.stack [ Layout.gap 6 ] (List.indexedMap (sectionView model) detail.sections)
    , Card.view [ Card.title (t model "Related work") ]
        (if List.isEmpty detail.related then
            [ Text.secondary "No related records yet. Business actions create linked records here." ]

         else
            List.map (\r -> Layout.row [ Layout.justifyBetween, Layout.wrap ] [ Link.view [ Link.icon (kindIcon r.kind) ] (Link.internal (recordHref model r)) r.title, Badge.status (statusTone r.status) r.status ]) detail.related
        )
    , if List.isEmpty detail.history then
        Html.text ""

      else
        Card.view [ Card.title (t model "Evidence & history"), Card.subtitle "Append-only action history · latest 100 events" ]
            (List.map (\event -> Layout.stack [ Layout.gap 1 ] [ Layout.row [ Layout.gap 3, Layout.wrap ] [ Text.strong (event.actor ++ " · " ++ event.action), Text.caption ("revision " ++ String.fromInt event.revision ++ " · " ++ event.at) ], Text.paragraph event.summary, Text.caption ("Command " ++ event.command), Layout.divider ]) detail.history)
    ]


keyLabel : String -> String
keyLabel key =
    Dict.get key (Dict.fromList [ ( "notes", "Working notes" ), ( "rationale", "Why this was suggested" ), ( "evidence", "Source evidence" ), ( "deliveryEvidence", "Delivery evidence" ), ( "holdReason", "Quality hold" ), ( "inspection", "Inspection evidence" ), ( "decision", "Review decision" ), ( "internalNotes", "Internal notes" ) ]) |> Maybe.withDefault key


sectionView : Model -> Int -> Api.Section -> Html Msg
sectionView model index section =
    Card.view [ Card.title section.title, Card.flush ]
        [ Table.view (\_ -> NoOp)
            [ Table.rowId Ids.int Tuple.first
            , Table.remote (Remote.Loaded (List.indexedMap Tuple.pair section.rows))
            , Table.columns (List.indexedMap (\column label -> Table.text (Table.columnId (String.fromInt column)) label (Tuple.second >> List.drop column >> List.head >> Maybe.withDefault "") [ Table.unsortable, Table.wrap ]) section.columns)
            , Table.unpaged
            , Table.maxHeight 520
            , Table.settings model.settings
            ]
            (Table.init ("detail-table-" ++ String.fromInt index))
        ]


editorView : Model -> Editor -> Html Msg
editorView model editor =
    Card.view [ Card.accent Theme.Primary ]
        [ Html.h2 [ Attr.id "action-heading", Attr.tabindex -1 ] [ Html.text editor.action.label ]
        , Text.paragraph editor.action.description
        , Text.caption ("Reviewing revision " ++ String.fromInt editor.revision ++ ". Changes are committed only after the service accepts this command.")
        , if editor.recovered == Nothing then
            Html.text ""

          else
            Button.view [ Button.secondary, Button.onClick RecoverDraft ] (t model "Recover saved draft")
        , FormLayout.view [ FormLayout.id "command-form", FormLayout.onSubmit Submit, FormLayout.settings model.settings ]
            [ FormLayout.errorSummary [ FormLayout.id "command-form", FormLayout.settings model.settings, FormLayout.labels (List.map (\field -> ( field.key, field.label )) editor.action.fields), FormLayout.onFocusField FocusField ] (Submission.problems editor.submission)
            , FormLayout.grid 2 (List.map (fieldView model editor) editor.action.fields)
            , Submission.view [ FormLayout.settings model.settings, FormLayout.onRetry Submit, FormLayout.labels (List.map (\field -> ( field.key, field.label )) editor.action.fields), FormLayout.onFocusField FocusField ] editor.submission
            , if model.uncertain then
                Alert.view [ Alert.tone Theme.Warning, Alert.title "Outcome unknown", Alert.actions [ Button.view [ Button.primary, Button.onClick Reconcile ] (t model "Check command outcome"), Button.view [ Button.secondary, Button.onClick RetryCommand ] (t model "Retry exact command") ] ] "The server may have committed this command. Reconcile its identity before starting another business action."

              else
                Html.text ""
            , FormLayout.actions
                [ Button.view [ Button.primary, Button.submit, Button.loading (model.pending /= Nothing && not model.uncertain), Button.disabled (model.pending /= Nothing) ] (t model "Review and submit")
                , Button.view [ Button.secondary, Button.onClick SaveDraft, Button.disabled (model.pending /= Nothing) ] (t model "Save draft")
                , Button.view [ Button.ghost, Button.onClick CloseEditor, Button.disabled (model.pending /= Nothing) ] (t model "Cancel editing")
                , FormLayout.unsavedFlag [ FormLayout.settings model.settings ] editor.dirty
                ]
            ]
        ]


fieldView : Model -> Editor -> Field -> Html Msg
fieldView model editor field =
    let
        value =
            Dict.get field.key editor.fields |> Maybe.withDefault ""

        problem =
            Submission.problems editor.submission |> List.filter (\p -> p.field == field.key) |> List.head |> Maybe.map .message

        locale =
            Settings.locale model.settings
    in
    if field.key == "edges" then
        Html.text ""

    else if field.key == "nodes" then
        FormLayout.fullRow
            (WorkflowBuilder.view Ids.string [ WorkflowBuilder.id "process-builder", WorkflowBuilder.selected editor.selectedNode, WorkflowBuilder.onSelect ProcessSelected, WorkflowBuilder.onChange ProcessChanged, WorkflowBuilder.onAdd ProcessAdded, WorkflowBuilder.settings (Settings.withLocale locale Settings.default) ] (Process.decode value (Dict.get "edges" editor.fields |> Maybe.withDefault "")))

    else if not (List.isEmpty field.options) then
        Select.view (Choice field.key)
            [ Select.label field.label, Select.hint field.hint, Select.options (List.map (\option -> Select.option option.value option.label) field.options), Select.errorMaybe problem, Select.settings (Settings.withLocale locale Settings.default), Select.creatable identity, Select.valueText identity ]
            (Dict.get field.key editor.selects |> Maybe.withDefault (Select.init ("field-" ++ field.key)))

    else if field.multiline then
        FormLayout.fullRow (TextArea.view [ TextArea.id ("field-" ++ field.key), TextArea.label field.label, TextArea.hint field.hint, TextArea.value value, TextArea.onInput (Edit field.key), TextArea.errorMaybe problem, TextArea.rows 5, TextArea.settings (Settings.withLocale locale Settings.default) ])

    else
        TextInput.view [ TextInput.id ("field-" ++ field.key), TextInput.label field.label, TextInput.hint field.hint, TextInput.value value, TextInput.onInput (Edit field.key), TextInput.errorMaybe problem, TextInput.settings (Settings.withLocale locale Settings.default) ]


statusTone : String -> Theme.Tone
statusTone status =
    if List.member status [ "accepted", "approved", "fulfilled", "delivered", "settled", "done", "resolved", "available", "applied", "succeeded", "posted", "committed" ] then
        Theme.Success

    else if List.member status [ "quarantined", "rejected", "disputed", "failed", "delivery failed", "delayed", "cancelled" ] then
        Theme.Danger

    else if List.member status [ "in review", "awaiting approval", "awaiting input", "blocked", "prepared", "waiting" ] then
        Theme.Warning

    else
        Theme.Info
